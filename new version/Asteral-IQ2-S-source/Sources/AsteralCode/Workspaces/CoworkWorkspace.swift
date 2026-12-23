import AppKit
import AsteralBrand
import PDFKit
import SwiftUI
import WebKit

/// Documents a Cowork chat wrote that still exist, from its record (no live session needed).
enum CoworkOutputs {
    static func files(_ r: SessionRecord) -> [URL] {
        let root = URL(fileURLWithPath: r.project)
        var seen = Set<String>()
        var out: [URL] = []
        let changes: [ShellChange] = r.checkpoints.flatMap { $0.shell ?? [] }
        for c in changes where c.skipped == nil && c.command.hasPrefix("Write ") {
            for rel in c.created + Array(c.saved.keys) where !rel.hasPrefix(".asteral") && !seen.contains(rel) {
                let u = root.appendingPathComponent(rel)
                guard FileManager.default.fileExists(atPath: u.path) else { continue }
                seen.insert(rel)
                out.append(u)
            }
        }
        return out
    }
}

extension CodeApp {
    func deleteCowork(_ id: UUID) {
        liveSession(id: id)?.stop()
        forget(id)
        SessionStore.delete(id)
        if coworkCurrent?.id == id { coworkCurrent = nil }
        reloadCowork()
    }

    /// A work chat's own folder (inside Asteral's data), when the user didn't pick one.
    static func newWorkFolder(name: String) -> URL {
        let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Work" : name
        return CodePaths.dir(CoworkStore.folder.appendingPathComponent("work", isDirectory: true)
            .appendingPathComponent("\(base.safeFileName)-\(UUID().uuidString.prefix(6))", isDirectory: true))
    }
}

// MARK: Main

struct CoworkMain: View {
    @EnvironmentObject var app: CodeApp

    var body: some View {
        Group {
            switch app.coworkPage {
            case .connectors?: CoworkConnectorsPage()
            case nil:
                if let s = app.coworkCurrent { CoworkChatView(session: s).id(s.id) } else { CoworkHome() }
            }
        }
    }
}

// MARK: Work chat

/// A work chat: the conversation, with a viewer for what it made and a side chat on the right.
private struct CoworkChatView: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var app: CodeApp
    enum Panel { case task, side, made }
    /// A made file or artifact open beside the chat, in place of the task panel.
    @State private var viewing: MadeThing?
    @State private var viewerWidth: Double = 600
    /// The side chat replaces the task panel while it's open.
    @State private var side = false
    @State private var prefs = CoworkPanelPrefs.load()
    /// The width you dragged the task panel to.
    @State private var panelWidth = PaneWidths.load().cowork ?? 360

    private var isChat: Bool { session.record.cowork?.template == "chat" }
    /// A chat has no task panel and no side chat (it is the chat).
    private var panel: Panel? { viewing != nil ? .made : isChat ? nil : side ? .side : (prefs.open && hasPanel ? .task : nil) }
    private var isFlow: Bool { session.record.cowork?.flow == true }
    /// One conversation keeps the panel away until there's something in it.
    private var hasPanel: Bool {
        !isFlow || session.browser != nil || !session.coworkChanges.isEmpty || session.record.items.contains { $0.made?.isEmpty == false }
    }
    /// The folder's name, when it's one the user knows (not a conversation's private one).
    private var folderName: String? {
        session.workspace.root.path.hasPrefix(CoworkStore.folder.path) && isFlow ? nil : session.workspace.root.lastPathComponent
    }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width, chat: CGFloat = 420
            HStack(spacing: 0) {
                // Too narrow for both (another chat beside this one): what it made takes the whole space until it's closed.
                if panel != .made || PanelFit.fits(total: total, chat: chat, minimum: 380) {
                    ConversationView(session: session, customHeader: AnyView(header), emptyState: AnyView(empty))
                        .environment(\.coworkPanelOpen, panel == .task)
                        .frame(minWidth: chat, maxWidth: .infinity).clipped()
                }
                if panel == .made, let viewing {
                    let beside = PanelFit.fits(total: total, chat: chat, minimum: 380)
                    let w = beside ? PanelFit.width(viewerWidth, total: total, chat: chat, minimum: 380) : total
                    if beside {
                        ResizeDivider(width: Binding(get: { w }, set: { viewerWidth = $0 }), range: 380...PanelFit.most(total: total, chat: chat, minimum: 380),
                                      onReset: { viewerWidth = 600 }, onEnd: {})
                    }
                    MadeThingView(thing: viewing, project: session.workspace.root, artifacts: app.artifacts, session: session) { withAnimation(.snappy(duration: 0.2)) { self.viewing = nil } }
                        .frame(width: w).background(Palette.canvas).clipped()
                        .transition(.move(edge: .trailing))
                } else if let panel, PanelFit.fits(total: total, chat: chat, minimum: 300) {
                    let w = PanelFit.width(panelWidth, total: total, chat: chat, minimum: 300)
                    ResizeDivider(width: Binding(get: { w }, set: { panelWidth = $0 }),
                                  range: 300...max(300, min(760, PanelFit.most(total: total, chat: chat, minimum: 300))),
                                  onReset: { panelWidth = 360; var p = PaneWidths.load(); p.cowork = nil; p.save() },
                                  onEnd: { var p = PaneWidths.load(); p.cowork = panelWidth; p.save() })
                    Group {
                        switch panel {
                        case .task: CoworkTaskPanel(session: session, prefs: $prefs)
                        case .side, .made: sideChat
                        }
                    }
                    .frame(width: w).background(Palette.sidebar).clipped()
                    .transition(.move(edge: .trailing))
                }
            }
            .frame(width: total, height: geo.size.height)
        }
        .onChange(of: session.showMade) { _, r in
            guard let r else { return }
            withAnimation(.snappy(duration: 0.2)) { viewing = r.thing }
        }
        .onAppear { if let r = session.showMade { viewing = r.thing } }
    }

    /// The side chat shares the one engine, so it's off while a task works.
    @ViewBuilder private var sideChat: some View {
        let busy = app.coworkBusy
        SideChatPanel(model: SideChatModel.for(session.id), context: session.record.title)
            .disabled(busy)
            .overlay(alignment: .bottom) {
                if busy {
                    Text("Side chat is off while a task works: they share the engine.")
                        .font(Typo.caption).foregroundStyle(Palette.onPastel)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.butter))
                        .padding(12)
                }
            }
    }

    private var header: some View {
        WorkspaceChatHeader(title: session.record.title,
                            status: (isChat ? [session.running ? novaStatus(session, engine: engine) : "Chat", engine.modelShortName]
                                     : [session.record.cowork?.staged == true ? CoworkPhase.text(session) : (session.running ? novaStatus(session, engine: engine) : nil),
                                        folderName, engine.modelShortName]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                            working: session.running) {
            PetView(mood: novaMood(session, engine: engine), effort: session.displayEffort, size: 30,
                    waiting: session.pendingPermission != nil || session.pendingPause != nil)
        } trailing: {
            if !isChat {
            HeaderIconButton(symbol: "plus.bubble", active: panel == .side, help: "Side chat: ask anything that isn't this work") {
                withAnimation(.snappy(duration: 0.2)) { if viewing != nil { viewing = nil; side = true } else { side.toggle() } }
            }
            if hasPanel { HeaderIconButton(symbol: "sidebar.right", active: panel == .task, help: "Outputs, changes and context") {
                withAnimation(.snappy(duration: 0.2)) {
                    if viewing != nil { viewing = nil; side = false; prefs.open = true } else if side { side = false; prefs.open = true } else { prefs.open.toggle() }
                }
                prefs.save()
            } }
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let text = session.record.cowork?.queued {
                Text("Queued").font(Typo.title).foregroundStyle(Palette.ink)
                Text("This task starts when the one working now is done:").font(Typo.body).foregroundStyle(Palette.ink2)
                Text(text).font(Typo.body).foregroundStyle(Palette.ink).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
            } else {
                Text("What should I do?").font(Typo.title).foregroundStyle(Palette.ink)
                Text("Describe the outcome. Nova looks at the folder, shows you a plan, and starts once you approve it.")
                    .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 30)
    }
}

// MARK: Viewer

/// Shows a document inside Asteral, without Quick Look (nothing is cached outside the Asteral folder): decks as
/// slides, workbooks as a grid, documents as text, PDFs, images and HTML pages as themselves.
struct DocumentViewer: View {
    let url: URL
    /// Points Nova at a part of the file ("Ask Nova about B2:B4…"); nil where there's no chat to ask in.
    var onAsk: ((ArtifactSelection) -> Void)?
    /// Cells and slides can be changed here (off while Nova works on the file).
    var editable = true
    /// Read again when the file changes (Nova wrote it again).
    private let modified: Date

    init(url: URL, editable: Bool = true, onAsk: ((ArtifactSelection) -> Void)? = nil) {
        self.url = url
        self.editable = editable
        self.onAsk = onAsk
        modified = OfficeFile.modified(url)
    }

    /// Files the text editor can't show.
    static let binaryTypes: Set<String> = ["pptx", "xlsx", "docx", "pdf", "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff"]

    @State private var text: String?
    @State private var loaded = false

    static func symbol(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pptx", "key": return "rectangle.on.rectangle.angled"
        case "xlsx", "csv", "tsv", "numbers": return "tablecells"
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return "photo"
        case "html", "htm": return "globe"
        case "md", "markdown", "txt": return "doc.plaintext"
        default: return "doc"
        }
    }

    private var ext: String { url.pathExtension.lowercased() }

    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) {
                Text(url.lastPathComponent).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(SecondaryButtonStyle(height: 24))
                Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(SecondaryButtonStyle(height: 24))
                    .help("Open it in its own app (PowerPoint, Excel, Word…)")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
    }

    @ViewBuilder private var content: some View {
        switch ext {
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff":
            Thumbnail(path: url.path, maxPixels: 1800).padding(12)
        case "pdf":
            PDFFileView(url: url)
        case "html", "htm":
            HTMLFileView(url: url)
        case "pptx":
            DeckFileView(url: url, modified: modified, editable: editable, onAsk: onAsk) { textView }
        case let e where OfficeFile.sheetTypes.contains(e):
            SheetFileView(url: url, modified: modified, editable: editable, onAsk: onAsk)
        default:
            textView
        }
    }

    /// The document's text (Word files, Markdown, and decks that can't be drawn).
    private var textView: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !loaded {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(30)
                    } else if let text, !text.isEmpty {
                        if ext == "pptx" {
                            ForEach(Array(Self.slides(text).enumerated()), id: \.offset) { i, slide in slideCard(i + 1, slide) }
                        } else {
                            MarkdownView(text: text.count > 60_000 ? String(text.prefix(60_000)) + "\n\n…" : text)
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                        }
                    } else {
                        Text("Asteral can't show this file. Open it in its own app.").font(Typo.caption).foregroundStyle(Palette.ink3).padding(20)
                    }
                }
                .padding(12)
            }
            .task(id: "\(url.path)-\(modified.timeIntervalSince1970)") {
                let u = url
                text = await Task.detached(priority: .userInitiated) { DocumentText.markdown(u) }.value
                loaded = true
            }
    }

    /// "## Slide N: title" sections of a deck's text.
    static func slides(_ text: String) -> [(String, String)] {
        var out: [(String, String)] = []
        var title = "", body: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## Slide") {
                if !title.isEmpty || !body.isEmpty { out.append((title, body.joined(separator: "\n"))) }
                title = line.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
                body = []
            } else { body.append(line) }
        }
        if !title.isEmpty || !body.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((title, body.joined(separator: "\n"))) }
        return out
    }

    private func slideCard(_ n: Int, _ slide: (String, String)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(slide.0.isEmpty ? "Slide \(n)" : slide.0).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).lineLimit(2)
                Spacer()
                Text("\(n)").font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3)
            }
            MarkdownView(text: slide.1.trimmingCharacters(in: .whitespacesAndNewlines))
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

struct PDFFileView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.backgroundColor = .clear
        v.document = PDFDocument(url: url)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) { if v.document?.documentURL != url { v.document = PDFDocument(url: url) } }
}

/// A local HTML file in a web view that keeps nothing on disk.
struct HTMLFileView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: c)
        let v = WKWebView(frame: .zero, configuration: c)
        v.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return v
    }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

// MARK: Side chat

/// "A side for anything but not work": a plain chat beside the work chat, without tools and without touching the
/// work chat's conversation. Kept in memory only.
@MainActor
final class SideChatModel: ObservableObject {
    struct Message: Identifiable, Equatable { var id = UUID(); var user: Bool; var text: String }
    @Published var messages: [Message] = []
    @Published var draft = ""
    @Published var running = false
    private var task: Task<Void, Never>?

    private static var all: [UUID: SideChatModel] = [:]
    static func `for`(_ id: UUID) -> SideChatModel {
        if let m = all[id] { return m }
        let m = SideChatModel(); all[id] = m
        return m
    }

    func send(engine: EngineConnection) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !running else { return }
        draft = ""
        messages.append(Message(user: true, text: text))
        messages.append(Message(user: false, text: ""))
        running = true
        let history = [APIMessage(role: "system", content: "You are Nova, a friendly assistant in Asteral, answering a quick side question that has nothing to do with the user's current work. Be brief and helpful.")]
            + messages.dropLast().map { APIMessage(role: $0.user ? "user" : "assistant", content: $0.text) }
        let client = LLMClient(base: engine.base, apiKey: engine.apiKey)
        task = Task {
            do {
                let r = try await client.stream(messages: history, tools: [], effort: "low", maxTokens: 4096) { [weak self] d in
                    guard let self, case .content(let c) = d, let i = self.messages.indices.last else { return }
                    self.messages[i].text += c
                }
                if let i = messages.indices.last, messages[i].text.isEmpty { messages[i].text = r.content }
            } catch {
                if let i = messages.indices.last { messages[i].text = "Couldn't answer: \(error.localizedDescription)" }
            }
            running = false
        }
    }

    func stop() { task?.cancel(); running = false }
    func clear() { stop(); messages.removeAll() }
}

struct SideChatPanel: View {
    @ObservedObject var model: SideChatModel
    let context: String
    @EnvironmentObject var engine: EngineConnection
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Side chat", systemImage: "plus.bubble").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                if !model.messages.isEmpty {
                    Button("Clear") { model.clear() }.buttonStyle(PlainLinkStyle())
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if model.messages.isEmpty {
                            Text("Ask anything that isn't \"\(context)\". Nothing here joins the work chat, and it's forgotten when you quit.")
                                .font(Typo.caption).foregroundStyle(Palette.ink3).padding(.top, 8)
                        }
                        ForEach(model.messages) { m in
                            if m.user {
                                Text(m.text).font(Typo.body).foregroundStyle(Palette.onPastel)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.lilac))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            } else if m.text.isEmpty {
                                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Thinking…").font(Typo.caption).foregroundStyle(Palette.ink2) }
                            } else {
                                MarkdownView(text: m.text)
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .onChange(of: model.messages.last?.text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            HStack(spacing: 8) {
                TextField("Ask on the side…", text: $model.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body).lineLimit(1...5).focused($focused)
                    .onSubmit { model.send(engine: engine) }
                    .shiftReturnAddsLine($model.draft)
                Button { model.running ? model.stop() : model.send(engine: engine) } label: {
                    Image(systemName: model.running ? "stop.fill" : "arrow.up").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.onPastel).frame(width: 26, height: 26).background(Circle().fill(Palette.lilac))
                }
                .buttonStyle(.plain).disabled(engine.state != .ready)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
            .padding(12)
        }
        .onAppear { focused = true }
    }
}

// MARK: Connectors

private struct CoworkConnectorsPage: View {
    @EnvironmentObject var app: CodeApp
    static let work = ["notion", "google-calendar", "outlook", "slack", "linear", "github", "canva"]

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceChatHeader(title: "Connectors", status: "Tools Cowork and Duo can use: notes, calendars, mail and messages") {
                Image(systemName: "powerplug").font(.system(size: 15)).foregroundStyle(Palette.lilacStrong)
            } trailing: {
                Button("Settings…") { app.showSettings = true }.buttonStyle(SecondaryButtonStyle(height: 26))
                    .help("Every MCP server, with its status and tools")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Banner(text: "Cowork tasks can use connectors unless you turn Web off in the + menu. Duo agents always can. Nova asks before sending or changing anything.",
                           kind: .ready)
                    MCPMarketplace(mcp: app.mcp, only: Self.work)
                    Text("Notion Calendar shows your Google calendars, so connect Google Calendar to manage it. Gmail has no connector here yet: forward what matters to Outlook, or drop exported mail into the chat's folder.")
                        .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: Artifacts
