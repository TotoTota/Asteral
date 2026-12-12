import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// A Duo agent's computer: a small screen with the time and date, a dock with Files, Browser and Terminal, and
/// "Take control", which only works while the agent isn't using it. While the agent works, the screen shows what
/// it's doing (its commands, the pages it reads, the files it touches).
struct DuoComputerPanel: View {
    let agent: DuoAgent
    @ObservedObject var session: AgentSession
    @ObservedObject var duo: DuoModel
    /// The main stage beside the chat (as in OpenAI's dots): the screen framed on the agent's colour, the control pill
    /// under it. Otherwise a side panel.
    var stage = false
    @EnvironmentObject var app: CodeApp
    enum App: String { case files, browser, terminal }
    @State private var open: App? = .files
    @StateObject private var browser = DuoBrowserModel()

    private var controlled: Bool { duo.controlled == agent.id }

    var body: some View {
        if stage { stageBody } else { panelBody }
    }

    /// The screen centred on a backdrop in the agent's colour, with a window title, and under it "Kitty has control ·
    /// Take over" (or "You have control · Give back").
    private var stageBody: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 18)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach([Palette.rose, Palette.butter, Palette.aqua], id: \.self) { c in Circle().fill(c).frame(width: 9, height: 9) }
                    Spacer()
                    Label("\(agent.name)'s computer", systemImage: "desktopcomputer").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ink2)
                    Spacer()
                    Color.clear.frame(width: 39, height: 9)
                }
                .padding(.horizontal, 12).frame(height: 30)
                .background(Palette.surface)
                screen
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: Palette.onPastel.opacity(0.18), radius: 24, y: 10)
            .aspectRatio(16 / 11, contentMode: .fit)
            .padding(.horizontal, 32)
            controlPill
            Spacer(minLength: 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [agent.character.tint.opacity(0.55), agent.character.tint.opacity(0.28)],
                                   startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .top) { Color.clear.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .onChange(of: session.running) { _, running in if running && controlled { duo.controlled = nil } }
    }

    /// "Kitty has control · Take over", as in dots.
    private var controlPill: some View {
        HStack(spacing: 10) {
            DuoAvatar(character: agent.character, mood: app.duoMood(agent), size: 20)
            Text(controlled ? "You have control" : session.running ? "\(agent.name) has control" : "\(agent.name) is idle")
                .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
            if controlled {
                Button("Give back") { duo.controlled = nil }
                    .buttonStyle(.plain).font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.surface)
                    .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(Palette.ink))
            } else {
                Button("Take over") { duo.controlled = agent.id; if open == nil { open = .files } }
                    .buttonStyle(.plain).font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.surface)
                    .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(session.running ? Palette.ink3 : Palette.ink))
                    .disabled(session.running)
                    .help(session.running ? "You can take over when \(agent.name) isn't using its computer" : "Use \(agent.name)'s computer yourself")
            }
        }
        .padding(.leading, 6).padding(.trailing, 6).frame(height: 32)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }

    private var panelBody: some View {
        VStack(spacing: 0) {
            HStack {
                Label("\(agent.name)'s computer", systemImage: "desktopcomputer").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                if controlled {
                    StatusPill(text: "You have control", kind: .ready)
                } else if session.running {
                    StatusPill(text: "\(agent.name) is using it", kind: .busy)
                } else {
                    StatusPill(text: "Idle", kind: .neutral)
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }

            screen.padding(14)

            HStack(spacing: 10) {
                if controlled {
                    Button { duo.controlled = nil } label: { Label("Give back control", systemImage: "hand.raised.slash") }
                        .buttonStyle(SecondaryButtonStyle(height: 30))
                } else {
                    Button { duo.controlled = agent.id; if open == nil { open = .files } } label: { Label("Take control", systemImage: "hand.raised") }
                        .buttonStyle(PrimaryButtonStyle(height: 30))
                        .disabled(session.running)
                        .help(session.running ? "You can take control when \(agent.name) isn't working with the computer" : "Use \(agent.name)'s computer yourself")
                }
            }
            .padding(.bottom, 10)
            Text(controlled ? "\(agent.name) won't start to-dos while you have control. Messages you send give it back."
                 : "Everything \(agent.name) has stays in this computer, inside Asteral's folder.")
                .font(Typo.caption).foregroundStyle(Palette.ink3).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.bottom, 14)
        }
        // Sending a message hands the computer back.
        .onChange(of: session.running) { _, running in if running && controlled { duo.controlled = nil } }
    }

    // MARK: Screen

    private var screen: some View {
        VStack(spacing: 0) {
            menuBar
            ZStack {
                LinearGradient(colors: [agent.character.tint.opacity(0.85), Palette.lilac.opacity(0.55), Palette.aqua.opacity(0.5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if session.running && !controlled {
                    DuoActivityView(agent: agent, session: session).padding(14)
                } else if let open {
                    window(open).padding(14)
                        .allowsHitTesting(controlled)
                        .overlay {
                            if !controlled {
                                Text("Take control to use it").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
                                    .padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Palette.surface.opacity(0.9)))
                            }
                        }
                } else {
                    DuoAvatar(character: agent.character, mood: app.duoMood(agent), size: 90)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { dock.padding(.bottom, 14) }
        }
        .clipShape(RoundedRectangle(cornerRadius: stage ? 0 : 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(stage ? .clear : Palette.hairline))
        .shadow(color: .black.opacity(stage ? 0 : 0.08), radius: 10, y: 4)
    }

    private var menuBar: some View {
        TimelineView(.everyMinute) { tl in
            HStack {
                Text(tl.date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                Spacer()
                Text(tl.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
            }
            .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 12).frame(height: 24)
            .background(Palette.surface.opacity(0.85))
        }
    }

    private var dock: some View {
        HStack(spacing: 8) {
            dockIcon(.files, "folder.fill", "Files")
            dockIcon(.browser, "safari", "Browser")
            dockIcon(.terminal, "apple.terminal", "Terminal")
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 5)
        .background(Capsule().fill(Palette.surface.opacity(0.92)))
        .overlay(Capsule().strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }

    private func dockIcon(_ a: App, _ symbol: String, _ title: String) -> some View {
        Button { open = open == a ? nil : a } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.ink)
                    .frame(width: 34, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(open == a ? Palette.lilac : Palette.selection.opacity(0.6)))
                Circle().fill(open == a ? Palette.ink2 : .clear).frame(width: 4, height: 4)
            }
        }
        .buttonStyle(.plain)
        .disabled(!controlled)
        .help(controlled ? title : "\(title): take control to use it")
    }

    @ViewBuilder private func window(_ a: App) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach([Palette.rose, Palette.butter, Palette.aqua], id: \.self) { c in Circle().fill(c).frame(width: 9, height: 9) }
                Spacer()
                Text(a == .files ? "Files" : a == .browser ? "Browser" : "Terminal").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.ink2)
                Spacer()
                Color.clear.frame(width: 39, height: 9)
            }
            .padding(.horizontal, 10).frame(height: 24)
            .background(Palette.sidebar)
            Group {
                switch a {
                case .files: DuoFilesApp(root: agent.computer, name: agent.name)
                case .browser: DuoBrowserApp(model: browser)
                case .terminal:
                    TerminalView(project: agent.computer, home: agent.computer).id(agent.id)
                        .padding(6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .padding(.bottom, 68) // clear of the dock, with room to breathe
    }
}

// MARK: The agent at work

/// What the agent is doing right now, drawn as the app it would be using.
private struct DuoActivityView: View {
    let agent: DuoAgent
    @ObservedObject var session: AgentSession

    var body: some View {
        let tools = session.record.items.filter { $0.kind == .tool }.suffix(6)
        let last = tools.last
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon(last?.toolName)).font(.system(size: 11)).foregroundStyle(Palette.ink2)
                Text(app(last?.toolName)).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.ink2)
                Spacer()
                ProgressView().controlSize(.mini)
            }
            .padding(.horizontal, 10).frame(height: 24).background(Palette.sidebar)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if tools.isEmpty {
                        Text("\(agent.name) is thinking…").font(Typo.mono).foregroundStyle(Palette.ink2)
                    }
                    ForEach(Array(tools)) { t in line(t) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .background(Palette.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 6) {
                DuoAvatar(character: agent.character, mood: .working, size: 26)
                Text("\(agent.name) is working").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
            }
            .padding(.leading, 4).padding(.trailing, 10).frame(height: 32)
            .background(Capsule().fill(agent.character.tint))
            .padding(10).padding(.bottom, 40)
        }
    }

    @ViewBuilder private func line(_ t: TranscriptItem) -> some View {
        switch t.toolName ?? "" {
        case "bash":
            VStack(alignment: .leading, spacing: 2) {
                Text("$ " + (t.detail ?? "")).font(Typo.mono).foregroundStyle(Palette.ink).lineLimit(3)
                if let out = t.output, !out.isEmpty {
                    Text(out.split(separator: "\n").suffix(4).joined(separator: "\n")).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink2).lineLimit(4)
                }
            }
        case "fetch_url":
            Label(t.detail ?? "", systemImage: "globe").font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
        default:
            Label("\(t.title ?? t.toolName ?? "") \(t.detail ?? "")", systemImage: icon(t.toolName)).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(2)
        }
    }

    private func app(_ tool: String?) -> String {
        switch tool ?? "" {
        case "bash", "job_output": return "Terminal"
        case "fetch_url": return "Browser"
        default: return "Files"
        }
    }

    private func icon(_ tool: String?) -> String {
        switch tool ?? "" {
        case "bash", "job_output", "job_stop": return "apple.terminal"
        case "fetch_url": return "safari"
        case "write_file", "edit_file", "write_document": return "square.and.pencil"
        case "read_file", "read_document": return "doc.text"
        default: return "folder"
        }
    }
}

// MARK: Files

/// A small file browser of the computer; drop folders or files on it to give them to the agent.
private struct DuoFilesApp: View {
    let root: URL
    let name: String
    @State private var dir: URL?
    @State private var entries: [URL] = []
    @State private var dropping = false
    @State private var preview: URL?

    private var current: URL { dir ?? root }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { dir = current.deletingLastPathComponent(); reload() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain).disabled(current.standardizedFileURL == root.standardizedFileURL)
                Text(current.standardizedFileURL == root.standardizedFileURL ? "\(name)'s computer" : current.lastPathComponent)
                    .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer()
                Button { addFromMac() } label: { Image(systemName: "plus") }.buttonStyle(.plain).help("Copy files or folders from your Mac into \(name)'s computer")
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("Refresh")
            }
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            if let preview {
                VStack(spacing: 0) {
                    HStack {
                        Button { self.preview = nil } label: { Label("Back", systemImage: "chevron.left").font(Typo.caption) }.buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(6)
                    DocumentViewer(url: preview)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries, id: \.self) { u in entry(u) }
                        if entries.isEmpty {
                            Text("Empty. Drop folders here to give them to \(name).").font(Typo.caption).foregroundStyle(Palette.ink3).padding(20)
                        }
                    }
                    .padding(4)
                }
            }
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.lilacStrong, lineWidth: 2).padding(2) } }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { copyIn(url) }
                }
            }
            return true
        }
        .onAppear(perform: reload)
    }

    private func entry(_ u: URL) -> some View {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        let folder = isDir.boolValue
        return Button {
            if folder { dir = u; reload() } else { preview = u }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: folder ? "folder.fill" : DocumentViewer.symbol(u)).foregroundStyle(folder ? Palette.lilacStrong : Palette.ink2).frame(width: 18)
                Text(u.lastPathComponent).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            Button("Move to Trash", role: .destructive) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil); reload() }
        }
    }

    private func reload() {
        let items = (try? FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        entries = items.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let db = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return da != db ? da : a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }
    }

    /// Copies (never moves) something from the Mac into the computer.
    private func copyIn(_ url: URL) {
        guard !Workspace(root: root).isInside(url) else { return }
        var dest = current.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = current.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(n)" + (url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"))
            n += 1
        }
        try? FileManager.default.copyItem(at: url, to: dest)
        reload()
    }

    private func addFromMac() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowsMultipleSelection = true
        p.prompt = "Copy to \(name)"
        if p.runModal() == .OK { p.urls.forEach(copyIn) }
    }
}

// MARK: Browser

/// The computer's browser: keeps nothing on disk (no cookies, cache or history).
@MainActor
final class DuoBrowserModel: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView = {
        let c = WKWebViewConfiguration()
        WebPrivacy.apply(to: c)
        let v = WKWebView(frame: .zero, configuration: c)
        // The window is phone-narrow: ask sites for their mobile layout, which fits it.
        v.customUserAgent = PreviewModel.mobileAgent
        v.allowsBackForwardNavigationGestures = true
        return v
    }()
    @Published var address = ""
    private var fitTask: Task<Void, Never>?

    override init() {
        super.init()
        web.navigationDelegate = self
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            if let u = webView.url?.absoluteString { self.address = u }
            self.fit(after: 0.3)
            self.fit(after: 1.2) // late layout (web fonts, lazy content)
        }
    }

    /// Pages still wider than the window (fixed-width sites) are zoomed out until they fit, so nothing is cropped.
    func fit(after delay: Double = 0.2) {
        fitTask?.cancel()
        fitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.web.url != nil else { return }
            if self.web.pageZoom != 1 { self.web.pageZoom = 1; try? await Task.sleep(nanoseconds: 150_000_000) }
            let m = try? await self.web.evaluateJavaScript("[document.documentElement.scrollWidth, window.innerWidth]") as? [Double]
            guard !Task.isCancelled, let m, m.count == 2, m[1] > 0 else { return }
            self.web.pageZoom = m[0] > m[1] + 2 ? max(0.4, m[1] / m[0]) : 1
        }
    }

    func go() {
        var text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if !text.contains("://") {
            text = text.contains(".") && !text.contains(" ") ? "https://" + text
                : "https://www.google.com/search?q=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text)
        }
        if let url = URL(string: text) { web.load(URLRequest(url: url)) }
    }
}

private struct DuoBrowserApp: View {
    @ObservedObject var model: DuoBrowserModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button { model.web.goBack() } label: { Image(systemName: "chevron.left") }.buttonStyle(.plain)
                Button { model.web.goForward() } label: { Image(systemName: "chevron.right") }.buttonStyle(.plain)
                Button { model.web.reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                TextField("Search or type an address", text: $model.address)
                    .textFieldStyle(.plain).font(Typo.caption)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.sidebar))
                    .onSubmit { model.go() }
            }
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 8).frame(height: 30)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            GeometryReader { geo in
                WebHost(web: model.web).onChange(of: geo.size.width) { _, _ in model.fit() }
            }
        }
    }
}

private struct WebHost: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
