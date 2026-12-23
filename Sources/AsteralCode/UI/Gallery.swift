import AppKit
import AsteralBrand
import SwiftUI

// One place for everything Nova made: decks, sheets, documents, pages, whiteboards and images, from every chat,
// session and design. A click opens it with its viewer; "Go to chat" returns to where it was made.

struct GalleryItem: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        case design, deck, sheet, document, page, board, image
        var title: String {
            switch self {
            case .design: return "Designs"
            case .deck: return "Decks"
            case .sheet: return "Sheets"
            case .document: return "Documents"
            case .page: return "Pages"
            case .board: return "Boards"
            case .image: return "Images"
            }
        }
    }
    enum Content: Equatable { case file(URL), artifact(String), image(LibraryImage), design(UUID) }

    let id: String
    let kind: Kind
    let title: String
    /// The chat, session or design it comes from.
    let place: String
    let date: Date
    let content: Content
    let project: String
    var session: UUID?

    static func kind(of url: URL) -> Kind? {
        switch url.pathExtension.lowercased() {
        case "pptx", "key": return .deck
        case "xlsx", "csv", "tsv": return .sheet
        case "docx", "pdf", "md", "txt", "rtf": return .document
        case "html", "htm": return .page
        case let e where LibraryImage.imageExtensions.contains(e): return .image
        default: return nil
        }
    }

    private static func kind(of a: Artifact) -> Kind {
        switch ArtifactKind.of(a) {
        case .deck: return .deck
        case .sheet: return .sheet
        case .doc: return .document
        case .whiteboard: return .board
        case nil: return .page
        }
    }

    /// Everything, newest first; a file that two chats wrote shows once.
    static func collect(project: URL?, code: [SessionRecord], cowork: [SessionRecord], designs: [DesignProject]) -> [GalleryItem] {
        var out: [GalleryItem] = [], seen = Set<String>()
        func add(_ i: GalleryItem) { if seen.insert(i.id).inserted { out.append(i) } }
        let titles = Dictionary((code + cowork).map { ($0.id.uuidString, $0.title) }, uniquingKeysWith: { a, _ in a })
        for a in ArtifactStore.load(project: project) {
            let folder = URL(fileURLWithPath: a.project).lastPathComponent
            add(GalleryItem(id: "artifact:\(a.id)", kind: kind(of: a), title: a.title, place: a.session.flatMap { titles[$0] } ?? folder,
                            date: a.updated, content: .artifact(a.id), project: a.project, session: a.session.flatMap(UUID.init(uuidString:))))
        }
        func file(_ u: URL, _ r: SessionRecord) {
            let u = u.standardizedFileURL
            guard let k = kind(of: u), FileManager.default.fileExists(atPath: u.path) else { return }
            let content: Content = k == .image
                ? .image(LibraryImage(path: u.path, source: .generated, session: r.id, sessionTitle: r.title, date: OfficeFile.date(u), caption: u.lastPathComponent)) : .file(u)
            add(GalleryItem(id: "file:\(u.path)", kind: k, title: u.lastPathComponent, place: r.title, date: OfficeFile.date(u), content: content, project: r.project, session: r.id))
        }
        for r in cowork { for u in CoworkOutputs.files(r) { file(u, r) } }
        for r in code {
            let root = URL(fileURLWithPath: r.project)
            for key in Set(r.items.flatMap { $0.made ?? [] }) where key.hasPrefix("file:") {
                let p = String(key.dropFirst(5))
                file(p.hasPrefix("/") ? URL(fileURLWithPath: p) : root.appendingPathComponent(p), r)
            }
        }
        for d in designs {
            add(GalleryItem(id: "design:\(d.id)", kind: .design, title: d.title, place: d.kind.title, date: DesignStore.edited(d), content: .design(d.id), project: d.folder.path))
        }
        // Pasted pictures are the user's own, so they stay out of what Nova made.
        for i in LibraryImage.collect(code + cowork) + LibraryImage.collect(designs: designs) where i.source != .pasted {
            add(GalleryItem(id: "file:\(i.path)", kind: .image, title: i.caption.isEmpty ? "Image" : (i.caption as NSString).lastPathComponent, place: i.sessionTitle,
                            date: i.date, content: .image(i), project: "", session: i.design == nil ? i.session : nil))
        }
        return out.sorted { $0.date > $1.date }
    }
}

struct GalleryPage: View {
    @EnvironmentObject var app: CodeApp
    @ObservedObject var artifacts: ArtifactsModel
    @State private var items: [GalleryItem] = []
    @State private var loaded = false
    @State private var kind: GalleryItem.Kind?
    @State private var query = ""
    @State private var open: GalleryItem?

    private var shown: [GalleryItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return items.filter { (kind == nil || $0.kind == kind) && (q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.place.localizedCaseInsensitiveContains(q)) }
    }

    var body: some View {
        Group {
            if artifacts.current != nil {
                ArtifactViewerPage(model: artifacts)
            } else if let open, case .file(let url) = open.content {
                VStack(spacing: 0) {
                    LibraryHeader(title: open.title, subtitle: "\(open.place) · \(open.date.formatted(.relative(presentation: .named)))", onBack: { self.open = nil; reload() }) {
                        if open.session != nil { Button("Go to chat") { goToChat(open) }.buttonStyle(SecondaryButtonStyle(height: 26)).help("Open the chat that made it, to change it with Nova") }
                    }
                    DocumentViewer(url: url).id(url)
                }
            } else if let open, case .image(let img) = open.content {
                ImagePage(image: img) { self.open = nil }
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .onAppear { app.reloadCowork(); reload() }
        .onChange(of: artifacts.current?.id) { _, id in if id == nil { reload() } }
        .onChange(of: app.current?.filesVersion) { _, _ in reload() }
        .onChange(of: app.coworkCurrent?.filesVersion) { _, _ in reload() }
    }

    private func reload() {
        artifacts.reload(project: app.project)
        let project = app.project, code = app.sessions, cowork = app.coworkSessions
        Task {
            // Reading every design and checking files takes a moment on a slow disk.
            items = await Task.detached(priority: .userInitiated) {
                GalleryItem.collect(project: project, code: code, cowork: cowork, designs: DesignStore.loadDesigns())
            }.value
            loaded = true
        }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            LibraryHeader(title: "Artifacts", subtitle: items.isEmpty ? "" : "\(items.count) made by Nova") {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.ink3)
                    TextField("Search", text: $query).textFieldStyle(.plain).font(Typo.body).frame(width: 150)
                }
                .padding(.horizontal, 10).frame(height: 28)
                .background(Capsule().fill(Palette.surface)).overlay(Capsule().strokeBorder(Palette.hairline))
            }
            if items.isEmpty {
                if loaded { empty } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 6) {
                            chip("All", nil)
                            ForEach(GalleryItem.Kind.allCases.filter { k in items.contains { $0.kind == k } }, id: \.self) { chip($0.title, $0) }
                        }
                        if shown.isEmpty {
                            Text("Nothing matches.").font(Typo.body).foregroundStyle(Palette.ink3)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], alignment: .leading, spacing: 16) {
                                ForEach(shown) { i in
                                    Button { show(i) } label: { GalleryCard(item: i) }.buttonStyle(.plain).contextMenu { menu(i) }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private func chip(_ title: String, _ k: GalleryItem.Kind?) -> some View {
        Button { kind = k } label: {
            Text(title).font(Typo.caption.weight(.medium)).foregroundStyle(kind == k ? Palette.onPastel : Palette.ink2)
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(kind == k ? Palette.lilac : Palette.surface))
                .overlay(Capsule().strokeBorder(kind == k ? .clear : Palette.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(kind == k ? .isSelected : [])
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.on.square").font(.system(size: 28)).foregroundStyle(Palette.lilacStrong)
            Text("Nothing here yet").font(Typo.title).foregroundStyle(Palette.ink)
            Text("Ask for something to look at rather than read: \"make a deck from these notes\", \"put these numbers in a spreadsheet\", \"draw the architecture on a whiteboard\". What Nova makes collects here and stays on this Mac.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func show(_ i: GalleryItem) {
        switch i.content {
        case .artifact(let id): artifacts.open(id)
        case .design(let id):
            app.switchMode(.design)
            if let d = app.designs.first(where: { $0.id == id }) { app.open(design: d) }
        default: open = i
        }
    }

    @ViewBuilder private func menu(_ i: GalleryItem) -> some View {
        Button("Open") { show(i) }
        if i.session != nil { Button("Go to chat") { goToChat(i) } }
        switch i.content {
        case .file(let u):
            Button("Open in its app") { NSWorkspace.shared.open(u) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
        case .image(let img):
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: img.path)]) }
        case .artifact, .design: EmptyView()
        }
    }

    private func goToChat(_ i: GalleryItem) {
        guard let sid = i.session else { return }
        if app.coworkSessions.contains(where: { $0.id == sid }) {
            app.switchMode(.cowork)
            app.openCowork(sid)
            if case .file(let u) = i.content { app.coworkCurrent?.showMade = MadeRequest(thing: .file(u)) }
        } else if app.sessions.contains(where: { $0.id == sid }) {
            app.switchMode(.code)
            app.select(sid)
            if case .file(let u) = i.content { app.openFile(u) }
        }
    }
}

private struct GalleryCard: View {
    let item: GalleryItem
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            picture
                .frame(maxWidth: .infinity).frame(height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovering ? Palette.lilacStrong : Palette.hairline))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Text("\(item.place) · \(item.date.formatted(.relative(presentation: .named)))").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.place)")
    }

    @ViewBuilder private var picture: some View {
        switch item.content {
        case .image(let img):
            Color.clear.overlay { Thumbnail(path: img.path, maxPixels: 480, fill: true) }.background(Palette.sidebar)
        case .file(let u): ThingThumbnail(thing: .file(u), project: URL(fileURLWithPath: item.project))
        case .design:
            if let img = DesignThumbnails.image(in: URL(fileURLWithPath: item.project)).flatMap({ NSImage(contentsOf: $0) }) {
                Color.clear.overlay { Image(nsImage: img).resizable().scaledToFill() }.background(Palette.sidebar)
            } else {
                Image(systemName: "paintpalette").font(.system(size: 24)).foregroundStyle(Palette.lilacStrong)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.sidebar)
            }
        case .artifact(let id): ThingThumbnail(thing: .artifact(id), project: URL(fileURLWithPath: item.project))
        }
    }
}
