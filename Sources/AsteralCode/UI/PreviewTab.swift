import AppKit
import AsteralBrand
import SwiftUI
import WebKit

/// The web preview's state: address, navigation and the page's console errors.
@MainActor
final class PreviewModel: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    struct ConsoleLine: Identifiable, Equatable {
        let id = UUID()
        let level: String
        let text: String
    }

    @Published var address = ""
    @Published var loading = false
    @Published var title = ""
    @Published var console: [ConsoleLine] = []
    @Published var loadError: String?
    /// Page zoom; with `fitWidth` it shrinks fixed-width pages until they fit the pane.
    @Published var zoom: Double = 1
    @Published var fitWidth = true
    /// Phone-width view with an iPhone user agent, for responsive layouts.
    @Published var mobile = false
    private(set) var webView: WKWebView!
    /// Annotate mode: mark up the page and send it to Nova.
    let annotator = PageAnnotator()
    private var fitTask: Task<Void, Never>?

    /// A current Safari identity: WebKit's bare default makes some sites (Google, for one) serve old fixed-width pages.
    static let desktopAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    static let mobileAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"

    /// Forwards console.error / warn and uncaught errors from the page.
    static let consoleHook = """
    (function() {
      const send = (level, args) => { try { window.webkit.messageHandlers.asteralConsole.postMessage({level, text: Array.from(args).map(a => {
        try { return typeof a === 'string' ? a : (a && a.stack) || JSON.stringify(a) } catch (e) { return String(a) } }).join(' ')}) } catch (e) {} };
      for (const level of ['error', 'warn']) { const orig = console[level]; console[level] = function() { send(level, arguments); return orig.apply(console, arguments) } }
      window.addEventListener('error', e => send('error', [e.message + (e.filename ? ' (' + e.filename + ':' + e.lineno + ')' : '')]));
      window.addEventListener('unhandledrejection', e => send('error', ['Unhandled promise rejection: ' + (e.reason && (e.reason.stack || e.reason.message) || e.reason)]));
    })();
    """

    /// The Preview tab's model (preview_screenshot defaults to its page).
    static weak var shared: PreviewModel?

    /// Finished (or failed) page loads so far; the agent's browser waits on it.
    private(set) var finishedLoads = 0

    /// `registerShared`: the Code Preview's model (preview_screenshot's default page). A Cowork task's own browser isn't.
    init(registerShared: Bool = true) {
        super.init()
        if registerShared { PreviewModel.shared = self }
        let config = WKWebViewConfiguration()
        // No cookies, caches or local storage written to disk.
        config.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.consoleHook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.add(WeakHandler(self), name: "asteralConsole")
        config.userContentController = controller
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: .zero, configuration: config)
        annotator.attach(to: controller, webView: webView)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.customUserAgent = Self.desktopAgent
        webView.setValue(false, forKey: "drawsBackground")
    }

    func setMobile(_ on: Bool) {
        mobile = on
        webView.customUserAgent = on ? Self.mobileAgent : Self.desktopAgent
        if webView.url != nil { reload() }
    }

    func setZoom(_ z: Double?) {
        if let z { fitWidth = false; zoom = z; webView.pageZoom = z } else { fitWidth = true; fitSoon() }
    }

    /// Shrinks a page that is wider than the pane (fixed min-width sites) so it fits without sideways scrolling.
    func fitSoon(delay: Double = 0.25) {
        guard fitWidth else { return }
        fitTask?.cancel()
        fitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.webView.url != nil else { return }
            if self.webView.pageZoom != 1 { self.webView.pageZoom = 1; try? await Task.sleep(nanoseconds: 150_000_000) }
            let m = try? await self.webView.evaluateJavaScript("[document.documentElement.scrollWidth, window.innerWidth]") as? [Double]
            guard !Task.isCancelled, let m, m.count == 2, m[1] > 0 else { return }
            let z = m[0] > m[1] + 2 ? max(0.4, m[1] / m[0]) : 1
            self.webView.pageZoom = z
            self.zoom = z
        }
    }

    /// What the address bar should load: the address itself when the text looks like one, otherwise a Google
    /// search for it (like a browser's address bar).
    nonisolated static func destination(for text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        func search() -> URL? {
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let q = s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
            return URL(string: "https://www.google.com/search?q=" + q)
        }
        // Words with spaces are a search, unless it's clearly an address with a scheme.
        let lower = s.lowercased()
        if let r = lower.range(of: "://"), !s.contains(" "),
           lower[..<r.lowerBound].allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }), !r.isEmpty {
            return URL(string: s) ?? search()
        }
        if lower.hasPrefix("about:") || lower.hasPrefix("data:") { return URL(string: s) ?? search() }
        guard !s.contains(where: \.isWhitespace) else { return search() }
        // The host part: before any path, query or fragment, without user info and port.
        var host = String(lower.prefix { !"/?#".contains($0) })
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        let local = host.hasPrefix("[") || host == "localhost" || host.hasPrefix("localhost:") || host.hasSuffix(".localhost")
            || host.split(separator: ":").first.map { $0.hasSuffix(".localhost") } == true
        if host.hasPrefix("["), host.contains("]") { return URL(string: "http://" + s) ?? search() }
        let name = String(host.split(separator: ":", maxSplits: 1).first ?? "")
        let port = host.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init)
        if let port, port.isEmpty || !port.allSatisfy(\.isNumber) { return search() }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let ipv4 = labels.count == 4 && labels.allSatisfy { !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isNumber) && (Int($0) ?? 256) <= 255 }
        if local || ipv4 { return URL(string: "http://" + s) ?? search() }
        // A domain: two or more labels of letters, digits and hyphens, ending in a top-level domain of letters.
        let validLabels = labels.count >= 2 && labels.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
        if validLabels, let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) {
            return URL(string: "https://" + s) ?? search()
        }
        // A bare name with a port (myapp:3000) is a local dev server.
        if port != nil, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) { return URL(string: "http://" + s) ?? search() }
        return search()
    }

    func open(_ text: String) {
        guard let url = Self.destination(for: text) else { return }
        let s = url.absoluteString
        address = s
        console.removeAll()
        loadError = nil
        if url.isFileURL { webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) } else { webView.load(URLRequest(url: url)) }
    }

    func reload() { console.removeAll(); loadError = nil; webView.reload() }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        console.append(ConsoleLine(level: body["level"] as? String ?? "error", text: String((body["text"] as? String ?? "").prefix(2000))))
        if console.count > 200 { console.removeFirst(console.count - 200) }
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.loading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.loading = false
            self.finishedLoads += 1
            self.title = webView.title ?? ""
            if let u = webView.url?.absoluteString { self.address = u }
            self.annotator.pageDidLoad()
            self.fitSoon(delay: 0.3)
            self.fitSoon(delay: 1.2) // late layout (web fonts, lazy content)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.loading = false; self.loadError = message; self.finishedLoads += 1 }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.loading = false; self.loadError = message; self.finishedLoads += 1 }
    }
}

/// WKUserContentController retains its handlers; this breaks the cycle.
final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { target?.userContentController(c, didReceive: m) }
}

struct PreviewTab: View {
    @ObservedObject var session: AgentSession
    @ObservedObject var model: PreviewModel
    @ObservedObject var jobs: JobManager
    @ObservedObject var annotator: PageAnnotator
    @EnvironmentObject var engine: EngineConnection
    @State private var showConsole = true

    init(session: AgentSession, model: PreviewModel) {
        self.session = session
        self.model = model
        self.jobs = session.jobs
        self.annotator = model.annotator
    }

    /// Local addresses that background jobs printed (Vite, Next, Rails, Django…).
    private var detected: [String] {
        var seen: [String] = []
        let re = try! NSRegularExpression(pattern: #"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\])(?::\d+)?[^\s\"'\x1b]*"#)
        for job in jobs.jobs where job.running {
            let log = job.log as NSString
            for m in re.matches(in: job.log, range: NSRange(location: 0, length: log.length)) {
                let u = log.substring(with: m.range).replacingOccurrences(of: "0.0.0.0", with: "localhost")
                if !seen.contains(u) { seen.append(u) }
            }
        }
        return seen
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain).foregroundStyle(Palette.ink2)
                Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain).foregroundStyle(Palette.ink2)
                Button { if model.loading { model.webView.stopLoading() } else { model.reload() } } label: { Image(systemName: model.loading ? "xmark" : "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2)
                TextField("Search Google or enter an address", text: $model.address)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Palette.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.hairline))
                    .onSubmit { model.open(model.address) }
                Menu {
                    Button { model.setZoom(nil) } label: { Label("Fit to width", systemImage: model.fitWidth ? "checkmark" : "") }
                    Divider()
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5], id: \.self) { z in
                        Button { model.setZoom(z) } label: { Label("\(Int(z * 100))%", systemImage: !model.fitWidth && abs(model.zoom - z) < 0.01 ? "checkmark" : "") }
                    }
                    Divider()
                    Button { model.setMobile(!model.mobile) } label: { Label("Phone width", systemImage: model.mobile ? "checkmark" : "") }
                } label: { Text("\(Int((model.zoom * 100).rounded()))%").font(.system(size: 11, weight: .medium)).monospacedDigit() }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                    .help("Zoom and phone width")
                Button { annotator.toggle() } label: {
                    Image(systemName: "pencil.and.scribble")
                        .foregroundStyle(annotator.active ? Palette.lilacStrong : Palette.ink2)
                }
                .buttonStyle(.plain).disabled(model.webView.url == nil)
                .help("Annotate: select elements, measure, draw and add notes, then send them to Nova")
                Button { if let u = model.webView.url { NSWorkspace.shared.open(u) } } label: { Image(systemName: "safari") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Open in your browser")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if !detected.isEmpty && model.webView.url == nil {
                HStack(spacing: 6) {
                    Text("Running:").font(Typo.caption).foregroundStyle(Palette.ink3)
                    ForEach(detected.prefix(3), id: \.self) { u in
                        Button(u) { model.open(u) }.buttonStyle(SecondaryButtonStyle(height: 22))
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider().overlay(Palette.hairline)
            ZStack {
                Palette.sidebar
                GeometryReader { geo in
                    PreviewWebView(webView: model.webView)
                        .frame(width: model.mobile ? min(390, geo.size.width) : geo.size.width, height: geo.size.height)
                        .frame(maxWidth: .infinity)
                        .onChange(of: geo.size.width) { _, _ in model.fitSoon() }
                }
                if annotator.active { VStack { Spacer(); AnnotateBar(annotator: annotator, onSend: sendAnnotations) } }
                if model.webView.url == nil && model.loadError == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "globe").font(.system(size: 26)).foregroundStyle(Palette.lilacStrong)
                        Text("Preview your app").font(Typo.title).foregroundStyle(Palette.ink)
                        Text("Enter a local address, or start a dev server (ask the agent to run it in the background) and pick it above.")
                            .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 300)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.surface)
                }
                if let e = model.loadError {
                    VStack(spacing: 8) {
                        Text("Couldn't load the page").font(Typo.title).foregroundStyle(Palette.ink)
                        Text(e).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 320)
                        Button("Try again") { model.open(model.address) }.buttonStyle(SecondaryButtonStyle(height: 24))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.surface)
                }
            }
            consoleBar
        }
    }

    private var consoleBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { showConsole.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showConsole ? "chevron.down" : "chevron.up").font(.system(size: 9))
                        Text("Console").font(Typo.caption.weight(.medium))
                        if !model.console.isEmpty {
                            Text("\(model.console.count)").font(Typo.caption.weight(.semibold)).padding(.horizontal, 5)
                                .background(Capsule().fill(Palette.rose)).foregroundStyle(Palette.roseInk)
                        }
                    }
                    .foregroundStyle(Palette.ink2)
                }
                .buttonStyle(.plain)
                Spacer()
                if !model.console.isEmpty {
                    Button("Clear") { model.console.removeAll() }.buttonStyle(PlainLinkStyle())
                    Button("Send to agent") { sendToAgent() }.buttonStyle(SecondaryButtonStyle(height: 22)).disabled(session.running)
                }
            }
            .padding(.horizontal, 12).frame(height: 30)
            if showConsole && !model.console.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.console) { line in
                            Text(line.text).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(line.level == "error" ? Palette.roseInk : Palette.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 8)
                }
                .frame(maxHeight: 130)
            }
        }
        .background(Palette.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// The marked-up page goes into the chat box (screenshot attached when the model can see images); the user adds
    /// what to do and sends it.
    private func sendAnnotations() {
        let page = model.address
        Task {
            guard let r = await annotator.collect(page: page) else { return }
            if let img = r.image, engine.supportsImages { session.attachments.append(img) }
            session.draft = r.text + session.draft
        }
    }

    private func sendToAgent() {
        let lines = model.console.suffix(30).map { "[\($0.level)] \($0.text)" }.joined(separator: "\n")
        session.send("The page at \(model.address) shows these console errors. Find and fix the cause:\n```\n\(lines)\n```")
    }
}

struct PreviewWebView: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
