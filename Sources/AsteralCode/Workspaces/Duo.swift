import AppKit
import AsteralBrand
import Foundation

/// Asteral Duo: autonomous agents, each with a character, a brief and a computer of its own (a folder in
/// `data/code/duo/computers/<name>_computer`). They work through the to-do list while Asteral's engine is on, and report back.
struct DuoOptions: Codable, Equatable {
    var name: String
    var brief: String
    var character: DuoCharacter
}

struct DuoAgent: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var brief: String
    var character: DuoCharacter
    /// The agent's chat (a session with purpose "duo").
    var sessionID = UUID()
    var created = Date()
    /// It finished something the user hasn't looked at yet.
    var unseen = false
    /// The computer's folder name, "<name>_computer" (older agents used their id until they're migrated).
    var folder: String?

    var computer: URL { DuoStore.computers.appendingPathComponent(folder ?? id.uuidString, isDirectory: true) }
}

struct DuoTodo: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var detail: String
    var due: Date?
    var agent: UUID
    var created = Date()
    /// When the agent picked it up (it leaves the list when the agent finishes).
    var started: Date?
}

/// What an agent tells the user when it finishes a to-do.
struct DuoReport: Codable, Identifiable, Equatable {
    var id = UUID()
    var agent: UUID
    var task: String
    var summary: String
    var failed = false
    var date = Date()
}

enum DuoStore {
    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("duo", isDirectory: true)) }
    static var computers: URL { CodePaths.dir(folder.appendingPathComponent("computers", isDirectory: true)) }

    private static func load<T: Decodable>(_ name: String) -> T? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let url = folder.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let v = try? dec.decode(T.self, from: data) { return v }
        // Unreadable: kept aside, or the next save would replace every agent with an empty list.
        try? FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("\(name).bad-\(Int(Date().timeIntervalSince1970))"))
        return nil
    }

    private static func save<T: Encodable>(_ value: T, _ name: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    static func agents() -> [DuoAgent] { load("agents.json") ?? [] }
    static func save(agents: [DuoAgent]) { save(agents, "agents.json") }
    static func todos() -> [DuoTodo] { load("todos.json") ?? [] }
    static func save(todos: [DuoTodo]) { save(todos, "todos.json") }
    static func reports() -> [DuoReport] { load("reports.json") ?? [] }
    static func save(reports: [DuoReport]) { save(reports, "reports.json") }

    /// "<name>_computer", or "<name>_computer 2"… when another agent already has that name.
    static func folderName(for name: String, except: URL? = nil) -> String {
        let base = name.safeFileName.replacingOccurrences(of: ".", with: "-") + "_computer"
        var candidate = base
        var n = 2
        while FileManager.default.fileExists(atPath: computers.appendingPathComponent(candidate).path),
              computers.appendingPathComponent(candidate).standardizedFileURL != except?.standardizedFileURL {
            candidate = "\(base) \(n)"; n += 1
        }
        return candidate
    }

    /// Agents made before computers were named after them: rename the folder to "<name>_computer" and point the
    /// agent's chat (its project path, system prompt and saved file paths) at the new place.
    static func migrateComputerNames(_ agents: inout [DuoAgent]) -> Bool {
        var changed = false
        for i in agents.indices where agents[i].folder == nil {
            let old = agents[i].computer
            let name = folderName(for: agents[i].name)
            let new = computers.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: old.path) {
                guard (try? FileManager.default.moveItem(at: old, to: new)) != nil else { continue }
            }
            agents[i].folder = name
            changed = true
            let session = CodePaths.sessions.appendingPathComponent("\(agents[i].sessionID.uuidString).json")
            if var text = try? String(contentsOf: session, encoding: .utf8) {
                // JSONEncoder writes "/" as "\/", so replace both spellings of the old path.
                let oldPath = old.standardizedFileURL.path, newPath = new.standardizedFileURL.path
                text = text.replacingOccurrences(of: oldPath, with: newPath)
                    .replacingOccurrences(of: oldPath.replacingOccurrences(of: "/", with: "\\/"),
                                          with: newPath.replacingOccurrences(of: "/", with: "\\/"))
                try? text.write(to: session, atomically: true, encoding: .utf8)
            }
        }
        return changed
    }

    /// A fresh computer: the usual folders and a note on how it works.
    static func setUpComputer(_ agent: DuoAgent) {
        for sub in ["Desktop", "Documents", "Downloads"] {
            CodePaths.dir(agent.computer.appendingPathComponent(sub, isDirectory: true))
        }
        let readme = agent.computer.appendingPathComponent("Desktop/Welcome.md")
        if !FileManager.default.fileExists(atPath: readme.path) {
            try? """
            # \(agent.name)'s computer

            This folder is \(agent.name)'s own computer. Drop folders here (or in Files) to give \(agent.name) something \
            to work on; everything it makes stays here.
            """.write(to: readme, atomically: true, encoding: .utf8)
        }
    }
}

enum DuoPrompt {
    /// The coding tools (shell runs sandboxed in the computer folder), documents, web pages and connectors.
    static func tools(images: Bool) -> [[String: Any]] {
        ToolCatalog.definitions(mode: .auto, images: images, ios: false)
            + [CoworkTools.readDocument, CoworkTools.searchDocuments, CoworkTools.writeDocument, CoworkTools.fetchURL]
    }

    static func build(name: String, brief: String, computer: URL) -> String {
        let ws = Workspace(root: computer)
        var parts = ["""
        You are \(name), one of the user's Duo agents in Asteral: an autonomous assistant with a computer of your own. \
        You run on the user's Mac, on a local model.
        """]
        let b = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        if !b.isEmpty { parts.append("# Who you are (written by the user)\n" + b) }
        parts.append("""
        # Your computer
        Your computer is this folder: \(computer.path). It has Desktop, Documents and Downloads, and the user may drop \
        their own folders into it for you to work on (to fix a bug, tidy, summarize…). Everything you make stays in it.
        - Commands run in a macOS sandbox: you can read and write only inside your computer, and the shell can only \
        reach localhost. Don't try to work around it.
        - For the internet, use fetch_url (pages and files as text).
        - The user can watch your screen and take control when you're not working; they see your commands and files.

        # How you work
        - Tasks come from this chat or from the user's to-do list. Work autonomously and finish them end to end; the \
        user is usually away. Only stop to ask when you're truly blocked, and then ask one clear question.
        - For anything with several steps, plan with todo_write and keep it current.
        - Make real results: documents, decks and spreadsheets with write_document, code and data files with the file \
        tools, and create_artifact for a page the user should look at. Read documents with read_document.
        - Connector tools (mail, messages, calendars, notes), when there are any: use them to see what's pending or \
        coming up. Never send a message, accept an invitation, or change anything outside your computer without the \
        user's yes in this chat. If a meeting is coming up and they'll need something (a deck, notes), offer to make it.
        - Never invent facts, figures or names; say what you couldn't find.

        # Reporting
        End every task with a short report in this shape:
        **Done:** what you did, in one or two sentences.
        **Results:** the files you made (paths), or "None".
        **While you were away:** anything notable you came across, or "Nothing new".
        **Needs you:** a question or decision for the user, or "Nothing".
        """)
        parts.append("# Your computer now\n" + ws.tree(depth: 2, maxEntries: 120))
        return parts.joined(separator: "\n\n")
    }

    static func taskMessage(_ todo: DuoTodo) -> String {
        var text = "From your to-do list: **\(todo.title)**"
        let d = todo.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { text += "\n\n" + d }
        if let due = todo.due { text += "\n\nDue \(due.formatted(date: .abbreviated, time: .shortened))." }
        text += "\n\nWork on it now, on your own, and finish with your report."
        return text
    }
}

/// Duo's state: agents, the to-do list, reports, and who has the computer.
@MainActor
final class DuoModel: ObservableObject {
    @Published var agents: [DuoAgent] = {
        var list = DuoStore.agents()
        if DuoStore.migrateComputerNames(&list) { DuoStore.save(agents: list) }
        return list
    }()
    @Published var todos: [DuoTodo] = DuoStore.todos()
    @Published var reports: [DuoReport] = DuoStore.reports()
    @Published var selected: UUID?
    /// The To do page instead of an agent's chat.
    @Published var showTodo = false
    @Published var showNewAgent = false
    @Published var showNewTodo = false
    /// The agent whose computer the user has taken control of (agents don't start tasks while it's taken).
    @Published var controlled: UUID?

    func agent(_ id: UUID?) -> DuoAgent? { agents.first { $0.id == id } }
    func saveAgents() { DuoStore.save(agents: agents) }
    func saveTodos() { DuoStore.save(todos: todos) }
    func saveReports() { DuoStore.save(reports: reports) }
}

extension CodeApp {
    func duoSession(_ agent: DuoAgent) -> AgentSession {
        var r = SessionRecord(id: agent.sessionID, title: agent.name, project: agent.computer.path)
        r.purpose = "duo"
        r.mode = .auto
        r.effort = settings.defaultEffort
        r.duo = DuoOptions(name: agent.name, brief: agent.brief, character: agent.character)
        let record = sessionRecord(agent.sessionID, fallback: r)
        let s = liveSession(record)
        s.writeRoot = agent.computer
        return s
    }

    @discardableResult
    func newDuo(name: String, brief: String, character: DuoCharacter) -> DuoAgent {
        var agent = DuoAgent(name: name, brief: brief, character: character)
        agent.folder = DuoStore.folderName(for: name)
        DuoStore.setUpComputer(agent)
        duo.agents.append(agent)
        duo.saveAgents()
        _ = duoSession(agent)
        openDuo(agent.id)
        return agent
    }

    func openDuo(_ id: UUID) {
        duo.selected = id
        duo.showTodo = false
        if let i = duo.agents.firstIndex(where: { $0.id == id }), duo.agents[i].unseen {
            duo.agents[i].unseen = false
            duo.saveAgents()
        }
    }

    func deleteDuo(_ id: UUID) {
        guard let agent = duo.agent(id) else { return }
        if let s = liveSession(id: agent.sessionID) { s.stop() }
        forget(agent.sessionID)
        SessionStore.delete(agent.sessionID)
        try? FileManager.default.removeItem(at: agent.computer)
        duo.agents.removeAll { $0.id == id }
        duo.todos.removeAll { $0.agent == id }
        duo.reports.removeAll { $0.agent == id }
        duo.saveAgents(); duo.saveTodos(); duo.saveReports()
        if duo.selected == id { duo.selected = duo.agents.first?.id }
        if duo.controlled == id { duo.controlled = nil }
    }

    func duoMood(_ agent: DuoAgent) -> DuoMood {
        guard engine.state == .ready else { return .sleeping }
        guard let s = liveSession(id: agent.sessionID) else { return .idle }
        if s.pendingPermission != nil { return .waiting }
        if case .failed = s.activity { return .error }
        if s.running, s.activity == .thinking { return .thinking }
        return s.running ? .working : .idle
    }

    /// The to-do runner, every few seconds while the app is open: an agent that's free (engine on, nothing running,
    /// computer not taken) picks up its next task, earliest due first; one task runs at a time. A finished task
    /// leaves the list and the agent's report waits for the user.
    func duoTick() {
        // Finished tasks.
        for todo in duo.todos where todo.started != nil {
            guard let agent = duo.agent(todo.agent) else { continue }
            let s = duoSession(agent)
            guard !s.running else { continue }
            let after = s.record.items.last { $0.kind == .user }.map { $0.date >= todo.started!.addingTimeInterval(-1) } ?? false
            guard after else { continue }
            let answer = s.record.items.last { $0.kind == .assistant }?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var failed = answer.isEmpty
            if case .failed = s.activity { failed = true }
            duo.reports.insert(DuoReport(agent: agent.id, task: todo.title,
                                         summary: failed ? "Stopped before finishing. Open the chat to see where it got to." : answer,
                                         failed: failed), at: 0)
            duo.todos.removeAll { $0.id == todo.id }
            if let i = duo.agents.firstIndex(where: { $0.id == agent.id }), duo.selected != agent.id || space != .duo {
                duo.agents[i].unseen = true
            }
            duo.saveTodos(); duo.saveReports(); duo.saveAgents()
            NSApp.requestUserAttention(.informationalRequest)
            Notifier.shared.tell(failed ? .failed : .finished(seconds: todo.started.map { Date().timeIntervalSince($0) } ?? 0), s)
        }
        // Start the next one (one at a time, so agents don't compete for the engine).
        guard engine.state == .ready, !duo.todos.contains(where: { $0.started != nil }) else { return }
        let waiting = duo.todos.filter { $0.started == nil }
            .sorted { ($0.due ?? .distantFuture, $0.created) < ($1.due ?? .distantFuture, $1.created) }
        for todo in waiting {
            guard let agent = duo.agent(todo.agent), duo.controlled != agent.id else { continue }
            let s = duoSession(agent)
            guard !s.running, s.pendingPermission == nil else { continue }
            guard let i = duo.todos.firstIndex(where: { $0.id == todo.id }) else { continue }
            duo.todos[i].started = Date()
            duo.saveTodos()
            // Nobody is watching a to-do: it can't ask, and any pause stops it (fail closed).
            s.send(DuoPrompt.taskMessage(todo), unattended: true)
            return
        }
    }
}
