import AppKit
import AsteralBrand
import SwiftUI

struct LineTarget: Equatable {
    let url: URL
    let line: Int
    var id = UUID()
}

/// App-wide state: the open project, its sessions, and the engine connection.
@MainActor
final class CodeApp: ObservableObject {
    let settings = CodeSettings()
    let engine = EngineConnection()
    let mcp = MCPManager()
    let preview = PreviewModel()
    let simulator = SimulatorModel()
    let artifacts = ArtifactsModel()
    @Published var showSettings = false

    // MARK: Layout (UI/AppShell.swift)
    /// The sidebar's items, projects and pins.
    let shell = ShellIndex()
    /// A page (Projects, Artifacts, Duo, Imagine, Customize, Dashboard) in place of the mode's screen.
    @Published var page: ShellPage?
    /// The folder the Cowork home's next task works in (nil: a new folder of its own).
    @Published var coworkFolder: URL?

    // MARK: Workspaces
    /// Cowork mode (`.cowork`); nil for Code or Design. Duo and Imagine are pages now. The app opens in Cowork.
    @Published var space: WorkspaceKind? = .cowork
    /// Cowork's Connectors or Artifacts page instead of a work chat.
    @Published var coworkPage: CoworkPage?
    let duo = DuoModel()
    let imagine = ImagineModel()

    // MARK: Design mode
    enum Area { case code, design }
    @Published var area: Area = .code
    @Published var designs: [DesignProject] = []
    @Published var systems: [DesignSystem] = []
    @Published var openDesign: DesignProject?
    /// The open design's frame on the canvas; nil shows its board.
    @Published var openFrame: String? = BoardFrame.main
    @Published var openSystem: DesignSystem?
    @Published var designSession: AgentSession?
    @Published var showNewDesign = false
    @Published var showNewSystem = false

    @Published var project: URL?
    @Published var sessions: [SessionRecord] = []
    @Published var current: AgentSession?
    /// The chat beside the main one (UI/SplitView.swift), and those in windows of their own.
    @Published var beside: AgentSession?
    @Published var windowed: Set<UUID> = []
    var showWindow: ((UUID) -> Void)?
    var closeWindow: ((UUID) -> Void)?
    /// The panes beside the code chat, kept per project; empty until you open one (View menu, ⌥⌘1–7) or the agent
    /// opens a file or the preview.
    @Published var panes = PaneLayout() { didSet { if panes != oldValue, let project { panes.save(project.path) } } }
    /// The panes ⌥⌘0 hid.
    var hiddenPanes: PaneLayout?
    /// The pane last clicked or opened: ⌘\ closes it.
    @Published var focusedPane: SidePaneTab?
    @Published var draggedPane: SidePaneTab?
    @Published var filesMode: FilesMode = .files
    /// The Library pages (shown through the Artifacts and Dashboard pages).
    enum LibraryPage: String { case artifacts, dashboard }
    @Published var openFiles: [URL] = []
    /// The open files' text, here so that hiding the pane or changing session keeps unsaved edits.
    @Published private(set) var documents: [URL: EditorDocument] = [:]
    @Published var activeFile: URL?
    /// A line to reveal once the file's editor is showing (from Search and Problems).
    @Published var pendingLine: LineTarget?
    /// Overlays: quick open (⌘P) and the command palette (⇧⌘P).
    @Published var palette: PaletteKind?
    /// Build, type-check and lint problems from the last project check.
    @Published var problems: [Problem] = []
    @Published var checking = false
    @Published var checkedAt: Date?

    private var live: [UUID: AgentSession] = [:]

    // MARK: Cowork
    @Published var coworkSessions: [SessionRecord] = []
    @Published var coworkCurrent: AgentSession?
    private var duoRunner: Timer?

    /// A session already open in memory (for the Cowork task list's status).
    func liveSession(id: UUID) -> AgentSession? { live[id] }
    /// Every session open in memory (code, design, Cowork, Duo), for the floating companion.
    var liveSessions: [AgentSession] { Array(live.values) }

    /// Brings Asteral Code to the front with this session on screen (from the floating companion).
    func focus(_ session: AgentSession?) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true || $0.title == "Asteral Code" }) {
            w.makeKeyAndOrderFront(nil)
        } else {
            _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
        }
        guard let session else { return }
        if windowed.contains(session.id) { showWindow?(session.id); return }
        if beside?.id == session.id { page = nil; if mode == .design { switchMode(.code) }; return }
        if session.record.purpose == "code", sessions.contains(where: { $0.id == session.id }) {
            switchMode(.code)
            select(session.id)
        } else if session.record.purpose == "cowork" {
            switchMode(.cowork)
            coworkCurrent = session
        } else if session.design != nil {
            page = nil
            space = nil
            area = .design
        }
    }

    func reloadCowork() {
        let live = self.live
        coworkSessions = SessionStore.loadAll(purpose: "cowork").map { live[$0.id]?.record ?? $0 }
    }

    func openCowork(_ id: UUID) {
        guard let record = coworkSessions.first(where: { $0.id == id }) else { return }
        let s = liveSession(record)
        if s.record.cowork?.unseen == true { s.record.cowork?.unseen = false; s.save() }
        coworkCurrent = s
        reloadCowork()
    }

    /// Starts a Cowork task in a folder: it looks, plans, waits for approval, then works through the steps. Tasks run
    /// one at a time on the engine; while another one works, this one waits in the queue.
    @discardableResult
    func startCowork(outcome: String, folder: URL, web: WebLevel, fasterSteps: Bool = false, effort: String? = nil, planFirst: Bool = true) -> AgentSession {
        var r = SessionRecord(project: folder.standardizedFileURL.path)
        r.purpose = "cowork"
        r.mode = .plan
        r.effort = effort ?? settings.defaultEffort
        r.cowork = CoworkOptions(web: web == .full, search: web == .search, staged: true)
        r.cowork?.fasterSteps = fasterSteps
        r.cowork?.autoApprove = !planFirst
        let busy = coworkBusy
        if busy {
            r.cowork?.queued = outcome
            r.title = String(outcome.split(separator: " ").prefix(8).joined(separator: " "))
        }
        SessionStore.save(r)
        let s = liveSession(r)
        coworkCurrent = s
        coworkPage = nil
        coworkFolder = nil
        if !busy, !outcome.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.send(outcome) }
        reloadCowork()
        return s
    }

    /// When a conversation asks before it changes things.
    enum AskFirst: String, CaseIterable {
        case auto, plan, start
        var title: String { self == .auto ? "Ask when it matters" : self == .plan ? "Plan first" : "Just start" }
        var detail: String {
            switch self {
            case .auto: return "Before changing files you already had"
            case .plan: return "Shows a plan before any work"
            case .start: return "No plan, no questions about changes"
            }
        }
    }

    /// A new conversation from the box: a question, or work, with or without a folder. Nova decides what it needs.
    @discardableResult
    func startConversation(_ message: String, folder: URL?, attachments: [URL] = [], web: WebLevel, ask: AskFirst, fasterSteps: Bool = false, effort: String) -> AgentSession {
        let root = folder ?? ChatAttachments.folder()
        // Without a folder, the files come into the conversation's own, so Nova can work on copies of them.
        if folder == nil {
            for u in attachments { try? FileManager.default.copyItem(at: u, to: root.appendingPathComponent(u.lastPathComponent)) }
        }
        var r = SessionRecord(project: root.standardizedFileURL.path)
        r.purpose = "cowork"
        r.mode = ask == .plan ? .plan : .acceptEdits
        r.effort = effort
        r.cowork = CoworkOptions(web: web == .full, search: web == .search, staged: true, flow: true)
        r.cowork?.fasterSteps = fasterSteps
        r.cowork?.consent = ask == .start
        // Work in a folder waits its turn behind other work; a conversation without one can start right away.
        let wait = folder != nil && coworkBusy
        if wait {
            r.cowork?.queued = message
            r.title = String(message.split(separator: " ").prefix(8).joined(separator: " "))
        }
        SessionStore.save(r)
        let s = liveSession(r)
        coworkCurrent = s
        coworkPage = nil
        coworkFolder = nil
        let (images, text) = ChatAttachments.prepare(attachments)
        if !text.isEmpty { s.attachContext(text) }
        if wait { s.attachments += images } else { s.send(message, images: images) }
        reloadCowork()
        return s
    }

    /// Gives a conversation another folder to work in; everything said so far stays.
    func moveCowork(_ s: AgentSession, to folder: URL) {
        guard !s.running, s.isCowork else { return }
        s.save()
        var r = s.record
        r.project = folder.standardizedFileURL.path
        r.systemPrompt = nil; r.systemKey = nil
        SessionStore.save(r)
        live[r.id] = nil
        let n = liveSession(r)
        n.draft = s.draft
        n.attachments = s.attachments
        n.folderChanged()
        if coworkCurrent?.id == r.id { coworkCurrent = n }
        reloadCowork()
        shell.reload(self)
    }

    /// A plain chat from the Cowork box: no folder, no tools, no plan; images and documents can come with a message.
    @discardableResult
    func startChat(_ message: String, attachments: [URL] = [], effort: String, search: Bool = true) -> AgentSession {
        var r = SessionRecord(project: ChatAttachments.folder().path)
        r.purpose = "cowork"
        r.mode = .ask
        r.effort = effort
        r.cowork = CoworkOptions(search: search, template: "chat")
        SessionStore.save(r)
        let s = liveSession(r)
        coworkCurrent = s
        coworkPage = nil
        let (images, text) = ChatAttachments.prepare(attachments)
        if !text.isEmpty { s.attachContext(text) }
        s.send(message, images: images)
        reloadCowork()
        return s
    }

    /// A Cowork task is working (or waiting on the user mid-task), so new tasks queue.
    var coworkBusy: Bool { live.values.contains { $0.isCowork && $0.running } }

    /// The oldest queued task starts once nothing else is working.
    func runNextQueued() {
        guard !coworkBusy else { return }
        let waiting = SessionStore.loadAll(purpose: "cowork").filter { $0.cowork?.queued != nil }.sorted { $0.created < $1.created }
        guard let next = waiting.first, let text = next.cowork?.queued else { return }
        let s = liveSession(next)
        s.record.cowork?.queued = nil
        s.record.title = "New session"
        s.save()
        s.send(text)
        reloadCowork()
        shell.reload(self)
    }

    /// Duo agents work through their to-do lists while the app is open.
    func startScheduler() {
        guard duoRunner == nil else { return }
        // Duo agents work through the to-do list while the engine is on.
        duoRunner = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.duoTick(); self?.queueTick() }
        }
        reloadCowork()
    }

    /// Queued tasks (from before a restart, or left when the engine was off) start once the engine is ready.
    private func queueTick() {
        guard engine.state == .ready, !coworkBusy, coworkSessions.contains(where: { $0.cowork?.queued != nil }) else { return }
        runNextQueued()
    }

    /// For the app delegate, which macOS asks before quitting.
    static private(set) weak var shared: CodeApp?

    init() {
        Self.shared = self
        MCPManagerHolder.current = mcp
        // A model switch waits for work that's running, in any chat.
        engine.busy = { [weak self] in self?.isAnySessionRunning ?? false }
        // Resolve the login shell's PATH off the main thread before anything needs it.
        DispatchQueue.global(qos: .utility).async { _ = Shell.environment }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.live.values.forEach { $0.stop(); $0.jobs.stopAll() }
                TerminalView.endAll()
                SafeAgentsGate.shared.stopAll()
                self?.mcp.stopAll()
            }
        }
        // The agent asks for the Preview (a finished site, a link clicked in the chat) and opens artifacts.
        NotificationCenter.default.addObserver(forName: .asteralOpenPreview, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let url = note.object as? String else { return }
                if let sid = note.userInfo?["session"] as? UUID, self.current?.id != sid { return }
                self.area = .code
                self.preview.open(url)
                self.sidePane = .preview
            }
        }
        // Nova's browser in a Code session lives in the Preview tab: show it while Nova browses.
        NotificationCenter.default.addObserver(forName: .asteralShowPreview, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let sid = note.object as? UUID, self.current?.id == sid, self.area == .code else { return }
                self.sidePane = .preview
            }
        }
        NotificationCenter.default.addObserver(forName: .asteralOpenFile, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let path = note.object as? String else { return }
                self.switchMode(.code)
                self.openFile(URL(fileURLWithPath: path))
                self.sidePane = .files
            }
        }
        NotificationCenter.default.addObserver(forName: .asteralOpenArtifact, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let id = note.object as? String else { return }
                // A Cowork task's artifact opens beside its chat.
                if let sid = note.userInfo?["session"] as? UUID, let task = self.coworkCurrent, task.id == sid {
                    self.artifacts.reload(project: task.workspace.root)
                    self.artifacts.open(id)
                    task.showMade = MadeRequest(thing: .artifact(id))
                    return
                }
                // Only for the session on screen: another session's artifact waits in the Library.
                if let sid = note.userInfo?["session"] as? UUID, self.current?.id != sid { self.artifacts.reload(project: self.project); return }
                self.artifacts.reload(project: self.project)
                self.artifacts.open(id)
                if self.mode != .design { self.page = .artifacts }
            }
        }
        if let last = settings.recentProjects.first, FileManager.default.fileExists(atPath: last) {
            open(project: URL(fileURLWithPath: last))
        }
        // Safety: an undo interrupted by a crash or quit is resolved first; old checkpoints expire (setting).
        Journal.shared.log("app.launch", ["sandbox": Sandbox.available, "safeagents": settings.safeAgents && SafeAgentsGate.installed])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { SafetyRecovery.checkInterrupted() } }
        let days = settings.checkpointDays
        DispatchQueue.global(qos: .utility).async { Checkpoints.prune(days: days) }
        // The floating companion (not in the developer and test modes).
        if !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) {
            FloatingCompanion.shared.attach(self)
            Notifier.shared.attach(self)
            QuickEntry.shared.attach(self)
        }
    }

    func chooseProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Open project"
        if panel.runModal() == .OK, let url = panel.url { open(project: url) }
    }

    /// False when the user chose to stay with their unsaved edits.
    @discardableResult
    func open(project url: URL) -> Bool {
        guard settleUnsaved() else { return false }
        documents = [:]
        project = nil // the old project's layout stays as it is
        focusedPane = nil; hiddenPanes = nil
        panes = PaneLayout.load(url.standardizedFileURL.path)
        project = url.standardizedFileURL
        settings.touch(project: url.path)
        openFiles = []
        activeFile = nil
        problems = []
        checkedAt = nil
        mcp.load(project: project)
        artifacts.close()
        artifacts.reload(project: project)
        simulator.refresh(project: project)
        reloadSessions()
        if let first = sessions.first { select(first.id) } else { newSession() }
        return true
    }

    func reloadSessions() {
        guard let project else { sessions = []; return }
        sessions = SessionStore.load(project: project.path).filter { $0.purpose == "code" }
    }

    func newSession() {
        guard let project else { return }
        var record = SessionRecord(project: project.path)
        let defaults = settings.defaults(for: project.path)
        record.effort = defaults.effort
        record.mode = defaults.mode
        SessionStore.save(record)
        sessions.insert(record, at: 0)
        select(record.id)
    }

    func select(_ id: UUID) {
        let before = current?.workspace.root
        // A session's own copy has its own files.
        defer {
            if let before, current?.workspace.root != before {
                // Files with unsaved edits stay open.
                openFiles = openFiles.filter { documents[$0]?.dirty == true }
                documents = documents.filter { $0.value.dirty }
                activeFile = openFiles.last
            }
        }
        if let s = live[id] { current = s; return }
        guard let record = sessions.first(where: { $0.id == id }) else { return }
        let s = liveSession(record)
        current = s
        s.warmCache()
    }

    func delete(_ id: UUID) {
        if let r = live[id]?.record ?? sessions.first(where: { $0.id == id }), !removeCopy(r) { return }
        live[id]?.stop()
        forget(id)
        SessionStore.delete(id)
        sessions.removeAll { $0.id == id }
        if current?.id == id { if let first = sessions.first { select(first.id) } else { newSession() } }
    }

    /// Keep the sidebar's titles and dates in step with the live sessions.
    func refreshList() {
        for (i, r) in sessions.enumerated() { if let s = live[r.id] { sessions[i] = s.record } }
        sessions.sort { $0.updated > $1.updated }
    }

    func enterDesign() {
        area = .design
        designs = DesignStore.loadDesigns()
        systems = DesignStore.loadSystems()
        // Nothing open: the Design home (recent designs, examples, design systems).
    }

    /// The saved session with this id, or `fallback` (saved now) when there isn't one yet.
    func sessionRecord(_ id: UUID, fallback: SessionRecord) -> SessionRecord {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: CodePaths.sessions.appendingPathComponent("\(id.uuidString).json")),
           let r = try? dec.decode(SessionRecord.self, from: data) { return r }
        SessionStore.save(fallback)
        return fallback
    }

    /// Drops a session from memory (after it was deleted).
    func forget(_ id: UUID) {
        live.removeValue(forKey: id)
        if beside?.id == id { beside = nil }
        if windowed.remove(id) != nil { closeWindow?(id) }
    }

    private func sessionRecord(_ id: UUID, project: URL, purpose: String, title: String, mode: AgentMode, effort: String) -> SessionRecord {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: CodePaths.sessions.appendingPathComponent("\(id.uuidString).json")),
           let r = try? dec.decode(SessionRecord.self, from: data) { return r }
        var r = SessionRecord(id: id, title: title, project: project.path)
        r.purpose = purpose
        r.mode = mode
        r.effort = effort
        SessionStore.save(r)
        return r
    }

    func liveSession(_ record: SessionRecord) -> AgentSession {
        if let s = live[record.id] { return s }
        let s = AgentSession(record: record, engine: engine, settings: settings, mcp: mcp)
        if record.purpose == "cowork" {
            s.onTaskFinished = { [weak self] in
                guard let self else { return }
                self.reloadCowork()
                self.shell.reload(self)
                self.runNextQueued()
            }
        }
        if record.purpose == "code" {
            s.onCheckOutput = { [weak self, weak s] output in
                guard let self, let s, self.current?.id == s.id else { return }
                self.problems = ProblemParser.parse(output, root: s.workspace.root)
                self.checkedAt = Date()
            }
        }
        live[record.id] = s
        return s
    }

    func open(design d: DesignProject) {
        openSystem = nil
        openDesign = d
        let system = systems.first { $0.id == d.systemID }
        let board = DesignBoard.load(d)
        openFrame = board.start
        for f in board.frames where f.view == nil { DesignStore.installRuntime(in: DesignBoard.folder(f.id, d), system: system) }
        let record = sessionRecord(d.sessionID, project: d.folder, purpose: "design", title: d.title, mode: .acceptEdits, effort: settings.defaultEffort)
        let s = liveSession(record)
        if s.design == nil {
            s.design = DesignContext(design: d, system: system) { [weak self] in self?.engine.supportsImages ?? false }
            s.writeRoot = d.folder
            // The starter files are known to the agent (the system prompt describes them), so it may replace them directly.
            s.markRead(["index.html", "styles.css", "script.js", "design-system.css"].map { d.folder.appendingPathComponent($0) })
        }
        s.design?.open = openFrame
        markFrames(d, board.frames.filter { $0.view == nil && $0.id != BoardFrame.main && DesignBoard.isEmpty(DesignBoard.folder($0.id, d)) })
        designSession = s
    }

    @discardableResult
    func newDesign(title: String, kind: DesignKind, system: DesignSystem, prompt: String, files: [URL] = [], site: String? = nil,
                   speakerNotes: Bool = false, options: Int = 1) -> DesignProject {
        let name = title.trimmingCharacters(in: .whitespaces).isEmpty ? String(prompt.split(separator: " ").prefix(6).joined(separator: " ")) : title
        var d = DesignStore.create(title: name.isEmpty ? kind.title : name, kind: kind, system: system)
        if speakerNotes && kind == .slides { d.speakerNotes = true; DesignStore.save(d) }
        designs.insert(d, at: 0)
        open(design: d)
        if options > 1 { designSession?.attachContext(prepareOptions(d, count: options)) }
        let site = site.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if files.isEmpty && site == nil {
            if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { designSession?.send(prompt) }
            return d
        }
        guard let session = designSession else { return d }
        session.preparing = "Reading the attached material…"
        Task {
            _ = await session.waitForEngine() // whether Nova can see images is known once it's on
            let canSee = engine.supportsImages
            var items = files.compactMap { DesignInputs.importFile($0, into: d.folder, canSee: canSee) }
            if let site, let url = SiteCapture.normalize(site),
               let look = await SiteCapture.capture(url, into: d.folder.appendingPathComponent("inputs"), root: d.folder, canSee: canSee) { items.append(look) }
            session.preparing = nil
            session.send(DesignInputs.message(prompt, items: items, session: session, canSee: canSee), images: items.flatMap(\.visionImages))
        }
        return d
    }

    func delete(design d: DesignProject) {
        live[d.sessionID]?.stop()
        live.removeValue(forKey: d.sessionID)
        DesignStore.delete(d)
        DesignHistory.delete(d)
        designs.removeAll { $0.id == d.id }
        if openDesign?.id == d.id { openDesign = nil; designSession = nil }
    }

    func open(system s: DesignSystem) {
        openDesign = nil
        openSystem = s
        designSession = nil
        guard let sid = s.sessionID else { return }
        let source = s.source.map { URL(fileURLWithPath: $0) } ?? s.folder
        let record = sessionRecord(sid, project: source, purpose: "design-system", title: "Design system: \(s.name)", mode: .auto, effort: "medium")
        let session = liveSession(record)
        session.writeRoot = s.folder
        designSession = session
    }

    /// Creates a design system from a codebase, notes and a website (the full setup is `newSystem(_:)` in
    /// Design/DesignSystemViews.swift).
    func newSystem(name: String, source: URL?, notes: String, site: String? = nil) {
        newSystem(SystemSetup(name: name, folder: source, website: site ?? "", notes: notes))
    }

    /// "Build in code": bundles the design, then opens a Code session in `project` that builds it.
    func handoff(_ d: DesignProject, to project: URL, notes: String, plan: Bool) async {
        let system = systems.first { $0.id == d.systemID }
        guard let bundle = await DesignHandoff.make(d, system: system, session: live[d.sessionID]?.record) else { return }
        let prompt = DesignHandoff.prompt(bundle: bundle.folder, design: d, notes: notes, plan: plan)
        let images = engine.supportsImages ? bundle.screens.prefix(4).compactMap { NSImage(contentsOf: $0).flatMap(Attachments.save) } : []
        area = .code
        guard open(project: project) else { return }
        if let c = current, !c.record.items.isEmpty || c.running { newSession() }
        guard let s = current else { return }
        s.record.mode = plan ? .plan : .acceptEdits
        s.record.title = "Build \(d.title)"
        s.send(prompt, images: images)
        refreshList()
    }

    func delete(system s: DesignSystem) {
        guard !s.builtIn else { return }
        if let sid = s.sessionID { live[sid]?.stop(); live.removeValue(forKey: sid) }
        DesignStore.deleteSystem(s)
        systems = DesignStore.loadSystems()
        if openSystem?.id == s.id { openSystem = nil; designSession = nil }
    }

    func document(_ url: URL) -> EditorDocument {
        if let d = documents[url] { return d }
        let d = EditorDocument(url: url)
        // Not while SwiftUI is drawing.
        DispatchQueue.main.async { if self.documents[url] == nil { self.documents[url] = d } }
        return d
    }

    var unsavedDocuments: [EditorDocument] { documents.values.filter(\.dirty) }

    /// Asks about unsaved edits (in one file, or all of them) before they would be lost. False: stay where you are.
    func settleUnsaved(_ url: URL? = nil) -> Bool {
        let dirty = url.map { u in unsavedDocuments.filter { $0.url == u } } ?? unsavedDocuments
        guard !dirty.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = dirty.count == 1 ? "Save the changes to \(dirty[0].url.lastPathComponent)?" : "Save the changes to \(dirty.count) files?"
        alert.informativeText = "Unsaved edits are lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for d in dirty where !d.save() {
                openFile(d.url) // its banner says why
                return false
            }
            return true
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func openFile(_ url: URL, line: Int? = nil) {
        // The editor is part of Code: from other pages go there; without a project use the file's own app.
        guard project != nil, current != nil else { NSWorkspace.shared.open(url); return }
        if mode != .code || page != nil { switchMode(.code) }
        if let line { pendingLine = LineTarget(url: url, line: line) }
        if !openFiles.contains(url) { openFiles.append(url) }
        activeFile = url
        sidePane = .files
    }

    func closeFile(_ url: URL) {
        guard settleUnsaved(url) else { return }
        documents[url] = nil
        openFiles.removeAll { $0 == url }
        if activeFile == url { activeFile = openFiles.last }
    }

    var isAnySessionRunning: Bool { live.values.contains { $0.running } }

    /// Runs the project's checks (outside any agent turn) and lists their problems.
    func runChecks() {
        guard let s = current, !checking, !s.checks.isEmpty else { return }
        checking = true
        let shell = Shell(cwd: s.workspace.root)
        let checks = s.checks
        let root = s.workspace.root
        Task {
            var output = ""
            for c in checks {
                let r = await shell.run(c.command, timeout: 600)
                output += r.output + "\n"
            }
            problems = ProblemParser.parse(output, root: root)
            checkedAt = Date()
            checking = false
        }
    }

    /// The handoff bundle on its own, for coding agents outside Asteral.
    func handoffBundle(_ d: DesignProject) async -> DesignHandoff.Bundle? {
        await DesignHandoff.make(d, system: systems.first { $0.id == d.systemID }, session: live[d.sessionID]?.record)
    }
}

/// Quitting never silently ends a running task or drops unsaved edits.
@MainActor
final class CodeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app = CodeApp.shared else { return .terminateNow }
        if app.isAnySessionRunning {
            let alert = NSAlert()
            alert.messageText = "A task is still running"
            alert.informativeText = "Quitting stops it. What it has done so far is kept."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        return app.settleUnsaved() ? .terminateNow : .terminateCancel
    }

    /// Closing the window leaves a running task running; the Dock icon brings the window back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let app = CodeApp.shared else { return true }
        return !app.isAnySessionRunning && app.unsavedDocuments.isEmpty
    }
}

@main
struct AsteralCodeApp: App {
    @NSApplicationDelegateAdaptor(CodeAppDelegate.self) private var delegate
    @StateObject private var app = CodeApp()

    init() {
        // Everything macOS writes for the app (caches, web data, cookies, window state) stays in the Asteral folder.
        Containment.enter(root: CodePaths.root)
        // `--figma-mcp`: the Figma MCP server on stdio (no window; see FigmaMCPServer).
        if CommandLine.arguments.contains("--figma-mcp") { FigmaMCPServer.run() }
        Containment.cleanOutsideNowAndAtExit(names: ["app.asteral.AsteralCode", "AsteralCode"])
        // No window restoration; any state AppKit keeps goes to the contained home inside the Asteral folder.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
        PreferenceHygiene.install()
        // Normal launches only (tests and snapshots must never move the user's designs).
        if !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) { DesignStore.migrateLegacyDesigns() }
        if CommandLine.arguments.contains("--migrate-test") { DesignMigrateTest.run() }
        if CommandLine.arguments.contains("--migrate-designs") { print("Moved \(DesignStore.migrateLegacyDesigns()) design(s) to designs/"); exit(0) }
        if CommandLine.arguments.contains("--self-test") { CodeSelfTest.run() }
        if let i = CommandLine.arguments.firstIndex(of: "--office-test") { OfficeTest.run(Array(CommandLine.arguments.dropFirst(i + 1))) }
        if CommandLine.arguments.contains("--web-test") { WebTest.run(CommandLine.arguments) }
        if let i = CommandLine.arguments.firstIndex(of: "--work-test") { MainActor.assumeIsolated { WorkTest.run(Array(CommandLine.arguments.dropFirst(i + 1))) } }
        if CommandLine.arguments.contains("--board-test") { MainActor.assumeIsolated { BoardTest.run() } }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
            MainActor.assumeIsolated { CodeSnapshot.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--motion-test") {
            MainActor.assumeIsolated { MotionTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--m5-test") {
            MainActor.assumeIsolated { M5Test.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--btw-test") {
            MainActor.assumeIsolated { BtwTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--lock-agent-test") {
            MainActor.assumeIsolated { LockAgentTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        // `--sandbox-profile <workspace> [strict]`: prints the exact Seatbelt profile agent commands get (for auditing).
        if let i = CommandLine.arguments.firstIndex(of: "--sandbox-profile") {
            let rest = Array(CommandLine.arguments[(i + 1)...])
            let ws = URL(fileURLWithPath: rest.first ?? ".").standardizedFileURL
            print(Sandbox.profile(Sandbox.Policy(workspace: ws, strict: rest.contains("strict"), proxyPort: 1, proxyToken: "x")))
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--lock-test") {
            MainActor.assumeIsolated { LockTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if CommandLine.arguments.contains("--mcp-auth-test") {
            MainActor.assumeIsolated { MCPAuthTest.run() }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--browser-test") {
            MainActor.assumeIsolated { BrowserTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--preview-test") {
            MainActor.assumeIsolated { PreviewTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--bench") {
            MainActor.assumeIsolated { Bench.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--d3-test") {
            MainActor.assumeIsolated { DesignThreeTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if CommandLine.arguments.contains("--d2-test") {
            MainActor.assumeIsolated { DesignTwoTest.run() }
        }
        if CommandLine.arguments.contains("--d1-test") {
            MainActor.assumeIsolated { DesignOneTest.run([]) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--m4-test") {
            MainActor.assumeIsolated { MilestoneFourTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--m3-test") {
            MainActor.assumeIsolated { MilestoneThreeTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--m2-test") {
            MainActor.assumeIsolated { MilestoneTwoTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--agent-test") {
            MainActor.assumeIsolated { AgentTest.run(Array(CommandLine.arguments[(i + 1)...])) }
        }
    }

    var body: some Scene {
        Window("Asteral Code", id: "main") {
            CodeRootView()
                .environmentObject(app)
                .environmentObject(app.settings)
                .environmentObject(app.engine)
                // Where the window was and how big, kept in data/code/ (macOS window restoration stays off).
                .rememberWindowFrame(in: CodePaths.data.appendingPathComponent("window-frame.json"))
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .restorationBehavior(.disabled)
        .defaultSize(width: 1320, height: 820)
        .commands {
            CommandGroup(after: .sidebar) {
                Button(app.beside == nil ? "Close the chat beside" : "Close “\(app.beside!.record.title)”") { app.beside = nil }.disabled(app.beside == nil)
                Divider()
            }
            CommandMenu("Mode") {
                Button("Cowork") { app.switchMode(.cowork) }.keyboardShortcut("k", modifiers: [.command, .option])
                Button("Design") { app.switchMode(.design) }
                Button("Code") { app.switchMode(.code) }.keyboardShortcut("0", modifiers: [.command, .control])
                Divider()
                Button("Projects") { app.page = .projects }
                Button("Imagine") { app.page = .imagine }.keyboardShortcut("i", modifiers: [.command, .option])
                Button("Duo") { app.page = .duo }.keyboardShortcut("j", modifiers: [.command, .option])
                Button("Customize") { app.page = .customize }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { app.showSettings = true }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button(app.mode.newTitle) { app.newInMode() }.keyboardShortcut("n")
                Button("Open project…") { app.chooseProject() }.keyboardShortcut("o")
            }
            CommandMenu("Session") {
                Button("Stop") { app.modeSession?.stop() }.keyboardShortcut(".", modifiers: .command)
                Divider()
                Button("Undo Last Turn") {
                    guard let s = app.modeSession else { return }
                    if let p = s.undoLastTurn() { s.draft = p.hasPrefix("/") ? "" : p }
                }
                .keyboardShortcut("z", modifiers: [.command, .option])
                Button("Redo Turn") { app.modeSession?.redoRewind() }
                    .keyboardShortcut("z", modifiers: [.command, .option, .shift])
                Divider()
                ForEach(AgentMode.allCases) { m in
                    Button("Mode: \(m.title)") { app.modeSession?.record.mode = m }
                }
                Divider()
                ForEach(Effort.allCases.filter { !$0.isAuto || app.engine.autoEffort }) { e in
                    Button("Effort: \(e.title)") { app.modeSession?.record.effort = e.rawValue }
                }
            }
            CommandMenu("Go") {
                Button("Go to file…") { app.palette = .files }.keyboardShortcut("p")
                Button("Command palette…") { app.palette = .commands }.keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Search in project") { app.sidePane = .search }.keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Problems") { app.sidePane = .problems }.keyboardShortcut("m", modifiers: [.command, .shift])
            }
            CommandMenu("View") {
                Button("Files") { app.sidePane = .files }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Changes") { app.sidePane = .changes }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("Terminal") { app.sidePane = .terminal }.keyboardShortcut("3", modifiers: [.command, .option])
                Button("Preview") { app.sidePane = .preview }.keyboardShortcut("4", modifiers: [.command, .option])
                Button("Artifacts") { app.page = .artifacts }.keyboardShortcut("6", modifiers: [.command, .option])
                Button("Dashboard") { app.page = .dashboard }.keyboardShortcut("8", modifiers: [.command, .option])
                Button("Simulator") { app.sidePane = .simulator }.keyboardShortcut("5", modifiers: [.command, .option])
                Button("Plan") { app.sidePane = .plan }.keyboardShortcut("7", modifiers: [.command, .option])
                Button("Tasks") { app.sidePane = .tasks }.keyboardShortcut("9", modifiers: [.command, .option])
                Divider()
                Button("Close pane") { if let t = app.sidePane { app.closePane(t) } }.keyboardShortcut("\\", modifiers: .command)
                Button(app.panes.isEmpty ? "Show side panel" : "Hide side panel") { app.togglePanes() }.keyboardShortcut("0", modifiers: [.command, .option])
                Divider()
                Picker("Chat shows", selection: Binding(get: { app.settings.transcriptView }, set: { app.settings.transcriptView = $0 })) { ForEach(TranscriptView.allCases) { Text($0.title).tag($0) } }
            }
        }
        // A chat in a window of its own.
        WindowGroup("Chat", id: "chat", for: UUID.self) { $id in
            ChatWindow(id: id)
                .environmentObject(app)
                .environmentObject(app.settings)
                .environmentObject(app.engine)
        }
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultSize(width: 720, height: 780)
    }
}
