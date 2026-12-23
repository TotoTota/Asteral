import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// Native viewers for the deck, document, whiteboard and spreadsheet artifacts (Agent/ArtifactKinds.swift), shown in
// the Artifacts library in place of the web view, and their exports.

extension ArtifactKind {
    /// The card and badge color in the library.
    var tint: Color {
        switch self {
        case .deck: return Palette.lilac
        case .doc: return Palette.aqua
        case .whiteboard: return Palette.butter
        case .sheet: return Palette.hex(0xC9EBD3)
        }
    }
}

/// "#RRGGBB" or "#RRGGBBAA".
func artifactColor(_ hex: String) -> Color {
    let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
    let v = UInt64(h, radix: 16) ?? 0
    if h.count == 8 {
        return Color(.sRGB, red: Double((v >> 24) & 0xFF) / 255, green: Double((v >> 16) & 0xFF) / 255, blue: Double((v >> 8) & 0xFF) / 255, opacity: Double(v & 0xFF) / 255)
    }
    return Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
}

private func inlineMarkdown(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

/// The viewer for one artifact of a kind, at a version (nil: the latest, which can be edited).
struct ArtifactKindView: View {
    let artifact: Artifact
    let kind: ArtifactKind
    var version: Int?
    @ObservedObject var model: ArtifactsModel
    /// Sends a request to Nova about this artifact ("Turn into doc").
    var send: (String) -> Void = { _ in }
    @State private var source: String?
    /// The version before the shown one, when the shown one is Nova's newest (its changes are outlined).
    @State private var previous: String?
    @State private var undoTo: Int?
    @State private var editor: ArtifactKinds.EditSession?
    @State private var loaded = false

    private var editable: Bool { version == nil || version == artifact.version }

    var body: some View {
        Group {
            if let source {
                switch kind {
                case .deck:
                    DeckViewer(markdown: source, project: URL(fileURLWithPath: artifact.project), editable: editable, onSave: save, onAsk: model.ask(about:))
                case .doc:
                    DocViewer(markdown: source, editable: editable, onSave: save, onAsk: model.ask(about:))
                case .whiteboard:
                    BoardViewer(source: source, editable: editable, onSave: save, onAsk: model.ask(about:)) { target, outline, part in
                        send(ArtifactNova.turnInto(target, board: artifact, outline: outline, part: part))
                    }
                case .sheet:
                    SheetViewer(source: source, editable: editable, previous: previous, onSave: save, onAsk: model.ask(about:),
                                onUndoNova: undoTo.map { v in { model.restore(artifact, version: v) } })
                }
            } else if loaded {
                Text("This version has no \(kind.title.lowercased()) source.").font(Typo.body).foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear
            }
        }
        // Loaded again only when the content changed outside the viewer; its own edits keep it as it is.
        .id("\(artifact.id)-\(model.revision)")
        .task(id: "\(artifact.id)-\(model.revision)") { load() }
    }

    private func load() {
        source = ArtifactKinds.source(artifact, kind: kind, version: version)
        let latest = version == nil || version == artifact.version
        if latest, artifact.version > 1, !artifact.madeByUser(artifact.version) {
            previous = ArtifactKinds.source(artifact, kind: kind, version: artifact.version - 1)
            undoTo = previous == nil ? nil : artifact.version - 1
        } else {
            previous = nil
            undoTo = nil
        }
        let e = ArtifactKinds.EditSession(artifact, kind: kind)
        e.onNewVersion = { _ in model.refreshQuietly() }
        editor = e
        loaded = true
    }

    private func save(_ content: String) {
        guard editable else { return }
        editor?.save(content)
    }
}

// MARK: Decks

/// A 1280×720 slide drawn from its layout (the same one the PPTX export uses).
struct SlideCanvas: View {
    let layout: DeckLayout.Slide
    let theme: DocTheme
    var figure: NSImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            artifactColor(theme.background)
            ForEach(Array(layout.shapes.enumerated()), id: \.offset) { _, s in
                Group {
                    if s.oval { Ellipse().fill(artifactColor(s.color)) } else { Rectangle().fill(artifactColor(s.color)) }
                }
                .frame(width: s.rect.width, height: s.rect.height)
                .offset(x: s.rect.minX, y: s.rect.minY)
            }
            if let f = layout.figure, let figure {
                Image(nsImage: figure).resizable().interpolation(.high).scaledToFit()
                    .frame(width: f.rect.width, height: f.rect.height, alignment: .leading)
                    .offset(x: f.rect.minX, y: f.rect.minY)
            }
            ForEach(Array(layout.texts.enumerated()), id: \.offset) { _, t in
                Text(Self.joined(t.lines))
                    .font(.custom(theme.font, size: t.size).weight(t.bold ? .bold : .regular))
                    .lineSpacing(max(0, t.size * (t.lineHeight - 1.2)))
                    .foregroundStyle(artifactColor(t.color))
                    .multilineTextAlignment(t.right ? .trailing : .leading)
                    .minimumScaleFactor(0.6)
                    .frame(width: t.rect.width, height: t.rect.height, alignment: t.right ? .topTrailing : .topLeading)
                    .offset(x: t.rect.minX, y: t.rect.minY)
            }
        }
        .frame(width: 1280, height: 720, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    static func joined(_ lines: [String]) -> AttributedString {
        var text = AttributedString()
        for (i, l) in lines.enumerated() {
            if i > 0 { text += AttributedString("\n") }
            text += inlineMarkdown(l)
        }
        return text
    }
}

/// A slide at a width, keeping 16:9.
struct ScaledSlide: View {
    let layout: DeckLayout.Slide
    let theme: DocTheme
    var figure: NSImage?
    let width: CGFloat

    var body: some View {
        SlideCanvas(layout: layout, theme: theme, figure: figure)
            .scaleEffect(width / 1280, anchor: .topLeading)
            .frame(width: width, height: width * 9 / 16, alignment: .topLeading)
    }
}

/// Figures for slides, from the artifact's project (never outside it).
@MainActor
enum SlideFigures {
    private static var cache: [String: NSImage] = [:]
    static func image(_ slide: DeckLayout.Slide, project: URL) -> NSImage? {
        guard let p = slide.figure?.path, let url = DeckBuilder.imageURL(p, base: project, root: project) else { return nil }
        if let hit = cache[url.path] { return hit }
        let img = NSImage(contentsOf: url)
        cache[url.path] = img
        return img
    }
}

struct DeckViewer: View {
    let markdown: String
    let project: URL
    var editable = false
    var onSave: (String) -> Void = { _ in }
    var onAsk: (ArtifactSelection) -> Void = { _ in }
    /// Pictures: open with the slide editor showing.
    static var snapshotEditing = false

    @State private var md = ""
    @State private var loaded = false
    @State private var index = 0
    @State private var theme = DocTheme.current()
    @State private var dragging: Int?
    @State private var dropTarget: Int?
    @State private var editing = false
    @State private var text = DeckSource.SlideText(marker: "", title: "", body: "", notes: "")
    @State private var loadedText = DeckSource.SlideText(marker: "", title: "", body: "", notes: "")
    @State private var textSlide = -1
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        let parsed = DeckSource.slides(md)
        let slides = parsed.enumerated().map { DeckLayout.layout($0.element, number: $0.offset + 1, theme: theme) }
        let current = min(index, max(0, slides.count - 1))
        HStack(spacing: 0) {
            strip(slides, current: current)
                .frame(width: 172)
                .background(Palette.sidebar.opacity(0.7))
            Rectangle().fill(Palette.hairline).frame(width: 1)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let w = max(120, min(geo.size.width - 56, (geo.size.height - 32) * 16 / 9))
                    if slides.indices.contains(current) {
                        ScaledSlide(layout: slides[current], theme: theme, figure: SlideFigures.image(slides[current], project: project), width: w)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                            .contextMenu { slideMenu(current, count: slides.count) }
                            .onTapGesture(count: 2) { if editable { editing = true } }
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                controls(slides: slides, current: current)
                if editing && editable && slides.indices.contains(current) {
                    slideEditor(current, parsed: parsed)
                }
            }
            .background(Palette.sidebar.opacity(0.35))
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { index = max(0, current - 1); return .handled }
        .onKeyPress(.rightArrow) { index = min(slides.count - 1, current + 1); return .handled }
        .onKeyPress(.space) { index = min(slides.count - 1, current + 1); return .handled }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            md = markdown
            editing = Self.snapshotEditing && editable
            if Self.snapshotEditing { index = min(1, max(0, DeckSource.slides(md).count - 1)) }
            loadText(index)
        }
        .onChange(of: current) { _, i in flushText(); loadText(i) }
        .onDisappear { flushText() }
    }

    // MARK: Thumbnails

    private func strip(_ slides: [DeckLayout.Slide], current: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(slides.indices, id: \.self) { i in
                        thumb(slides[i], i: i, current: current)
                            .modifier(SlideReorder(enabled: editable, index: i, dragging: $dragging, target: $dropTarget) { from, to in move(from, to) })
                            .contextMenu { slideMenu(i, count: slides.count) }
                            .id(i)
                    }
                    if editable {
                        Button { apply(DeckSource.insertSlide(md, after: slides.count - 1), select: slides.count) } label: {
                            Label("New slide", systemImage: "plus").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                                .frame(width: 128, height: 30)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.leading, 22).help("Add a slide at the end")
                    }
                }
                .padding(.vertical, 14).padding(.horizontal, 12)
            }
            .onChange(of: index) { _, i in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(i, anchor: .center) } }
        }
    }

    private func thumb(_ slide: DeckLayout.Slide, i: Int, current: Int) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(i + 1)").font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(i == current ? Palette.ink : Palette.ink3).frame(width: 16, alignment: .trailing)
            ScaledSlide(layout: slide, theme: theme, figure: SlideFigures.image(slide, project: project), width: 128)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(i == current ? Palette.lilacStrong : Palette.hairline, lineWidth: i == current ? 2 : 1))
                .opacity(dragging == i ? 0.4 : 1)
        }
        .overlay(alignment: dragging.map { $0 > i } ?? true ? .top : .bottom) {
            if dropTarget == i, let d = dragging, d != i {
                Capsule().fill(Palette.ink2).frame(height: 3).padding(.leading, 22).offset(y: d > i ? -8 : 8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { index = i }
    }

    @ViewBuilder private func slideMenu(_ i: Int, count: Int) -> some View {
        Button("Ask Nova about this slide…") { index = i; onAsk(selection(i)) }
        if editable {
            Divider()
            Button("Edit slide text") { index = i; editing = true }
            Button("New slide after") { apply(DeckSource.insertSlide(md, after: i), select: i + 1) }
            Button("Duplicate slide") { apply(DeckSource.duplicateSlide(md, at: i), select: i + 1) }
            Button("Move up") { move(i, i - 1) }.disabled(i == 0)
            Button("Move down") { move(i, i + 1) }.disabled(i >= count - 1)
            Divider()
            Button("Delete slide", role: .destructive) { apply(DeckSource.deleteSlide(md, at: i), select: max(0, min(i, count - 2))) }.disabled(count <= 1)
        }
    }

    private func selection(_ i: Int) -> ArtifactSelection {
        let s = DeckSource.slideText(DeckSource.chunks(md).slides.indices.contains(i) ? DeckSource.chunks(md).slides[i] : "")
        let body = s.body.replacingOccurrences(of: "\n", with: " / ")
        return ArtifactSelection(label: "Slide \(i + 1)", detail: "slide \(i + 1)" + (s.title.isEmpty ? "" : ", “\(s.title)”") + (body.isEmpty ? "" : " (\(body.prefix(500)))"))
    }

    // MARK: Controls

    private func controls(slides: [DeckLayout.Slide], current: Int) -> some View {
        ZStack {
            HStack(spacing: 14) {
                Button { index = max(0, current - 1) } label: { Image(systemName: "chevron.left").frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .disabled(current == 0).help("Previous slide (←)")
                Text("\(slides.isEmpty ? 0 : current + 1) of \(slides.count)").font(Typo.caption.weight(.medium)).monospacedDigit()
                    .foregroundStyle(Palette.ink2).frame(minWidth: 56)
                Button { index = min(slides.count - 1, current + 1) } label: { Image(systemName: "chevron.right").frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .disabled(current >= slides.count - 1).help("Next slide (→)")
            }
            .buttonStyle(.plain).foregroundStyle(Palette.ink2)
            HStack(spacing: 8) {
                Button { onAsk(selection(current)) } label: { Label("Ask about this slide", systemImage: "sparkle") }
                    .buttonStyle(PlainLinkStyle()).help("Point the Edit with Nova field at this slide")
                Spacer()
                if editable {
                    Button { if editing { flushText() }; editing.toggle() } label: { Label(editing ? "Done" : "Edit slide", systemImage: editing ? "checkmark" : "pencil") }
                        .buttonStyle(SecondaryButtonStyle(height: 26)).help("Edit this slide's title, text and speaker notes")
                }
                Button { present(slides, from: current) } label: { Label("Present", systemImage: "play.fill") }
                    .buttonStyle(PrimaryButtonStyle(height: 26)).help("Show the deck full screen (Esc to end)")
                    .disabled(slides.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
    }

    private func present(_ slides: [DeckLayout.Slide], from i: Int) {
        flushText()
        SlidePresenter.present(slides, figures: slides.map { SlideFigures.image($0, project: project) }, notes: DeckSource.notes(md), theme: theme, from: i)
    }

    // MARK: Slide editor

    private func slideEditor(_ i: Int, parsed: [DeckBuilder.Slide]) -> some View {
        let kind: String = {
            switch parsed[i].layout {
            case .title: return "Title slide"
            case .section: return "Section divider"
            case .twoColumns: return "Two columns: a line with --- splits them"
            case .figure: return "Figure"
            case .content: return "Bullets: start lines with - "
            }
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Slide \(i + 1)").font(Typo.label).foregroundStyle(Palette.ink)
                Text(kind).font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
            }
            TextField("Title", text: $text.title)
                .textFieldStyle(.plain).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
            HStack(alignment: .top, spacing: 12) {
                editorBox("Text", text: $text.body)
                editorBox("Speaker notes", text: $text.notes).frame(width: 280)
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 14)
        .frame(height: 232)
        .background(Palette.canvas)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .onChange(of: text) { _, _ in textChanged() }
    }

    private func editorBox(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink3)
            TextEditor(text: text)
                .font(.system(size: 13)).foregroundStyle(Palette.ink)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
        }
    }

    private func loadText(_ i: Int) {
        let chunks = DeckSource.chunks(md).slides
        let t = DeckSource.slideText(chunks.indices.contains(i) ? chunks[i] : "")
        textSlide = i
        loadedText = t
        text = t
    }

    /// The slide's text changed in the editor: the slide updates now, the file a moment later.
    private func textChanged() {
        guard text != loadedText, textSlide >= 0 else { return }
        md = DeckSource.replaceSlide(md, at: textSlide, with: DeckSource.chunk(text))
        loadedText = text
        saveTask?.cancel()
        let snapshot = md
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            onSave(snapshot)
            saveTask = nil
        }
    }

    private func flushText() {
        guard let t = saveTask else { return }
        t.cancel()
        saveTask = nil
        onSave(md)
    }

    // MARK: Changes

    private func apply(_ new: String, select: Int) {
        flushText()
        md = new
        index = max(0, select)
        loadText(index)
        onSave(md)
    }

    private func move(_ from: Int, _ to: Int) {
        let count = DeckSource.chunks(md).slides.count
        guard from != to, (0..<count).contains(from), (0..<count).contains(to) else { return }
        apply(DeckSource.moveSlide(md, from: from, to: to), select: to)
    }
}

/// Drag a thumbnail onto another to move the slide there.
private struct SlideReorder: ViewModifier {
    let enabled: Bool
    let index: Int
    @Binding var dragging: Int?
    @Binding var target: Int?
    let move: (Int, Int) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .onDrag { dragging = index; return NSItemProvider(object: String(index) as NSString) }
                .onDrop(of: [.text], delegate: SlideDrop(index: index, dragging: $dragging, target: $target, move: move))
        } else {
            content
        }
    }
}

private struct SlideDrop: DropDelegate {
    let index: Int
    @Binding var dragging: Int?
    @Binding var target: Int?
    let move: (Int, Int) -> Void

    func dropEntered(info: DropInfo) { target = index }
    func dropExited(info: DropInfo) { if target == index { target = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = nil; target = nil }
        guard let from = dragging, from != index else { return false }
        move(from, index)
        return true
    }
}

// MARK: Documents

struct DocViewer: View {
    let markdown: String
    var editable = false
    var onSave: (String) -> Void = { _ in }
    var onAsk: (ArtifactSelection) -> Void = { _ in }
    /// Pictures: open in Edit with this passage selected.
    static var snapshotSelect: String?

    private enum SaveState { case saved, saving }
    @State private var text = ""
    @State private var loaded = false
    @State private var editing = false
    @State private var selected = ""
    @State private var saveState = SaveState.saved
    @State private var saveTask: Task<Void, Never>?
    @State private var lastSaved: String?

    var body: some View {
        Group {
            if editing && editable {
                MarkdownEditor(text: $text, onSelection: { selected = $0 }, onAsk: { ask($0) }, initialSelection: Self.snapshotSelect)
                    .frame(maxWidth: 760)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
                    .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
                    .padding(.horizontal, 28).padding(.top, 64).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: text) { _, _ in scheduleSave() }
            } else {
                rendered
            }
        }
        .background(Palette.sidebar.opacity(0.5))
        .overlay(alignment: .top) { if editable { toolbar.padding(.top, 14) } }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = markdown
            editing = Self.snapshotSelect != nil && editable
        }
        .onDisappear { flush() }
    }

    private var rendered: some View {
        let blocks = DocBlocks.parse(text)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in
                    block(b).padding(.top, i == 0 ? 0 : spacing(b))
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, 56).padding(.vertical, 52)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if editable { editing = true } }
            .padding(.horizontal, 28).padding(.top, editable ? 64 : 28).padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            mode("Read", "book", on: !editing) { flush(); editing = false; selected = "" }
            mode("Edit", "pencil", on: editing) { editing = true }
            if editing {
                Rectangle().fill(Palette.hairline).frame(width: 1, height: 16).padding(.horizontal, 6)
                Text(saveState == .saving ? "Saving…" : "Saved").font(Typo.caption).foregroundStyle(Palette.ink3).frame(minWidth: 44)
                if !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { ask(selected) } label: {
                        Label("Edit with Nova", systemImage: "sparkle").font(Typo.label)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Capsule().fill(Palette.lilac))
                            .foregroundStyle(Palette.onPastel)
                    }
                    .buttonStyle(.plain).padding(.leading, 4).help("Ask Nova to change the selected text")
                }
            }
        }
        .padding(.horizontal, 5).frame(height: 34)
        .background(Capsule().fill(Palette.surface).shadow(color: .black.opacity(0.08), radius: 8, y: 2))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }

    private func mode(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(Typo.label)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(on ? Palette.selection : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(on ? Palette.ink : Palette.ink2)
    }

    private func ask(_ passage: String) {
        let p = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        let short = p.count > 26 ? String(p.prefix(26)) + "…" : p
        onAsk(ArtifactSelection(label: "“\(short)”", detail: "this passage of the document: “\(p.prefix(1500))”"))
    }

    /// Autosave: a moment after typing stops.
    private func scheduleSave() {
        guard text != (lastSaved ?? markdown) || saveTask != nil else { return }
        saveState = .saving
        saveTask?.cancel()
        let snapshot = text
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            onSave(snapshot)
            lastSaved = snapshot
            saveTask = nil
            saveState = .saved
        }
    }

    private func flush() {
        guard let t = saveTask else { return }
        t.cancel()
        saveTask = nil
        onSave(text)
        lastSaved = text
        saveState = .saved
    }

    private func spacing(_ b: DocBlock) -> CGFloat {
        switch b {
        case .heading(let l, _): return l == 1 ? 8 : l == 2 ? 24 : 16
        case .rule: return 20
        default: return 12
        }
    }

    private func item(_ s: String) -> (String?, String) {
        if s.hasPrefix("[ ] ") { return ("square", String(s.dropFirst(4))) }
        if s.lowercased().hasPrefix("[x] ") { return ("checkmark.square.fill", String(s.dropFirst(4))) }
        return (nil, s)
    }

    @ViewBuilder private func block(_ b: DocBlock) -> some View {
        switch b {
        case .heading(let level, let t):
            VStack(alignment: .leading, spacing: 10) {
                Text(inlineMarkdown(t))
                    .font(level == 1 ? .system(size: 28, weight: .semibold, design: .rounded) : level == 2 ? .system(size: 19, weight: .semibold, design: .rounded)
                          : .system(size: 15, weight: .semibold))
                    .foregroundStyle(level >= 3 ? Palette.ink2 : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if level == 1 { RoundedRectangle(cornerRadius: 2).fill(Palette.lilacStrong).frame(width: 56, height: 4) }
            }
        case .paragraph(let t):
            Text(inlineMarkdown(t)).font(.system(size: 14)).lineSpacing(4).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        case .bullets(let items), .numbered(let items):
            let ordered: Bool = { if case .numbered = b { return true }; return false }()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, raw in
                    let (box, text) = item(raw)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Group {
                            if let box { Image(systemName: box).font(.system(size: 12)).foregroundStyle(Palette.lilacStrong) }
                            else if ordered { Text("\(i + 1).").font(.system(size: 14).monospacedDigit()) }
                            else { Text("•").font(.system(size: 14, weight: .bold)) }
                        }
                        .foregroundStyle(Palette.ink2).frame(minWidth: 16, alignment: .trailing)
                        Text(inlineMarkdown(text)).font(.system(size: 14)).lineSpacing(3).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)
        case .quote(let t):
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(Palette.lilacStrong).frame(width: 3)
                Text(inlineMarkdown(t)).font(.system(size: 14).italic()).lineSpacing(3).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let c):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(c).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink).padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
        case .table(let rows):
            let cols = rows.map(\.count).max() ?? 0
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(0..<cols, id: \.self) { c in
                            Text(inlineMarkdown(c < row.count ? row[c] : ""))
                                .font(.system(size: 13, weight: r == 0 ? .semibold : .regular))
                                .foregroundStyle(r == 0 ? Palette.onPastel : Palette.ink)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(r == 0 ? Palette.hex(0xE2D8F7) : r % 2 == 0 ? Palette.sidebar.opacity(0.5) : .clear)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
        case .rule:
            Rectangle().fill(Palette.hairline).frame(height: 1)
        case .image(let alt, _):
            Label(alt.isEmpty ? "Image" : alt, systemImage: "photo").font(Typo.caption).foregroundStyle(Palette.ink3)
        }
    }
}

// MARK: Whiteboards

private struct Diamond: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath()
        }
    }
}

/// The board drawn at its own coordinates: frames, then arrows, then the other items.
struct BoardContent: View {
    let board: Board
    var selected: String? = nil
    /// Items picked with the area tool.
    var picked: Set<String> = []
    var connectFrom: String? = nil
    var editing: String? = nil
    var editText: Binding<String>? = nil
    var onCommitEdit: (() -> Void)? = nil
    var nodeGesture: ((Board.Node) -> AnyGesture<Void>)? = nil
    var onTap: ((Board.Node) -> Void)? = nil
    var onDoubleTap: ((Board.Node) -> Void)? = nil
    /// The label background (the canvas color).
    var paper: Color = Palette.canvas
    var arrow: Color = Palette.ink2

    var size: CGSize { CGSize(width: max(400, board.bounds.maxX + 400), height: max(300, board.bounds.maxY + 400)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(board.nodes.filter { $0.shape == "frame" }) { n in node(n) }
            Canvas { ctx, _ in
                for e in board.edges {
                    guard let (a, b) = board.line(e) else { continue }
                    var path = Path(); path.move(to: a); path.addLine(to: b)
                    ctx.stroke(path, with: .color(arrow), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: e.dashed ? [6, 5] : []))
                    let angle = atan2(b.y - a.y, b.x - a.x), len = 10.0, spread = 0.42
                    var head = Path()
                    head.move(to: b)
                    head.addLine(to: CGPoint(x: b.x - len * cos(angle - spread), y: b.y - len * sin(angle - spread)))
                    head.addLine(to: CGPoint(x: b.x - len * cos(angle + spread), y: b.y - len * sin(angle + spread)))
                    head.closeSubpath()
                    ctx.fill(head, with: .color(arrow))
                    if let l = e.label {
                        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                        let text = ctx.resolve(Text(l).font(.system(size: 11.5, weight: .medium)).foregroundStyle(arrow))
                        let ts = text.measure(in: CGSize(width: 220, height: 40))
                        let bg = CGRect(x: m.x - ts.width / 2 - 7, y: m.y - ts.height / 2 - 3, width: ts.width + 14, height: ts.height + 6)
                        ctx.fill(Path(roundedRect: bg, cornerRadius: bg.height / 2), with: .color(paper))
                        ctx.draw(text, at: m)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            ForEach(board.nodes.filter { $0.shape != "frame" }) { n in node(n) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder private func node(_ n: Board.Node) -> some View {
        let f = n.frame
        let fill = board.fill(n).map(artifactColor)
        let ink = Palette.onPastel
        let isSelected = selected == n.id || connectFrom == n.id || picked.contains(n.id)
        ZStack(alignment: n.shape == "note" || n.shape == "frame" ? .topLeading : .center) {
            switch n.shape {
            case "circle": Ellipse().fill(fill ?? .clear).overlay(Ellipse().strokeBorder(ink.opacity(0.16)))
            case "diamond": Diamond().fill(fill ?? .clear).overlay(Diamond().stroke(ink.opacity(0.16)))
            case "pill": Capsule().fill(fill ?? .clear).overlay(Capsule().strokeBorder(ink.opacity(0.16)))
            case "note":
                Rectangle().fill(fill ?? .clear).shadow(color: .black.opacity(0.14), radius: 3, x: 0, y: 2)
            case "frame":
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill((fill ?? .clear).opacity(0.33))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.ink3, style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
            case "text": Color.clear
            default: RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill ?? .clear)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ink.opacity(0.16)))
            }
            if editing == n.id, let editText {
                TextField("Text", text: editText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(n.shape == "note" ? .leading : .center)
                    .padding(n.shape == "diamond" ? 26 : 12)
                    .onSubmit { onCommitEdit?() }
            } else {
                label(n, ink: ink)
            }
        }
        .frame(width: f.width, height: f.height)
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: n.shape == "circle" ? f.height / 2 : 14, style: .continuous)
                    .strokeBorder(connectFrom == n.id ? Palette.aquaInk : Palette.lilacStrong, lineWidth: 2.5)
                    .padding(-5)
            }
        }
        .contentShape(Rectangle())
        .modifier(NodeInteraction(node: n, gesture: nodeGesture, onTap: onTap, onDoubleTap: onDoubleTap))
        .position(x: f.midX, y: f.midY)
    }

    @ViewBuilder private func label(_ n: Board.Node, ink: Color) -> some View {
        switch n.shape {
        case "frame":
            Text(n.text).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink2).padding(.horizontal, 16).padding(.top, 12)
        case "note":
            Text(inlineMarkdown(n.text)).font(.system(size: 13.5)).foregroundStyle(ink).lineSpacing(2)
                .padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case "text":
            Text(inlineMarkdown(n.text)).font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center).minimumScaleFactor(0.6)
        default:
            Text(inlineMarkdown(n.text)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(ink)
                .multilineTextAlignment(.center).lineSpacing(1).minimumScaleFactor(0.7)
                .padding(.horizontal, n.shape == "diamond" ? 28 : n.shape == "circle" ? 14 : 12).padding(.vertical, 8)
        }
    }
}

private struct NodeInteraction: ViewModifier {
    let node: Board.Node
    let gesture: ((Board.Node) -> AnyGesture<Void>)?
    let onTap: ((Board.Node) -> Void)?
    let onDoubleTap: ((Board.Node) -> Void)?

    func body(content: Content) -> some View {
        if let gesture {
            content
                .gesture(gesture(node))
                .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleTap?(node) })
                .simultaneousGesture(TapGesture().onEnded { onTap?(node) })
        } else {
            content
        }
    }
}

struct BoardViewer: View {
    let source: String
    let editable: Bool
    let onSave: (String) -> Void
    var onAsk: (ArtifactSelection) -> Void = { _ in }
    /// "Turn into doc/deck": the target, the board (or the picked part) as an outline, and whether it's a part.
    var onTurnInto: (ArtifactKind, String, Bool) -> Void = { _, _, _ in }
    /// Pictures: the area tool's pick around these items.
    static var snapshotPick: [String] = []

    @State private var board = Board()
    @State private var loaded = false
    @State private var scale: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize?
    @State private var dragStart: CGPoint?
    @State private var magnifyStart: CGFloat?
    @State private var selected: String?
    @State private var editing: String?
    @State private var editText = ""
    @State private var connecting = false
    @State private var connectFrom: String?
    @State private var viewSize: CGSize = .zero
    /// The area tool: drag a box on the board to pick what's inside.
    @State private var areaTool = false
    @State private var area: CGRect?
    @State private var picked: Set<String> = []

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                DotGrid(scale: scale, pan: pan)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { v in
                        if areaTool {
                            area = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                          width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                            return
                        }
                        if panStart == nil { panStart = pan }
                        pan = CGSize(width: panStart!.width + v.translation.width, height: panStart!.height + v.translation.height)
                    }.onEnded { _ in
                        panStart = nil
                        if areaTool { finishArea() }
                    })
                    .onTapGesture { commitEdit(); selected = nil; connectFrom = nil; clearPick() }
                BoardContent(board: board, selected: selected, picked: picked, connectFrom: connectFrom, editing: editing, editText: $editText,
                             onCommitEdit: commitEdit, nodeGesture: editable ? { n in AnyGesture(dragGesture(n).map { _ in () }) } : nil,
                             onTap: { tap($0) }, onDoubleTap: { n in if editable { startEdit(n) } })
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(pan)
                if let r = shownArea {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.lilac.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.ink2, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                    if !picked.isEmpty { pickActions.fixedSize().offset(x: r.minX, y: max(52, r.minY - 42)) }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(name: "board")
            .clipped()
            .simultaneousGesture(MagnifyGesture().onChanged { v in
                if magnifyStart == nil { magnifyStart = scale }
                zoom(to: magnifyStart! * v.magnification)
            }.onEnded { _ in magnifyStart = nil })
            .overlay(alignment: .top) { toolbar.padding(.top, 12) }
            .onAppear {
                viewSize = geo.size
                guard !loaded else { return }
                load()
                fit()
                if !Self.snapshotPick.isEmpty { pick(Set(Self.snapshotPick)) }
            }
            .onChange(of: geo.size) { _, s in viewSize = s }
        }
        .background(Palette.canvas)
        .focusable()
        .focusEffectDisabled()
        .onDeleteCommand { if editing == nil { deleteSelected() } }
        .onKeyPress(.escape) { commitEdit(); selected = nil; connecting = false; connectFrom = nil; areaTool = false; clearPick(); return .handled }
    }

    // MARK: Area

    /// The picked area in view coordinates (it follows the board while panning and zooming).
    private var shownArea: CGRect? {
        guard let a = area else { return nil }
        if areaTool && picked.isEmpty { return a }
        return CGRect(x: a.minX * scale + pan.width, y: a.minY * scale + pan.height, width: a.width * scale, height: a.height * scale)
    }

    /// The drag ended: the items whose middle is inside are picked, and the area is kept in board coordinates.
    private func finishArea() {
        areaTool = false
        guard let r = area, r.width > 6, r.height > 6 else { clearPick(); return }
        let b = CGRect(x: (r.minX - pan.width) / scale, y: (r.minY - pan.height) / scale, width: r.width / scale, height: r.height / scale)
        let inside = Set(board.nodes.filter { b.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }.map(\.id))
        guard !inside.isEmpty else { clearPick(); return }
        area = b
        picked = inside
        selected = nil
    }

    private func pick(_ ids: Set<String>) {
        let frames = board.nodes.filter { ids.contains($0.id) }.map(\.frame)
        guard !frames.isEmpty else { return }
        area = frames.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -18, dy: -18)
        picked = ids
    }

    private func clearPick() { area = nil; picked = [] }

    private var pickActions: some View {
        HStack(spacing: 2) {
            Button { onAsk(ArtifactSelection(label: "\(picked.count) item\(picked.count == 1 ? "" : "s")", detail: "these whiteboard items:\n" + board.outline(picked))) } label: {
                Label("Ask Nova about this", systemImage: "sparkle").font(Typo.label)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(Palette.lilac)).foregroundStyle(Palette.onPastel)
            }
            .buttonStyle(.plain)
            Menu {
                Button("Turn into doc") { onTurnInto(.doc, board.outline(picked), true) }
                Button("Turn into deck") { onTurnInto(.deck, board.outline(picked), true) }
            } label: { Text("Turn into…").font(Typo.label).padding(.horizontal, 8).frame(height: 26) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
            if editable {
                tool("trash", nil, help: "Delete these items (⌫)") { deleteSelected() }
            }
        }
        .padding(.horizontal, 4).frame(height: 34)
        .background(Capsule().fill(Palette.surface).shadow(color: .black.opacity(0.1), radius: 8, y: 2))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 2) {
            tool("rectangle.dashed", nil, on: areaTool, help: "Select an area: drag a box around items to ask Nova about them") {
                areaTool.toggle(); connecting = false; if areaTool { clearPick() }
            }
            if editable {
                tool("note.text.badge.plus", "Note", help: "Add a sticky note") { add(shape: "note") }
                Menu {
                    ForEach(["box", "pill", "circle", "diamond", "text", "frame"], id: \.self) { shape in
                        Button { add(shape: shape) } label: { Label(Self.shapeName(shape), systemImage: Self.shapeSymbol(shape)) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.on.circle").font(.system(size: 12, weight: .medium))
                        Text("Shape").font(Typo.label)
                    }
                    .padding(.horizontal, 9).frame(height: 26).contentShape(Capsule())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                .help("Add a shape")
                tool("arrow.up.right", "Arrow", on: connecting, help: "Draw an arrow: click the start, then the end") {
                    connecting.toggle(); connectFrom = nil; areaTool = false
                }
                if selected != nil || !picked.isEmpty {
                    Menu {
                        ForEach(["lilac", "butter", "aqua", "rose", "mint", "peach", "gray", "white"], id: \.self) { c in
                            Button(c.capitalized) { recolor(c) }
                        }
                    } label: {
                        Circle().fill(artifactColor(Board.colors[currentColor] ?? "#D6C8F4")).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Palette.ink.opacity(0.2)))
                            .frame(width: 30, height: 26).contentShape(Capsule())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Color")
                }
                tool("trash", nil, help: "Delete the selected item (⌫)") { deleteSelected() }.disabled(selected == nil && picked.isEmpty)
            }
            Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
            tool("minus.magnifyingglass", nil, help: "Zoom out") { zoom(to: scale / 1.25, around: center) }
            Button { fit() } label: {
                Text("\(Int((scale * 100).rounded()))%").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .frame(width: 44, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Fit the board")
            tool("plus.magnifyingglass", nil, help: "Zoom in") { zoom(to: scale * 1.25, around: center) }
            Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 4)
            Menu {
                Button("Turn into doc") { onTurnInto(.doc, board.outline(), false) }
                Button("Turn into deck") { onTurnInto(.deck, board.outline(), false) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkle").font(.system(size: 11, weight: .medium))
                    Text("Turn into").font(Typo.label)
                }
                .padding(.horizontal, 9).frame(height: 26).contentShape(Capsule())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
            .help("Ask Nova to make a doc or a deck from this board")
            if connecting || areaTool {
                Text(areaTool ? "Drag a box around items" : connectFrom == nil ? "Click the start" : "Now click the end").font(Typo.caption).foregroundStyle(Palette.aquaInk)
                    .padding(.horizontal, 8)
            }
        }
        .padding(.horizontal, 6).frame(height: 36)
        .background(Capsule().fill(Palette.surface).shadow(color: .black.opacity(0.08), radius: 8, y: 2))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }

    private func tool(_ symbol: String, _ title: String?, on: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                if let title { Text(title).font(Typo.label) }
            }
            .padding(.horizontal, title == nil ? 7 : 9).frame(height: 26)
            .background(Capsule().fill(on ? Palette.selection : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).foregroundStyle(on ? Palette.ink : Palette.ink2).help(help)
    }

    // MARK: Actions

    private var center: CGPoint { CGPoint(x: viewSize.width / 2, y: viewSize.height / 2) }

    private func load() {
        loaded = true
        guard var b = try? Board.parse(source) else { return }
        b.layout()
        // Keep everything at positive coordinates so the content's frame holds it.
        let bounds = b.nodes.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        if bounds.minX < 40 || bounds.minY < 40 {
            let dx = max(0, 40 - bounds.minX), dy = max(0, 40 - bounds.minY)
            for i in b.nodes.indices { b.nodes[i].x! += dx; b.nodes[i].y! += dy }
        }
        board = b
    }

    private func fit() {
        guard viewSize.width > 0, !board.nodes.isEmpty else { return }
        let b = board.bounds
        let s = min(1.25, max(0.2, min((viewSize.width - 48) / b.width, (viewSize.height - 96) / b.height)))
        scale = s
        pan = CGSize(width: (viewSize.width - b.width * s) / 2 - b.minX * s, height: 56 + (viewSize.height - 56 - b.height * s) / 2 - b.minY * s)
    }

    private func zoom(to s: CGFloat, around p: CGPoint? = nil) {
        let new = min(3, max(0.2, s))
        let anchor = p ?? center
        // Keep the point under the anchor where it is.
        let bx = (anchor.x - pan.width) / scale, by = (anchor.y - pan.height) / scale
        scale = new
        pan = CGSize(width: anchor.x - bx * new, height: anchor.y - by * new)
    }

    private func dragGesture(_ n: Board.Node) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("board"))
            .onChanged { v in
                guard editing != n.id, let i = board.nodes.firstIndex(where: { $0.id == n.id }) else { return }
                if dragStart == nil { dragStart = CGPoint(x: board.nodes[i].x ?? 0, y: board.nodes[i].y ?? 0); selected = n.id }
                board.nodes[i].x = max(0, (dragStart!.x + v.translation.width / scale).rounded())
                board.nodes[i].y = max(0, (dragStart!.y + v.translation.height / scale).rounded())
            }
            .onEnded { _ in
                guard dragStart != nil else { return }
                dragStart = nil
                save()
            }
    }

    private func tap(_ n: Board.Node) {
        if editing != nil && editing != n.id { commitEdit() }
        clearPick()
        guard editable, connecting else { selected = n.id; return }
        if let from = connectFrom, from != n.id {
            if !board.edges.contains(where: { $0.from == from && $0.to == n.id }) { board.edges.append(Board.Edge(from: from, to: n.id)); save() }
            connectFrom = nil
            connecting = false
            selected = n.id
        } else {
            connectFrom = n.id
        }
    }

    private func startEdit(_ n: Board.Node) {
        commitEdit()
        selected = n.id
        editText = n.text
        editing = n.id
    }

    private func commitEdit() {
        guard let id = editing, let i = board.nodes.firstIndex(where: { $0.id == id }) else { editing = nil; return }
        editing = nil
        if board.nodes[i].text != editText { board.nodes[i].text = editText; save() }
    }

    private func add(shape: String) {
        commitEdit()
        var n = 1
        while board.nodes.contains(where: { $0.id == "n\(n)" }) { n += 1 }
        let size = Board.size(shape)
        // In the middle of what's on screen, nudged so repeated adds don't stack exactly.
        let cx = (center.x - pan.width) / scale, cy = (center.y - pan.height) / scale
        let k = Double(board.nodes.count % 5) * 18
        let node = Board.Node(id: "n\(n)", text: shape == "note" ? "New note" : shape == "frame" ? "Group" : shape == "text" ? "Label" : "New " + Self.shapeName(shape).lowercased(), shape: shape,
                              x: max(0, (cx - size.width / 2 + k).rounded()), y: max(0, (cy - size.height / 2 + k).rounded()))
        board.nodes.append(node)
        selected = node.id
        save()
        startEdit(node)
    }

    private func deleteSelected() {
        guard editable else { return }
        let ids = picked.union(selected.map { [$0] } ?? [])
        guard !ids.isEmpty else { return }
        board.nodes.removeAll { ids.contains($0.id) }
        board.edges.removeAll { ids.contains($0.from) || ids.contains($0.to) }
        selected = nil
        clearPick()
        save()
    }

    private var currentColor: String {
        guard let id = selected ?? picked.first, let n = board.nodes.first(where: { $0.id == id }) else { return "lilac" }
        return n.color ?? Board.defaultColor(n.shape) ?? "white"
    }

    private func recolor(_ c: String) {
        let ids = picked.union(selected.map { [$0] } ?? [])
        for i in board.nodes.indices where ids.contains(board.nodes[i].id) { board.nodes[i].color = c }
        save()
    }

    static func shapeName(_ s: String) -> String {
        switch s {
        case "pill": return "Pill"
        case "circle": return "Circle"
        case "diamond": return "Diamond"
        case "text": return "Text"
        case "frame": return "Frame"
        default: return "Box"
        }
    }

    static func shapeSymbol(_ s: String) -> String {
        switch s {
        case "pill": return "capsule"
        case "circle": return "circle"
        case "diamond": return "diamond"
        case "text": return "textformat"
        case "frame": return "rectangle.dashed"
        default: return "rectangle"
        }
    }

    private func save() { onSave(board.encoded()) }
}

/// Dots that pan and zoom with the board.
private struct DotGrid: View {
    let scale: CGFloat
    let pan: CGSize
    var body: some View {
        Canvas { ctx, size in
            let step = 24 * scale
            guard step >= 6 else { return }
            let r = max(0.8, 1.1 * min(scale, 1.4))
            var x = pan.width.truncatingRemainder(dividingBy: step)
            if x < 0 { x += step }
            while x < size.width {
                var y = pan.height.truncatingRemainder(dividingBy: step)
                if y < 0 { y += step }
                while y < size.height {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(Palette.ink3.opacity(0.35)))
                    y += step
                }
                x += step
            }
        }
    }
}

// MARK: Spreadsheets

struct SheetViewer: View {
    let source: String
    let editable: Bool
    /// A file's cells: no charts of Asteral's own can go into it.
    var cellsOnly = false
    /// The version before, when the shown one is Nova's newest: the cells it changed are outlined.
    var previous: String? = nil
    let onSave: (String) -> Void
    var onAsk: (ArtifactSelection) -> Void = { _ in }
    var canAsk = true
    /// Restores the version before Nova's change.
    var onUndoNova: (() -> Void)? = nil
    /// Pictures: a formula Nova proposed for a cell, waiting for Keep or Discard.
    static var snapshotProposal: (cell: String, description: String, formula: String)?

    /// A formula Nova wrote, shown in its cell until it is kept or discarded.
    struct Proposal: Equatable {
        var cell: CellRef
        var sheet: Int
        var formula: String
        var original: String
        var fix: Bool
    }

    /// What Nova changed, outlined in the grid: a version's cells (undo restores the version before) or a kept formula.
    struct Change: Equatable {
        var text: String
        var cells: [Int: Set<CellRef>]
        var undo: [CellRef: String]?
        var sheet: Int
    }

    private enum Focus: Hashable { case grid, bar, cell }

    @State private var book = SheetBook("")
    @State private var loaded = false
    @State private var sheet = 0
    @State private var anchor = CellRef(row: 0, col: 0)
    @State private var selection = CellRef(row: 0, col: 0)
    @State private var draft = ""
    @State private var editingCell = false
    @FocusState private var focus: Focus?
    @State private var proposal: Proposal?
    @State private var writing: CellRef?
    @State private var aiError: String?
    @State private var change: Change?

    private let rowHeight: CGFloat = 28
    private let headerWidth: CGFloat = 44

    var body: some View {
        let stored = book.sheets.indices.contains(sheet) ? book.sheets[sheet].rows : []
        let rows = shownRows(stored)
        let ev = SheetFormula.Evaluator(rows)
        let cols = max((rows.map(\.count).max() ?? 0) + (editable ? 1 : 0), 1)
        let rowCount = max(rows.count + (editable ? 1 : 0), 1)
        let widths = (0..<cols).map { c in columnWidth(c, rows: rows, ev: ev) }
        VStack(spacing: 0) {
            formulaBar(ev, rows: stored)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            columnHeader(cols: cols, widths: widths)
                            ForEach(0..<rowCount, id: \.self) { r in
                                HStack(spacing: 0) {
                                    Text("\(r + 1)").font(.system(size: 10.5, weight: .medium)).monospacedDigit()
                                        .foregroundStyle(rowInRange(r) ? Palette.ink : Palette.ink3)
                                        .frame(width: headerWidth, height: rowHeight)
                                        .background(rowInRange(r) ? Palette.selection.opacity(0.7) : Palette.sidebar)
                                        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                                    ForEach(0..<cols, id: \.self) { c in cell(CellRef(row: r, col: c), rows: rows, ev: ev, width: widths[c]) }
                                }
                            }
                        }
                        if book.sheets.indices.contains(sheet), !book.sheets[sheet].charts.isEmpty {
                            charts(rows: rows).padding(.leading, headerWidth + 16).padding(.top, 20)
                        }
                    }
                    .padding(.bottom, 16)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                }
            }
            .background(Palette.surface)
            .overlay(alignment: .topTrailing) { changeCard.padding(14) }
            if book.sheets.count > 1 { tabs }
        }
        .focusable()
        .focused($focus, equals: .grid)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .tab, .escape]) { press in
            guard focus == .grid || focus == nil else { return .ignored }
            let shift = press.modifiers.contains(.shift)
            switch press.key {
            case .upArrow: move(row: -1, col: 0, extend: shift, rows: rowCount, cols: cols)
            case .downArrow: move(row: 1, col: 0, extend: shift, rows: rowCount, cols: cols)
            case .leftArrow: move(row: 0, col: -1, extend: shift, rows: rowCount, cols: cols)
            case .rightArrow, .tab: move(row: 0, col: 1, extend: shift && press.key != .tab, rows: rowCount, cols: cols)
            case .escape: if proposal != nil { discard() } else { anchor = selection }
            default: if editable { startEditing(nil) }
            }
            return .handled
        }
        .onKeyPress(characters: .alphanumerics.union(.punctuationCharacters).union(.symbols), phases: .down) { press in
            guard editable, focus == .grid || focus == nil, !press.modifiers.contains(.command) else { return .ignored }
            startEditing(press.characters)
            return .handled
        }
        .onDeleteCommand { if editable && (focus == .grid || focus == nil) { clearRange() } }
        .onAppear(perform: load)
    }

    // MARK: Loading

    private func load() {
        guard !loaded else { return }
        loaded = true
        book = SheetBook(source)
        select(CellRef(row: 0, col: 0))
        if let previous {
            let old = SheetBook(previous)
            var cells: [Int: Set<CellRef>] = [:]
            for i in book.sheets.indices {
                let changed = book.changedCells(since: old, sheet: i)
                if !changed.isEmpty { cells[i] = changed }
            }
            let n = cells.values.reduce(0) { $0 + $1.count }
            if n > 0 { change = Change(text: "Nova changed \(n) cell\(n == 1 ? "" : "s") in this version", cells: cells, undo: nil, sheet: -1) }
        }
        if let p = Self.snapshotProposal, let ref = CellRef(p.cell) {
            select(ref)
            draft = p.description
            proposal = Proposal(cell: ref, sheet: 0, formula: p.formula, original: raw(ref), fix: false)
        }
    }

    /// The rows as shown: a proposed formula already in its cell, so the grid previews what it gives.
    private func shownRows(_ stored: [[String]]) -> [[String]] {
        guard let p = proposal, p.sheet == sheet else { return stored }
        var b = SheetBook("")
        b.sheets = [SheetBook.Sheet(name: "x", rows: stored)]
        b.set(p.cell, p.formula, sheet: 0)
        return b.sheets[0].rows
    }

    // MARK: Selection

    private var rangeStart: CellRef { CellRef(row: min(anchor.row, selection.row), col: min(anchor.col, selection.col)) }
    private var rangeEnd: CellRef { CellRef(row: max(anchor.row, selection.row), col: max(anchor.col, selection.col)) }
    private var single: Bool { anchor == selection }
    private var rangeName: String { single ? selection.name : rangeStart.name + ":" + rangeEnd.name }
    private func inRange(_ r: CellRef) -> Bool { (rangeStart.row...rangeEnd.row).contains(r.row) && (rangeStart.col...rangeEnd.col).contains(r.col) }
    private func rowInRange(_ r: Int) -> Bool { (rangeStart.row...rangeEnd.row).contains(r) }
    private func colInRange(_ c: Int) -> Bool { (rangeStart.col...rangeEnd.col).contains(c) }

    private func raw(_ r: CellRef) -> String { book.raw(r, sheet: sheet) }

    private func select(_ r: CellRef, extend: Bool = false) {
        if editingCell || focus == .bar { commit() }
        editingCell = false
        selection = r
        if !extend { anchor = r }
        draft = raw(r)
        aiError = nil
    }

    private func move(row dr: Int, col dc: Int, extend: Bool, rows: Int, cols: Int) {
        select(CellRef(row: min(rows - 1, max(0, selection.row + dr)), col: min(cols - 1, max(0, selection.col + dc))), extend: extend)
    }

    // MARK: Editing

    private func startEditing(_ typed: String?) {
        guard editable else { return }
        anchor = selection
        draft = typed ?? raw(selection)
        editingCell = true
        focus = .cell
    }

    /// Return in the cell or the bar: "=" and a description asks Nova for the formula; anything else is kept.
    private func submit() {
        if SheetAI.isDescription(draft) { write(); return }
        commit()
        editingCell = false
        select(CellRef(row: selection.row + 1, col: selection.col))
        focus = .grid
    }

    private func commit() {
        guard editable, book.sheets.indices.contains(sheet) else { return }
        let new = draft.trimmingCharacters(in: .whitespaces)
        guard new != raw(selection).trimmingCharacters(in: .whitespaces), !SheetAI.isDescription(new) else { return }
        book.set(selection, new, sheet: sheet)
        onSave(book.serialized())
    }

    private func cancelEditing() {
        draft = raw(selection)
        editingCell = false
        focus = .grid
    }

    private func clearRange() {
        guard book.sheets.indices.contains(sheet) else { return }
        var changed = false
        for r in rangeStart.row...rangeEnd.row { for c in rangeStart.col...rangeEnd.col where !raw(CellRef(row: r, col: c)).isEmpty {
            book.set(CellRef(row: r, col: c), "", sheet: sheet); changed = true
        } }
        draft = ""
        if changed { onSave(book.serialized()) }
    }

    // MARK: Nova

    private func write() {
        let cell = selection, description = draft, rows = book.sheets.indices.contains(sheet) ? book.sheets[sheet].rows : [], s = sheet
        editingCell = false
        focus = .grid
        writing = cell
        aiError = nil
        Task { @MainActor in
            defer { writing = nil }
            do {
                let f = try await SheetAI.write(description, at: cell, rows: rows)
                proposal = Proposal(cell: cell, sheet: s, formula: f, original: book.raw(cell, sheet: s), fix: false)
            } catch { aiError = error.localizedDescription }
        }
    }

    private func fix(_ cell: CellRef, error: String) {
        let formula = raw(cell), rows = book.sheets.indices.contains(sheet) ? book.sheets[sheet].rows : [], s = sheet
        writing = cell
        aiError = nil
        Task { @MainActor in
            defer { writing = nil }
            do {
                let f = try await SheetAI.fix(formula, error: error, at: cell, rows: rows)
                proposal = Proposal(cell: cell, sheet: s, formula: f, original: formula, fix: true)
            } catch { aiError = error.localizedDescription }
        }
    }

    private func keep() {
        guard let p = proposal else { return }
        proposal = nil
        book.set(p.cell, p.formula, sheet: p.sheet)
        onSave(book.serialized())
        if p.sheet == sheet && p.cell == selection { draft = p.formula }
        change = Change(text: p.fix ? "Nova fixed the formula in \(p.cell.name)" : "Nova wrote the formula in \(p.cell.name)",
                        cells: [p.sheet: [p.cell]], undo: [p.cell: p.original], sheet: p.sheet)
    }

    private func discard() {
        proposal = nil
        draft = raw(selection)
    }

    private func undoChange() {
        guard let c = change else { return }
        change = nil
        guard let cells = c.undo else { onUndoNova?(); return }
        for (ref, value) in cells { book.set(ref, value, sheet: c.sheet) }
        onSave(book.serialized())
        draft = raw(selection)
    }

    private func askAboutRange() {
        let ev = SheetFormula.Evaluator(book.sheets.indices.contains(sheet) ? book.sheets[sheet].rows : [])
        var cells: [String] = []
        for r in rangeStart.row...rangeEnd.row { for c in rangeStart.col...rangeEnd.col {
            let ref = CellRef(row: r, col: c), t = raw(ref)
            guard !t.isEmpty, cells.count < 40 else { continue }
            cells.append(SheetBook.isFormula(t) ? "\(ref.name) \(t) (= \(ev.value(ref).display))" : "\(ref.name) \(t)")
        } }
        let name = book.sheets.count > 1 && book.sheets.indices.contains(sheet) ? " of the sheet “\(book.sheets[sheet].name)”" : ""
        var s = ArtifactSelection(label: rangeName, detail: (single ? "cell " : "cells ") + rangeName + name + (cells.isEmpty ? " (empty)" : ": " + cells.joined(separator: "; ")))
        s.cells = CellArea(sheet: book.sheets.count > 1 ? book.sheets[sheet].name : nil, from: rangeStart, to: rangeEnd)
        onAsk(s)
    }

    private func insertChart() {
        guard book.sheets.indices.contains(sheet), rangeEnd.row > rangeStart.row else { return }
        var chart = SheetChart(kind: .bar, from: rangeStart, to: rangeEnd, title: "")
        let names = chart.data(book.sheets[sheet].rows).series.map(\.name)
        chart.title = names.prefix(3).joined(separator: ", ")
        book.sheets[sheet].charts.append(chart)
        onSave(book.serialized())
    }

    // MARK: Views

    private func columnWidth(_ c: Int, rows: [[String]], ev: SheetFormula.Evaluator) -> CGFloat {
        var longest = 4
        for (r, row) in rows.enumerated().prefix(300) where c < row.count {
            let shown = SheetBook.isFormula(row[c]) ? ev.value(CellRef(row: r, col: c)).display : row[c]
            longest = max(longest, shown.count + (r == 0 ? 2 : 0))
        }
        return min(280, max(84, CGFloat(longest) * 7.4 + 22))
    }

    private func columnHeader(cols: Int, widths: [CGFloat]) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: headerWidth, height: 24)
            ForEach(0..<cols, id: \.self) { c in
                Text(CellRef.columnName(c)).font(.system(size: 10.5, weight: .medium)).foregroundStyle(colInRange(c) ? Palette.ink : Palette.ink3)
                    .frame(width: widths[c], height: 24)
                    .background(colInRange(c) ? Palette.selection.opacity(0.7) : .clear)
                    .overlay(alignment: .trailing) { Rectangle().fill(Palette.hairline).frame(width: 1) }
            }
        }
        .background(Palette.sidebar)
    }

    private func formulaBar(_ ev: SheetFormula.Evaluator, rows: [[String]]) -> some View {
        HStack(spacing: 10) {
            Text(rangeName).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(Palette.ink)
                .lineLimit(1).padding(.horizontal, 6)
                .frame(minWidth: 52).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.sidebar))
                .fixedSize()
            Image(systemName: "function").font(.system(size: 12)).foregroundStyle(Palette.ink3)
            if editable {
                TextField("A value, a formula like =SUM(B2:B9), or = and what to work out", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 13, design: SheetBook.isFormula(draft) && !SheetAI.isDescription(draft) ? .monospaced : .default))
                    .foregroundStyle(Palette.ink)
                    .focused($focus, equals: .bar)
                    .onSubmit(submit)
                    .onKeyPress(.escape) { cancelEditing(); return .handled }
            } else {
                Text(draft).font(.system(size: 13)).foregroundStyle(Palette.ink2).lineLimit(1)
                Spacer(minLength: 0)
            }
            barTrailing(ev)
            if canAsk, cellsOnly {
                Button { askAboutRange() } label: { Label("Ask Nova", systemImage: "sparkle") }.buttonStyle(PlainLinkStyle()).fixedSize()
                    .help("Point your next message at \(rangeName)")
            }
            if editable, !cellsOnly {
                Button { insertChart() } label: { Image(systemName: "chart.bar.xaxis").font(.system(size: 13)).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2)
                    .disabled(rangeEnd.row == rangeStart.row)
                    .help(rangeEnd.row == rangeStart.row ? "Select a range (shift-click) to chart it" : "Insert a chart of \(rangeName)")
            }
        }
        .padding(.horizontal, 14).frame(height: 42)
        .background(Palette.canvas)
    }

    @ViewBuilder private func barTrailing(_ ev: SheetFormula.Evaluator) -> some View {
        if let p = proposal, p.sheet == sheet {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.ink2)
                Text(p.formula).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1)
                Text("→ " + ev.value(p.cell).display).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Palette.ink2).lineLimit(1)
                Button("Keep", action: keep).buttonStyle(PrimaryButtonStyle(height: 24))
                Button("Discard", action: discard).buttonStyle(SecondaryButtonStyle(height: 24))
            }
            .fixedSize()
        } else if writing != nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.75)
                Text("Nova is writing the formula…").font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            .fixedSize()
        } else if let e = aiError {
            Text(e).font(Typo.caption).foregroundStyle(Palette.roseInk).lineLimit(1).frame(maxWidth: 260, alignment: .trailing)
        } else if editable && SheetAI.isDescription(draft) {
            Button(action: write) { Label("Write this formula", systemImage: "sparkle") }
                .buttonStyle(PrimaryButtonStyle(height: 24)).fixedSize()
                .help("Ask Nova for a formula that does this (↩)")
        } else if SheetBook.isFormula(raw(selection)) {
            let v = ev.value(selection)
            HStack(spacing: 6) {
                Text("= " + v.display).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(v.isError ? Palette.roseInk : Palette.ink2).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(v.isError ? Palette.rose.opacity(0.6) : Palette.sidebar))
                if v.isError && editable {
                    Button { fix(selection, error: v.display) } label: { Label("Fix with Nova", systemImage: "sparkle") }
                        .buttonStyle(SecondaryButtonStyle(height: 24))
                }
            }
            .fixedSize()
        }
    }

    private func cell(_ ref: CellRef, rows: [[String]], ev: SheetFormula.Evaluator, width: CGFloat) -> some View {
        let text = ref.row < rows.count && ref.col < rows[ref.row].count ? rows[ref.row][ref.col] : ""
        let header = ref.row == 0 && rows.count > 1
        let total = ref.row > 0 && ref.row < rows.count && (rows[ref.row].first ?? "").lowercased().hasPrefix("total")
        let formula = SheetBook.isFormula(text)
        let value = formula || SheetFormula.number(text) != nil ? ev.value(ref) : .text(text)
        let numeric: Bool = { if case .number = value { return true }; return false }()
        let isActive = selection == ref
        let ranged = !single && inRange(ref)
        let proposed = proposal.map { $0.sheet == sheet && $0.cell == ref } ?? false
        let changed = change.map { $0.cells[sheet]?.contains(ref) == true } ?? false
        let target = ranged ? rangeName : ref.name
        return Text(formula ? value.display : text)
            .font(.system(size: 12.5, weight: header || total ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(value.isError ? Palette.roseInk : header ? Palette.onPastel : Palette.ink)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 8)
            .frame(width: width, height: rowHeight, alignment: numeric && !header ? .trailing : .leading)
            .background(header ? Palette.hex(0xE8DFF8) : value.isError ? Palette.rose.opacity(0.25) : proposed ? Palette.lilac.opacity(0.35)
                        : ranged ? Palette.selection.opacity(0.6) : ref.row % 2 == 0 ? Palette.sidebar.opacity(0.35) : .clear)
            .overlay(alignment: .trailing) { Rectangle().fill(Palette.hairline).frame(width: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            .overlay {
                if proposed {
                    Rectangle().strokeBorder(Palette.ink2, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                } else if changed {
                    Rectangle().strokeBorder(Palette.hex(0x8B6FD6), lineWidth: 1.5)
                }
            }
            .overlay { if isActive { Rectangle().strokeBorder(Palette.lilacStrong, lineWidth: 2) } }
            .overlay {
                if isActive && editingCell {
                    TextField("", text: $draft)
                        .textFieldStyle(.plain).font(.system(size: 12.5))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 8)
                        .frame(width: width, height: rowHeight)
                        .background(Palette.surface)
                        .overlay(Rectangle().strokeBorder(Palette.lilacStrong, lineWidth: 2))
                        .focused($focus, equals: .cell)
                        .onSubmit(submit)
                        .onKeyPress(.escape) { cancelEditing(); return .handled }
                        .onKeyPress(.tab) { commit(); editingCell = false; select(CellRef(row: ref.row, col: ref.col + 1)); focus = .grid; return .handled }
                }
            }
            .overlay(alignment: .trailing) {
                if writing == ref { ProgressView().controlSize(.small).scaleEffect(0.6).padding(.trailing, 4) }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { if editable { select(ref); startEditing(nil) } }
            .onTapGesture {
                select(ref, extend: NSEvent.modifierFlags.contains(.shift))
                focus = .grid
            }
            .contextMenu {
                if canAsk { Button("Ask Nova about \(target)…") { if !inRange(ref) { select(ref) }; askAboutRange() } }
                if value.isError && formula && editable {
                    Button("Fix with Nova") { select(ref); fix(ref, error: value.display) }
                }
                if editable {
                    if !cellsOnly { Button("Insert chart from \(target)") { insertChart() }.disabled(!ranged || rangeEnd.row == rangeStart.row) }
                    Divider()
                    Button("Clear \(target)") { if !inRange(ref) { select(ref) }; clearRange() }
                }
                Button("Copy \(target)") { if !inRange(ref) { select(ref) }; copyRange() }
            }
            .help(formula ? text : "")
    }

    private func copyRange() {
        let ev = SheetFormula.Evaluator(book.sheets.indices.contains(sheet) ? book.sheets[sheet].rows : [])
        let tsv = (rangeStart.row...rangeEnd.row).map { r in
            (rangeStart.col...rangeEnd.col).map { c in
                let ref = CellRef(row: r, col: c)
                return SheetBook.isFormula(raw(ref)) ? ev.value(ref).display : raw(ref)
            }.joined(separator: "\t")
        }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tsv, forType: .string)
    }

    private func charts(rows: [[String]]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(book.sheets[sheet].charts.enumerated()), id: \.offset) { i, chart in
                SheetChartView(chart: chart, rows: rows, editable: editable) { new in
                    guard book.sheets.indices.contains(sheet), book.sheets[sheet].charts.indices.contains(i) else { return }
                    if let new { book.sheets[sheet].charts[i] = new } else { book.sheets[sheet].charts.remove(at: i) }
                    onSave(book.serialized())
                }
            }
        }
    }

    @ViewBuilder private var changeCard: some View {
        if let c = change, c.sheet == -1 || c.sheet == sheet {
            NovaChangeCard(text: c.text, undo: editable && (c.undo != nil || onUndoNova != nil) ? { undoChange() } : nil) { change = nil }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Array(book.sheets.enumerated()), id: \.offset) { i, s in
                Button { select(selection); sheet = i; select(CellRef(row: 0, col: 0)) } label: {
                    Text(s.name).font(Typo.label).foregroundStyle(i == sheet ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(i == sheet ? Palette.surface : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(i == sheet ? Palette.hairline : .clear))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 10).frame(height: 38)
        .background(Palette.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

// MARK: Export

@MainActor
enum ArtifactExport {
    static func label(_ format: String) -> String {
        switch format {
        case "pptx": return "PowerPoint (.pptx)"
        case "pdf": return "PDF"
        case "docx": return "Word (.docx)"
        case "md": return "Markdown"
        case "png": return "PNG image"
        case "svg": return "SVG"
        case "xlsx": return "Excel (.xlsx)"
        case "csv": return "CSV"
        default: return format.uppercased()
        }
    }

    /// Asks where to save, then writes the file.
    static func run(_ a: Artifact, kind: ArtifactKind, format: String, version: Int?) {
        guard let src = ArtifactKinds.source(a, kind: kind, version: version) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = a.title.safeFileName + "." + format
        if let type = UTType(filenameExtension: format) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do { try await write(src, kind: kind, format: format, title: a.title, project: URL(fileURLWithPath: a.project), to: url) }
            catch {
                let alert = NSAlert()
                alert.messageText = "Couldn't export \"\(a.title)\""
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    static func write(_ src: String, kind: ArtifactKind, format: String, title: String, project: URL, to url: URL) async throws {
        let theme = DocTheme.current()
        // Each writer replaces an existing file only once the new one is complete.
        switch (kind, format) {
        case (.deck, "pptx"):
            let frames = DeckBuilder.frames(DeckSource.slides(src), theme: theme, base: project, root: project)
            guard !frames.isEmpty, PPTXExport.write(frames, title: title, kind: .slides, to: url) else { throw ArtifactKinds.err("The deck couldn't be written.") }
        case (.deck, "pdf"):
            guard let data = deckPDF(src, theme: theme, project: project) else { throw ArtifactKinds.err("The PDF couldn't be drawn.") }
            try data.write(to: url, options: .atomic)
        case (.doc, "docx"):
            try DocxBuilder.write(src, theme: theme, to: url)
        case (.doc, "pdf"):
            try await DocumentWriter.pdf(DocBlocks.html(DocBlocks.parse(src), title: title, theme: theme), to: url)
        case (.doc, "md"):
            try src.write(to: url, atomically: true, encoding: .utf8)
        case (.whiteboard, "svg"):
            try ((try Board.parse(src)).svg()).write(to: url, atomically: true, encoding: .utf8)
        case (.whiteboard, "png"):
            guard let png = boardPNG(try Board.parse(src)) else { throw ArtifactKinds.err("The image couldn't be drawn.") }
            try png.write(to: url, options: .atomic)
        case (.sheet, "xlsx"):
            try DocumentWriter.xlsx(SheetBook.withoutCharts(src), theme: theme, to: url)
        case (.sheet, "csv"):
            // The first sheet at the chosen name; any others beside it, named after their sheet.
            let book = SheetBook(src)
            for (i, s) in book.sheets.enumerated() {
                let dest = i == 0 ? url : url.deletingLastPathComponent()
                    .appendingPathComponent(url.deletingPathExtension().lastPathComponent + " (\(s.name.safeFileName)).csv")
                try SheetBook.valuesCSV(s).write(to: dest, atomically: true, encoding: .utf8)
            }
        default:
            throw ArtifactKinds.err("\(kind.title) can't be exported as \(format).")
        }
    }

    /// Every slide as a vector PDF page, drawn by the viewer's own slide view.
    static func deckPDF(_ md: String, theme: DocTheme, project: URL) -> Data? {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 1280, height: 720)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for (n, s) in DeckSource.slides(md).enumerated() {
            let layout = DeckLayout.layout(s, number: n + 1, theme: theme)
            let renderer = ImageRenderer(content: SlideCanvas(layout: layout, theme: theme, figure: SlideFigures.image(layout, project: project)))
            renderer.render { _, draw in
                ctx.beginPDFPage(nil)
                draw(ctx)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        return data as Data
    }

    /// The board at twice its size, on the light canvas.
    static func boardPNG(_ board: Board) -> Data? {
        var b = board
        b.layout()
        let r = b.bounds
        let paper = Palette.hex(0xFBFAF7)
        let view = BoardContent(board: b, paper: paper, arrow: Palette.hex(0x736C86))
            .offset(x: -r.minX, y: -r.minY)
            .frame(width: r.width, height: r.height, alignment: .topLeading)
            .clipped()
            .background(paper)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}

// MARK: Snapshot demo

/// One artifact of each kind for the `--snapshot … --artifacts` pictures, and their exports (kind raw value → id).
@MainActor
enum ArtifactDemo {
    static let deck = """
    # Harbor Coffee: Q3 review
    What we learned this quarter and what comes next

    ## Weekend revenue grew 12%
    - Saturday sales up **18%** after the new brunch menu
    - Oat lattes are now 1 in 4 drinks sold
    - Weekday mornings are flat: commuters still use the station kiosk
    - Source: till exports, July to September
    Notes: Start with the brunch menu; the oat latte number surprises people.

    ## Section: Next quarter

    ## Two columns: Keep and change
    - Brunch menu and weekend hours
    - Oat milk as the default
    - Loyalty stamps
    ---
    - Open at 6:30 on weekdays
    - A smaller, faster takeaway menu
    - Pre-orders through the app
    """

    static let doc = """
    # Weekday mornings brief
    Weekday sales before 9:00 have been flat for two quarters while weekends grew. This brief sums up why and proposes a small trial.

    ## What the numbers say
    - Orders between 7:00 and 9:00 average **142** a day, the same as in Q1.
    - Two thirds are takeaway; the median wait at 8:10 is 6 minutes.
    - Customers who pre-order elsewhere name speed as the reason.

    | Time | Orders | Median wait |
    |---|---|---|
    | 7:00–7:30 | 31 | 2 min |
    | 7:30–8:00 | 44 | 4 min |
    | 8:00–8:30 | 52 | 6 min |

    ## Proposal
    1. Open at 6:30 for a four-week trial.
    2. Offer a short takeaway menu of six drinks.
    3. Measure orders and waits each week, and decide in the fifth.

    > The aim is shorter waits at the peak, not a bigger menu.
    """

    static let board = """
    {"nodes":[
      {"id":"guest","text":"Guest","shape":"circle","color":"rose"},
      {"id":"app","text":"Harbor app","shape":"box"},
      {"id":"till","text":"Till","shape":"box"},
      {"id":"orders","text":"Order queue","shape":"pill"},
      {"id":"bar","text":"Barista screen","shape":"box","color":"mint"},
      {"id":"pay","text":"Payments","shape":"diamond"},
      {"id":"n1","text":"Peak at 8:10: hold pre-orders until 3 minutes before pickup?","shape":"note"}
    ],"edges":[
      {"from":"guest","to":"app","label":"pre-orders"},
      {"from":"guest","to":"till","label":"orders"},
      {"from":"app","to":"pay"},
      {"from":"till","to":"pay"},
      {"from":"orders","to":"bar","label":"next drink"},
      {"from":"pay","to":"orders","dashed":true}
    ]}
    """

    static let sheet = """
    Drink,Cups,Price,Revenue,Share %
    Oat latte,1240,4.20,=B2*C2,=ROUND(D2/D$7*100,1)
    Flat white,860,3.90,=B3*C3,=ROUND(D3/D$7*100,1)
    Espresso,610,2.60,=B4*C4,=ROUND(D4/D$7*100,1)
    Cold brew,450,4.50,=B5*C5,=ROUND(D5/D$7*100,1)
    Chai,320,3.80,=B6*C6,=ROUND(D6/D$7*100,1)
    Total,=SUM(B2:B6),=ROUND(AVERAGE(C2:C6),2),=SUM(D2:D6),=SUM(E2:E6)
    """

    /// The sheet's second version, as Nova would save it: two prices changed, an average row and a chart.
    static let sheetV2 = """
    Drink,Cups,Price,Revenue,Share %
    Oat latte,1240,4.40,=B2*C2,=ROUND(D2/D$7*100,1)
    Flat white,860,3.90,=B3*C3,=ROUND(D3/D$7*100,1)
    Espresso,610,2.60,=B4*C4,=ROUND(D4/D$7*100,1)
    Cold brew,450,4.80,=B5*C5,=ROUND(D5/D$7*100,1)
    Chai,320,3.80,=B6*C6,=ROUND(D6/D$7*100,1)
    Total,=SUM(B2:B6),=ROUND(AVERAGE(C2:C6),2),=SUM(D2:D6),=SUM(E2:E6)
    Average
    ## Chart: bar A1:B6 Cups by drink
    """

    /// The deck presented full screen with its speaker notes showing (a picture only).
    static func presentPicture(to url: URL) {
        let theme = DocTheme.current()
        let slides = DeckSource.slides(deck).enumerated().map { DeckLayout.layout($0.element, number: $0.offset + 1, theme: theme) }
        let state = PresentState(index: 1, count: slides.count)
        state.showNotes = true
        state.hint = false
        let view = PresentView(slides: slides, figures: slides.map { _ in nil }, notes: DeckSource.notes(deck), theme: theme, state: state)
            .frame(width: 1280, height: 800)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        if let cg = renderer.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }

    static func make(project: URL, exportTo out: URL) -> [String: String] {
        let items: [(ArtifactKind, String, String, String)] = [
            (.deck, "Q3 review deck", "Weekend growth and the plan for weekday mornings.", deck),
            (.doc, "Weekday mornings brief", "Why mornings are flat and a four-week trial.", doc),
            (.whiteboard, "Order flow", "How an order travels from guest to barista.", board),
            (.sheet, "Drinks sold in Q3", "Cups, revenue and share by drink.", sheet),
        ]
        // Earlier runs' copies are replaced, so the library doesn't fill up.
        for a in ArtifactStore.load(project: project) where items.contains(where: { $0.1 == a.title }) { ArtifactStore.delete(a) }
        var ids: [String: String] = [:]
        for (kind, title, summary, content) in items {
            guard let saved = try? ArtifactKinds.save(kind, id: nil, title: title, summary: summary, content: content, project: project, locked: false) else {
                print("FAIL artifact \(kind.rawValue)"); continue
            }
            ids[kind.rawValue] = saved.artifact.id
            print("artifact \(kind.rawValue): \(saved.report)")
            if kind == .sheet, let v2 = try? ArtifactKinds.save(.sheet, id: saved.artifact.id, title: "", summary: "", content: sheetV2, project: project, locked: false) {
                print("artifact sheet v2: \(v2.report)")
            }
        }
        var done = false
        Task { @MainActor in
            for (kind, title, _, content) in items {
                for f in kind.exports {
                    let url = out.appendingPathComponent("export-\(kind.rawValue).\(f)")
                    do { try await ArtifactExport.write(content, kind: kind, format: f, title: title, project: project, to: url); print("exported \(url.lastPathComponent)") }
                    catch { print("FAIL export \(url.lastPathComponent): \(error.localizedDescription)") }
                }
            }
            done = true
        }
        let deadline = Date().addingTimeInterval(60)
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        return ids
    }
}
