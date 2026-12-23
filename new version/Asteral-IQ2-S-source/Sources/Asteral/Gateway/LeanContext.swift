import AsteralBrand
import Foundation

struct LeanPolicy {
    /// Clean tool output and drop stale tool output and screenshots in long sessions.
    var enabled = true
    /// Ask the model to answer economically (no preamble, recaps or unchanged code).
    var concise = true
    /// Pruning starts once a prompt passes this share of the context window.
    var pruneTrigger = 0.5
    /// The newest tool outputs always stay word for word.
    var keepRecent = 8
    /// Older outputs are pruned in blocks, so the prompt prefix changes rarely and the engine's cache keeps hitting.
    var block = 8
}

/// Uses fewer tokens for the same work, in three ways that never change what the model needs:
///
/// 1. Cleaning: terminal colour codes, progress-bar redraws, long runs of identical log lines and
///    minified mega-lines are removed from tool output. File contents are otherwise untouched, so
///    the model can still quote them exactly for edits.
/// 2. Pruning: in long sessions, tool outputs and screenshots older than the newest few are replaced by a
///    one-line note (the model can rerun the tool). It happens in blocks so the prefix cache stays warm,
///    and it postpones the much more expensive summary compaction.
/// 3. Economy: a short instruction asks for answers without preamble, recaps or repeated code.
///
/// Every step is deterministic, so the same history always produces the same prompt.
enum LeanContext {
    struct Result {
        var body: [String: Any]
        var savedChars: Int
        var pruned: Int
    }

    static let economyNote = """
    Token economy: be concise without lowering quality. Skip preamble and recaps, don't restate the request, \
    don't repeat code or files you didn't change, prefer targeted edits over full rewrites, and keep explanations \
    short unless the user asks for detail.
    """

    static func apply(_ proto: WireProtocol, body: [String: Any], context: Int, policy: LeanPolicy) -> Result {
        var body = body
        var saved = 0
        var pruned = 0
        let key = proto == .responses ? "input" : "messages"
        if policy.enabled, var items = body[key] as? [[String: Any]], !(proto == .responses && body["previous_response_id"] != nil) {
            // 1. Clean every tool output.
            for i in items.indices {
                saved += mapToolOutputs(&items[i], proto) { text in clean(text) }
            }
            // 2. Prune old tool outputs and images once the prompt is large.
            let estimate = Compactor.estimate(["x": items])
            if context > 0, Double(estimate) > Double(context) * policy.pruneTrigger {
                let positions = items.indices.filter { hasToolOutput(items[$0], proto) }
                let prunable = positions.count - policy.keepRecent
                if prunable >= policy.block {
                    let cutoff = (prunable / policy.block) * policy.block
                    let firstKept = positions[cutoff]
                    for i in positions.prefix(cutoff) {
                        saved += mapToolOutputs(&items[i], proto) { text in
                            guard text.count > 600 else { return text }
                            pruned += 1
                            return stub(text)
                        }
                    }
                    for i in 0..<firstKept { saved += dropImages(&items[i], proto) }
                }
            }
            body[key] = items
        }
        // 3. Economy note in the system prompt.
        if policy.concise { addNote(&body, proto, economyNote, marker: "Token economy:") }
        return Result(body: body, savedChars: max(0, saved), pruned: pruned)
    }

    /// Guidance that makes answers more accurate and complete; Asteral adds it to every request's system prompt.
    static let qualityNote = """
    Quality bar: get it right first. Read the relevant files, docs or messages before answering, and don't guess \
    facts, APIs, names or numbers: check them with your tools, or say plainly that you're not sure. Think through edge \
    cases and how a change affects the rest of the system. Prefer clear, idiomatic, maintainable solutions that match \
    the existing style. Before finishing, check the result against every part of the request, and never claim \
    something works unless you verified it.
    """

    // MARK: Cleaning

    static func clean(_ text: String) -> String { OutputCleaner.clean(text) }

    static func stub(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let first = text.split(separator: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { String($0.prefix(160)) } ?? ""
        return "[Earlier tool output removed by Asteral to save context: \(lines) lines. It began: \(first)] Run the tool again if you need it."
    }

    // MARK: Protocol walking

    private static func hasToolOutput(_ item: [String: Any], _ proto: WireProtocol) -> Bool {
        switch proto {
        case .chat: return item["role"] as? String == "tool"
        case .messages:
            return (item["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "tool_result" } ?? false
        case .responses:
            let t = item["type"] as? String
            return t == "function_call_output" || t == "custom_tool_call_output"
        }
    }

    /// Rewrites the text of every tool output in `item`; returns the characters saved.
    private static func mapToolOutputs(_ item: inout [String: Any], _ proto: WireProtocol, _ f: (String) -> String) -> Int {
        var saved = 0
        func mapText(_ value: Any?) -> Any? {
            if let s = value as? String { let n = f(s); saved += s.count - n.count; return n }
            if var parts = value as? [[String: Any]] {
                for k in parts.indices {
                    let type = parts[k]["type"] as? String
                    if type == "text" || type == "input_text" || type == "output_text", let s = parts[k]["text"] as? String {
                        let n = f(s); saved += s.count - n.count; parts[k]["text"] = n
                    }
                }
                return parts
            }
            return value
        }
        switch proto {
        case .chat:
            if item["role"] as? String == "tool" { item["content"] = mapText(item["content"]) }
        case .messages:
            if var blocks = item["content"] as? [[String: Any]] {
                for k in blocks.indices where blocks[k]["type"] as? String == "tool_result" {
                    blocks[k]["content"] = mapText(blocks[k]["content"])
                }
                item["content"] = blocks
            }
        case .responses:
            let t = item["type"] as? String
            if t == "function_call_output" || t == "custom_tool_call_output" { item["output"] = mapText(item["output"]) }
        }
        return saved
    }

    /// Replaces images in an older message with a short note; returns an estimate of the characters saved.
    private static func dropImages(_ item: inout [String: Any], _ proto: WireProtocol) -> Int {
        var saved = 0
        func strip(_ parts: [[String: Any]]) -> [[String: Any]] {
            parts.map { p in
                let t = p["type"] as? String
                guard t == "image_url" || t == "image" || t == "input_image" else {
                    if t == "tool_result", let inner = p["content"] as? [[String: Any]] { var q = p; q["content"] = strip(inner); return q }
                    return p
                }
                saved += 3000 // a screenshot costs on the order of a thousand tokens or more
                return ["type": proto == .responses ? "input_text" : "text", "text": "[earlier image removed by Asteral to save context]"]
            }
        }
        if let parts = item["content"] as? [[String: Any]] { item["content"] = strip(parts) }
        return saved
    }

    /// Appends `note` to the system prompt once (`marker` detects it), in each protocol's own place.
    static func addNote(_ body: inout [String: Any], _ proto: WireProtocol, _ note: String, marker: String) {
        switch proto {
        case .chat:
            guard var messages = body["messages"] as? [[String: Any]] else { return }
            if let i = messages.firstIndex(where: { ($0["role"] as? String) == "system" || ($0["role"] as? String) == "developer" }) {
                if let s = messages[i]["content"] as? String {
                    if !s.contains(marker) { messages[i]["content"] = s + "\n\n" + note }
                } else if var parts = messages[i]["content"] as? [[String: Any]] {
                    if !parts.contains(where: { ($0["text"] as? String)?.contains(marker) == true }) { parts.append(["type": "text", "text": note]) }
                    messages[i]["content"] = parts
                }
            } else {
                messages.insert(["role": "system", "content": note], at: 0)
            }
            body["messages"] = messages
        case .messages:
            if let s = body["system"] as? String { if !s.contains(marker) { body["system"] = s + "\n\n" + note } }
            else if var blocks = body["system"] as? [[String: Any]] {
                if !blocks.contains(where: { ($0["text"] as? String)?.contains(marker) == true }) { blocks.append(["type": "text", "text": note]) }
                body["system"] = blocks
            } else { body["system"] = note }
        case .responses:
            let s = body["instructions"] as? String ?? ""
            if !s.contains(marker) { body["instructions"] = s.isEmpty ? note : s + "\n\n" + note }
        }
    }

    /// The quality note and the user's own instructions, added to every request's system prompt.
    static func applyInstructions(_ body: inout [String: Any], _ proto: WireProtocol, quality: Bool, custom: String, learned: String? = nil) {
        if quality { addNote(&body, proto, qualityNote, marker: "Quality bar:") }
        let c = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !c.isEmpty { addNote(&body, proto, "Instructions from the user, always apply:\n" + c, marker: "Instructions from the user, always apply:") }
        // What Asteral learned from the user's earlier conversations (changes only after a dream, so the prefix stays).
        if let learned { addNote(&body, proto, learned, marker: LearningText.marker) }
    }
}
