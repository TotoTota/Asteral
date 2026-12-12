import Foundation

/// A read-only explorer with its own context window. The main agent delegates focused questions to it
/// (`task` tool) and gets back a short report, so its own context stays small. Several run in parallel.
@MainActor
final class SubAgent {
    private let client: LLMClient
    private let workspace: Workspace
    private let effort: String
    private let shell: Shell
    private let onLog: (String) -> Void
    private let locked: Bool

    init(client: LLMClient, workspace: Workspace, effort: String, locked: Bool = false, policy: Sandbox.Policy, onLog: @escaping (String) -> Void) {
        self.client = client
        self.workspace = workspace
        self.effort = effort
        self.locked = locked
        self.shell = Shell(cwd: workspace.root)
        // Sub-agents are read-only explorers: their sandbox can't write anywhere in the project.
        var p = policy
        p.readOnly = true
        shell.policy = p
        self.onLog = onLog
    }

    static let tools: [[String: Any]] = [ToolCatalog.searchCode, ToolCatalog.readFile, ToolCatalog.listDir, ToolCatalog.globTool, ToolCatalog.grepTool, ToolCatalog.bash]

    private var systemPrompt: String {
        var parts = ["""
        You are a research sub-agent of Asteral Code. The main coding agent delegated one focused question about this \
        codebase to you. Investigate with the read-only tools: search broadly first (grep, glob, list_dir), then read the \
        relevant code. Call independent tools in parallel. You cannot change anything; bash only runs read-only commands.

        Finish with a concise report (under 400 words) and no preamble:
        - the direct answer;
        - the relevant locations as `path:line` with one line on what each does;
        - facts the main agent needs to act (signatures, conventions, gotchas).
        Never guess: if you couldn't find something, say so.
        """]
        parts.append("# Project files\n" + workspace.tree(depth: 2, maxEntries: 120))
        if let memory = ProjectMemory.initial(workspace.root) { parts.append(memory.section) }
        return parts.joined(separator: "\n\n")
    }

    func run(_ task: String) async throws -> String {
        var messages = [APIMessage(role: "system", content: systemPrompt), APIMessage(role: "user", content: task)]
        for turn in 0..<24 {
            try Task.checkCancellation()
            let final = turn == 23
            if final { messages.append(APIMessage(role: "user", content: "Stop investigating and write your report now.")) }
            let r = try await client.stream(messages: messages, tools: final ? [] : Self.tools, effort: effort, maxTokens: 8192) { _ in }
            messages.append(APIMessage(role: "assistant", content: r.content, reasoning: r.reasoning,
                                       toolCalls: r.toolCalls.isEmpty ? nil : r.toolCalls))
            if r.toolCalls.isEmpty { return r.content.isEmpty ? "(The sub-agent returned no report.)" : r.content }
            for call in r.toolCalls {
                let args = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
                let label = (args["path"] as? String) ?? (args["pattern"] as? String) ?? (args["command"] as? String) ?? ""
                onLog("\(call.name) \(label)")
                let output = await perform(call.name, args)
                messages.append(APIMessage(role: "tool", content: output, toolCallID: call.id))
            }
        }
        return "(The sub-agent ran out of turns.)"
    }

    private func perform(_ tool: String, _ a: [String: Any]) async -> String {
        let ws = workspace
        if locked, let p = a["path"] as? String, !ws.isInside(ws.resolve(p)) {
            return "Error: this workspace is locked to its folder; \(p) is outside it."
        }
        do {
            switch tool {
            case "search_code":
                let q = a["query"] as? String ?? "", n = min(20, a["max_results"] as? Int ?? 8)
                return await Task.detached { CodeIndex.for(ws).report(q, limit: n) }.value
            case "read_file":
                let url = ws.resolve(a["path"] as? String ?? "")
                let offset = max(1, a["offset"] as? Int ?? 1), limit = min(2000, max(1, a["limit"] as? Int ?? 800))
                return try await Task.detached { try AgentSession.readNumbered(url, offset: offset, limit: limit, ws: ws).text }.value
            case "list_dir":
                let url = (a["path"] as? String).map(ws.resolve) ?? ws.root
                let depth = min(4, max(1, a["depth"] as? Int ?? 2))
                return await Task.detached { ws.tree(of: url, depth: depth, maxEntries: 300) }.value
            case "glob":
                let pattern = a["pattern"] as? String ?? "*", base = a["path"] as? String
                let files = await Task.detached { ws.glob(pattern, in: base) }.value
                return files.isEmpty ? "No files match." : files.prefix(200).joined(separator: "\n")
            case "grep":
                let pattern = a["pattern"] as? String ?? "", base = a["path"] as? String, g = a["glob"] as? String
                let ci = a["case_insensitive"] as? Bool ?? false, max = min(200, a["max_results"] as? Int ?? 80)
                let hits = try await Task.detached { try ws.grep(pattern, in: base, fileGlob: g, caseInsensitive: ci, maxHits: max) }.value
                return hits.isEmpty ? "No matches." : hits.map { "\($0.file):\($0.line): \($0.text)" }.joined(separator: "\n")
            case "bash":
                let command = a["command"] as? String ?? ""
                guard Permission.isReadOnly(command) else {
                    return "Error: sub-agents can only run read-only commands (ls, git status/log/diff, cat…)."
                }
                let r = await shell.run(command, timeout: 60)
                return "Exit code \(r.exitCode)\n" + r.output.trimmedMiddle(12_000)
            default:
                return "Error: \(tool) isn't available to sub-agents."
            }
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }
}
