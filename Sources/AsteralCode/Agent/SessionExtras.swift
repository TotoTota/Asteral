import Foundation

// Claude Code's composer extras: the rewind list, the context meter, messages queued while Nova works, a suggested
// next prompt, ask_user question cards, line comments on changes, and turning skills on and off. The types and the
// pure logic are here; the session state they use is in AgentSession.swift.

extension AgentSession {
    /// A message typed while Nova works; it's sent when the turn ends.
    struct QueuedMessage: Identifiable, Equatable {
        var id = UUID()
        var text: String
        var images: [String] = []
    }

    /// An ask_user question waiting for the user's answer.
    struct PendingQuestion: Equatable {
        let itemID: UUID
        let question: String
        let options: [String]
    }

    /// A comment on a line of the Changes view.
    struct ReviewComment: Identifiable, Equatable {
        var id = UUID()
        var path: String
        var line: Int?
        var code: String
        var text: String

        /// All comments as one message: file and line, the line itself, then the comment.
        static func message(_ comments: [ReviewComment], relative: (String) -> String) -> String {
            let n = comments.count
            var out = "Review comments on your changes (\(n) comment\(n == 1 ? "" : "s")). Address each one, then tell me what you changed.\n"
            for c in comments {
                let place = relative(c.path) + (c.line.map { ":\($0)" } ?? "")
                let code = c.code.trimmingCharacters(in: .whitespaces)
                out += "\n- \(place)" + (code.isEmpty ? "" : " `\(code.prefix(160))`") + "\n  \(c.text)"
            }
            return out
        }
    }
}

// MARK: Context

/// What fills the context window, by part.
struct ContextBreakdown: Equatable {
    struct Part: Equatable, Identifiable {
        var id: String { name }
        let name: String
        var tokens: Int
        let detail: String
    }
    var parts: [Part]
    /// Tokens in use: the last request's prompt as the engine counted it, or the estimate before any request.
    var used: Int
    var window: Int
    /// `used` is the engine's count (the parts are scaled to it).
    var measured: Bool
    var free: Int { max(0, window - used) }
    var share: Double { window > 0 ? min(1, Double(used) / Double(window)) : 0 }

    /// About 3.6 characters per token for English and code.
    static func tokens(_ chars: Int) -> Int { Int((Double(max(0, chars)) / 3.6).rounded()) }

    static func make(system: String, memoryChars: Int, tools: [[String: Any]], messages: [APIMessage], measured: Int, window: Int) -> ContextBreakdown {
        let toolChars = tools.reduce(0) { n, t in n + ((try? JSONSerialization.data(withJSONObject: t))?.count ?? 0) }
        var conversation = 0, results = 0, attached = 0, images = 0
        for m in messages {
            if m.role == "tool" { results += m.content.count; continue }
            let files = attachedChars(m.content)
            attached += files
            conversation += m.content.count - files + (m.toolCalls ?? []).reduce(0) { $0 + $1.name.count + $1.arguments.count }
            images += m.images?.count ?? 0
        }
        let memory = min(memoryChars, system.count)
        var parts = [
            Part(name: "System prompt", tokens: tokens(system.count - memory), detail: "Nova's instructions and the project snapshot"),
            Part(name: "Memory files", tokens: tokens(memory), detail: "ASTERAL.md and other instruction files"),
            Part(name: "Tools", tokens: tokens(toolChars), detail: "\(tools.count) tool\(tools.count == 1 ? "" : "s") Nova can call"),
            Part(name: "Messages", tokens: tokens(conversation), detail: "Your messages and Nova's replies"),
            Part(name: "Tool results", tokens: tokens(results), detail: "Files read, searches and command output"),
            Part(name: "Files and images", tokens: tokens(attached) + images * 800, detail: "@-mentioned files and attachments"),
        ]
        let estimate = parts.reduce(0) { $0 + $1.tokens }
        guard measured > 0, estimate > 0 else { return ContextBreakdown(parts: parts, used: estimate, window: window, measured: false) }
        // The engine's count is the truth; the estimate only decides how it splits. The parts add up exactly.
        var left = measured
        for i in parts.indices {
            let share = i == parts.count - 1 ? left : Int((Double(parts[i].tokens) * Double(measured) / Double(estimate)).rounded())
            parts[i].tokens = max(0, min(share, left))
            left -= parts[i].tokens
        }
        return ContextBreakdown(parts: parts, used: measured, window: window, measured: true)
    }

    /// Characters inside the file, folder and codebase blocks that @-mentions add to a message.
    static func attachedChars(_ text: String) -> Int {
        guard text.contains("</file>") || text.contains("</folder>") || text.contains("</codebase-search>") || text.contains("</attachment") else { return 0 }
        let regex = try! NSRegularExpression(pattern: #"(?s)<(file|folder|codebase-search|attachment)\b[^>]*>.*?</\1>"#)
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reduce(0) { $0 + $1.range.length }
    }

    /// The /context answer.
    var report: String {
        let pct = Int((share * 100).rounded())
        var out = window > 0
            ? "**Context:** \(used.formatted()) of \(window.formatted()) tokens (\(pct)%)" + (measured ? "" : ", estimated")
            : "**Context:** about \(used.formatted()) tokens (the engine's window size isn't known yet)"
        out += "\n" + parts.filter { $0.tokens > 0 }.map { "\n- \($0.name): \($0.tokens.formatted())" }.joined()
        if window > 0 { out += "\n- Free: \(free.formatted())" }
        out += "\n\n/compact frees space; /rewind can summarize from an earlier message."
        return out
    }
}

// MARK: Next prompt

/// A next prompt for the empty box after a turn, without asking the model: the offer at the end of Nova's answer
/// ("Want me to add tests?" → "Add tests"), else a small fixed set after code changes.
enum NextPrompt {
    private static let offers = [
        #"(?i)\b(?:would you like|do you want|want) me to ([^.?!\n]{4,90})\?"#,
        #"(?i)\bshall I ([^.?!\n]{4,90})\?"#,
        #"(?i)\bshould I ([^.?!\n]{4,90})\?"#,
        #"(?i)\bnext,? (?:we|I) (?:could|can|should) ([^.?!\n]{4,90})"#,
        #"(?i)\bI can also ([^.?!\n]{4,90})"#,
    ]

    static func suggest(answer: String, editedFiles: Bool, hasTests: Bool, testsRanAutomatically: Bool, isGitRepo: Bool) -> String? {
        // Only the end of the answer: an offer made early on was usually already acted on.
        let tail = String(answer.suffix(600))
        var best: (pos: Int, text: String)?
        for p in offers {
            let regex = try! NSRegularExpression(pattern: p)
            for m in regex.matches(in: tail, range: NSRange(tail.startIndex..., in: tail)) {
                guard let r = Range(m.range(at: 1), in: tail) else { continue }
                if best == nil || m.range.location > best!.pos { best = (m.range.location, String(tail[r])) }
            }
        }
        if let raw = best?.text, let s = clean(raw) { return s }
        guard editedFiles else { return nil }
        if hasTests && !testsRanAutomatically { return "Run the tests" }
        if isGitRepo { return "Commit these changes" }
        return nil
    }

    /// "go ahead and add tests for the parser for you" → "Add tests for the parser".
    static func clean(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:")))
        for lead in ["go ahead and ", "also ", "now ", "then "] where s.lowercased().hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        for tail in [" for you", " as well", " too", " next", " now"] where s.lowercased().hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
        s = s.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
        // A choice ("A or B") or something long isn't a prompt the user would send as it is.
        guard s.count >= 4, s.count <= 80, !s.lowercased().hasPrefix("know"), !s.lowercased().hasPrefix("explain anything") else { return nil }
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

// MARK: ask_user

extension ToolCatalog {
    static let askUser = fn("ask_user", """
    Ask the user a question and wait for the answer, when you can't go on well without their choice: which approach, \
    which file or folder, what format or tone. Give 2 to 4 short options; the user can also type their own answer, \
    which comes back as this tool's result. Ask one question at a time and only when it changes the result. Never use \
    it to ask permission for a tool call or to present a plan (use exit_plan_mode for plans).
    """, [
        "question": ["type": "string", "description": "The question, short and specific"],
        "options": ["type": "array", "items": ["type": "string"], "description": "2 to 4 short answers to choose from"],
    ], required: ["question", "options"])
}

// MARK: Skills on and off, import, removal

/// The skills the user turned off (Customize > Skills): hidden from the prompt, the / menu and use_skill.
enum SkillPrefs {
    static var file: URL { CoworkSkills.folder.appendingPathComponent(".disabled.json") }

    static var disabled: Set<String> {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(list)
    }

    static func isEnabled(_ name: String) -> Bool { !disabled.contains(name.lowercased()) }

    static func setEnabled(_ name: String, _ on: Bool) {
        var d = disabled
        if on { d.remove(name.lowercased()) } else { d.insert(name.lowercased()) }
        try? JSONEncoder().encode(d.sorted()).write(to: file, options: .atomic)
    }
}

extension CoworkSkills {
    /// The skills that are on.
    static func enabled() -> [CoworkSkill] {
        let off = SkillPrefs.disabled
        return all().filter { !off.contains($0.name.lowercased()) }
    }

    struct ImportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Imports a skill from a folder with a SKILL.md, or a .zip (or .skill) file containing one. Returns its name.
    @discardableResult
    static func importSkill(from source: URL) throws -> String {
        let fm = FileManager.default
        var root = source
        var temp: URL?
        defer { if let temp { try? fm.removeItem(at: temp) } }
        if ["zip", "skill"].contains(source.pathExtension.lowercased()) {
            let t = fm.temporaryDirectory.appendingPathComponent("skill-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: t, withIntermediateDirectories: true)
            temp = t
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", source.path, t.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw ImportError(message: "\(source.lastPathComponent) couldn't be unzipped.") }
            root = t
        }
        guard let file = skillFile(in: root) else {
            throw ImportError(message: "There's no SKILL.md in \(source.lastPathComponent). A skill is a folder with a SKILL.md inside.")
        }
        let dir = file.deletingLastPathComponent()
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let (meta, _) = frontMatter(text)
        let fallback = dir.standardizedFileURL == root.standardizedFileURL && temp != nil ? source.deletingPathExtension().lastPathComponent : dir.lastPathComponent
        let base = (meta["name"] ?? fallback).lowercased().replacingOccurrences(of: " ", with: "-").safeFileName
        guard !base.isEmpty else { throw ImportError(message: "The skill has no name.") }
        var name = base, n = 2
        while fm.fileExists(atPath: folder.appendingPathComponent(name).path) { name = "\(base)-\(n)"; n += 1 }
        try fm.copyItem(at: dir, to: folder.appendingPathComponent(name, isDirectory: true))
        // The folder may be renamed (a name taken): keep the front matter's name in step.
        if name != base || meta["name"] == nil {
            let target = folder.appendingPathComponent(name).appendingPathComponent(file.lastPathComponent)
            let body = text.hasPrefix("---") ? text : "---\nname: \(name)\ndescription: \n---\n\n" + text
            let fixed = body.replacingOccurrences(of: "name: \(meta["name"] ?? "")\n", with: "name: \(name)\n")
            try? fixed.write(to: target, atomically: true, encoding: .utf8)
        }
        return name
    }

    /// SKILL.md at the top, or the first one a few folders down (zips often wrap the folder in another).
    static func skillFile(in root: URL) -> URL? {
        let fm = FileManager.default
        for n in ["SKILL.md", "skill.md", "Skill.md"] where fm.fileExists(atPath: root.appendingPathComponent(n).path) { return root.appendingPathComponent(n) }
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return nil }
        let base = root.standardizedFileURL.pathComponents.count
        for case let u as URL in e {
            if u.lastPathComponent == "__MACOSX" || u.lastPathComponent.hasPrefix(".") { e.skipDescendants(); continue }
            if u.standardizedFileURL.pathComponents.count - base > 3 { e.skipDescendants(); continue }
            if u.lastPathComponent.lowercased() == "skill.md" { return u }
        }
        return nil
    }

    /// Moves one of the user's skills to the Trash (built-in skills can only be turned off).
    static func remove(_ skill: CoworkSkill) throws {
        guard !skill.builtIn else { throw ImportError(message: "Built-in skills can be turned off, not removed.") }
        try FileManager.default.trashItem(at: skill.folder, resultingItemURL: nil)
        SkillPrefs.setEnabled(skill.name, true)
    }
}

/// The built-in skill behind "Create with Nova": a short interview, then a SKILL.md in the skills folder.
enum SkillCreator {
    static let name = "skill-creator"
    static let description = "Create a new skill: asks a few questions, then writes its SKILL.md."
    static let body = """
    # Creating a skill

    A skill is a folder in the skills folder (its path is given with this skill) holding a SKILL.md: front matter with \
    a name and a one-line description, then the instructions Nova follows whenever the skill is loaded.

    1. Interview briefly. Ask at most three short questions, one at a time, with ask_user when the answers can be \
       choices: what kind of work the skill is for and when it should be used, the steps or format to follow, and \
       what to avoid. Skip anything the user already said.
    2. Pick a short lowercase name with dashes (for example weekly-report) that isn't taken: list the skills folder.
    3. Write <name>/SKILL.md in the skills folder (create the <name> folder first if your tools need it):

    ```
    ---
    name: <name>
    description: <one line: what it's for and when to load it>
    ---

    # <Title>

    <The instructions: the steps in order, the format of the result, a short example, and what to watch out for.>
    ```

    - Plain, short sentences; concrete rules ("Titles say the point, not the topic") over general advice.
    - Keep it under about 60 lines; a skill is read every time it's used.
    4. Read the file back and fix anything unclear. Then tell the user it's ready: they use it by typing /<name> in the \
       box (or from the book button), and can turn it off or edit it in Customize > Skills.
    """
}

// MARK: Self-test

enum SessionExtrasTest {
    @MainActor
    static func run(_ check: (Bool, String) -> Void) {
        // Context: the parts add up to the engine's count exactly, and to the estimate before any request.
        let msgs = [APIMessage(role: "user", content: "Fix it\n\n<file path=\"a.swift\">\n" + String(repeating: "let x = 1\n", count: 300) + "</file>"),
                    APIMessage(role: "assistant", content: "Reading.", toolCalls: [.init(id: "1", name: "read_file", arguments: "{\"path\":\"a.swift\"}")]),
                    APIMessage(role: "tool", content: String(repeating: "line\n", count: 900), toolCallID: "1")]
        let tools = ToolCatalog.definitions(mode: .ask)
        let m = ContextBreakdown.make(system: String(repeating: "rule ", count: 2000), memoryChars: 1200, tools: tools, messages: msgs, measured: 12_345, window: 65_536)
        let e = ContextBreakdown.make(system: String(repeating: "rule ", count: 2000), memoryChars: 1200, tools: tools, messages: msgs, measured: 0, window: 65_536)
        check(m.parts.reduce(0) { $0 + $1.tokens } == 12_345 && m.measured && m.free == 65_536 - 12_345
              && e.parts.reduce(0) { $0 + $1.tokens } == e.used && !e.measured
              && e.parts.first { $0.name == "Files and images" }!.tokens > 0 && e.parts.first { $0.name == "Tool results" }!.tokens > 0
              && m.report.contains("Free:"),
              "context: the breakdown's parts add up to the measured total (and to the estimate before a request)")

        // Next prompt: the offer at the end of the answer, else the fixed set after code changes.
        check(NextPrompt.suggest(answer: "Done. Want me to add tests for the parser?", editedFiles: false, hasTests: false, testsRanAutomatically: false, isGitRepo: false) == "Add tests for the parser"
              && NextPrompt.suggest(answer: "Fixed the typo.", editedFiles: true, hasTests: true, testsRanAutomatically: false, isGitRepo: true) == "Run the tests"
              && NextPrompt.suggest(answer: "Fixed the typo.", editedFiles: true, hasTests: true, testsRanAutomatically: true, isGitRepo: true) == "Commit these changes"
              && NextPrompt.suggest(answer: "Here is how it works.", editedFiles: false, hasTests: true, testsRanAutomatically: false, isGitRepo: true) == nil,
              "next prompt: Nova's closing offer becomes the suggestion; after edits, run the tests or commit")

        // ask_user: offered in Code and Cowork, and never needs permission (plan mode included).
        let names = { (defs: [[String: Any]]) in defs.compactMap { ($0["function"] as? [String: Any])?["name"] as? String } }
        let ws = Workspace(root: CodePaths.dir(CodePaths.root.appendingPathComponent(".scratch/selftest-extras", isDirectory: true)))
        defer { try? FileManager.default.removeItem(at: ws.root) }
        check(names(ToolCatalog.definitions(mode: .plan)).contains("ask_user") && names(CoworkTools.taskDefinitions(web: false, video: false)).contains("ask_user")
              && Permission.check(tool: "ask_user", args: [:], mode: .plan, workspace: ws, sessionAllows: [], verifyCommands: []) == .allow,
              "ask_user: a question tool in Code and Cowork that needs no permission")

        // Skills: a skill turned off leaves the prompt list, the / menu and use_skill; on again, it's back.
        let wasOff = SkillPrefs.disabled
        SkillPrefs.setEnabled("docx", false)
        let hidden = !CoworkSkills.enabled().contains { $0.name == "docx" } && CoworkSkills.all().contains { $0.name == "docx" }
            && !AgentSession.skillCommands().contains { $0.0 == "/docx" } && !CoworkSkills.promptList().contains("- docx:") && CoworkSkills.skill("docx") == nil
        SkillPrefs.setEnabled("docx", true)
        let back = CoworkSkills.skill("docx") != nil && AgentSession.skillCommands().contains { $0.0 == "/docx" }
        if wasOff.contains("docx") { SkillPrefs.setEnabled("docx", false) }
        check(hidden && back && CoworkSkills.skill(SkillCreator.name) != nil, "skills: turning one off hides it from the prompt, the / menu and use_skill; skill-creator is built in")

        // Import: a .zip with a SKILL.md inside a folder becomes a skill of its own.
        do {
            let src = ws.root.appendingPathComponent("zipme/standup-notes", isDirectory: true)
            try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
            try? "---\nname: standup-notes\ndescription: Daily standup notes.\n---\n\n# Standup\n".write(to: src.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            let zip = ws.root.appendingPathComponent("standup.zip")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-c", "-k", "--keepParent", src.path, zip.path]
            try? p.run(); p.waitUntilExit()
            let name = try? CoworkSkills.importSkill(from: zip)
            let ok = name.flatMap { CoworkSkills.skill($0) }?.description == "Daily standup notes."
            if let name { try? FileManager.default.removeItem(at: CoworkSkills.folder.appendingPathComponent(name)) }
            check(ok, "skills: Import… unzips a .zip and installs the SKILL.md folder inside it")
        }

        // Rewind (conversation) and the queue, on a session that never talks to a model.
        var r = SessionRecord(project: ws.root.path)
        let u1 = TranscriptItem(kind: .user, text: "First"), u2 = TranscriptItem(kind: .user, text: "Second")
        r.items = [u1, TranscriptItem(kind: .assistant, text: "One"), u2, TranscriptItem(kind: .assistant, text: "Two")]
        r.messages = [APIMessage(role: "user", content: "First"), APIMessage(role: "assistant", content: "One"),
                      APIMessage(role: "user", content: "Second"), APIMessage(role: "assistant", content: "Two")]
        r.checkpoints = [Checkpoint(itemID: u1.id, itemCount: 0, messageCount: 0, todos: [], prompt: "First"),
                         Checkpoint(itemID: u2.id, itemCount: 2, messageCount: 2, todos: [], prompt: "Second")]
        let s = AgentSession(record: r, engine: EngineConnection(), settings: CodeSettings(), mcp: MCPManager())
        defer { SessionStore.delete(r.id) }
        let prompt = s.rewind(to: s.record.checkpoints[1], code: false, conversation: true)
        check(prompt == "Second" && s.record.items.count == 2 && s.record.messages.count == 2 && s.record.checkpoints.count == 1
              && s.record.items.last?.text == "One",
              "rewind: Restore conversation goes back to before the chosen message and returns it for the box")
        s.enqueue("Run the tests")
        s.enqueue("  ")
        s.enqueue("Then commit")
        let firstID = s.queued.first?.id
        s.unqueue(UUID())
        let queuedTwo = s.queued.count == 2
        s.stop()
        check(queuedTwo && firstID != nil && s.queued.isEmpty && s.draft == "Run the tests\n\nThen commit",
              "queue: messages typed while Nova works wait in order; Stop puts them back in the box")
        let msg = AgentSession.ReviewComment.message([.init(path: ws.root.appendingPathComponent("a.py").path, line: 3, code: "x = 1", text: "Use a constant")],
                                                     relative: s.relative)
        check(msg.contains("a.py:3 `x = 1`") && msg.contains("Use a constant"), "review comments: one message with each file, line and comment")
    }
}
