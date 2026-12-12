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

    /// The chat's automatic width: about 38% of the main area, 320–440, so the canvas always keeps the rest.
    static func chatWidth(total: CGFloat) -> CGFloat {
        max(320, min(440, total * 0.38))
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
                PaneResizeHandle(width: chatWidth, range: range, paneOnLeft: true,
                                 onDrag: { dragWidth = $0 },
                                 onEnd: { app.settings.designChatWidth = Double($0); dragWidth = nil },
                                 onReset: { app.settings.designChatWidth = 0; dragWidth = nil })
            }
            Group {
                if let d = app.openDesign, let session = app.designSession {
                    DesignCanvas(design: d, session: session).id(d.id)
                } else if let s = app.openSystem {
                    SystemCanvas(system: s, session: app.designSession)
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

private struct DesignWelcome: View {
    @EnvironmentObject var app: CodeApp
    var body: some View {
        VStack(spacing: 14) {
            PetView(mood: .ready, size: 110)
            Text("Design with Nova").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("Describe a prototype, deck, one-pager, landing page, wireframe or social post. Nova builds it on a live canvas, checks how it looks, and refines it with you.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 460)
            HStack {
                Button("New design") { app.showNewDesign = true }.buttonStyle(PrimaryButtonStyle(height: 30))
                Button("New design system") { app.showNewSystem = true }.buttonStyle(SecondaryButtonStyle(height: 30))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Suggestions in an empty design or design-system chat.
struct DesignEmptyChat: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.record.purpose == "design-system" ? "Building the design system…" : "What should we design?")
                .font(Typo.title).foregroundStyle(Palette.ink)
            if let kind = session.design?.design.kind {
                ForEach(Self.ideas(kind), id: \.self) { idea in
                    Button { session.send(idea) } label: {
                        Text(idea).font(Typo.body).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 30)
    }

    static func ideas(_ kind: DesignKind) -> [String] {
        switch kind {
        case .slides: return ["A 10-slide pitch deck for a local-first AI coding app", "A quarterly business review: results, wins, risks and next quarter's goals"]
        case .prototype: return ["A mobile onboarding flow with 4 screens and a progress indicator", "A settings screen for a note-taking app with account, sync and appearance tabs"]
        case .onepager: return ["A one-page product brief for a new feature, with problem, solution, metrics and timeline", "A case study one-pager with a customer quote and three key results"]
        case .landing: return ["A landing page for a privacy-focused calendar app", "A launch page for a developer tool with pricing and FAQ"]
        case .wireframe: return ["Wireframe a dashboard for tracking support tickets", "Wireframe a checkout flow: cart, shipping, payment, confirmation"]
        case .social: return ["Three launch announcement posts in a consistent style", "A quote card and a stats card for LinkedIn"]
        case .motion: return ["A 12-second launch video for a privacy-first notes app: hook, three features, logo", "A kinetic-typography quote animation with a calm, elegant feel"]
        }
    }
}

// MARK: Canvas

/// Live view of a design folder's index.html, with the runtime bridge for comments, text edits and tweaks.
@MainActor
final class CanvasModel: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    enum Mode: String { case view, comment, edit }

    let webView: WKWebView
    @Published var errors: [String] = []
    var mode: Mode = .view
    var pins: [DesignComment] = []
    var liveVars: [String: String] = [:]
    /// True once a page has loaded. Script calls before that are skipped (WebKit can crash on them while the
    /// cache is being cleared); the page re-applies mode, pins and tweaks itself when it's ready.
    @Published private(set) var loaded = false
    var onSelect: ((Int, String, String) -> Void)?
    var onText: ((Int, String, String, String, String, Int) -> Void)?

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
        let file = path.hasPrefix("/") ? URL(fileURLWithPath: path) : design.folder.appendingPathComponent(path)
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

    private func js(_ code: String) {
        guard loaded else { return }
        webView.evaluateJavaScript(code, completionHandler: nil)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.loaded = true }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        if message.name == "asteralConsole" {
            if body["level"] as? String == "error", let t = body["text"] as? String { errors.append(t) }
            return
        }
        switch body["type"] as? String {
        case "ready":
            // Re-apply state after every reload.
            setMode(mode)
            showPins(pins)
            for (k, v) in liveVars { setVar(k, v) }
        case "select":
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
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @StateObject private var canvas = CanvasModel()
    @State private var width: CGFloat? = nil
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
    @State private var tweaks: [DesignTweak] = []
    @State private var tweaksDirty = false
    @State private var showHandoff = false
    /// The side panel's width while its edge is being dragged.
    @State private var panelDrag: CGFloat?
    private var panelWidth: CGFloat {
        (panelDrag ?? CGFloat(app.settings.designPanelWidth)).clamped(to: PaneResizeHandle.sidePanelRange)
    }

    enum Panel { case comments, tweaks, tokens }
    @State private var tokenIssues: [TokenLint.Issue] = []
    private var system: DesignSystem? { app.systems.first { $0.id == design.systemID } }

    private func refreshTokens() {
        guard let system, let tokens = DesignTokens.sync(system.folder) else { tokenIssues = []; return }
        tokenIssues = TokenLint.scan(folder: design.folder, tokens: tokens)
    }

    /// Snapshots can open a panel directly.
    static var initialPanel: Panel?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if let note = exportNote { Banner(text: note, kind: .ready, dismiss: { exportNote = nil }).padding(10) }
            if !engine.supportsImages && engine.state == .ready {
                Banner(text: "Vision is off in Asteral, so Nova checks layout by inspection only. Turn on Vision input in Asteral's settings for screenshot reviews.", dismiss: nil)
                    .padding(.horizontal, 10).padding(.top, 8)
            }
            HStack(spacing: 0) {
                ZStack(alignment: .top) {
                    Palette.sidebar
                    CanvasWebView(webView: canvas.webView)
                        .frame(width: width)
                        .frame(maxWidth: .infinity)
                        .background(width == nil ? Color.clear : Palette.surface)
                        .shadow(color: width == nil ? .clear : .black.opacity(0.1), radius: 12)
                        .padding(width == nil ? 0 : 16)
                    if mode != .view {
                        Text(mode == .comment ? "Click an element to comment on it" : "Click text to edit it · ⏎ to save · esc to cancel")
                            .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Palette.lilac)).padding(.top, 10)
                    }
                }
                if let panel {
                    PaneResizeHandle(width: panelWidth, range: PaneResizeHandle.sidePanelRange, paneOnLeft: false,
                                     onDrag: { panelDrag = $0 },
                                     onEnd: { app.settings.designPanelWidth = Double($0); panelDrag = nil },
                                     onReset: { app.settings.designPanelWidth = 280; panelDrag = nil })
                    Group {
                        switch panel {
                        case .comments: commentsPanel
                        case .tweaks: tweaksPanel
                        case .tokens: CanvasTokensPanel(design: design, issues: tokenIssues, session: session)
                        }
                    }
                    .frame(width: panelWidth).background(Palette.surface)
                }
            }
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
        .onAppear {
            if let p = Self.initialPanel { panel = p }
            comments = DesignEditing.loadComments(design)
            tweaks = DesignEditing.loadTweaks(design)
            canvas.pins = comments
            canvas.onSelect = { frame, path, label in
                draft = DesignComment(frame: frame, path: path, label: label, text: "")
                panel = .comments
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
            if let file = session.lastWrite, file.path.hasPrefix(design.folder.path) { canvas.apply(file, design: design) }
            else { reload = Task { try? await Task.sleep(nanoseconds: 250_000_000); if !Task.isCancelled { canvas.load(design) } } }
        }
        .sheet(isPresented: $showHandoff) { HandoffSheet(design: design) }
        .onChange(of: session.running) { _, running in
            // Comments that were sent are resolved once Nova finishes the turn.
            if !running, comments.contains(where: { $0.status == .sent }) { updateComments { c in if c.status == .sent { c.status = .resolved } } }
        }
    }

    // MARK: Toolbar

    /// Three levels so the toolbar always fits the canvas: full, icons only, and a minimal row with a "⋯" menu.
    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: design.kind.symbol).foregroundStyle(Palette.ink2)
            // The title keeps about 120 points; the controls compact before it disappears.
            Text(design.title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                .frame(minWidth: 60, idealWidth: 120, alignment: .leading).layoutPriority(1)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                controls(level: 0)
                controls(level: 1)
                controls(level: 2)
            }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle()).gesture(WindowDragGesture())
    }

    private var lookAndFixPrompt: String {
        if design.kind == .motion {
            return engine.supportsImages ? "Watch the animation (inspect_motion and look_at_motion) and fix anything that's off." : "Inspect the motion and fix the issues it finds."
        }
        return engine.supportsImages ? "Look at the design and fix anything that's off." : "Inspect the design and fix any layout issues."
    }

    @ViewBuilder private func controls(level: Int) -> some View {
        HStack(spacing: level == 0 ? 10 : 8) {
            Picker("", selection: $mode) {
                Image(systemName: "cursorarrow").tag(CanvasModel.Mode.view).help("Interact")
                Image(systemName: "text.bubble").tag(CanvasModel.Mode.comment).help("Comment on elements")
                Image(systemName: "character.cursor.ibeam").tag(CanvasModel.Mode.edit).help("Edit text directly")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: level == 0 ? 120 : 100)
            .onChange(of: mode) { _, m in canvas.setMode(m) }
            panelButton(.comments, "text.bubble", comments.filter { $0.status == .open }.count)
            panelButton(.tweaks, "slider.horizontal.3", tweaks.count)
            if system?.structuredTokens != nil { panelButton(.tokens, "swatchpalette", tokenIssues.count) }
            if level < 2 {
                if design.kind.isScrollingPage {
                    if level == 0 {
                        Picker("", selection: $width) {
                            Text("Fit").tag(CGFloat?.none)
                            Image(systemName: "desktopcomputer").tag(CGFloat?.some(1440))
                            Image(systemName: "ipad").tag(CGFloat?.some(834))
                            Image(systemName: "iphone").tag(CGFloat?.some(390))
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                    } else {
                        Menu { widthItems } label: { Image(systemName: widthSymbol) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                            .help("Preview width")
                    }
                }
                Button { canvas.load(design) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Reload")
                if !design.kind.isScrollingPage {
                    Button { Presenter.present(design) } label: { Image(systemName: "play.rectangle") }.buttonStyle(SecondaryButtonStyle(height: 28)).help("Present")
                }
                Button { session.send(lookAndFixPrompt) } label: {
                    if level == 0 { Label("Look & fix", systemImage: "eye") } else { Image(systemName: "eye") }
                }
                .buttonStyle(SecondaryButtonStyle(height: 28)).fixedSize().disabled(session.running || engine.state != .ready)
                .help(engine.supportsImages ? "Look & fix: Nova renders the design, looks at it and fixes what's off" : "Look & fix (turn on Vision input in Asteral so Nova can see screenshots)")
                Menu { exportItems } label: {
                    if level == 0 { Label(exporting ? (exportProgress ?? "Exporting…") : "Export", systemImage: "square.and.arrow.up") } else { Image(systemName: "square.and.arrow.up") }
                }
                .menuStyle(.button).buttonStyle(PrimaryButtonStyle(height: 28)).fixedSize().disabled(exporting).help("Export")
            } else {
                Menu {
                    if design.kind.isScrollingPage { Section("Preview width") { widthItems } }
                    Button("Reload") { canvas.load(design) }
                    if !design.kind.isScrollingPage { Button("Present") { Presenter.present(design) } }
                    Button("Look & fix") { session.send(lookAndFixPrompt) }.disabled(session.running || engine.state != .ready)
                    Divider()
                    Menu("Export") { exportItems }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                    .help("More")
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var widthItems: some View {
        Button("Fit") { width = nil }
        Button("Desktop (1440)") { width = 1440 }
        Button("Tablet (834)") { width = 834 }
        Button("Phone (390)") { width = 390 }
    }

    private var widthSymbol: String {
        switch width { case 1440?: return "desktopcomputer"; case 834?: return "ipad"; case 390?: return "iphone"; default: return "arrow.left.and.right" }
    }

    @ViewBuilder private var exportItems: some View {
        Button("Build in code…") { showHandoff = true }
        Divider()
        if design.kind == .motion {
            Section("Video") {
                ForEach(MotionExport.Codec.allCases) { c in Button(c.title + "…") { exportVideo(c) } }
                Toggle("Motion blur (about 5× slower)", isOn: $motionBlur)
            }
            Divider()
            Button("Save as motion reference") {
                exportNote = MotionLibrary.save(design) != nil
                    ? "Saved to your motion library. Nova uses saved pieces as a reference for timing and motion language."
                    : "Nothing to save yet."
            }
            Divider()
            Button("Poster frame (PNG)…") { export(.png) }
        } else {
        Button("PDF…") { export(.pdf) }
        if design.kind.frameSelector != nil { Button("PowerPoint (.pptx)…") { export(.pptx) } }
        Button("PNG images…") { export(.png) }
        }
        Button("Standalone HTML…") { export(.html) }
        Button("ZIP of the folder…") { export(.zip) }
        Divider()
        Button("Open in browser") { NSWorkspace.shared.open(design.entry) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([design.entry]) }
    }

    private func panelButton(_ p: Panel, _ symbol: String, _ count: Int) -> some View {
        Button { panel = panel == p ? nil : p } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                if count > 0 { Text("\(count)").font(Typo.caption.weight(.semibold)).monospacedDigit() }
            }
            .foregroundStyle(panel == p ? Palette.onPastel : Palette.ink2)
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(panel == p ? Palette.lilac : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.hairline))
        }
        .buttonStyle(.plain).help(p == .comments ? "Comments" : p == .tweaks ? "Tweaks" : "Tokens: values that bypass the design system")
    }

    // MARK: Comments

    private var commentsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Comments").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                let open = comments.filter { $0.status == .open }
                if !open.isEmpty {
                    Button("Send \(open.count)") { send(open) }.buttonStyle(PrimaryButtonStyle(height: 24)).disabled(session.running)
                }
            }
            .padding(14)
            Divider().overlay(Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let d = draft { draftCard(d) }
                    if comments.isEmpty && draft == nil {
                        Text("Switch to comment mode (the speech bubble above), click any element and describe the change. Collect several, then send them to Nova together.")
                            .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(comments.enumerated()), id: \.element.id) { i, c in commentRow(i + 1, c) }
                }
                .padding(14)
            }
        }
    }

    private func draftCard(_ d: DesignComment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(d.label).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
            TextField("What should change?", text: Binding(get: { draft?.text ?? "" }, set: { draft?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body).lineLimit(2...6).padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.canvas))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.lilacStrong))
                .onSubmit { addDraft(send: false) }
            Toggle("Apply to all similar elements", isOn: Binding(get: { draft?.everywhere ?? false }, set: { draft?.everywhere = $0 }))
                .toggleStyle(.checkbox).font(Typo.caption)
            HStack {
                Button("Cancel") { draft = nil }.buttonStyle(PlainLinkStyle())
                Spacer()
                Button("Add") { addDraft(send: false) }.buttonStyle(SecondaryButtonStyle(height: 24))
                Button("Send now") { addDraft(send: true) }.buttonStyle(PrimaryButtonStyle(height: 24)).disabled(session.running)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.selection.opacity(0.5)))
    }

    private func commentRow(_ n: Int, _ c: DesignComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20)
                .background(Circle().fill(c.status == .open ? Palette.lilac : c.status == .sent ? Palette.aqua : Palette.sidebar))
                .foregroundStyle(Palette.onPastel)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.text).font(Typo.body).foregroundStyle(c.status == .resolved ? Palette.ink3 : Palette.ink)
                    .strikethrough(c.status == .resolved, color: Palette.ink3).fixedSize(horizontal: false, vertical: true)
                Text(c.label + (c.everywhere ? " · everywhere" : "")).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                Text(c.status == .open ? "Not sent" : c.status == .sent ? "With Nova" : "Done").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 0)
            Menu {
                if c.status == .open { Button("Send to Nova") { send([c]) }.disabled(session.running) }
                if c.status != .resolved { Button("Mark done") { updateComments { if $0.id == c.id { $0.status = .resolved } } } }
                Button("Delete", role: .destructive) { comments.removeAll { $0.id == c.id }; persistComments() }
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

    private var tweaksPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tweaks").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                if tweaksDirty {
                    Button("Revert") { tweaks = DesignEditing.loadTweaks(design); tweaksDirty = false; canvas.liveVars = [:]; canvas.load(design) }
                        .buttonStyle(PlainLinkStyle())
                    Button("Save") { saveTweaks() }.buttonStyle(PrimaryButtonStyle(height: 24))
                }
            }
            .padding(14)
            Divider().overlay(Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tweaks.isEmpty {
                        Text("No tweak controls yet. Nova adds sliders for a design's key parameters, like accent color, type size and spacing.")
                            .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                        Button("Ask Nova for tweaks") {
                            session.send("Add tweak controls in tweaks.json for this design's key parameters (3–8: colors, type sizes, spacing, radius, layout variants) and use them in styles.css.")
                        }
                        .buttonStyle(SecondaryButtonStyle(height: 26)).disabled(session.running || engine.state != .ready)
                    }
                    ForEach(tweaks.indices, id: \.self) { i in tweakControl(i) }
                }
                .padding(14)
            }
        }
    }

    @ViewBuilder private func tweakControl(_ i: Int) -> some View {
        let t = tweaks[i]
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(t.title).font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Text(t.cssValue).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3)
            }
            switch t.type {
            case "color":
                ColorPicker("", selection: Binding(get: { Color(hexString: tweaks[i].value) ?? .gray },
                                                   set: { setTweak(i, $0.hexString) }), supportsOpacity: false)
                    .labelsHidden()
            case "select":
                Picker("", selection: Binding(get: { tweaks[i].value }, set: { setTweak(i, $0) })) {
                    ForEach(t.options ?? [], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            default:
                Slider(value: Binding(get: { tweaks[i].number }, set: { v in
                    let step = tweaks[i].step ?? 1
                    let rounded = (v / step).rounded() * step
                    setTweak(i, step < 1 ? String(format: "%.2f", rounded) : String(Int(rounded)))
                }), in: (t.min ?? 0)...(max(t.max ?? 100, (t.min ?? 0) + 1)))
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

    private enum Format { case pdf, pptx, png, html, zip }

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
        panel.nameFieldStringValue = base + (f == .pdf ? ".pdf" : f == .html ? ".html" : f == .pptx ? ".pptx" : ".zip")
        panel.allowedContentTypes = [f == .pdf ? .pdf : f == .html ? .html : f == .pptx ? (UTType(filenameExtension: "pptx") ?? .data) : .zip]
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
            case .png: break
            }
            exporting = false
            exportNote = ok ? "Exported to \(url.path)." : "The export failed."
        }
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

/// Shows a design system's style guide, refreshing while the builder writes it.
private struct SystemCanvas: View {
    let system: DesignSystem
    let session: AgentSession?
    @EnvironmentObject var app: CodeApp
    @StateObject private var canvas = CanvasModel()
    @State private var editorDrag: CGFloat?
    private var editorWidth: CGFloat {
        (editorDrag ?? CGFloat(app.settings.designPanelWidth)).clamped(to: PaneResizeHandle.sidePanelRange)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "swatchpalette").foregroundStyle(Palette.ink2)
                Text(system.name).font(Typo.title).foregroundStyle(Palette.ink)
                StatusPill(text: system.builtIn ? "Built in" : "Design system", kind: .neutral)
                Spacer()
                Button("Show files") { NSWorkspace.shared.activateFileViewerSelecting([system.folder.appendingPathComponent("system.md")]) }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
            }
            .padding(.horizontal, 16).frame(height: 52)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            .contentShape(Rectangle()).gesture(WindowDragGesture())
            if FileManager.default.fileExists(atPath: system.preview.path) {
                HStack(spacing: 0) {
                    CanvasWebView(webView: canvas.webView)
                    if system.structuredTokens != nil {
                        PaneResizeHandle(width: editorWidth, range: PaneResizeHandle.sidePanelRange, paneOnLeft: false,
                                         onDrag: { editorDrag = $0 },
                                         onEnd: { app.settings.designPanelWidth = Double($0); editorDrag = nil },
                                         onReset: { app.settings.designPanelWidth = 280; editorDrag = nil })
                        SystemTokenEditor(system: system).frame(width: editorWidth).background(Palette.surface)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Nova is reading the source and writing the system…").font(Typo.body).foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: load)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            if session?.running == true { load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .asteralTokensChanged)) { note in
            if note.object as? String == system.id { canvas.refreshStylesheets() }
        }
    }

    private func load() {
        DesignTokens.sync(system.folder) // the builder writes tokens.json; tokens.css follows it
        guard FileManager.default.fileExists(atPath: system.preview.path) else { return }
        canvas.webView.loadFileURL(system.preview, allowingReadAccessTo: system.folder)
    }
}

// MARK: Present

/// Presents a design full screen. Leaving full screen in any way (Escape, the green button, Mission Control) ends
/// the presentation and closes its window, so no half-closed window is left behind.
@MainActor
enum Presenter {
    private static var window: NSWindow?
    private static var handler: PresentHandler?
    private static var delegate: WindowWatcher?
    private static var closing = false

    static func present(_ design: DesignProject) {
        if window != nil { finish() }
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
        closing = false
        window = w
        w.makeKeyAndOrderFront(nil)
        web.loadFileURL(URL(string: design.entry.absoluteString + "#present")!, allowingReadAccessTo: design.folder)
        w.toggleFullScreen(nil)
    }

    /// Ends the presentation: leaves full screen first (the window closes when that finishes), or closes now.
    static func close() {
        guard let w = window, !closing else { return }
        closing = true
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) } else { finish() }
    }

    fileprivate static func finish() {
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
            MainActor.assumeIsolated { Presenter.close() }
        }
    }
}

// MARK: Sheets

struct NewDesignSheet: View {
    @EnvironmentObject var app: CodeApp
    @Environment(\.dismiss) private var dismiss
    @State private var kind: DesignKind = .prototype
    @State private var systemID = "builtin-nebula"
    @State private var title = ""
    @State private var prompt = ""
    @State private var files: [URL] = []
    @State private var site = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New design").font(Typo.title).foregroundStyle(Palette.ink)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(DesignKind.allCases) { k in
                    Button { kind = k } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: k.symbol).font(.system(size: 18)).foregroundStyle(kind == k ? Palette.onPastel : Palette.ink2)
                            Text(k.title).font(Typo.label).foregroundStyle(kind == k ? Palette.onPastel : Palette.ink)
                            Text(k.blurb).font(Typo.caption).foregroundStyle(kind == k ? Palette.onPastel.opacity(0.8) : Palette.ink3).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(kind == k ? Palette.lilac : Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(kind == k ? Palette.lilacStrong : Palette.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                TextField("Title (optional)", text: $title).textFieldStyle(.roundedBorder)
                Picker("Design system", selection: $systemID) {
                    ForEach(app.systems) { Text($0.name).tag($0.id) }
                }
                .frame(width: 260)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Describe it").font(Typo.label).foregroundStyle(Palette.ink)
                TextEditor(text: $prompt)
                    .font(Typo.body).scrollContentBackground(.hidden).padding(8).frame(height: 120)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
                Text("Who it's for, what it must achieve, the content you have. Nova fills in the rest and asks if something important is missing.")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            HStack(spacing: 10) {
                Button {
                    let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = DesignInputs.allowedTypes
                    if p.runModal() == .OK { files += p.urls }
                } label: { Label("Attach files…", systemImage: "paperclip") }
                    .buttonStyle(SecondaryButtonStyle(height: 26)).fixedSize()
                    .help("Mockups, screenshots, logos, Word, PowerPoint, Excel, PDF or text")
                TextField("Website to match (optional), e.g. linear.app", text: $site).textFieldStyle(.roundedBorder)
            }
            if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(files, id: \.self) { url in
                            HStack(spacing: 4) {
                                Text(url.lastPathComponent).font(Typo.caption).lineLimit(1)
                                Button { files.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                            }
                            .foregroundStyle(Palette.ink2).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Palette.surface)).overlay(Capsule().strokeBorder(Palette.hairline))
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28)).keyboardShortcut(.cancelAction)
                Button("Create") {
                    guard let system = app.systems.first(where: { $0.id == systemID }) ?? app.systems.first else { return }
                    app.newDesign(title: title, kind: kind, system: system, prompt: prompt, files: files, site: site)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 640)
        .background(Palette.canvas)
        .onAppear { if app.systems.isEmpty { app.systems = DesignStore.loadSystems() } }
    }
}

struct NewSystemSheet: View {
    @EnvironmentObject var app: CodeApp
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var source: URL?
    @State private var notes = ""
    @State private var site = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New design system").font(Typo.title).foregroundStyle(Palette.ink)
            TextField("Name, e.g. Acme product", text: $name).textFieldStyle(.roundedBorder)
            HStack {
                Image(systemName: "folder").foregroundStyle(Palette.ink2)
                Text(source?.path ?? "No source: Nova designs a system from your notes")
                    .font(Typo.caption).foregroundStyle(source == nil ? Palette.ink3 : Palette.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(source == nil ? "Choose codebase…" : "Change…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
                    p.directoryURL = app.project
                    if p.runModal() == .OK { source = p.url }
                }
                .buttonStyle(SecondaryButtonStyle(height: 26))
                if source != nil { Button("Clear") { source = nil }.buttonStyle(PlainLinkStyle()) }
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
            HStack {
                Image(systemName: "globe").foregroundStyle(Palette.ink2)
                TextField("Website to take the look from (optional), e.g. vercel.com", text: $site).textFieldStyle(.plain).font(Typo.body)
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(Typo.label).foregroundStyle(Palette.ink)
                TextEditor(text: $notes)
                    .font(Typo.body).scrollContentBackground(.hidden).padding(8).frame(height: 90)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
                Text("Brand personality, colors or fonts to use, things to avoid. With a codebase, Nova reads its theme, tokens and components and only reads, never changes it. With a website, Asteral measures its real colors, fonts and components.")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28)).keyboardShortcut(.cancelAction)
                Button("Build system") {
                    let host = SiteCapture.normalize(site)?.host?.replacingOccurrences(of: "www.", with: "")
                    app.newSystem(name: name.isEmpty ? (source?.lastPathComponent ?? host ?? "My system") : name, source: source, notes: notes,
                                  site: site.trimmingCharacters(in: .whitespaces).isEmpty ? nil : site)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(Palette.canvas)
        .onAppear { source = app.project }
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
