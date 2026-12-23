import AppKit
import AsteralBrand
import PDFKit
import SwiftUI

// What Nova makes, shown as what it is: a deck as slides, a workbook as a grid. A card in the chat opens it beside
// the conversation (Cowork) or in the Files pane or the Artifacts library (Code).

/// A file or an artifact made in a chat.
enum MadeThing: Hashable {
    case file(URL)
    case artifact(String)
}

/// A request to show something; a new one each time, so clicking the same card again works.
struct MadeRequest: Equatable {
    let id = UUID()
    let thing: MadeThing
}

extension AgentSession {
    /// Office files a shell command can leave behind that deserve a card.
    static let madeTypes: Set<String> = ["pptx", "xlsx", "docx", "pdf"]

    /// How a made file or artifact is kept in the transcript.
    static func madeKey(_ thing: MadeThing, workspace: Workspace) -> String {
        switch thing {
        case .file(let url): return "file:" + workspace.relative(url)
        case .artifact(let id): return "artifact:" + id
        }
    }

    /// What one step made and that still exists.
    func made(_ item: TranscriptItem) -> [MadeThing] {
        guard item.kind == .tool, item.status == .done else { return [] }
        var keys = item.made ?? []
        // Chats saved before `made` existed.
        if keys.isEmpty, item.toolName == "write_document", let p = item.detail { keys = ["file:" + p] }
        return keys.compactMap { key in
            if key.hasPrefix("artifact:") {
                let id = String(key.dropFirst(9))
                return ArtifactStore.find(id, project: workspace.root) == nil ? nil : .artifact(id)
            }
            let url = workspace.resolve(String(key.dropFirst(5)))
            return FileManager.default.fileExists(atPath: url.path) ? .file(url) : nil
        }
    }

    /// The same over several steps, each thing once (a file written twice shows once).
    func made(_ items: [TranscriptItem]) -> [MadeThing] {
        var seen = Set<MadeThing>()
        return items.flatMap { made($0) }.filter { seen.insert($0).inserted }
    }
}

// MARK: Reading

/// Decks and workbooks read for the viewer, kept until the file changes.
@MainActor
enum OfficeFile {
    static let sheetTypes: Set<String> = ["xlsx", "csv", "tsv"]
    /// Rows and columns shown; the file itself keeps them all.
    nonisolated static let maxRows = 1000, maxColumns = 40

    private static var decks: [String: (Date, LookAt.Result)] = [:]
    private static var sheets: [String: (Date, String)] = [:]

    static func modified(_ url: URL) -> Date { date(url) }

    nonisolated static func date(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date) ?? .distantPast
    }

    static func deck(_ url: URL) async -> LookAt.Result {
        let date = modified(url)
        if let hit = decks[url.path], hit.0 == date { return hit.1 }
        let r = await LookAt.render(url, pages: nil, limit: 200)
        if decks.count >= 6 { decks.removeAll() }
        decks[url.path] = (date, r)
        return r
    }

    /// Writes an edit made in a viewer, keeping a backup of the file in Asteral's protected folder.
    static func save(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try SafeFS.write(data, to: SafeFS.target(url.path, root: folder), session: nil, op: "viewer edit")
    }

    /// The workbook as the sheet viewer's source text.
    static func sheet(_ url: URL) async -> String? {
        let date = modified(url)
        if let hit = sheets[url.path], hit.0 == date { return hit.1 }
        guard let source = await Task.detached(priority: .userInitiated, operation: { sheetSource(url) }).value else { return nil }
        if sheets.count >= 6 { sheets.removeAll() }
        sheets[url.path] = (date, source)
        return source
    }

    nonisolated static func sheetSource(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ext == "xlsx" {
            let tmp = CodePaths.data.appendingPathComponent("imports-tmp/\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard DocumentText.unzip(url, to: tmp) else { return nil }
            let sheets = OOXML.workbook(tmp, maxRows: maxRows, maxColumns: maxColumns)
            guard !sheets.isEmpty else { return nil }
            return source(sheets.map { s in
                let last = s.cells.keys.max() ?? 0, cols = (s.cells.values.flatMap(\.keys).max() ?? 0) + 1
                // Empty rows stay, so formulas keep pointing at the right cells.
                return (s.name, last == 0 ? [] : (1...last).map { r in (0..<cols).map { s.cells[r]?[$0] ?? "" } })
            })
        }
        guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
        var text = String(decoding: data.prefix(4_000_000), as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let first = text.prefix { $0 != "\n" }
        var rows: [[String]]
        if ext == "tsv" { rows = text.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") } }
        else if first.contains(";"), !first.contains(",") { rows = text.components(separatedBy: "\n").map { $0.components(separatedBy: ";") } }
        else { rows = SheetBook.parseCSV(text) }
        rows = rows.prefix(maxRows).map { Array($0.prefix(maxColumns)) }
        while let l = rows.last, l.allSatisfy(\.isEmpty) { rows.removeLast() }
        return source([("Sheet1", rows)])
    }

    /// Sheets as the viewer's CSV source. Every row gets at least two cells: a row with one empty cell would be dropped.
    nonisolated static func source(_ sheets: [(String, [[String]])]) -> String {
        sheets.map { name, rows in
            let cols = max(2, rows.map(\.count).max() ?? 0)
            return "## Sheet: \(name)\n" + SheetBook.csv(rows.map { $0 + Array(repeating: "", count: cols - $0.count) })
        }.joined(separator: "\n\n") + "\n"
    }
}

// MARK: Viewers

/// A PowerPoint file drawn slide by slide: click one to ask about it or change its words. Decks whose text has no
/// position of its own (it comes from a template this renderer doesn't read) fall back to `fallback`.
struct DeckFileView<Fallback: View>: View {
    let url: URL
    let modified: Date
    var editable = true
    var onAsk: ((ArtifactSelection) -> Void)?
    @ViewBuilder let fallback: () -> Fallback
    @State private var deck: LookAt.Result?
    @State private var picked: Int?
    @State private var editing: Int?
    /// Raised after an edit here, so the slides are drawn again.
    @State private var version = 0

    var body: some View {
        Group {
            if let deck {
                if deck.images.isEmpty || !deck.placed { fallback() } else { slides(deck) }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(url.path)-\(modified.timeIntervalSince1970)-\(version)") { deck = await OfficeFile.deck(url) }
    }

    private func slides(_ deck: LookAt.Result) -> some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(deck.images.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 5) {
                        Image(nsImage: deck.images[i]).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(picked == i ? Palette.lilacStrong : Palette.hairline, lineWidth: picked == i ? 2 : 1))
                            .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
                            .onTapGesture { picked = picked == i ? nil : i }
                        HStack(spacing: 10) {
                            Text("\(i + 1) of \(deck.total)").font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3)
                            Spacer(minLength: 0)
                            if picked == i {
                                if editable { Button("Edit text") { editing = i }.buttonStyle(PlainLinkStyle()) }
                                if onAsk != nil { Button { ask(i) } label: { Label("Ask Nova", systemImage: "sparkle") }.buttonStyle(PlainLinkStyle()) }
                            }
                        }
                        .frame(height: 18)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Slide \(i + 1) of \(deck.total)")
                    .popover(isPresented: Binding(get: { editing == i }, set: { if !$0 { editing = nil } }), arrowEdge: .leading) {
                        SlideTextEditor(url: url, slide: i + 1) { editing = nil; version += 1 }
                    }
                }
            }
            .padding(14)
        }
        .background(Palette.sidebar.opacity(0.35))
    }

    private func ask(_ i: Int) {
        let words = OfficeEdit.slideText(url, slide: i + 1).joined(separator: " / ")
        onAsk?(ArtifactSelection(label: "Slide \(i + 1)", detail: "slide \(i + 1): \(words.prefix(1200))"))
    }
}

/// The words of one slide, a field for each paragraph. Saving changes only those words in the file.
private struct SlideTextEditor: View {
    let url: URL
    let slide: Int
    let done: () -> Void
    @State private var lines: [String] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Slide \(slide)").font(Typo.label).foregroundStyle(Palette.ink)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(lines.indices, id: \.self) { i in
                        TextField("", text: Binding(get: { lines[i] }, set: { lines[i] = $0 }), axis: .vertical)
                            .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink).padding(8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                    }
                    if lines.isEmpty { Text("This slide has no text.").font(Typo.caption).foregroundStyle(Palette.ink3) }
                }
            }
            .frame(maxHeight: 340)
            if let error { Text(error).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Save") {
                    do { try OfficeFile.save(try OfficeEdit.setSlideText(url, slide: slide, lines), to: url); done() } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(PrimaryButtonStyle(height: 26)).disabled(lines.isEmpty).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14).frame(width: 360)
        .onAppear { lines = OfficeEdit.slideText(url, slide: slide) }
    }
}

/// An Excel or CSV file as a grid, formulas worked out. A cell typed over is changed in the file itself, where its
/// formatting stays; Undo puts the file back as it was.
struct SheetFileView: View {
    let url: URL
    let modified: Date
    var editable = true
    var onAsk: ((ArtifactSelection) -> Void)?
    @State private var source: String?
    @State private var shown = UUID()
    @State private var loaded = false
    /// What the grid shows is the file at this date.
    @State private var date = Date.distantPast
    @State private var undo: [Data] = []
    @State private var note: String?

    /// Files this view can't write back whole (cut off at the row limit, or with another separator) stay read-only.
    private var canEdit: Bool {
        guard editable, let source, FileManager.default.isWritableFile(atPath: url.path) else { return false }
        if url.pathExtension.lowercased() == "xlsx" { return true }
        guard url.pathExtension.lowercased() == "csv", let raw = try? String(contentsOf: url, encoding: .utf8) else { return false }
        let first = raw.prefix { $0 != "\n" }
        let book = SheetBook(source)
        return !(first.contains(";") && !first.contains(",")) && !first.contains("\t")
            && book.sheets.count == 1 && book.sheets[0].rows.count < OfficeFile.maxRows && book.sheets[0].columns < OfficeFile.maxColumns
    }

    var body: some View {
        VStack(spacing: 0) {
            if let source {
                SheetViewer(source: source, editable: canEdit, cellsOnly: true, onSave: save, onAsk: onAsk ?? { _ in }, canAsk: onAsk != nil).id(shown)
            } else if loaded {
                Text("Asteral can't show this file. Open it in its own app.").font(Typo.caption).foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if note != nil || !undo.isEmpty {
                HStack(spacing: 8) {
                    Text(note ?? "Saved to the file.").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
                    Spacer(minLength: 4)
                    if !undo.isEmpty { Button("Undo", action: undoLast).buttonStyle(SecondaryButtonStyle(height: 22)) }
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            }
        }
        .task(id: "\(url.path)-\(modified.timeIntervalSince1970)") { await load() }
    }

    private func load(force: Bool = false) async {
        let now = OfficeFile.modified(url)
        guard force || now != date else { return } // our own save
        source = await OfficeFile.sheet(url)
        date = now
        shown = UUID()
        loaded = true
    }

    /// The cells that differ from the file go into the file.
    private func save(_ new: String) {
        guard let source else { return }
        guard OfficeFile.modified(url) == date, let before = try? Data(contentsOf: url) else {
            note = "The file changed meanwhile, so this edit wasn't saved."
            undo.removeAll()
            Task { await load(force: true) }
            return
        }
        let old = SheetBook(source), now = SheetBook(new)
        var cells: [OfficeEdit.Cell] = []
        for i in now.sheets.indices {
            let was = old.sheets.first { $0.name == now.sheets[i].name }
            for r in 0..<max(now.sheets[i].rows.count, was?.rows.count ?? 0) {
                let a = was.flatMap { $0.rows.indices.contains(r) ? $0.rows[r] : nil } ?? [], b = now.sheets[i].rows.indices.contains(r) ? now.sheets[i].rows[r] : []
                for c in 0..<max(a.count, b.count) {
                    let x = c < a.count ? a[c] : "", y = c < b.count ? b[c] : ""
                    if x != y { cells.append(.init(sheet: url.pathExtension.lowercased() == "xlsx" ? now.sheets[i].name : nil, ref: CellRef(row: r, col: c), value: y)) }
                }
            }
        }
        guard !cells.isEmpty else { return }
        do {
            if url.pathExtension.lowercased() == "xlsx" {
                let r = try OfficeEdit.cells(url, cells)
                try OfficeFile.save(r.data, to: url)
                note = r.notes.first
            } else {
                try OfficeFile.save(Data((SheetBook.csv(now.sheets[0].rows) + "\n").utf8), to: url)
                note = nil
            }
            undo.append(before)
            if undo.count > 20 { undo.removeFirst() }
            self.source = new
            date = OfficeFile.modified(url)
        } catch {
            note = error.localizedDescription
            Task { await load(force: true) }
        }
    }

    private func undoLast() {
        guard OfficeFile.modified(url) == date, let last = undo.popLast() else {
            undo.removeAll()
            note = "The file changed since, so there's nothing to undo here."
            return
        }
        do { try OfficeFile.save(last, to: url); note = undo.isEmpty ? "Back to how it was." : nil } catch { note = error.localizedDescription }
        Task { await load(force: true) }
    }
}

/// A file or artifact filling the pane beside the chat.
struct MadeThingView: View {
    let thing: MadeThing
    let project: URL
    @ObservedObject var artifacts: ArtifactsModel
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    let close: () -> Void

    var body: some View {
        switch thing {
        case .file(let url):
            VStack(spacing: 0) {
                bar(url.lastPathComponent, symbol: DocumentViewer.symbol(url)) { EmptyView() }
                DocumentViewer(url: url, editable: !session.running) { s in session.pointed = Pointed(thing: thing, name: url.lastPathComponent, selection: s) }.id(url)
            }
        case .artifact(let id):
            if let a = ArtifactStore.find(id, project: project) {
                VStack(spacing: 0) {
                    bar(a.title, symbol: MadeInfo.symbol(ArtifactKind.of(a))) {
                        Button("Open in Artifacts") { openInLibrary(id) }.buttonStyle(SecondaryButtonStyle(height: 24))
                            .help("Versions, exports and Edit with Nova")
                    }
                    if let kind = ArtifactKind.of(a) {
                        ArtifactKindView(artifact: a, kind: kind, version: nil, model: artifacts)
                            // "Ask Nova about this…" goes to the message box of the chat beside it.
                            .onChange(of: artifacts.selection) { _, s in
                                guard let s else { return }
                                session.pointed = Pointed(thing: thing, name: a.title, selection: s)
                                artifacts.selection = nil
                            }
                    } else {
                        HTMLFileView(url: a.page).id("\(a.id)-\(a.version)")
                    }
                }
            } else {
                VStack(spacing: 0) {
                    bar("Artifact", symbol: "square.on.square") { EmptyView() }
                    Text("This artifact was deleted.").font(Typo.body).foregroundStyle(Palette.ink2).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func openInLibrary(_ id: String) {
        app.artifacts.reload(project: project)
        app.artifacts.open(id)
        app.page = .artifacts
    }

    private func bar<Extra: View>(_ title: String, symbol: String, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(Palette.ink2)
            Text(title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            extra()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Close").accessibilityLabel("Close")
        }
        .padding(.horizontal, 14).frame(height: 44)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

// MARK: Cards

/// What a card says and shows, read once per version of the file.
struct MadeInfo {
    var title: String
    var kind: String
    var symbol: String
    var picture: NSImage?
    var grid: [[String]]?

    static func symbol(_ k: ArtifactKind?) -> String {
        switch k {
        case .deck: return "rectangle.on.rectangle.angled"
        case .sheet: return "tablecells"
        case .doc: return "doc.text"
        case .whiteboard: return "scribble.variable"
        case nil: return "globe"
        }
    }

    @MainActor static func load(_ thing: MadeThing, project: URL) async -> MadeInfo {
        switch thing {
        case .file(let url):
            var i = MadeInfo(title: url.lastPathComponent, kind: "Document", symbol: DocumentViewer.symbol(url))
            switch url.pathExtension.lowercased() {
            case "pptx":
                let d = await OfficeFile.deck(url)
                i.kind = "Presentation" + (d.total > 0 ? " · \(d.total) slide\(d.total == 1 ? "" : "s")" : "")
                if d.placed { i.picture = d.images.first }
            case let e where OfficeFile.sheetTypes.contains(e):
                i.kind = "Spreadsheet"
                if let s = await OfficeFile.sheet(url) { i.fill(SheetBook(s)) }
            case "pdf":
                i.kind = "PDF"
                if let doc = PDFDocument(url: url) {
                    i.kind += " · \(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")"
                    i.picture = doc.page(at: 0)?.thumbnail(of: NSSize(width: 480, height: 480), for: .mediaBox)
                }
            case let e where LookAt.imageTypes.contains(e):
                i.kind = "Image"
                i.picture = NSImage(contentsOf: url)
            default: break
            }
            return i
        case .artifact(let id):
            guard let a = ArtifactStore.find(id, project: project) else { return MadeInfo(title: "Artifact", kind: "Deleted", symbol: "square.on.square") }
            let kind = ArtifactKind.of(a)
            var i = MadeInfo(title: a.title, kind: kind?.title ?? "Page", symbol: symbol(kind))
            if kind == .sheet, let s = ArtifactKinds.source(a, kind: .sheet) { i.kind = "Spreadsheet"; i.fill(SheetBook(s)) }
            if kind == .deck, let s = ArtifactKinds.source(a, kind: .deck) {
                let slides = DeckSource.slides(s), theme = DocTheme.current()
                i.kind = "Presentation · \(slides.count) slide\(slides.count == 1 ? "" : "s")"
                if let first = slides.first {
                    let layout = DeckLayout.layout(first, number: 1, theme: theme)
                    let r = ImageRenderer(content: ScaledSlide(layout: layout, theme: theme, figure: SlideFigures.image(layout, project: project), width: 480))
                    i.picture = r.nsImage
                }
            }
            return i
        }
    }

    /// The first cells of the first sheet, formulas worked out.
    private mutating func fill(_ book: SheetBook) {
        kind = "Spreadsheet · \(book.sheets.count) sheet\(book.sheets.count == 1 ? "" : "s")"
        guard let s = book.sheets.first, !s.rows.isEmpty else { return }
        let ev = SheetFormula.Evaluator(s.rows)
        grid = s.rows.prefix(5).enumerated().map { r, row in
            (0..<min(4, max(1, s.columns))).map { c in
                guard c < row.count else { return "" }
                return SheetBook.isFormula(row[c]) ? ev.value(CellRef(row: r, col: c)).display : row[c]
            }
        }
    }
}

/// A small picture of what was made: its first slide, its first cells, its first page, or an icon.
struct MadeThumbnail: View {
    let info: MadeInfo?
    var fallbackSymbol = "doc"

    var body: some View {
        ZStack {
            Rectangle().fill(Palette.selection.opacity(0.5))
            if let p = info?.picture {
                Image(nsImage: p).resizable().interpolation(.high).scaledToFill()
            } else if let g = info?.grid {
                VStack(spacing: 0) {
                    ForEach(g.indices, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(g[r].indices, id: \.self) { c in
                                Text(g[r][c]).font(.system(size: 7, weight: r == 0 ? .semibold : .regular)).lineLimit(1)
                                    .foregroundStyle(r == 0 ? Palette.onPastel : Palette.ink)
                                    .padding(.horizontal, 3)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                    .overlay(alignment: .trailing) { Rectangle().fill(Palette.hairline).frame(width: 0.5) }
                            }
                        }
                        .frame(maxHeight: 16)
                        .background(r == 0 ? Palette.lilac : Palette.surface)
                        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 0.5) }
                    }
                    Spacer(minLength: 0)
                }
                .background(Palette.surface)
            } else {
                Image(systemName: info?.symbol ?? fallbackSymbol).font(.system(size: 20)).foregroundStyle(Palette.lilacStrong)
            }
        }
        .clipped()
    }
}

/// A thing's small picture on its own (the gallery).
struct ThingThumbnail: View {
    let thing: MadeThing
    let project: URL
    @State private var info: MadeInfo?

    private var version: String {
        if case .file(let u) = thing { return "\(u.path)-\(OfficeFile.date(u).timeIntervalSince1970)" }
        return "\(thing)"
    }

    var body: some View {
        MadeThumbnail(info: info, fallbackSymbol: { if case .file(let u) = thing { return DocumentViewer.symbol(u) }; return "square.on.square" }())
            .task(id: version) { info = await MadeInfo.load(thing, project: project) }
    }
}

/// The card in the chat for something Nova made: a small picture, its name and kind; a click opens it.
struct MadeCard: View {
    let thing: MadeThing
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var info: MadeInfo?
    @State private var hovering = false

    private var version: String {
        if case .file(let u) = thing { return "\(u.path)-\(OfficeFile.modified(u).timeIntervalSince1970)" }
        return "\(thing)-\(session.record.items.count)"
    }

    private var name: String {
        if let info { return info.title }
        if case .file(let u) = thing { return u.lastPathComponent }
        return "Artifact"
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                MadeThumbnail(info: info).frame(width: 96, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline))
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                    ViewThatFits(in: .horizontal) {
                        Text((info?.kind ?? "Reading…") + " · Click to open").lineLimit(1)
                        Text(info?.kind ?? "Reading…").lineLimit(1)
                    }
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: 420, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? Palette.selection.opacity(0.6) : Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            if case .file(let u) = thing {
                Button("Open in its app") { NSWorkspace.shared.open(u) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            }
        }
        .task(id: version) { info = await MadeInfo.load(thing, project: session.workspace.root) }
    }

    private func open() {
        if session.record.purpose == "cowork" { session.showMade = MadeRequest(thing: thing); return }
        switch thing {
        case .file(let u): if session.record.purpose == "code" { app.openFile(u) } else { NSWorkspace.shared.open(u) }
        case .artifact(let id): NotificationCenter.default.post(name: .asteralOpenArtifact, object: id)
        }
    }
}

/// The cards for what some steps made.
struct MadeCards: View {
    let items: [TranscriptItem]
    @ObservedObject var session: AgentSession

    var body: some View {
        let made = session.made(items)
        if !made.isEmpty {
            VStack(alignment: .leading, spacing: 8) { ForEach(made, id: \.self) { MadeCard(thing: $0, session: session) } }
        }
    }
}
