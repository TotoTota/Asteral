import AppKit
import AsteralBrand
import Charts
import SwiftUI

// Working on an artifact with Nova from its viewer: the "Edit with Nova" field and what it sends, the version
// history, presenting a deck, formulas written by the model, the Markdown editor for documents and sheet charts.

// MARK: Requests to Nova

@MainActor
enum ArtifactNova {
    /// The session to send a request about `a` to: the one that made it, else the one on screen, else a new one.
    static func session(for a: Artifact, app: CodeApp) -> AgentSession? {
        if let sid = a.session.flatMap(UUID.init(uuidString:)) {
            if let live = app.liveSession(id: sid) { return live }
            if app.sessions.contains(where: { $0.id == sid }) { app.select(sid); return app.current }
            app.reloadCowork()
            if app.coworkSessions.contains(where: { $0.id == sid }) { app.openCowork(sid); return app.coworkCurrent }
        }
        if app.mode == .cowork, let c = app.coworkCurrent { return c }
        if let c = app.current { return c }
        if app.project != nil { app.newSession(); return app.current }
        return nil
    }

    /// A request to change the artifact, with what the user pointed at. Short enough to read in the chat.
    static func edit(_ a: Artifact, kind: ArtifactKind?, selection: ArtifactSelection?, request: String) -> String {
        var lines = ["Edit the \(kind?.title.lowercased() ?? "page") \"\(a.title)\" (artifact id \(a.id), version \(a.version))."]
        if let s = selection { lines.append("Selected: \(s.detail).") }
        lines.append(request.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append(kind == nil
            ? "(Get its HTML with create_artifact {\"id\": \"\(a.id)\"}, then save the whole new page as html with the same id. Change only what I asked.)"
            : "(Get its source with create_artifact {\"id\": \"\(a.id)\"}, then save the whole new content with the same id. Change only what I asked.)")
        return lines.joined(separator: "\n")
    }

    /// A new doc or deck made from a whiteboard (or the part of it the user selected).
    static func turnInto(_ target: ArtifactKind, board a: Artifact, outline: String, part: Bool) -> String {
        let how = target == .deck ? "one slide per main idea, with short bullets and speaker notes" : "a clear document with headings that explains it"
        return "Make a new \(target.title.lowercased()) from \(part ? "this part of " : "")the whiteboard \"\(a.title)\" (id \(a.id)): \(how). "
            + "Use create_artifact with kind \(target.rawValue) and no id, so the whiteboard stays as it is.\n\nThe board:\n\(outline)"
    }

    /// Sends a request; false (with a notice) when there's no session or it is busy.
    @discardableResult
    static func send(_ text: String, about a: Artifact, app: CodeApp, model: ArtifactsModel) -> Bool {
        guard let s = session(for: a, app: app) else { model.notice = "Open a project to ask Nova."; return false }
        guard !s.running else { model.notice = "Nova is still working in “\(s.record.title)”. Try again when it finishes."; return false }
        if a.session == nil { ArtifactStore.update(a) { $0.session = s.id.uuidString }; model.refreshQuietly() }
        s.send(text)
        model.started(.init(artifactID: a.id, session: s, request: text))
        return true
    }
}

// MARK: Edit with Nova

/// The field in the viewer's toolbar. A selection made in the viewer shows as a chip; the request is about it.
struct ArtifactAskField: View {
    let artifact: Artifact
    let kind: ArtifactKind?
    @ObservedObject var model: ArtifactsModel
    @EnvironmentObject var app: CodeApp
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let ask = model.asking, ask.artifactID == artifact.id {
                ArtifactAskProgress(session: ask.session, model: model)
            } else {
                field
            }
        }
        .frame(width: 330)
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkle").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Palette.ink2)
            if let s = model.selection {
                HStack(spacing: 4) {
                    Text(s.label).lineLimit(1).truncationMode(.tail)
                    Button { model.selection = nil } label: { Image(systemName: "xmark").font(.system(size: 7.5, weight: .bold)) }
                        .buttonStyle(.plain).help("Clear the selection")
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.onPastel)
                .padding(.horizontal, 7).frame(height: 20)
                .background(Capsule().fill(Palette.lilac))
                .frame(maxWidth: 140, alignment: .leading)
                .fixedSize()
                .help(s.detail)
            }
            TextField(model.selection == nil ? "Edit with Nova" : "What should change?", text: $text)
                .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink)
                .focused($focused)
                .onSubmit(send)
                .disabled(model.shownVersion != nil)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.canvas)
                        .frame(width: 22, height: 22).background(Circle().fill(Palette.ink))
                }
                .buttonStyle(.plain).help("Send to Nova (↩)")
            }
        }
        .padding(.leading, 11).padding(.trailing, 4).frame(height: 30)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(focused ? Palette.lilacStrong : Palette.hairline, lineWidth: focused ? 1.5 : 1))
        .help(model.shownVersion != nil ? "Restore this version to change it" : "Describe a change; Nova makes it in a new version")
        .onChange(of: model.askFocus) { _, _ in focused = true }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, model.shownVersion == nil else { return }
        let request = ArtifactNova.edit(artifact, kind: kind, selection: model.selection, request: t)
        if ArtifactNova.send(request, about: artifact, app: app, model: model) {
            text = ""
            model.selection = nil
            focused = false
        }
    }
}

/// While Nova works on the artifact: what it's doing, the way to its chat, and Stop.
struct ArtifactAskProgress: View {
    @ObservedObject var session: AgentSession
    @ObservedObject var model: ArtifactsModel
    @EnvironmentObject var app: CodeApp

    private var status: String {
        if session.pendingPermission != nil { return "Nova needs your answer" }
        switch session.activity {
        case .thinking: return "Nova is thinking…"
        case .tool(let name): return name == "create_artifact" ? "Nova is saving a new version…" : "Nova is working…"
        default: return "Nova is editing…"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).scaleEffect(0.8)
            Text(status).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 4)
            Button("Show chat") {
                app.focus(session)
                app.backToSession()
            }
            .buttonStyle(PlainLinkStyle())
            Button { session.stop() } label: {
                Image(systemName: "stop.fill").font(.system(size: 8.5)).foregroundStyle(Palette.ink)
                    .frame(width: 22, height: 22).background(Circle().fill(Palette.sidebar))
            }
            .buttonStyle(.plain).help("Stop")
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(height: 30)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.lilacStrong, lineWidth: 1.5))
    }
}

// MARK: Version history

/// Every version, newest first: who saved it and when. Pick one to look at it; restore it to make it the newest.
struct ArtifactHistoryPanel: View {
    let artifact: Artifact
    @ObservedObject var model: ArtifactsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Version history").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Button { model.historyShown = false } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Close")
            }
            .padding(.horizontal, 14).frame(height: 40)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach((1...max(1, artifact.version)).reversed(), id: \.self) { v in row(v) }
                }
                .padding(8)
            }
        }
        .frame(width: 252)
        .background(Palette.sidebar.opacity(0.6))
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
    }

    private func row(_ v: Int) -> some View {
        let latest = v == artifact.version
        let shown = (model.shownVersion ?? artifact.version) == v
        return Button { model.show(version: latest ? nil : v) } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(shown ? Palette.ink : Palette.ink3.opacity(0.5)).frame(width: 7, height: 7).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Version \(v)").font(Typo.label).foregroundStyle(Palette.ink)
                        if latest {
                            Text("Latest").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.onPastel)
                                .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Palette.lilac))
                        }
                    }
                    Text("\(artifact.madeByUser(v) ? "You" : "Nova") · \(artifact.versionDate(v).formatted(.relative(presentation: .named)))")
                        .font(Typo.caption).foregroundStyle(Palette.ink3)
                    if shown && !latest {
                        Button("Restore this version") { model.restore(artifact, version: v) }
                            .buttonStyle(SecondaryButtonStyle(height: 24)).padding(.top, 6)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(shown ? Palette.surface : .clear))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(shown ? Palette.hairline : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Over the content while an earlier version is shown.
struct ArtifactOldVersionBanner: View {
    let artifact: Artifact
    let version: Int
    @ObservedObject var model: ArtifactsModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Palette.ink2)
            Text("You're looking at version \(version) of \(artifact.version), saved \(artifact.versionDate(version).formatted(.relative(presentation: .named))).")
                .font(Typo.body).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Button("Back to latest") { model.show(version: nil) }.buttonStyle(PlainLinkStyle())
            Button("Restore this version") { model.restore(artifact, version: version) }.buttonStyle(PrimaryButtonStyle(height: 26))
        }
        .padding(.horizontal, 20).frame(height: 44)
        .background(Palette.butter.opacity(0.35))
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

// MARK: Change card

/// A small card over a viewer after Nova changed something: what changed, Undo and dismiss.
struct NovaChangeCard: View {
    let text: String
    var undo: (() -> Void)?
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.onPastel)
                .frame(width: 22, height: 22).background(Circle().fill(Palette.lilac))
            Text(text).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let undo { Button("Undo", action: undo).buttonStyle(SecondaryButtonStyle(height: 24)) }
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Dismiss")
        }
        .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface).shadow(color: .black.opacity(0.10), radius: 10, y: 3))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .frame(maxWidth: 360)
    }
}

// MARK: Formulas from Nova

/// Spreadsheet formulas written by the local model from a description, or fixed when they fail.
enum SheetAI {
    static let functions: Set<String> = ["SUM", "PRODUCT", "AVERAGE", "AVG", "MEAN", "MIN", "MAX", "MEDIAN", "COUNT", "COUNTA", "IF", "IFERROR",
                                         "ROUND", "ROUNDUP", "ROUNDDOWN", "ABS", "SQRT", "POWER", "AND", "OR", "NOT", "CONCAT", "CONCATENATE",
                                         "LEN", "UPPER", "LOWER", "TRUE", "FALSE"]

    /// "=" followed by words rather than a formula: "=total revenue of the oat drinks".
    static func isDescription(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("="), t.count > 2 else { return false }
        let body = String(t.dropFirst()).replacingOccurrences(of: #""[^"]*""#, with: " ", options: .regularExpression)
        let words = body.split { !$0.isLetter && $0 != "'" }.map(String.init)
            .filter { $0.count >= 2 && CellRef($0) == nil && !functions.contains($0.uppercased()) }
        return words.count >= 2 && body.contains(" ")
    }

    /// The sheet as the model reads it: each cell with its address (formulas as written).
    static func context(_ rows: [[String]]) -> String {
        rows.prefix(40).enumerated().compactMap { r, row -> String? in
            let cells = row.prefix(14).enumerated().compactMap { c, v -> String? in
                v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : "\(CellRef(row: r, col: c).name)=\(v.prefix(60))"
            }
            return cells.isEmpty ? nil : cells.joined(separator: " | ")
        }.joined(separator: "\n")
    }

    static let system = """
    You write spreadsheet formulas. Reply with the formula only, on one line, starting with =. No explanation, no code fence. \
    Use A1 references and ranges, + - * / ^ &, comparisons, and only these functions: SUM AVERAGE MIN MAX MEDIAN COUNT COUNTA \
    PRODUCT IF IFERROR ROUND ROUNDUP ROUNDDOWN ABS SQRT POWER AND OR NOT CONCAT LEN UPPER LOWER. Row 1 holds the headers.
    """

    static func write(_ description: String, at cell: CellRef, rows: [[String]]) async throws -> String {
        let user = "The sheet:\n\(context(rows))\n\nWrite the formula for \(cell.name): \(description.trimmingCharacters(in: CharacterSet(charactersIn: "= ")))"
        return try await ask(user)
    }

    static func fix(_ formula: String, error: String, at cell: CellRef, rows: [[String]]) async throws -> String {
        let user = "The sheet:\n\(context(rows))\n\n\(cell.name) has \(formula), which gives \(error). Write a corrected formula for \(cell.name) that does what it was meant to do."
        return try await ask(user)
    }

    private static func ask(_ user: String) async throws -> String {
        let reply = try await DesignAIBridge.complete([["role": "system", "content": system], ["role": "user", "content": user]], maxTokens: 400)
        guard let f = extract(reply) else { throw ArtifactKinds.err("Nova's answer wasn't a formula it can use.") }
        return f
    }

    /// The formula in a reply ("`=SUM(B2:B6)`", "Formula: =SUM(B2:B6)"), when it can be read.
    static func extract(_ reply: String) -> String? {
        for line in reply.replacingOccurrences(of: "```", with: "\n").components(separatedBy: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            var f = String(line[eq...]).trimmingCharacters(in: .whitespaces)
            while let last = f.last, "`.;".contains(last) { f.removeLast() }
            guard f.count > 1 else { continue }
            if case .bad = SheetFormula.parse(String(f.dropFirst())) { continue }
            return f
        }
        return nil
    }
}

// MARK: Markdown editor

/// A plain-text Markdown editor (the document's source) with headings, lists and emphasis styled as you type.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true
    /// The selected text ("" when nothing is selected).
    var onSelection: (String) -> Void = { _ in }
    /// "Ask Nova about this" from the text's context menu.
    var onAsk: (String) -> Void = { _ in }
    /// Text to select once (snapshots, tests).
    var initialSelection: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let tv = AskingTextView()
        tv.onAsk = { [weak coordinator = context.coordinator] s in coordinator?.parent.onAsk(s) }
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = NSSize(width: 52, height: 44)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.insertionPointColor = NSColor(Palette.ink)
        tv.delegate = context.coordinator
        tv.string = text
        tv.isEditable = editable
        context.coordinator.style(tv)
        scroll.documentView = tv
        if let s = initialSelection, let r = text.range(of: s) {
            tv.setSelectedRange(NSRange(r, in: text))
            DispatchQueue.main.async { onSelection(s) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        tv.isEditable = editable
        if tv.string != text {
            let sel = tv.selectedRange()
            tv.string = text
            context.coordinator.style(tv)
            tv.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        init(_ p: MarkdownEditor) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
            style(tv)
        }

        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            let r = tv.selectedRange()
            parent.onSelection(r.length > 0 ? (tv.string as NSString).substring(with: r) : "")
        }

        /// Headings bigger and bolder, list markers and Markdown signs quieter, **bold** bold.
        func style(_ tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let s = storage.string as NSString
            let ink = NSColor(Palette.ink), quiet = NSColor(Palette.ink3)
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 5
            para.paragraphSpacing = 4
            storage.beginEditing()
            storage.setAttributes([.font: NSFont.systemFont(ofSize: 14), .foregroundColor: ink, .paragraphStyle: para], range: NSRange(location: 0, length: s.length))
            s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: .byLines) { line, range, _, _ in
                guard let line else { return }
                let hashes = line.prefix { $0 == "#" }.count
                if hashes > 0, hashes <= 6, line.dropFirst(hashes).hasPrefix(" ") {
                    let size: CGFloat = hashes == 1 ? 26 : hashes == 2 ? 19 : 15.5
                    let hp = NSMutableParagraphStyle()
                    hp.paragraphSpacingBefore = hashes == 1 ? 2 : 12
                    hp.paragraphSpacing = 4
                    storage.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .semibold), .paragraphStyle: hp], range: range)
                    storage.addAttribute(.foregroundColor, value: quiet, range: NSRange(location: range.location, length: hashes + 1))
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("> ") {
                    storage.addAttribute(.foregroundColor, value: quiet, range: NSRange(location: range.location, length: 2))
                    if line.hasPrefix("> ") { storage.addAttribute(.foregroundColor, value: NSColor(Palette.ink2), range: NSRange(location: range.location + 2, length: max(0, range.length - 2))) }
                } else if line.hasPrefix("|") || line.hasPrefix("```") {
                    storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), range: range)
                }
            }
            if let bold = try? NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#) {
                for m in bold.matches(in: storage.string, range: NSRange(location: 0, length: s.length)) {
                    let font = (storage.attribute(.font, at: m.range.location, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 14)
                    storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), range: m.range)
                    storage.addAttribute(.foregroundColor, value: quiet, range: NSRange(location: m.range.location, length: 2))
                    storage.addAttribute(.foregroundColor, value: quiet, range: NSRange(location: m.range.location + m.range.length - 2, length: 2))
                }
            }
            storage.endEditing()
            tv.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: ink, .paragraphStyle: para]
        }
    }
}

/// A text view whose context menu starts with "Ask Nova about this" when text is selected.
private final class AskingTextView: NSTextView {
    var onAsk: ((String) -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let r = selectedRange()
        guard r.length > 0 else { return menu }
        let item = NSMenuItem(title: "Ask Nova about this…", action: #selector(askNova), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil)
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func askNova() {
        let r = selectedRange()
        guard r.length > 0 else { return }
        onAsk?((string as NSString).substring(with: r))
    }
}

// MARK: Presenting a deck

final class PresentState: ObservableObject {
    @Published var index: Int
    @Published var showNotes = false
    @Published var hint = true
    let count: Int
    init(index: Int, count: Int) { self.index = index; self.count = count }
    func next() { index = min(count - 1, index + 1) }
    func previous() { index = max(0, index - 1) }
}

/// The deck full screen: arrows, space and clicks move, N shows the speaker notes, Esc ends.
@MainActor
final class SlidePresenter {
    static var current: SlidePresenter?
    private var window: NSWindow?
    private var monitor: Any?
    private var savedOptions: NSApplication.PresentationOptions = []
    private let state: PresentState

    private init(state: PresentState) { self.state = state }

    static func present(_ slides: [DeckLayout.Slide], figures: [NSImage?], notes: [String], theme: DocTheme, from start: Int) {
        guard !slides.isEmpty else { return }
        current?.end()
        let p = SlidePresenter(state: PresentState(index: min(max(0, start), slides.count - 1), count: slides.count))
        current = p
        p.show(PresentView(slides: slides, figures: figures, notes: notes, theme: theme, state: p.state, end: { SlidePresenter.current?.end() }))
    }

    private func show(_ view: PresentView) {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let w = PresentWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.level = .statusBar
        w.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        w.contentView = NSHostingView(rootView: view)
        w.setFrame(screen.frame, display: true)
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            switch e.keyCode {
            case 124, 125, 49, 121, 36: self.state.next()          // → ↓ space, page down, return
            case 123, 126, 116, 51: self.state.previous()          // ← ↑ page up, delete
            case 115: self.state.index = 0                          // home
            case 119: self.state.index = self.state.count - 1       // end
            case 53: self.end()                                     // esc
            default:
                if e.charactersIgnoringModifiers?.lowercased() == "n" { self.state.showNotes.toggle() } else { return e }
            }
            return nil
        }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSApp.presentationOptions = savedOptions
        window?.orderOut(nil)
        window = nil
        if SlidePresenter.current === self { SlidePresenter.current = nil }
    }
}

private final class PresentWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct PresentView: View {
    let slides: [DeckLayout.Slide]
    let figures: [NSImage?]
    let notes: [String]
    let theme: DocTheme
    @ObservedObject var state: PresentState
    var end: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            let i = min(max(0, state.index), slides.count - 1)
            let w = min(geo.size.width, geo.size.height * 16 / 9)
            ZStack {
                Color.black
                ScaledSlide(layout: slides[i], theme: theme, figure: figures.indices.contains(i) ? figures[i] : nil, width: w)
                    .frame(width: w, height: w * 9 / 16)
                VStack {
                    Spacer()
                    if state.showNotes { notesPanel(i) }
                    if state.hint {
                        Text("← → to move  ·  N for notes  ·  Esc to end")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(Capsule().fill(.black.opacity(0.55)))
                            .padding(.bottom, 24)
                            .transition(.opacity)
                    }
                }
                Text("\(i + 1) / \(slides.count)").font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(16)
            }
            .contentShape(Rectangle())
            .onTapGesture { state.next() }
        }
        .ignoresSafeArea()
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut(duration: 0.4)) { state.hint = false }
        }
    }

    private func notesPanel(_ i: Int) -> some View {
        let text = notes.indices.contains(i) ? notes[i] : ""
        return VStack(alignment: .leading, spacing: 6) {
            Text("Speaker notes").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            Text(text.isEmpty ? "No notes for this slide." : text)
                .font(.system(size: 17)).foregroundStyle(.white.opacity(text.isEmpty ? 0.5 : 0.95)).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: 900, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.17).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .padding(.horizontal, 40).padding(.bottom, 28)
    }
}

// MARK: Sheet charts

/// A chart from a range of the sheet, drawn with Swift Charts.
struct SheetChartView: View {
    let chart: SheetChart
    let rows: [[String]]
    var editable = false
    var onChange: (SheetChart?) -> Void = { _ in }

    private struct Point: Identifiable {
        let id: String
        let label: String
        let order: Int
        let series: String
        let value: Double
    }

    var body: some View {
        let (labels, series) = chart.data(rows)
        let points = series.flatMap { s in labels.enumerated().map { i, l in
            Point(id: "\(s.name)-\(i)", label: l, order: i, series: s.name, value: i < s.values.count ? s.values[i] : 0)
        } }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(chart.title.isEmpty ? "Chart of \(chart.rangeName)" : chart.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                Text(chart.rangeName).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.ink3)
                Spacer(minLength: 4)
                if editable {
                    Menu {
                        Picker("Type", selection: Binding(get: { chart.kind }, set: { var c = chart; c.kind = $0; onChange(c) })) {
                            Text("Bar chart").tag(SheetChart.Kind.bar)
                            Text("Line chart").tag(SheetChart.Kind.line)
                        }
                        .pickerStyle(.inline)
                        Divider()
                        Button("Remove chart", role: .destructive) { onChange(nil) }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 22).contentShape(Rectangle()) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                }
            }
            Chart(points) { p in
                if chart.kind == .bar {
                    BarMark(x: .value("Label", p.label), y: .value("Value", p.value))
                        .foregroundStyle(by: .value("Series", p.series))
                        .position(by: .value("Series", p.series))
                        .cornerRadius(3)
                } else {
                    LineMark(x: .value("Label", p.label), y: .value("Value", p.value))
                        .foregroundStyle(by: .value("Series", p.series))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Label", p.label), y: .value("Value", p.value))
                        .foregroundStyle(by: .value("Series", p.series))
                        .symbolSize(24)
                }
            }
            .chartForegroundStyleScale(range: SheetChart.palette.map(artifactColor))
            .chartLegend(series.count > 1 ? .visible : .hidden)
            .frame(height: 210)
        }
        .padding(14)
        .frame(width: 440)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
    }
}

// MARK: Whiteboard outline

extension Board {
    /// The board (or the given items) as an outline for a request to Nova: frames with what's inside, the other
    /// items, and the arrows between them.
    func outline(_ only: Set<String>? = nil) -> String {
        let shown = nodes.filter { only?.contains($0.id) ?? true }
        let ids = Set(shown.map(\.id))
        func line(_ n: Node) -> String {
            let kind = n.shape == "note" ? "sticky note" : n.shape == "text" ? "label" : n.shape
            return "\(kind) \(n.id): \(n.text.replacingOccurrences(of: "\n", with: " "))"
        }
        var out: [String] = []
        var inFrame = Set<String>()
        for f in shown where f.shape == "frame" {
            out.append("- " + line(f))
            for n in shown where n.shape != "frame" && f.frame.contains(CGPoint(x: n.frame.midX, y: n.frame.midY)) {
                out.append("  - " + line(n))
                inFrame.insert(n.id)
            }
        }
        for n in shown where n.shape != "frame" && !inFrame.contains(n.id) { out.append("- " + line(n)) }
        let arrows = edges.filter { ids.contains($0.from) && ids.contains($0.to) }
        if !arrows.isEmpty {
            out.append("Arrows:")
            out += arrows.map { "- \($0.from) → \($0.to)" + ($0.label.map { " (\($0))" } ?? "") }
        }
        return out.joined(separator: "\n")
    }
}
