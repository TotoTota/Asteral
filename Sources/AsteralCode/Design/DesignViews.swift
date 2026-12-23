import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct DesignRootView: View {
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    /// The width while its edge is being dragged (saved to settings when the drag ends).
    @State private var dragWidth: CGFloat?

    /// The chat's automatic width: about a quarter of the main area, 280–380, so the canvas gets most of the
    /// window (chat on the left, canvas as the main surface).
    static func chatWidth(total: CGFloat) -> CGFloat {
        max(280, min(380, total * 0.24))
    }

    /// How narrow or wide the chat may be dragged: the canvas always keeps at least 360 points.
    static func chatRange(total: CGFloat) -> ClosedRange<CGFloat> {
        let lower: CGFloat = 260
        return lower...max(lower, total - 360)
    }

    var body: some View {
        GeometryReader { geo in
            let range = Self.chatRange(total: geo.size.width)
            let saved = app.settings.designChatWidth > 0 ? CGFloat(app.settings.designChatWidth) : Self.chatWidth(total: geo.size.width)
            row(chatWidth: (dragWidth ?? saved).clamped(to: range), range: range)
        }
    }

    private func row(chatWidth: CGFloat, range: ClosedRange<CGFloat>) -> some View {
        HStack(spacing: 0) {
            if let session = app.designSession {
                ConversationView(session: session).id(session.id).frame(width: chatWidth).background(Palette.canvas).clipped()
                // The divider starts under the top bar, so the chat's title and the canvas toolbar read as one bar.
                VStack(spacing: 0) {
                    Palette.canvas.frame(width: 1, height: 51)
                    Palette.hairline.frame(width: 1, height: 1)
                    PaneResizeHandle(width: chatWidth, range: range, paneOnLeft: true,
                                     onDrag: { dragWidth = $0 },
                                     onEnd: { app.settings.designChatWidth = Double($0); dragWidth = nil },
                                     onReset: { app.settings.designChatWidth = 0; dragWidth = nil })
                }
                .zIndex(1)
            }
            Group {
                if let d = app.openDesign, let session = app.designSession {
                    DesignWorkspace(design: d, session: session).id(d.id)
                } else if let s = app.openSystem {
                    DesignSystemPage(system: s, session: app.designSession).id(s.id)
                } else {
                    DesignWelcome()
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
            .clipped()
        }
    }
}

/// No design open: the Design home (DesignHome.swift).
private struct DesignWelcome: View {
    var body: some View { DesignHomeView() }
}

/// An empty design or design-system chat: one calm line about what happens next.
struct DesignEmptyChat: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.record.purpose == "design-system" {
                Text("Building the design system…").font(Typo.title).foregroundStyle(Palette.ink)
            } else if let kind = session.design?.design.kind {
                Text("What should we make?").font(Typo.title).foregroundStyle(Palette.ink)
                Text("Describe the \(kind.title.lowercased()) below, or attach a mockup, a document or a site to match. Nova builds it on the canvas and refines it with you.")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 24)
    }
}

// MARK: Canvas

/// Live view of a design folder's index.html, with the runtime bridge for comments, text edits and tweaks.
@MainActor
final class CanvasModel: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Mode: String { case view, comment, edit }

    let webView: WKWebView
    /// Draw on the design (pins, pen, boxes, notes) and send the marked-up picture to Nova, like Preview's Annotate.
    let annotator = PageAnnotator()
    @Published var errors: [String] = []
    var mode: Mode = .view
    var pins: [DesignComment] = []
    var liveVars: [String: String] = [:]
    /// True once a page has loaded. Script calls before that are skipped (WebKit can crash on them while the
    /// cache is being cleared); the page re-applies mode, pins and tweaks itself when it's ready.
    @Published private(set) var loaded = false
    var onSelect: ((Int, String, String) -> Void)?
    /// Where the last element picked for a comment sits in the web view, in points (for the floating comment card).
    private(set) var selectedRect: CGRect = .zero
    /// Frame layouts (slides, pages, posts, video): the zoom of the frames, nil to fit the width.
    private(set) var frameZoom: Double?
    /// The page the canvas shows (prototypes can link to other pages of the folder) and its history.
    @Published private(set) var pageName = "index.html"
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    var onText: ((Int, String, String, String, String, Int) -> Void)?
    /// The Edit tool's messages from the page (pick, deselect, editing, ready), for the CanvasEditor.
    var onEditMessage: (([String: Any]) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.addUserScript(WKUserScript(source: PreviewModel.consoleHook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(WeakHandler(self), name: "asteralConsole")
        config.userContentController.add(WeakHandler(self), name: "asteralCanvas")
        config.userContentController.addScriptMessageHandler(DesignAIBridge(), contentWorld: .page, name: "asteralAI")
        // Live updates while Nova edits: patch the page in place instead of reloading it.
        config.userContentController.addUserScript(WKUserScript(source: LivePreview.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        annotator.attach(to: config.userContentController, webView: webView)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        // Designs render as authored, not in the Mac's dark mode, so the canvas matches exports.
        webView.appearance = NSAppearance(named: .aqua)
    }

    func load(_ design: DesignProject) {
        loads += 1
        updating = false
        loaded = false
        errors.removeAll()
        let url = URL(string: design.entry.absoluteString + "?v=\(Int(Date().timeIntervalSince1970 * 1000))")!
        // Clear WebKit's memory cache so edited styles.css and script.js show up, not the previous version.
        webView.configuration.websiteDataStore.removeData(ofTypes: [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache],
                                                          modifiedSince: .distantPast) { [weak self] in
            self?.webView.loadFileURL(url, allowingReadAccessTo: design.folder)
        }
    }

    func setMode(_ m: Mode) { mode = m; js("window.__asteralCanvas && __asteralCanvas.setMode('\(m.rawValue)')") }

    /// Zooms the frames of a frame layout (nil fits them to the width); scrolling pages zoom the whole page.
    func setZoom(_ z: Double?, frames: Bool) {
        if frames {
            frameZoom = z
            webView.pageZoom = 1
            js("window.__asteralCanvas && __asteralCanvas.setZoom(\(z.map { String($0) } ?? "null"))")
        } else {
            pageUserZoom = z ?? 1
            webView.pageZoom = pageUserZoom * pageFit
        }
    }

    /// A page previewed at a device width wider than the canvas (Desktop · 1440 in a narrow window) is laid out at
    /// that width and scaled down to fit, so the frame and the floating cards stay inside the window.
    private var pageUserZoom: Double = 1
    private var pageFit: Double = 1
    func setPageFit(_ f: Double) {
        guard abs(f - pageFit) > 0.001 else { return }
        pageFit = f
        webView.pageZoom = pageUserZoom * pageFit
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    private func updateHistory() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        pageName = webView.url?.lastPathComponent ?? "index.html"
    }

    /// Shown while a file is still being written (the canvas renders its last complete state).
    @Published private(set) var updating = false
    /// Full page loads so far (live patches don't count), for tests.
    private(set) var loads = 0
    private var lastStreamPatch = Date.distantPast
    private var streamWork: DispatchWorkItem?

    /// A file of the design changed on disk: patch the page from it (HTML morph, CSS swap), or reload when that
    /// can't be done in place (scripts, new frames).
    func apply(_ file: URL, design: DesignProject) {
        streamWork?.cancel()
        guard loaded else { return load(design) }
        let name = file.lastPathComponent
        if file.standardizedFileURL == design.entry.standardizedFileURL, let html = try? String(contentsOf: file, encoding: .utf8) {
            patch(html, final: true) { [weak self] ok in if !ok { self?.load(design) } }
        } else if name.hasSuffix(".css") {
            webView.evaluateJavaScript("window.__asteralLive && __asteralLive.refreshCSS('\(name)')", completionHandler: nil)
            updating = false
        } else if name == "beats.json" {
            // The motion plan isn't part of the page.
            updating = false
        } else {
            load(design)
        }
    }

    private func patch(_ html: String, final: Bool, done: ((Bool) -> Void)? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: [html], options: [.fragmentsAllowed]) else { done?(false); return }
        let arg = String(decoding: data, as: UTF8.self).dropFirst().dropLast()
        webView.evaluateJavaScript("window.__asteralLive ? __asteralLive.patchHTML(\(arg), \(final)) : null") { [weak self] result, _ in
            MainActor.assumeIsolated {
                let r = result as? [String: Any]
                if final { self?.updating = false }
                // New or removed frames need the runtime's layout: reload for those.
                done?(r != nil && (r?["frames"] as? Bool) != true)
            }
        }
    }

    /// A design file still streaming in from the model: render its last complete state, at most every 300 ms.
    func stream(tool: String, arguments: String, design: DesignProject) {
        guard loaded, ["write_file", "edit_file"].contains(tool), let (path, done) = LivePreview.partialString("path", in: arguments), done else { return }
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : design.rootFolder.appendingPathComponent(path)
        guard design.owns(file) else { return }
        let isEntry = file.standardizedFileURL == design.entry.standardizedFileURL
        let isCSS = file.pathExtension.lowercased() == "css"
        guard isEntry || isCSS else { return }
        var text: String?
        if tool == "write_file" { text = LivePreview.partialString("content", in: arguments)?.0 }
        else if let (old, oldDone) = LivePreview.partialString("old_string", in: arguments), oldDone,
                let (new, _) = LivePreview.partialString("new_string", in: arguments),
                let current = try? String(contentsOf: file, encoding: .utf8), let r = current.range(of: old) {
            text = current.replacingCharacters(in: r, with: new)
        }
        guard let text, !text.isEmpty else { return }
        let render = { [weak self] in
            guard let self else { return }
            self.lastStreamPatch = Date()
            self.updating = true
            if isEntry { self.patch(LivePreview.closeOpenTags(text), final: false) }
            else if let data = try? JSONSerialization.data(withJSONObject: [file.lastPathComponent, LivePreview.completeCSS(text)]) {
                let args = String(decoding: data, as: UTF8.self).dropFirst().dropLast()
                self.webView.evaluateJavaScript("window.__asteralLive && __asteralLive.previewCSS(\(args))", completionHandler: nil)
            }
        }
        streamWork?.cancel()
        let wait = max(0, 0.3 - Date().timeIntervalSince(lastStreamPatch))
        if wait == 0 { render() } else {
            let work = DispatchWorkItem(block: render)
            streamWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
        }
    }

    /// Reloads the token stylesheets in place, keeping scroll position and state.
    func refreshStylesheets() {
        js("document.querySelectorAll('link[rel=stylesheet]').forEach(l => { if (/design-system\\.css|tokens\\.css/.test(l.href)) { const u = new URL(l.href); u.searchParams.set('v', Date.now()); l.href = u.toString(); } })")
    }

    func showPins(_ comments: [DesignComment]) {
        pins = comments
        let list = comments.enumerated().filter { $0.element.status != .resolved }.map { i, c -> [String: Any] in
            ["n": i + 1, "frame": c.frame, "path": c.path, "sent": c.status == .sent]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { return }
        js("window.__asteralCanvas && __asteralCanvas.showPins(\(String(decoding: data, as: UTF8.self)))")
    }

    func setVar(_ name: String, _ value: String) {
        liveVars[name] = value
        let n = name.replacingOccurrences(of: "'", with: ""), v = value.replacingOccurrences(of: "'", with: "\\'")
        js("window.__asteralCanvas ? __asteralCanvas.setVar('\(n)', '\(v)') : document.documentElement.style.setProperty('\(n)', '\(v)')")
    }

    /// Runs a script in the loaded page (skipped before the first load finishes).
    func run(_ code: String) { js(code) }

    private func js(_ code: String) {
        guard loaded else { return }
        webView.evaluateJavaScript(code, completionHandler: nil)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // The page says "ready" while it's still loading, when scripts are held back: its state goes in now.
        Task { @MainActor in self.loaded = true; self.applyState(); self.updateHistory(); self.annotator.pageDidLoad() }
    }

    /// Mode, zoom, pins and live values, after every load.
    private func applyState() {
        setMode(mode)
        if let frameZoom { js("window.__asteralCanvas && __asteralCanvas.setZoom(\(frameZoom))") }
        showPins(pins)
        for (k, v) in liveVars { setVar(k, v) }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        if message.name == "asteralConsole" {
            if body["level"] as? String == "error", let t = body["text"] as? String { errors.append(t) }
            return
        }
        switch body["type"] as? String {
        case "ready":
            applyState()
            onEditMessage?(body)
        case "pick", "deselect", "editing", "layers", "moved":
            onEditMessage?(body)
        case "select":
            let z = webView.pageZoom
            selectedRect = CGRect(x: (body["x"] as? Double ?? 0) * z, y: (body["y"] as? Double ?? 0) * z,
                                  width: (body["w"] as? Double ?? 0) * z, height: (body["h"] as? Double ?? 0) * z)
            onSelect?(body["frame"] as? Int ?? 0, body["path"] as? String ?? "", body["label"] as? String ?? "")
        case "text":
            onText?(body["frame"] as? Int ?? 0, body["path"] as? String ?? "", body["label"] as? String ?? "",
                    body["oldText"] as? String ?? "", body["newText"] as? String ?? "", body["occurrence"] as? Int ?? 0)
        default: break
        }
    }
}

struct DesignCanvas: View {
    let design: DesignProject
    @ObservedObject var session: AgentSession
    /// The whole design and its board; `design` is this frame's page.
    let base: DesignProject
    let board: DesignBoard
    let frame: BoardFrame
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @StateObject private var canvas = CanvasModel()
    @State private var bodyWidth: CGFloat = 0
    @State private var check: FrameCheck?
    @State private var showIssues = false
    @State private var width: CGFloat? = nil
    /// The canvas zoom: nil fits frames to the width (scrolling pages: actual size).
    @State private var zoom: Double? = nil
    @State private var stageSize: CGSize = .zero
    /// How much a page wider than the canvas is scaled down (1 when it fits).
    @State private var pageFit: Double = 1
    @State private var exporting = false
    @State private var exportNote: String?
    @State private var exportProgress: String?
    @State private var motionBlur = false
    @State private var exportTask: Task<Void, Never>?
    @State private var reload: Task<Void, Never>?
    @State private var mode: CanvasModel.Mode = .view
    @State private var panel: Panel? = nil
    @State private var comments: [DesignComment] = []
    @State private var draft: DesignComment?
    @State private var draftRect: CGRect = .zero
    @State private var tweaks: [DesignTweak] = []
    @State private var tweaksDirty = false
    @State private var tweakRequest = ""
    @State private var showHandoff = false
    @State private var shareAnchor = ViewRef()
    /// The Edit tool (selection, edits.css) and the saved versions of Nova's edit passes.
    @StateObject private var editor = CanvasEditor()
    @State private var history = DesignHistory.Manifest()
    /// Open comments left out of the next "Send to Nova".
    @State private var unchecked: Set<UUID> = []

    enum Panel { case comments, tweaks, tokens }
    @State private var tokenIssues: [TokenLint.Issue] = []
    private var system: DesignSystem? { app.systems.first { $0.id == design.systemID } }

    /// Draw → Send: the marked-up picture (when the model can see) and a description of each mark go into the box.
    private func sendDrawing() {
        let page = design.title
        Task {
            guard let r = await canvas.annotator.collect(page: page) else { return }
            if let img = r.image, engine.supportsImages { session.attachments.append(img) }
            session.draft = r.text + session.draft
            canvas.annotator.stop()
        }
    }

    private func refreshTokens() {
        guard let system, let tokens = DesignTokens.sync(system.folder) else { tokenIssues = []; return }
        tokenIssues = TokenLint.scan(folder: design.folder, tokens: tokens)
    }

    /// Snapshots can open a panel, a tool mode and a comment draft directly.
    static var initialPanel: Panel?
    static var initialMode: CanvasModel.Mode = .view
    static var initialDraft: (DesignComment, CGRect)?
    static var initialPick: CanvasPick?
    /// Snapshots can open a page at a device width (Desktop 1440, Tablet 834, Mobile 390).
    static var initialWidth: CGFloat?

    private var isFrames: Bool { !design.kind.isScrollingPage }
    /// Layers and properties get their own column when the canvas keeps enough room beside it.
    private var docked: Bool { bodyWidth >= 720 }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if !engine.supportsImages && engine.state == .ready {
                Banner(text: "Vision is off in Asteral, so Nova checks layout by inspection only. Turn on Vision input in Asteral's settings for screenshot reviews.", dismiss: nil)
                    .padding(.horizontal, 10).padding(.top, 8)
            }
            HStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                stage
                if mode == .edit, !docked, let pick = editor.pick {
                    // The inspector sits on the side away from the element, so it never covers it.
                    EditInspector(editor: editor, pick: pick)
                        .frame(maxHeight: max(200, stageSize.height - 24), alignment: .top)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pick.rect.midX > stageSize.width * 0.55 ? .topLeading : .topTrailing)
                        .transition(.opacity)
                } else if let panel {
                    floatingPanel(panel)
                        .frame(maxHeight: max(160, stageSize.height - 24), alignment: .top)
                        .padding(12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .background(Palette.sidebar)
            .animation(.easeOut(duration: 0.16), value: panel)
            .animation(.easeOut(duration: 0.12), value: editor.pick == nil)
            .overlay(alignment: .bottom) {
                VStack(spacing: 8) {
                    if (mode == .edit && editor.pick == nil && !docked) || (mode == .comment && panel != .comments && draft == nil) { modeHint }
                    if let note = exportNote { toast(note) }
                    CanvasTools(mode: $mode, annotator: canvas.annotator, comments: comments.filter { $0.status == .open }.count) { m in
                        mode = m
                        if m == .comment { panel = .comments } else if panel == .comments || m == .edit { panel = nil }
                    }
                }
                .padding(.bottom, 14)
            }
            if mode == .edit, docked {
                EditColumn(editor: editor) { wholePage }.transition(.move(edge: .trailing))
            }
            }
            .clipped()
            if !canvas.errors.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.roseInk)
                    Text("\(canvas.errors.count) script error\(canvas.errors.count == 1 ? "" : "s"): \(canvas.errors.last ?? "")")
                        .font(Typo.caption).foregroundStyle(Palette.roseInk).lineLimit(1)
                    Spacer()
                    Button("Fix") { session.send("The design shows these script errors; fix them:\n" + canvas.errors.suffix(10).joined(separator: "\n")) }
                        .buttonStyle(SecondaryButtonStyle(height: 22)).disabled(session.running)
                }
                .padding(.horizontal, 14).frame(height: 32).background(Palette.rose.opacity(0.35))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bodyWidth = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .asteralBoardChanged)) { n in
            if n.object as? String == design.id.uuidString { check = FrameCheck.load(design.folder) }
        }
        .onChange(of: mode) { _, m in canvas.setMode(m); if m != .edit { editor.pick = nil }; if m != .view { canvas.annotator.stop() } }
        .onChange(of: editor.pick) { _, p in if p != nil { panel = nil } }
        .onChange(of: panel) { _, p in if p != nil, editor.pick != nil { editor.deselect() } }
        .modifier(CanvasUndoKeys(webView: canvas.webView, isTyping: { editor.textEditing },
                                 undo: { if mode == .edit, editor.pick != nil, editor.canUndo { editor.undo() } else { restoreVersion(forward: false) } },
                                 redo: { restoreVersion(forward: true) }))
        .onAppear {
            if let p = Self.initialPanel { panel = p }
            if let w = Self.initialWidth { width = w } else if let w = design.frameWidth { width = CGFloat(w) }
            check = FrameCheck.load(design.folder)
            mode = Self.initialMode
            canvas.setMode(mode)
            if let initial = Self.initialDraft { draft = initial.0; draftRect = initial.1 }
            editor.attach(canvas: canvas, design: design, session: session)
            editor.pick = Self.initialPick
            canvas.onEditMessage = { [weak editor] body in
                // Snapshots keep their initial selection when the page reports it's ready.
                if Self.initialPick != nil, body["type"] as? String == "ready" { return }
                editor?.handle(body)
            }
            history = DesignHistory.manifest(design)
            comments = DesignEditing.loadComments(design)
            tweaks = DesignEditing.loadTweaks(design)
            canvas.pins = comments
            canvas.onSelect = { frame, path, label in
                draftRect = canvas.selectedRect
                draft = DesignComment(frame: frame, path: path, label: label, text: "")
            }
            canvas.onText = { frame, path, label, old, new, occurrence in applyText(frame: frame, path: path, label: label, old: old, new: new, occurrence: occurrence) }
            canvas.load(design)
            refreshTokens()
            // While Nova writes a design file, show its last complete state on the canvas.
            session.onToolStream = { [weak canvas] tool, args in canvas?.stream(tool: tool, arguments: args, design: design) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .asteralTokensChanged)) { note in
            // A token edited in the style guide: swap the stylesheet in place (no reload, scroll and state survive).
            if note.object as? String == design.systemID { canvas.refreshStylesheets(); refreshTokens() }
        }
        .onChange(of: session.filesVersion) { _, _ in
            refreshTokens()
            if !tweaksDirty { tweaks = DesignEditing.loadTweaks(design); canvas.liveVars = [:] }
            // Each successful write or edit updates the canvas in place, right away.
            reload?.cancel()
            if let file = session.lastWrite, file.lastPathComponent == "edits.css", design.owns(file) { editor.reload() }
            else if let file = session.lastWrite, design.owns(file) { canvas.apply(file, design: design) }
            else if session.running, let file = session.lastWrite, file.path.hasPrefix(design.rootFolder.path) { return } // another frame's file
            else { reload = Task { try? await Task.sleep(nanoseconds: 250_000_000); if !Task.isCancelled { canvas.load(design) } } }
        }
        .sheet(isPresented: $showHandoff) { HandoffSheet(design: design) }
        .onChange(of: session.running) { _, running in
            history = DesignHistory.manifest(design)
            // Comments that were sent are resolved once Nova finishes the turn.
            if !running, comments.contains(where: { $0.status == .sent }) { updateComments { c in if c.status == .sent { c.status = .resolved } } }
        }
    }

    /// The design itself. The floating comment card sits in the web view's own coordinates, beside the element.
    private var stage: some View {
        GeometryReader { geo in
            // Never wider than the canvas: a wider device width is scaled down (see CanvasModel.setPageFit).
            let shown = width.map { min($0, max(200, geo.size.width - 32)) }
            CanvasWebView(webView: canvas.webView)
                .overlay { draftLayer }
                .frame(width: shown)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { DrawBar(annotator: canvas.annotator, onSend: sendDrawing).padding(.bottom, 18) }
                .background(width == nil ? Color.clear : Palette.surface)
                .shadow(color: width == nil ? .clear : .black.opacity(0.1), radius: 12)
                .padding(width == nil ? 0 : 16)
                .onChange(of: shown, initial: true) { _, s in
                    let f: Double = if let w = width, let s { Double(s / w) } else { 1 }
                    pageFit = f
                    canvas.setPageFit(f)
                }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { stageSize = $0 }
    }

    private var modeHint: some View {
        HStack(spacing: 6) {
            Image(systemName: mode == .comment ? "text.bubble" : "slider.horizontal.below.square.and.square.filled")
            Text(mode == .comment ? "Click an element to comment on it" : "Click something to change it · drag to move · double-click text to edit it")
            Button { mode = .view } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).help("Done")
        }
        .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.canvas)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill(Palette.ink.opacity(0.88))).shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }

    private func toast(_ note: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle").foregroundStyle(Palette.aquaInk)
            Text(note).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(2)
            Button { exportNote = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Capsule().fill(Palette.surface)).overlay(Capsule().strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.1), radius: 10, y: 3)
        .frame(maxWidth: 560)
    }

    // MARK: Toolbar

    /// The canvas half of the workspace's one top bar (the title sits over the chat): the board and the frame on the
    /// left; zoom, Present, Share and Export (the one dark button) on the right. Three levels so it always fits: labelled, icons, and a minimal row whose "⋯" menu holds the rest.
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(0)
            toolbarRow(1)
            toolbarRow(2)
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(Palette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle()).gesture(WindowDragGesture())
    }

    private func toolbarRow(_ level: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                navigation(level)
            }
            .fixedSize()
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if level < 2 {
                    Menu { zoomItems } label: {
                        HStack(spacing: 4) {
                            Text("\(zoomPercent)%").font(Typo.caption.weight(.medium)).monospacedDigit()
                            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                        }
                        .foregroundStyle(Palette.ink2).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Zoom")
                    if isFrames { presentMenu }
                }
                moreMenu(level: level)
                ToolbarDivider()
                Button { share() } label: {
                    if level == 0 { Label("Share", systemImage: "square.and.arrow.up") } else { Image(systemName: "square.and.arrow.up") }
                }
                .buttonStyle(QuietToolbarButtonStyle()).fixedSize()
                .background(ViewGrabber(ref: shareAnchor))
                .help("Share a self-contained HTML copy (AirDrop, Mail, Messages…)")
                Menu { exportItems } label: {
                    Text(exporting ? (exportProgress ?? "Exporting…") : "Export")
                }
                .menuStyle(.button).buttonStyle(InkButtonStyle()).menuIndicator(.hidden).fixedSize().disabled(exporting)
                .help("Export: ZIP, PDF, PowerPoint, HTML, images or video, or hand off to Asteral Code")
            }
            .fixedSize()
        }
    }

    /// Slides, pages and posts can be presented with speaker notes; motion plays on its own.
    private var hasSpeakerNotes: Bool { isFrames && design.kind != .motion }

    @ViewBuilder private var presentMenu: some View {
        let icon = Image(systemName: "play.rectangle").font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink2).frame(width: 28, height: 28).contentShape(Rectangle())
        if hasSpeakerNotes {
            Menu {
                Button("Present") { Presenter.present(design) }
                Button("Present with speaker notes") { Presenter.present(design, notes: true) }
            } label: { icon }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Present full screen, or with speaker notes in a second window (esc to leave)")
        } else {
            Button { Presenter.present(design) } label: { icon }
                .buttonStyle(.plain).help("Present full screen (esc to leave)")
        }
    }

    /// Undo (or redo) a whole edit pass by Nova: restores the design folder saved before that message.
    private func restoreVersion(forward: Bool) {
        guard !session.running else { showNote("Wait for Nova to finish, then undo."); return }
        guard let note = forward ? DesignHistory.redo(design) : DesignHistory.undo(design) else { return }
        history = DesignHistory.manifest(design)
        tweaks = DesignEditing.loadTweaks(design); tweaksDirty = false; canvas.liveVars = [:]
        editor.pick = nil
        editor.reload()
        canvas.load(design)
        refreshTokens()
        NotificationCenter.default.post(name: .asteralBoardChanged, object: design.id.uuidString)
        session.attachContext("(Note: the user restored the design's files: \(note). Read the files again before editing them.)")
        showNote(note)
    }

    /// A short note at the bottom of the canvas that goes away by itself.
    private func showNote(_ note: String) {
        exportNote = note
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if exportNote == note { exportNote = nil } }
    }

    private var lookAndFixPrompt: String {
        if design.kind == .motion {
            return engine.supportsImages ? "Watch the animation (inspect_motion and look_at_motion) and fix anything that's off." : "Inspect the motion and fix the issues it finds."
        }
        return engine.supportsImages ? "Look at the design and fix anything that's off." : "Inspect the design and fix any layout issues."
    }

    private var zoomPercent: Int {
        if design.kind.isScrollingPage { return Int(((zoom ?? 1) * pageFit * 100).rounded()) }
        if let z = zoom { return Int((z * 100).rounded()) }
        let avail = max(200, stageSize.width - 48)
        return Int((min(1, avail / CGFloat(design.kind.frameSize.0)) * 100).rounded())
    }

    @ViewBuilder private var zoomItems: some View {
        Button(isFrames ? "Fit to width" : "Actual size") { setZoom(nil) }
        Divider()
        ForEach([0.5, 0.75, 1.0, 1.5, 2.0], id: \.self) { z in
            Button("\(Int(z * 100))%") { setZoom(z) }
        }
    }

    private func setZoom(_ z: Double?) {
        zoom = z
        canvas.setZoom(z, frames: isFrames)
    }

    private func moreMenu(level: Int) -> some View {
        Menu {
            Button(history.undoPrompt.map { "Undo ‘\(DesignHistory.short($0))’" } ?? "Undo Nova's last edit") { restoreVersion(forward: false) }
                .disabled(!history.canUndo || session.running)
            Button("Redo") { restoreVersion(forward: true) }.disabled(!history.canRedo || session.running)
            Divider()
            Button("Look & fix") { session.send(lookAndFixPrompt) }.disabled(session.running || engine.state != .ready)
            if isFrames {
                Button("Present") { Presenter.present(design) }
                if hasSpeakerNotes { Button("Present with speaker notes") { Presenter.present(design, notes: true) } }
            }
            if level == 2 { Section("Zoom") { zoomItems } }
            if design.kind.isScrollingPage { Section("Preview width") { widthItems } }
            Divider()
            Button(panel == .comments ? "Hide comments" : "Show comments" + (comments.isEmpty ? "" : " (\(comments.count))")) {
                panel = panel == .comments ? nil : .comments
            }
            Button("Tweaks") { panel = nil; editor.deselect(); mode = .edit; if !docked { panel = .tweaks } }
            if system?.structuredTokens != nil {
                Button(panel == .tokens ? "Hide design tokens" : "Design tokens" + (tokenIssues.isEmpty ? "" : " (\(tokenIssues.count) to fix)")) {
                    panel = panel == .tokens ? nil : .tokens
                }
            }
            Divider()
            Button("Reload canvas") { canvas.load(design) }
            Button("Open in browser") { NSWorkspace.shared.open(design.entry) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([design.entry]) }
            Divider()
            Button("Duplicate") { app.duplicate(design: base, open: true) }
            Button("Duplicate as template") { app.saveAsTemplate(base) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink2)
                .frame(width: 28, height: 28).contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    // Token values that bypass the design system: a quiet dot, the list is in the menu.
                    if !tokenIssues.isEmpty { Circle().fill(Palette.lilacStrong).frame(width: 6, height: 6).padding(5) }
                }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More: undo and redo Nova's edits (⌘Z, ⇧⌘Z), Look & fix, preview width, comments, tokens, reload, open")
    }

    @ViewBuilder private var widthItems: some View {
        Button("Fit") { width = nil }
        Button("Desktop (1440)") { width = 1440 }
        Button("Tablet (834)") { width = 834 }
        Button("Mobile (390)") { width = 390 }
    }

    @ViewBuilder private var exportItems: some View {
        Button("Download project as .zip…") { export(.zip) }
        if design.kind != .motion {
            Button("Export as PDF…") { export(.pdf) }
            if design.kind.frameSelector != nil {
                Button("Export as PPTX (editable)…") { export(.pptx) }
                    .help("Each slide's design as a picture, with every piece of text as a real, editable text box")
                Button("Export as PPTX (screenshots)…") { export(.pptxImages) }
                    .help("Each slide as one full-bleed picture: looks exactly like the canvas, text isn't editable")
            }
        }
        Button("Export as standalone HTML…") { export(.html) }
        if design.kind == .motion {
            Section("Video") {
                ForEach(MotionExport.Codec.allCases) { c in Button(c.title + "…") { exportVideo(c) } }
                Toggle("Motion blur (about 5× slower; keep off for pixel art)", isOn: $motionBlur)
            }
            Button("Poster frame (PNG)…") { export(.png) }
        } else {
            Button("Export as PNG images…") { export(.png) }
        }
        Divider()
        Button("Hand off to Asteral Code…") { showHandoff = true }
    }

    /// Shares a self-contained HTML copy of the design through the macOS share menu.
    private func share() {
        let dir = CodePaths.dir(CodePaths.data.appendingPathComponent("share", isDirectory: true))
        let url = dir.appendingPathComponent(design.title.safeFileName + ".html")
        guard (try? DesignRenderer.standaloneHTML(design).write(to: url, atomically: true, encoding: .utf8)) != nil,
              let view = shareAnchor.view ?? NSApp.keyWindow?.contentView else { exportNote = "Couldn't prepare a copy to share."; return }
        NSSharingServicePicker(items: [url]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    // MARK: Where you are

    /// Back to the board, the frame's name (a menu of the others), history for prototypes with several pages, and what
    /// the quiet check found.
    @ViewBuilder private func navigation(_ level: Int) -> some View {
        Button { app.show(frame: nil) } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2").font(.system(size: 11, weight: .medium))
                if level == 0 { Text("Board").font(Typo.label) }
            }
            .foregroundStyle(Palette.ink).padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("All frames of this design, and more options")
        if board.frames.count > 1 {
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.ink3)
            Menu {
                ForEach(board.frames) { f in Toggle(f.name, isOn: Binding(get: { f.id == frame.id }, set: { _ in app.show(frame: f.id) })) }
            } label: {
                HStack(spacing: 4) {
                    Text(frame.name).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail).frame(maxWidth: level == 2 ? 90 : 190)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Palette.ink3)
                }
                .frame(height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        if frame.option == true, board.choosing {
            Button("Pick this one") { app.pick(frame, of: base) }.buttonStyle(PrimaryButtonStyle(height: 26)).disabled(session.running || engine.state != .ready)
        }
        if canvas.canGoBack || canvas.canGoForward {
            navButton("chevron.left", enabled: canvas.canGoBack, help: "Back") { canvas.goBack() }
            navButton("chevron.right", enabled: canvas.canGoForward, help: "Forward") { canvas.goForward() }
            Text(canvas.pageName).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
        }
        if let check, !check.issues.isEmpty, !session.running {
            IssueBadge(count: check.issues.count) { showIssues.toggle() }
                .popover(isPresented: $showIssues, arrowEdge: .bottom) {
                    IssueList(issues: check.issues, busy: session.running || engine.state != .ready) {
                        showIssues = false
                        session.send("Fix these layout problems:\n" + check.issues.map { "- \($0)" }.joined(separator: "\n"))
                    }
                }
        }
        if canvas.updating { ProgressView().controlSize(.mini).help("Nova is updating…") }
        else if level == 0 { Text(sizeCaption).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1) }
    }

    private var sizeCaption: String {
        if isFrames { let (w, h) = design.kind.frameSize; return "\(design.kind.title) · \(w) × \(h)" }
        switch width {
        case 1440?: return "Desktop · 1440"
        case 834?: return "Tablet · 834"
        case 390?: return "Mobile · 390"
        default: return "\(design.kind.title) · fit"
        }
    }

    private func navButton(_ symbol: String, enabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(enabled ? Palette.ink2 : Palette.ink3.opacity(0.5)).disabled(!enabled).help(help)
    }

    // MARK: Floating cards

    @ViewBuilder private func floatingPanel(_ p: Panel) -> some View {
        switch p {
        case .comments: commentsCard
        case .tweaks: if tweaks.isEmpty { askTweaksCard } else { tweaksCard }
        case .tokens:
            CanvasTokensPanel(design: design, issues: tokenIssues, session: session, onClose: { panel = nil })
                .frame(width: 300).frame(height: min(480, max(200, stageSize.height - 24)))
                .floatingCard()
        }
    }

    private func cardHeader<Actions: View>(_ title: String, close: @escaping () -> Void, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            Spacer(minLength: 4)
            actions()
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Close")
        }
        .padding(.leading, 14).padding(.trailing, 10).frame(height: 42)
    }

    /// Content that grows with what it holds and scrolls only when it would pass the card's height.
    private func fitScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let c = content()
        return ViewThatFits(in: .vertical) {
            c
            ScrollView { c }
        }
    }

    // MARK: Comments

    private var commentsCard: some View {
        let open = comments.filter { $0.status == .open }
        let picked = open.filter { !unchecked.contains($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            cardHeader("Comments", close: { panel = nil; if mode == .comment { mode = .view } }) {
                if !open.isEmpty {
                    Button("Send \(picked.count) to Nova") { send(picked) }.buttonStyle(PrimaryButtonStyle(height: 22))
                        .disabled(session.running || picked.isEmpty)
                        .help("Send the checked comments to Nova together")
                }
            }
            Divider().overlay(Palette.hairline)
            if comments.isEmpty {
                Text("Click any element on the canvas to leave a comment. Collect a few, then send them to Nova together.")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    .padding(14)
            } else {
                fitScroll {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(comments.enumerated()), id: \.element.id) { i, c in commentRow(i + 1, c) }
                    }
                    .padding(14)
                }
            }
        }
        .frame(width: 300)
        .floatingCard()
    }

    /// The comment being written floats beside the element it's about (or at the top left when that's unknown).
    @ViewBuilder private var draftLayer: some View {
        if let d = draft {
            GeometryReader { geo in
                let size = geo.size
                let w = min(290, max(200, size.width - 16))
                let r = draftRect
                let x: CGFloat = r.maxX + 12 + w <= size.width - 8 ? r.maxX + 12
                    : r.minX - 12 - w >= 8 ? r.minX - 12 - w : max(8, size.width - w - 8)
                let y: CGFloat = min(max(8, r.minY), max(8, size.height - 230))
                draftCard(d).frame(width: w).offset(x: x, y: y)
            }
        }
    }

    private func draftCard(_ d: DesignComment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Comment").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                Button { draft = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Cancel").keyboardShortcut(.cancelAction)
            }
            Text(d.label).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
            TextField("What should change?", text: Binding(get: { draft?.text ?? "" }, set: { draft?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body).lineLimit(3...6).padding(9)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                .onSubmit { addDraft(send: false) }
            HStack(spacing: 8) {
                Toggle("All similar", isOn: Binding(get: { draft?.everywhere ?? false }, set: { draft?.everywhere = $0 }))
                    .toggleStyle(.checkbox).font(Typo.caption).foregroundStyle(Palette.ink2)
                    .help("Apply the change to every element like this one")
                Spacer(minLength: 4)
                Button("Add") { addDraft(send: false) }.buttonStyle(SecondaryButtonStyle(height: 24))
                    .help("Keep it with the other comments, to send together")
                Button("Send") { addDraft(send: true) }.buttonStyle(PrimaryButtonStyle(height: 24)).disabled(session.running)
            }
        }
        .padding(14)
        .floatingCard()
    }

    private func commentRow(_ n: Int, _ c: DesignComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            // Open comments: checked ones go with the next "Send to Nova".
            if c.status == .open {
                Toggle("", isOn: Binding(get: { !unchecked.contains(c.id) },
                                         set: { if $0 { unchecked.remove(c.id) } else { unchecked.insert(c.id) } }))
                    .toggleStyle(.checkbox).labelsHidden().padding(.top, 2)
                    .help("Send to Nova with the others")
            } else {
                Color.clear.frame(width: 14, height: 14)
            }
            Text("\(n)").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20)
                .background(Circle().fill(c.status == .open ? Palette.lilac : c.status == .sent ? Palette.aqua : Palette.sidebar))
                .foregroundStyle(Palette.onPastel)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.text).font(Typo.body).foregroundStyle(c.status == .resolved ? Palette.ink3 : Palette.ink)
                    .strikethrough(c.status == .resolved, color: Palette.ink3).fixedSize(horizontal: false, vertical: true)
                Text(c.label + (c.everywhere ? " · everywhere" : "")).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                HStack(spacing: 8) {
                    Text(c.status == .open ? "Not sent" : c.status == .sent ? "With Nova" : "Done").font(Typo.caption).foregroundStyle(Palette.ink3)
                    if c.status == .open {
                        Button("Send now") { send([c]) }.buttonStyle(PlainLinkStyle()).font(Typo.caption.weight(.medium))
                            .disabled(session.running).help("Send only this comment to Nova")
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                if c.status == .open { Button("Send to Nova") { send([c]) }.disabled(session.running) }
                if c.status != .resolved { Button("Mark done") { updateComments { if $0.id == c.id { $0.status = .resolved } } } }
                Button("Delete", role: .destructive) { comments.removeAll { $0.id == c.id }; unchecked.remove(c.id); persistComments() }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink3).fixedSize()
        }
    }

    private func addDraft(send now: Bool) {
        guard var d = draft, !d.text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        d.text = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        comments.append(d)
        draft = nil
        persistComments()
        if now { send([d]) }
    }

    private func send(_ list: [DesignComment]) {
        guard !list.isEmpty, !session.running else { return }
        session.send(DesignEditing.message(for: list, kind: design.kind))
        let ids = Set(list.map(\.id))
        updateComments { if ids.contains($0.id) { $0.status = .sent } }
    }

    private func updateComments(_ change: (inout DesignComment) -> Void) {
        for i in comments.indices { change(&comments[i]) }
        persistComments()
    }

    private func persistComments() {
        DesignEditing.saveComments(comments, design)
        canvas.showPins(comments)
    }

    // MARK: Direct text edits

    private func applyText(frame: Int, path: String, label: String, old: String, new: String, occurrence: Int) {
        let html = (try? String(contentsOf: design.entry, encoding: .utf8)) ?? ""
        if let updated = DesignEditing.applyTextEdit(html: html, old: old, new: new, occurrence: occurrence) {
            session.userEdit(design.entry, content: updated, note: "the user changed the text \"\(old.prefix(80))\" to \"\(new.prefix(80))\" directly on the canvas.")
        } else if !session.running {
            // Text that comes from script or entities: let Nova make the change in the source.
            session.send("Change the text of `\(path)`\(frame > 0 ? " in frame \(frame)" : "") from \"\(old)\" to \"\(new)\". It wasn't found literally in index.html, so update wherever it's generated.")
        } else {
            exportNote = "That text couldn't be updated in the file directly. Ask Nova once it has finished."
        }
    }

    // MARK: Tweaks

    /// No tweaks yet: ask Nova for them in your own words, or let it suggest a few.
    private var askTweaksCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader("Tweaks", close: { tweakRequest = ""; panel = nil }) {}
            Divider().overlay(Palette.hairline)
            askTweaks
        }
        .frame(width: 300)
        .floatingCard()
    }

    /// Properties with nothing selected: the sliders for the whole page.
    @ViewBuilder private var wholePage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Properties").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("Whole page · click something to edit it").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider().overlay(Palette.hairline)
            if tweaks.isEmpty { askTweaks } else {
                ScrollView { tweakControls }
                if tweaksDirty {
                    Divider().overlay(Palette.hairline)
                    HStack { tweakActions; Spacer() }.padding(.horizontal, 12).frame(height: 44)
                }
            }
        }
    }

    @ViewBuilder private var tweakActions: some View {
        Button("Revert") { tweaks = DesignEditing.loadTweaks(design); tweaksDirty = false; canvas.liveVars = [:]; canvas.load(design) }
            .buttonStyle(PlainLinkStyle())
        Button("Save") { saveTweaks() }.buttonStyle(PrimaryButtonStyle(height: 22))
    }

    private var askTweaks: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("This design has no tweakable controls yet").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tweaks are live sliders and options for colors, type and spacing. Say which you want, or ask Nova for ideas.")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                TextField("Accent color, title size, card spacing…", text: $tweakRequest, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body).lineLimit(2...4).padding(9)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                    .onSubmit(requestTweaks)
                HStack(spacing: 8) {
                    Button { requestTweakIdeas() } label: { Label("Ideas", systemImage: "lightbulb") }
                        .buttonStyle(SecondaryButtonStyle(height: 24))
                        .disabled(session.running || engine.state != .ready)
                        .help("Nova proposes 3–6 tweaks that suit this design and adds them")
                    Spacer()
                    Button("Send", action: requestTweaks).buttonStyle(PrimaryButtonStyle(height: 24))
                        .disabled(session.running || engine.state != .ready || tweakRequest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(14)
    }

    private func requestTweakIdeas() {
        guard !session.running, engine.state == .ready else { return }
        session.send("Propose 3–6 tweak ideas for this design: the parameters a designer would most want to try here (colors, type sizes, spacing, radius, layout variants). "
                     + "Add them as controls in tweaks.json, use them in styles.css, then list them with one short line each.")
        tweakRequest = ""
        panel = nil
    }

    private func requestTweaks() {
        guard !session.running, engine.state == .ready else { return }
        let what = tweakRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty else { return }
        session.send("/make-tweakable Add tweak controls in tweaks.json for: \(what). Use them in styles.css.")
        tweakRequest = ""
        panel = nil
    }

    private var tweaksCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHeader("Tweaks", close: { panel = nil }) {
                if tweaksDirty { tweakActions }
            }
            Divider().overlay(Palette.hairline)
            fitScroll { tweakControls }
        }
        .frame(width: 290)
        .floatingCard()
    }

    private var tweakControls: some View {
                VStack(alignment: .leading, spacing: 18) {
                    if design.kind.isScrollingPage {
                        tweakSection("Device preview") {
                            Picker("", selection: Binding(get: { width ?? 0 }, set: { width = $0 == 0 ? nil : $0 })) {
                                Text("Fit").tag(CGFloat(0))
                                Text("Desktop").tag(CGFloat(1440))
                                Text("Tablet").tag(CGFloat(834))
                                Text("Mobile").tag(CGFloat(390))
                            }
                            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                        }
                    }
                    if let i = darkModeIndex {
                        HStack {
                            Text("Dark mode").font(Typo.label).foregroundStyle(Palette.ink)
                            Spacer()
                            Toggle("", isOn: Binding(get: { tweaks[i].value.lowercased().contains("dark") },
                                                     set: { on in setTweak(i, (tweaks[i].options ?? []).first { $0.lowercased().contains(on ? "dark" : "light") } ?? tweaks[i].value) }))
                                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        }
                    }
                    ForEach(["Theme", "Typography", "Layout", "Options"], id: \.self) { group in
                        let items = tweaks.indices.filter { $0 != darkModeIndex && tweakGroup(tweaks[$0]) == group }
                        if !items.isEmpty {
                            tweakSection(group) {
                                VStack(alignment: .leading, spacing: group == "Theme" ? 8 : 12) {
                                    ForEach(items, id: \.self) { i in tweakControl(i) }
                                }
                            }
                        }
                    }
                }
                .padding(14)
    }

    private func tweakSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Palette.ink3)
            content()
        }
    }

    /// A light/dark choice among the tweaks, shown as one switch.
    private var darkModeIndex: Int? {
        tweaks.indices.first { i in
            let opts = (tweaks[i].options ?? []).map { $0.lowercased() }
            return tweaks[i].type == "select" && opts.count == 2 && opts.contains { $0.contains("dark") } && opts.contains { $0.contains("light") }
        }
    }

    private func tweakGroup(_ t: DesignTweak) -> String {
        if t.type == "color" { return "Theme" }
        if t.type == "select" { return "Options" }
        let key = (t.name + " " + t.title).lowercased()
        return ["font", "type", "text", "title", "heading", "size", "line", "letter", "leading", "tracking", "weight"].contains { key.contains($0) }
            ? "Typography" : "Layout"
    }

    @ViewBuilder private func tweakControl(_ i: Int) -> some View {
        let t = tweaks[i]
        switch t.type {
        case "color":
            HStack(spacing: 8) {
                Text(t.title).font(Typo.label).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                Text(t.cssValue.uppercased()).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3)
                ColorPicker("", selection: Binding(get: { Color(hexString: tweaks[i].value) ?? .gray },
                                                   set: { setTweak(i, $0.hexString) }), supportsOpacity: false)
                    .labelsHidden().controlSize(.small)
            }
        case "select":
            HStack(spacing: 8) {
                Text(t.title).font(Typo.label).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                Picker("", selection: Binding(get: { tweaks[i].value }, set: { setTweak(i, $0) })) {
                    ForEach(t.options ?? [], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().controlSize(.small).fixedSize()
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(t.title).font(Typo.label).foregroundStyle(Palette.ink)
                    Spacer()
                    Text(t.cssValue).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3)
                }
                Slider(value: Binding(get: { tweaks[i].number }, set: { v in
                    let step = tweaks[i].step ?? 1
                    let rounded = (v / step).rounded() * step
                    setTweak(i, step < 1 ? String(format: "%.2f", rounded) : String(Int(rounded)))
                }), in: (t.min ?? 0)...(max(t.max ?? 100, (t.min ?? 0) + 1)))
                .controlSize(.small)
            }
        }
    }

    private func setTweak(_ i: Int, _ value: String) {
        tweaks[i].value = value
        tweaksDirty = true
        canvas.setVar(tweaks[i].name, tweaks[i].cssValue)
    }

    private func saveTweaks() {
        session.userEdit(DesignEditing.tweaksURL(design), content: DesignEditing.tweaksJSON(tweaks),
                         note: "the user changed tweak values with the sliders (now: \(tweaks.map { "\($0.name)=\($0.cssValue)" }.joined(separator: ", "))).")
        session.userEdit(design.folder.appendingPathComponent("tweaks.css"), content: DesignEditing.tweaksCSS(tweaks), note: "tweaks.css was regenerated.")
        tweaksDirty = false
    }

    // MARK: Export

    private enum Format { case pdf, pptx, pptxImages, png, html, zip }

    /// Renders the motion design frame by frame and encodes it with AVFoundation.
    private func exportVideo(_ codec: MotionExport.Codec) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = design.title.safeFileName + "." + codec.ext
        panel.allowedContentTypes = [codec == .prores ? .quickTimeMovie : .mpeg4Movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        exportProgress = "Rendering…"
        let blur = motionBlur
        let started = Date()
        exportTask = Task {
            let error = await MotionExport.export(design, to: url, codec: codec, motionBlur: blur) { done, total in
                exportProgress = "Frame \(done) of \(total)"
            }
            exporting = false
            exportProgress = nil
            exportNote = error.map { "The video export failed: \($0)" }
                ?? "Exported to \(url.path) in \(Int(Date().timeIntervalSince(started))) s."
        }
    }

    private func export(_ f: Format) {
        let base = design.title.safeFileName
        if f == .png {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
            panel.prompt = "Export here"
            guard panel.runModal() == .OK, let dir = panel.url else { return }
            exporting = true
            Task {
                let renderer = DesignRenderer()
                let n = await renderer.exportPNGs(design, to: dir.appendingPathComponent(base))
                exporting = false
                exportNote = "Exported \(n) image\(n == 1 ? "" : "s") to \(dir.appendingPathComponent(base).path)."
            }
            return
        }
        let panel = NSSavePanel()
        let pptx = f == .pptx || f == .pptxImages
        panel.nameFieldStringValue = base + (f == .pdf ? ".pdf" : f == .html ? ".html" : pptx ? ".pptx" : ".zip")
        panel.allowedContentTypes = [f == .pdf ? .pdf : f == .html ? .html : pptx ? (UTType(filenameExtension: "pptx") ?? .data) : .zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task {
            var ok = false
            switch f {
            case .pdf:
                if let data = await DesignRenderer().pdf(design) { ok = (try? data.write(to: url)) != nil }
            case .html:
                ok = (try? DesignRenderer.standaloneHTML(design).write(to: url, atomically: true, encoding: .utf8)) != nil
            case .zip:
                ok = DesignRenderer.zip(design, to: url)
            case .pptx:
                ok = await PPTXExport.export(design, to: url)
            case .pptxImages:
                ok = await PPTXExport.export(design, to: url, screenshots: true)
            case .png: break
            }
            exporting = false
            exportNote = ok ? "Exported to \(url.path)." : "The export failed."
        }
    }
}

/// The one tool bar, at the bottom of the canvas: try the design, select and edit, comment, or draw on it.
private struct CanvasTools: View {
    @Binding var mode: CanvasModel.Mode
    @ObservedObject var annotator: PageAnnotator
    let comments: Int
    let pick: (CanvasModel.Mode) -> Void

    var body: some View {
        if !annotator.active {
            HStack(spacing: 2) {
                tool("Try", "cursorarrow.click.2", on: mode == .view, help: "Use the design as it is: click, type, scroll") { pick(.view) }
                tool("Select", "cursorarrow", on: mode == .edit, help: "Click something to change it: drag, resize, layers, properties; double-click edits text") { pick(.edit) }
                tool("Comment", "text.bubble", on: mode == .comment, badge: comments, help: "Click something to leave a comment for Nova") { pick(.comment) }
                tool("Draw", "pencil.and.scribble", on: false, badge: annotator.marks, help: "Pin, sketch, box or note on the design, then send the picture to Nova") { pick(.view); annotator.toggle() }
            }
            .padding(4)
            .background(Capsule().fill(Palette.surface)).overlay(Capsule().strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    private func tool(_ title: String, _ symbol: String, on: Bool, badge: Int = 0, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
                Text(title).font(Typo.label)
                if badge > 0 { Text("\(badge)").font(.system(size: 10, weight: .semibold)).monospacedDigit().padding(.horizontal, 5).frame(minWidth: 16, minHeight: 15).background(Capsule().fill(on ? Palette.surface.opacity(0.7) : Palette.lilac)).foregroundStyle(Palette.onPastel) }
            }
            .foregroundStyle(on ? Palette.onPastel : Palette.ink)
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(on ? Palette.lilac : .clear)).contentShape(Capsule())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A secondary toolbar action: text and icon, no box until hovered.
private struct QuietToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(enabled ? Palette.ink : Palette.ink3)
            .padding(.horizontal, 9).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(configuration.isPressed ? Palette.selection : hover && enabled ? Palette.sidebar : .clear))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

/// The workspace's one strong action (Export): our darkest ink, so the accent stays for selection.
private struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label.weight(.semibold))
            .foregroundStyle(Palette.canvas)
            .padding(.horizontal, 14).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.ink.opacity(!enabled ? 0.45 : configuration.isPressed ? 0.8 : 1)))
            .contentShape(Rectangle())
    }
}

private struct ToolbarDivider: View {
    var body: some View { Rectangle().fill(Palette.hairline).frame(width: 1, height: 18).padding(.horizontal, 2) }
}

/// Holds the AppKit view under a SwiftUI control, to anchor AppKit popups (the share menu) on it.
final class ViewRef { weak var view: NSView? }

struct ViewGrabber: NSViewRepresentable {
    let ref: ViewRef
    func makeNSView(context: Context) -> NSView { let v = NSView(); ref.view = v; return v }
    func updateNSView(_ nsView: NSView, context: Context) { ref.view = nsView }
}

extension View {
    /// A card floating over the canvas: rounded, hairline, soft shadow.
    func floatingCard() -> some View {
        background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
    }
}

extension Color {
    init?(hexString: String) {
        var h = hexString.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self = Palette.hex(v)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

struct CanvasWebView: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// MARK: Present

/// Presents a design full screen. Leaving full screen in any way (Escape, the green button, Mission Control) ends
/// the presentation and closes its window, so no half-closed window is left behind. With speaker notes, a second
/// window shows the current and next slide, the notes and a timer (PresenterNotes); both move together.
@MainActor
enum Presenter {
    private static var window: NSWindow?
    private static var handler: PresentHandler?
    private static var delegate: WindowWatcher?
    private static var closing = false
    private static var index = 0
    private static var count = 0

    static func present(_ design: DesignProject, notes: Bool = false) {
        if window != nil { finish() }
        index = 0
        count = 0
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let h = PresentHandler()
        handler = h
        config.userContentController.add(h, name: "asteralPresent")
        config.userContentController.addScriptMessageHandler(DesignAIBridge(), contentWorld: .page, name: "asteralAI")
        WebPrivacy.apply(to: config)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720), configuration: config)
        web.appearance = NSAppearance(named: .aqua)
        let w = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = design.title
        w.isRestorable = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.contentView = web
        let watcher = WindowWatcher()
        delegate = watcher
        w.delegate = watcher
        w.center()
        if notes {
            // With a second display, the slides go there and the notes stay on this one.
            if NSScreen.screens.count > 1, let other = NSScreen.screens.first(where: { $0 != NSScreen.main }) {
                w.setFrame(other.visibleFrame.insetBy(dx: 40, dy: 40), display: false)
            }
            PresenterNotes.open(design, onGo: { go($0) }, onExit: { close() })
        }
        closing = false
        window = w
        w.makeKeyAndOrderFront(nil)
        web.loadFileURL(URL(string: design.entry.absoluteString + "#present")!, allowingReadAccessTo: design.folder)
        w.toggleFullScreen(nil)
    }

    /// Shows slide `i` in the presentation and the notes window.
    static func go(_ i: Int) {
        let target = count > 0 ? min(max(0, i), count - 1) : max(0, i)
        index = target
        PresenterNotes.show(target)
        (window?.contentView as? WKWebView)?.evaluateJavaScript("window.__asteralPresent && __asteralPresent.go(\(target))", completionHandler: nil)
    }

    fileprivate static func message(_ body: Any) {
        guard let m = body as? [String: Any] else { return close() }
        switch m["type"] as? String {
        case "go": go(m["index"] as? Int ?? index)
        case "ready":
            count = m["count"] as? Int ?? 0
            PresenterNotes.ready(count: count, notes: m["notes"] as? [String] ?? [])
        default: close()
        }
    }

    /// Ends the presentation: leaves full screen first (the window closes when that finishes), or closes now.
    static func close() {
        guard let w = window, !closing else { return }
        closing = true
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) } else { finish() }
    }

    fileprivate static func finish() {
        PresenterNotes.close()
        guard let w = window else { return }
        window = nil
        closing = false
        w.delegate = nil
        (w.contentView as? WKWebView)?.configuration.userContentController.removeScriptMessageHandler(forName: "asteralPresent")
        w.orderOut(nil)
        w.close()
        delegate = nil
        handler = nil
    }

    private final class WindowWatcher: NSObject, NSWindowDelegate {
        // However full screen ends (Escape is handled by macOS itself), the presentation is over.
        func windowDidExitFullScreen(_ notification: Notification) { MainActor.assumeIsolated { Presenter.finish() } }
        // Escape pressed while the window was still animating into full screen: leave as soon as it arrives.
        func windowDidEnterFullScreen(_ notification: Notification) {
            MainActor.assumeIsolated { if Presenter.closing, let w = Presenter.window { w.toggleFullScreen(nil) } }
        }
        func windowDidFailToEnterFullScreen(_ window: NSWindow) { MainActor.assumeIsolated { Presenter.finish() } }
        func windowDidFailToExitFullScreen(_ window: NSWindow) { MainActor.assumeIsolated { Presenter.finish() } }
        func windowWillClose(_ notification: Notification) {
            MainActor.assumeIsolated { if Presenter.window === notification.object as? NSWindow { Presenter.window = nil; Presenter.closing = false } }
        }
    }

    private final class PresentHandler: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            MainActor.assumeIsolated { Presenter.message(m.body) }
        }
    }
}

// MARK: Sheets

/// The new-design panel (DesignHome.swift): ⌘N in Design, the home's New design and its prompt options.
struct NewDesignSheet: View {
    private let prompt: String
    private let files: [URL]
    private let site: String

    init(prompt: String = "", files: [URL] = [], site: String = "") {
        self.prompt = prompt
        self.files = files
        self.site = site
    }

    static func withOptions() -> NewDesignSheet {
        NewDesignSheet(prompt: "A 10-slide pitch deck for a local-first AI coding app")
    }

    var body: some View { NewDesignPanel(prompt: prompt, files: files, site: site) }
}

/// A small square icon button, as in the prompt boxes.
struct SquareIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover ? Palette.sidebar : .clear))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
    }
}

/// The hairline between two panes, with a wider grab area: drag it to resize the pane beside it, double-click it to
/// go back to the default width. The pane's width comes in and goes out as values, so the caller decides where the
/// width lives (and saves it once, when the drag ends).
struct PaneResizeHandle: View {
    /// The pane's current width and the limits a drag keeps it in.
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    /// The pane is left of the handle (dragging right widens it) or right of it (dragging left widens it).
    let paneOnLeft: Bool
    let onDrag: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void
    let onReset: () -> Void

    /// Side panels (comments, tweaks, tokens, a system's token editor).
    static let sidePanelRange: ClosedRange<CGFloat> = 220...560

    @State private var startWidth: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering || startWidth != nil ? Palette.lilacStrong : Palette.hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                // A 9-point grab area centred on the 1-point line; it doesn't take layout space.
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .onHover { hovering = $0 }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startWidth ?? width
                                if startWidth == nil { startWidth = width }
                                let delta = value.translation.width * (paneOnLeft ? 1 : -1)
                                onDrag((start + delta).clamped(to: range).rounded())
                            }
                            .onEnded { value in
                                let start = startWidth ?? width
                                let delta = value.translation.width * (paneOnLeft ? 1 : -1)
                                startWidth = nil
                                onEnd((start + delta).clamped(to: range).rounded())
                            }
                    )
                    .onTapGesture(count: 2) { onReset() }
                    .help("Drag to resize · double-click for the default width")
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Resize panel")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 20 : -20
                onEnd((width + step).clamped(to: range))
            }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The drawing tools, floating at the bottom of the canvas while Draw is on.
private struct DrawBar: View {
    @ObservedObject var annotator: PageAnnotator
    let onSend: () -> Void
    var body: some View {
        if annotator.active { AnnotateBar(annotator: annotator, sendTitle: "Send to Nova", onSend: onSend) }
    }
}
