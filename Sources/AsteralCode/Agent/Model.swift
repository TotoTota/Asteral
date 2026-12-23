import Foundation

/// One message in the OpenAI Chat format the gateway speaks.
struct APIMessage: Codable, Equatable {
    var role: String // system, user, assistant, tool
    var content: String
    var reasoning: String?
    var toolCalls: [ToolCall]?
    var toolCallID: String?
    /// Image attachments (paths inside data/code/attachments), sent as image_url parts.
    var images: [String]?

    struct ToolCall: Codable, Equatable {
        var id: String
        var name: String
        var arguments: String // JSON text
    }

    var json: [String: Any] {
        var d: [String: Any] = ["role": role, "content": content]
        if let images, !images.isEmpty {
            var parts: [[String: Any]] = [["type": "text", "text": content]]
            for path in images {
                guard let data = FileManager.default.contents(atPath: path) else { continue }
                parts.append(["type": "image_url", "image_url": ["url": "data:image/png;base64," + data.base64EncodedString()]])
            }
            d["content"] = parts
        }
        if let reasoning, !reasoning.isEmpty { d["reasoning_content"] = reasoning }
        if let toolCalls, !toolCalls.isEmpty {
            d["tool_calls"] = toolCalls.map {
                ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments]]
            }
        }
        if let toolCallID { d["tool_call_id"] = toolCallID }
        return d
    }
}

/// What the conversation shows. Separate from the API messages: one tool card per call, notices, verify runs.
struct TranscriptItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case user, assistant, tool, notice, verify, plan, safety, pins }
    enum Status: String, Codable { case pending, awaitingPermission, running, done, failed, denied, cancelled }

    var id = UUID()
    var kind: Kind
    var text = ""
    var thinking = ""
    var date = Date()
    // Tool cards
    var toolName: String?
    var toolCallID: String?
    var title: String?
    var detail: String? // command, path, pattern…
    var output: String?
    var status: Status?
    var diff: [DiffLine]?
    var added = 0
    var removed = 0
    // Answer stats
    var stats: String?
    var images: [String]?
    /// User messages: when the agent finished working on this prompt.
    var ended: Date?
    /// Tool calls: how long the tool ran.
    var durationMs: Double?
    /// Safety cards: what the harness measured (task reports), or a pause waiting for the user.
    var safety: ChangeReport?
    /// Pinned-requirements cards: the list as it was then.
    var pins: [Requirement]?
    /// Files and artifacts this step made ("file:<path>", "artifact:<id>"), shown as cards (UI/MadeFiles.swift).
    var made: [String]?
}

struct TodoItem: Codable, Equatable, Identifiable {
    var id: String { content }
    var content: String
    var status: String // pending, in_progress, completed
}

enum AgentMode: String, Codable, CaseIterable, Identifiable {
    case ask, acceptEdits, plan, auto
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return "Ask before changes"
        case .acceptEdits: return "Accept edits"
        case .plan: return "Plan"
        case .auto: return "Auto"
        }
    }
    var short: String {
        switch self {
        case .ask: return "Ask"
        case .acceptEdits: return "Accept edits"
        case .plan: return "Plan"
        case .auto: return "Auto"
        }
    }
    var symbol: String {
        switch self {
        case .ask: return "hand.raised"
        case .acceptEdits: return "pencil.and.list.clipboard"
        case .plan: return "map"
        case .auto: return "bolt"
        }
    }
    var blurb: String {
        switch self {
        case .ask: return "Asks before editing files or running commands"
        case .acceptEdits: return "Edits files freely, asks before commands"
        case .plan: return "Reads and plans only, then asks you to approve"
        case .auto: return "Runs everything without asking"
        }
    }
}

/// A saved session: the API conversation, what the transcript shows, and every file it changed.
struct SessionRecord: Codable, Identifiable {
    var id = UUID()
    var title = "New session"
    var project: String
    var created = Date()
    var updated = Date()
    var mode: AgentMode = .ask
    var effort: String = "medium"
    /// Asteral's id of the model that last answered here.
    var model: String?
    /// Pages web searches found in this chat (Nova may open them without asking).
    var webResults: [String]?
    var messages: [APIMessage] = []
    var items: [TranscriptItem] = []
    var todos: [TodoItem] = []
    /// Original contents of each file the session touched (nil = the file did not exist).
    var originals: [String: String?] = [:]
    var promptTokens = 0
    /// One per user message: what to restore when rewinding to it.
    var checkpoints: [Checkpoint] = []
    /// "code", "design" or "design-system". Only code sessions appear in the Code sidebar.
    var purpose = "code"
    /// The system prompt as first built, reused for every request so the prompt prefix (and the engine's cache)
    /// stays the same all session; rebuilt only when what it depends on changes (mode, lock).
    var systemPrompt: String?
    var systemKey: String?
    /// Memory files loaded into this session (system prompt and nested folders), for the context popover.
    var memoryFiles: [String] = []
    /// Cowork tasks: web access, schedule, kept changes.
    var cowork: CoworkOptions?
    /// Duo agents: who the agent is (its name and the brief the user wrote).
    var duo: DuoOptions?
    /// Old pinned requirements (feature removed; kept so saved sessions decode) (see Requirement).
    var pinned: [Requirement] = []
    /// Code sessions with their own copy of the project (`project` stays the folder it belongs to).
    var worktree: Worktree?
    /// The folder the session works in.
    var workFolder: String { worktree?.path ?? project }
    /// The user named this chat, so it keeps that name.
    var named: Bool?

    init(id: UUID = UUID(), title: String = "New session", project: String) {
        self.id = id; self.title = title; self.project = project
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Session"
        project = try c.decode(String.self, forKey: .project)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? Date()
        mode = try c.decodeIfPresent(AgentMode.self, forKey: .mode) ?? .ask
        effort = try c.decodeIfPresent(String.self, forKey: .effort) ?? "medium"
        model = try c.decodeIfPresent(String.self, forKey: .model)
        webResults = try c.decodeIfPresent([String].self, forKey: .webResults)
        messages = try c.decodeIfPresent([APIMessage].self, forKey: .messages) ?? []
        items = try c.decodeIfPresent([TranscriptItem].self, forKey: .items) ?? []
        todos = try c.decodeIfPresent([TodoItem].self, forKey: .todos) ?? []
        originals = try c.decodeIfPresent([String: String?].self, forKey: .originals) ?? [:]
        promptTokens = try c.decodeIfPresent(Int.self, forKey: .promptTokens) ?? 0
        checkpoints = try c.decodeIfPresent([Checkpoint].self, forKey: .checkpoints) ?? []
        purpose = try c.decodeIfPresent(String.self, forKey: .purpose) ?? "code"
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt)
        systemKey = try c.decodeIfPresent(String.self, forKey: .systemKey)
        memoryFiles = try c.decodeIfPresent([String].self, forKey: .memoryFiles) ?? []
        cowork = try c.decodeIfPresent(CoworkOptions.self, forKey: .cowork)
        duo = try c.decodeIfPresent(DuoOptions.self, forKey: .duo)
        pinned = try c.decodeIfPresent([Requirement].self, forKey: .pinned) ?? []
        worktree = try c.decodeIfPresent(Worktree.self, forKey: .worktree)
        named = try c.decodeIfPresent(Bool.self, forKey: .named)
    }
}

/// The state just before a user message. `files` holds, for every file changed after this point,
/// its content at this point (nil = it didn't exist), so rewinding can put it back.
struct Checkpoint: Codable, Identifiable, Equatable {
    var id = UUID()
    var itemID: UUID
    var itemCount: Int
    var messageCount: Int
    var todos: [TodoItem]
    var prompt: String
    var files: [String: String?] = [:]
    var date = Date()
    /// When each file in `files` was first changed (orders edits against shell commands on rewind).
    var editTimes: [String: Double]?
    /// What shell commands changed after this checkpoint, in order.
    var shell: [ShellChange]?
    /// The project clone taken before this message's task (Undo task / Undo session restore it).
    var taskCheckpoint: String?
    /// The pinned requirements before this message (restored by a conversation rewind).
    var pinned: [Requirement]?
}

/// A line of a unified diff.
struct DiffLine: Codable, Equatable, Hashable {
    enum Kind: String, Codable { case context, added, removed, hunk }
    var kind: Kind
    var text: String
    var oldLine: Int?
    var newLine: Int?
}
