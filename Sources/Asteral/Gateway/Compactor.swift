import AsteralBrand
import CryptoKit
import Foundation

enum WireProtocol: String {
    case chat, messages, responses
}

/// What the gateway needs to know about the running engine.
struct EngineLink {
    let kind: EngineKind
    let base: URL
    let modelID: String
    let context: Int
    let apiKey: String?
    /// The engine was started with the vision projector.
    var vision = false
    /// The model the engine is serving (Settings may already name another until the restart).
    var model: ModelChoice = .qwen4
}

struct CompactionEvent: Identifiable {
    let id = UUID()
    let date = Date()
    let protocolName: String
    let beforeTokens: Int
    let afterTokens: Int
    let summarizedItems: Int
    let reused: Bool
}

struct CompactionPolicy {
    var enabled: Bool
    var trigger: Double // share of the usable window
    var keep: Double // share of the window kept verbatim
}

/// Keeps long agent sessions inside the context window.
///
/// When a prompt passes the trigger, the oldest turns (never the system prompt, never the most
/// recent `keep` share) are summarized by the model itself and replaced by one summary message.
/// Summaries are remembered by a hash of the turns they cover, so the next request of the same
/// session reuses them: the compacted prefix stays byte-identical and the engine's prefix cache
/// keeps hitting. When the session outgrows the window again, the previous summary is folded
/// into a new one.
final class Compactor {
    private struct Checkpoint {
        let covered: Int
        let summary: String
        var used: Date
    }

    private let lock = NSLock()
    private var checkpoints: [String: Checkpoint] = [:]

    static let charsPerToken = 3.2

    // MARK: Entry point

    func compactIfNeeded(_ proto: WireProtocol, body: [String: Any], link: EngineLink,
                         policy: CompactionPolicy, onSummarizing: (() -> Void)? = nil) async -> ([String: Any], CompactionEvent?) {
        guard policy.enabled, link.context > 0 else { return (body, nil) }
        guard var convo = Conversation(proto, body: body), convo.items.count >= 2 else { return (body, nil) }

        let requested = (body["max_tokens"] as? Int) ?? (body["max_completion_tokens"] as? Int)
            ?? (body["max_output_tokens"] as? Int) ?? 8192
        let reserve = min(requested, link.context / 4)
        let threshold = Int(Double(link.context - reserve) * policy.trigger)

        let estimate = Self.estimate(body)
        if estimate < threshold / 2 { return (body, nil) }
        let before = await count(proto, body, link) ?? estimate
        if before <= threshold { return (body, nil) }

        // Fingerprint every turn, chained, so a checkpoint matches only the exact same history.
        let chain = Self.chain(convo)

        // Reuse the longest summary that covers a prefix of this history.
        var covered = 0
        var summary: String?
        if let (k, text) = lookup(chain, count: convo.items.count) {
            covered = k
            summary = text
        }

        if let summary {
            let candidate = convo.rebuilt(summary: summary, from: covered)
            let after = await count(proto, candidate, link) ?? Self.estimate(candidate)
            if after <= threshold {
                return (candidate, CompactionEvent(protocolName: proto.rawValue, beforeTokens: before,
                                                   afterTokens: after, summarizedItems: covered, reused: true))
            }
            // Everything but the newest turns is summarized already and those alone are too large (the same request sent
            // again): trim their biggest blocks. Summarizing further would lose the message being answered.
            if covered >= convo.items.count - 2, var c = Conversation(proto, body: candidate) {
                c.shrinkItems(from: 0, maxChars: Int(Double(link.context) * Self.charsPerToken * 0.08))
                return (c.body, nil)
            }
        }

        // Choose the cut: keep the newest turns that fit in `keep` of the window, starting at a safe turn.
        let keepTokens = Int(Double(link.context) * policy.keep)
        var cut = convo.items.count - 1
        var tail = 0
        for i in stride(from: convo.items.count - 1, through: covered, by: -1) {
            tail += Self.estimate(convo.items[i])
            if tail > keepTokens { break }
            cut = i
        }
        cut = max(cut, covered + 1)
        cut = convo.safeCut(near: cut, lowerBound: covered + 1) ?? cut
        if cut <= covered { return (body, nil) }

        let middle = Array(convo.items[covered..<cut])
        onSummarizing?()
        guard let newSummary = await summarize(previous: summary, turns: middle, proto: proto, link: link) else {
            // Model unavailable: fall back to trimming oversized blocks so the request can still run.
            convo.shrinkItems(from: 0, maxChars: Int(Double(link.context) * Self.charsPerToken * 0.08))
            return (convo.body, nil)
        }

        remember(chain[cut - 1], covered: cut, summary: newSummary)

        var compacted = convo.rebuilt(summary: newSummary, from: cut)
        var after = await count(proto, compacted, link) ?? Self.estimate(compacted)
        if after > threshold, var c2 = Conversation(proto, body: compacted) {
            // The kept turns alone are too large (a huge tool result, say): trim the biggest blocks.
            c2.shrinkItems(from: 0, maxChars: Int(Double(link.context) * Self.charsPerToken * 0.08))
            compacted = c2.body
            after = await count(proto, compacted, link) ?? Self.estimate(compacted)
        }
        return (compacted, CompactionEvent(protocolName: proto.rawValue, beforeTokens: before, afterTokens: after,
                                           summarizedItems: cut, reused: false))
    }

    private func lookup(_ chain: [String], count: Int) -> (Int, String)? {
        lock.withLock {
            for k in stride(from: count - 1, through: 1, by: -1) {
                if var cp = checkpoints[chain[k - 1]], cp.covered == k {
                    cp.used = Date()
                    checkpoints[chain[k - 1]] = cp
                    return (k, cp.summary)
                }
            }
            return nil
        }
    }

    private func remember(_ key: String, covered: Int, summary: String) {
        lock.withLock {
            checkpoints[key] = Checkpoint(covered: covered, summary: summary, used: Date())
            if checkpoints.count > 64, let oldest = checkpoints.min(by: { $0.value.used < $1.value.used })?.key {
                checkpoints.removeValue(forKey: oldest)
            }
        }
    }

    // MARK: Counting

    static func estimate(_ object: Any) -> Int {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return 0 }
        var text = String(decoding: data, as: UTF8.self)
        // Inline images are base64 text but cost a fixed number of vision tokens, not one per 3 characters.
        var images = 0
        if text.contains("data:image") {
            let re = try! NSRegularExpression(pattern: #"data:image\\?/[a-zA-Z]+;base64,[A-Za-z0-9+/=\\]+"#)
            images = re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            text = re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        return Int(Double(text.utf8.count) / charsPerToken) + images * 1_500
    }

    private func count(_ proto: WireProtocol, _ body: [String: Any], _ link: EngineLink) async -> Int? {
        let path: String
        switch proto {
        case .chat: path = "/apply-template"
        case .messages: path = "/v1/messages/count_tokens"
        case .responses: path = "/v1/responses/input_tokens"
        }
        guard !path.isEmpty else { return nil }
        var payload = body
        payload.removeValue(forKey: "stream")
        payload.removeValue(forKey: "stream_options")
        payload["model"] = link.modelID
        guard let json = await post(link, path, payload) else { return nil }
        if let n = json["input_tokens"] as? Int { return n }
        if let prompt = json["prompt"] as? String, link.kind == .llama {
            guard let tok = await post(link, "/tokenize", ["content": prompt, "add_special": false]),
                  let tokens = tok["tokens"] as? [Any] else { return nil }
            return tokens.count
        }
        return nil
    }

    private func post(_ link: EngineLink, _ path: String, _ body: [String: Any]) async -> [String: Any]? {
        var headers: [String: String] = [:]
        if let key = link.apiKey { headers["Authorization"] = "Bearer \(key)" }
        let request = URLRequest.json(link.base.appendingPathComponent(path), body: body, headers: headers)
        guard let (status, data) = try? await Upstream.shared.fetch(request), status == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: Summaries

    static let summaryInstructions = """
    You compact long working sessions between a user and an AI assistant so the assistant can continue \
    without the original messages. Write a dense, faithful summary in this structure:

    ## Goal
    What the user is ultimately trying to achieve, and their explicit requirements and preferences.
    ## Progress
    What has been done, in order. Name every file, path, command, URL, function and identifier exactly.
    ## Key facts and decisions
    Findings, constraints, chosen approaches and why; errors met and how they were resolved.
    ## Current state
    Exactly where the work stands at the end of the transcript, including any pending tool call or question.
    ## Next steps
    What remains to be done.

    Keep code snippets only when essential. Never invent details. Write in the language of the conversation.
    """

    private func summarize(previous: String?, turns: [[String: Any]], proto: WireProtocol,
                           link: EngineLink) async -> String? {
        let transcript = turns.map { Conversation.render($0, proto, limit: 6_000) }.joined(separator: "\n\n")
        // Leave room for the instructions and the summary itself.
        let maxChars = Int(Double(link.context) * 0.55 * Self.charsPerToken)
        var chunks: [String] = []
        var start = transcript.startIndex
        while start < transcript.endIndex {
            let end = transcript.index(start, offsetBy: maxChars, limitedBy: transcript.endIndex) ?? transcript.endIndex
            chunks.append(String(transcript[start..<end]))
            start = end
        }
        var rolling = previous
        for chunk in chunks {
            var user = ""
            if let rolling {
                user += "Summary of the session before this part:\n<summary>\n\(rolling)\n</summary>\n\n"
            }
            user += "Transcript to fold into the summary:\n<transcript>\n\(chunk)\n</transcript>\n\nWrite the updated summary."
            let body: [String: Any] = [
                "model": link.modelID,
                "messages": [["role": "system", "content": Self.summaryInstructions], ["role": "user", "content": user]],
                "max_tokens": 4096,
                "temperature": 0.3,
                "stream": false,
                "chat_template_kwargs": ["enable_thinking": false],
            ]
            guard let json = await post(link, "/v1/chat/completions", body),
                  let choice = (json["choices"] as? [[String: Any]])?.first,
                  let message = choice["message"] as? [String: Any],
                  var text = message["content"] as? String else { return nil }
            if let r = text.range(of: "</think>") { text = String(text[r.upperBound...]) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            rolling = text
        }
        return rolling
    }

    static func chain(_ convo: Conversation) -> [String] {
        var hash = SHA256.hash(data: Data(convo.head.map { Conversation.render($0, convo.proto, limit: nil) }
            .joined(separator: "\u{1}").utf8)).hex
        var out: [String] = []
        for item in convo.items {
            let text = Conversation.render(item, convo.proto, limit: nil)
            hash = SHA256.hash(data: Data((hash + "\u{1}" + text).utf8)).hex
            out.append(hash)
        }
        return out
    }
}

/// A protocol-neutral view of a conversation: the head (system turns) and the items after it.
struct Conversation {
    let proto: WireProtocol
    var body: [String: Any]
    var head: [[String: Any]]
    var items: [[String: Any]]

    private var key: String {
        switch proto {
        case .chat, .messages: return "messages"
        case .responses: return "input"
        }
    }

    init?(_ proto: WireProtocol, body: [String: Any]) {
        self.proto = proto
        self.body = body
        if proto == .responses, body["previous_response_id"] != nil { return nil } // state lives on the server
        let key = proto == .responses ? "input" : "messages"
        guard let all = body[key] as? [[String: Any]] else { return nil }
        var split = 0
        if proto != .messages {
            while split < all.count, let role = all[split]["role"] as? String, role == "system" || role == "developer" {
                split += 1
            }
        }
        head = Array(all[..<split])
        items = Array(all[split...])
    }

    /// Whether a conversation may resume at this turn without orphaning a tool result.
    func isSafeStart(_ item: [String: Any]) -> Bool {
        switch proto {
        case .chat:
            return (item["role"] as? String) != "tool"
        case .messages:
            guard (item["role"] as? String) == "user" else { return true }
            if let blocks = item["content"] as? [[String: Any]] {
                return !blocks.contains { ($0["type"] as? String) == "tool_result" }
            }
            return true
        case .responses:
            let type = item["type"] as? String ?? "message"
            return !["function_call_output", "custom_tool_call_output", "local_shell_call_output",
                     "mcp_call_output", "reasoning"].contains(type)
        }
    }

    func safeCut(near index: Int, lowerBound: Int) -> Int? {
        if index < items.count {
            for i in index..<items.count where isSafeStart(items[i]) { return i }
        }
        var i = min(index, items.count - 1)
        while i >= lowerBound {
            if isSafeStart(items[i]) { return i }
            i -= 1
        }
        return nil
    }

    static func wrap(_ summary: String) -> String {
        """
        <compacted-context source="Asteral">
        The earlier part of this conversation was compacted to fit the context window. \
        This is a summary of everything before the messages that follow; treat it as accurate history.

        \(summary)
        </compacted-context>
        """
    }

    /// The request with items[..<from] replaced by one summary turn.
    func rebuilt(summary: String, from: Int) -> [String: Any] {
        let text = Self.wrap(summary)
        var tail = Array(items[from...])
        var inserted: [[String: Any]] = []
        switch proto {
        case .chat:
            inserted = [["role": "user", "content": text]]
        case .messages:
            if var first = tail.first, (first["role"] as? String) == "user" {
                var blocks: [[String: Any]] = [["type": "text", "text": text]]
                if let s = first["content"] as? String { blocks.append(["type": "text", "text": s]) }
                else if let b = first["content"] as? [[String: Any]] { blocks += b }
                first["content"] = blocks
                tail[0] = first
            } else {
                inserted = [["role": "user", "content": [["type": "text", "text": text]]]]
            }
        case .responses:
            inserted = [["type": "message", "role": "user", "content": [["type": "input_text", "text": text]]]]
        }
        var out = body
        out[key] = head + inserted + tail
        return out
    }

    /// Middle-truncates long strings inside items[from...]; the last resort for one huge turn.
    mutating func shrinkItems(from: Int, maxChars: Int) {
        guard maxChars > 1000, from < items.count else { return }
        for i in from..<items.count { items[i] = Self.shrink(items[i], maxChars) as? [String: Any] ?? items[i] }
        body[key] = head + items
    }

    private static func shrink(_ value: Any, _ maxChars: Int) -> Any {
        if let s = value as? String, s.count > maxChars {
            let keep = maxChars / 2
            return String(s.prefix(keep)) + "\n[… \(s.count - maxChars) characters trimmed by Asteral to fit the context window …]\n" + String(s.suffix(keep))
        }
        if let d = value as? [String: Any] {
            var out = d
            for (k, v) in d where k != "type" && k != "role" && k != "id" { out[k] = shrink(v, maxChars) }
            return out
        }
        if let a = value as? [Any] { return a.map { shrink($0, maxChars) } }
        return value
    }

    // MARK: Rendering (for summaries and fingerprints)

    static func render(_ item: [String: Any], _ proto: WireProtocol, limit: Int?) -> String {
        func clip(_ s: String) -> String {
            guard let limit, s.count > limit else { return s }
            return String(s.prefix(limit / 2)) + " […] " + String(s.suffix(limit / 2))
        }
        func json(_ v: Any?) -> String {
            guard let v else { return "" }
            if let s = v as? String { return s }
            guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) else { return "\(v)" }
            return String(decoding: d, as: UTF8.self)
        }
        func text(_ content: Any?) -> String {
            if let s = content as? String { return s }
            guard let parts = content as? [[String: Any]] else { return "" }
            return parts.compactMap { part -> String? in
                switch part["type"] as? String {
                case "text", "input_text", "output_text": return part["text"] as? String
                case "image", "image_url", "input_image": return "[image]"
                case "tool_use": return "→ \(part["name"] as? String ?? "tool")(\(json(part["input"])))"
                case "tool_result": return "[tool result] " + text(part["content"])
                case "thinking", "redacted_thinking": return nil
                case "document", "input_file": return "[document]"
                default: return part["text"] as? String
                }
            }.joined(separator: "\n")
        }

        let role = item["role"] as? String ?? ""
        var lines: [String] = []
        switch proto {
        case .chat:
            if role == "tool" {
                lines.append("[tool result \(item["tool_call_id"] as? String ?? "")] " + clip(text(item["content"])))
            } else {
                let body = text(item["content"])
                if !body.isEmpty { lines.append("[\(role)] " + clip(body)) }
                for call in item["tool_calls"] as? [[String: Any]] ?? [] {
                    let fn = call["function"] as? [String: Any] ?? [:]
                    lines.append("[\(role)] → \(fn["name"] as? String ?? "tool")(\(clip(json(fn["arguments"]))))")
                }
            }
        case .messages:
            lines.append("[\(role)] " + clip(text(item["content"])))
        case .responses:
            switch item["type"] as? String ?? "message" {
            case "message": lines.append("[\(role)] " + clip(text(item["content"])))
            case "function_call", "custom_tool_call":
                lines.append("[assistant] → \(item["name"] as? String ?? "tool")(\(clip(json(item["arguments"] ?? item["input"]))))")
            case "function_call_output", "custom_tool_call_output":
                lines.append("[tool result] " + clip(json(item["output"])))
            case "reasoning": break
            default: lines.append("[\(item["type"] as? String ?? "item")] " + clip(json(item)))
            }
        }
        return lines.joined(separator: "\n")
    }
}

extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
