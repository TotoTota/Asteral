import AsteralBrand
import CryptoKit
import Foundation

/// Auto effort: picks Low, Medium or XHigh once per user turn and holds it through that turn's tool loop.
///
/// Chat templates write the effort instruction at the very start of the system prompt (Qwen3.8's did), so switching the
/// template's level rewrites the first tokens and throws away the whole prefix cache. Auto never does that: the
/// template always renders Medium (no instruction), and the chosen level travels as the template's own sentence
/// appended to that turn's user message, plus a thinking budget (a sampling setting, not part of the prompt).
/// Each turn's choice is remembered by a hash of the message, so every later request rebuilds the history
/// byte for byte and the cache keeps hitting.
enum AutoEffort {
    struct Decision: Equatable {
        var level: Effort
        var reason: String
        var source: Source
        /// Time spent deciding (heuristic, or heuristic plus the model call).
        var milliseconds: Double
        enum Source: String { case heuristic, model, override, escalation, remembered }
    }

    /// A user turn found in a request: its text, attachments and where it sits.
    struct Turn {
        var index: Int
        var text: String
        var attachments: Int
        var key: String
    }

    /// The marker every Auto note starts with (also how a note is recognised).
    static let notePrefix = "[Asteral effort] "

    // MARK: Heuristic

    struct Score {
        var value: Double
        var reasons: [String]
        /// Signals point both ways, or the score sits on a boundary.
        var ambiguous: Bool
    }

    /// Word starts (so "plan" matches "planning" but not "explanation").
    private static let deepWords = ["debug", "refactor", "architect", "design", "why", "plan", "root cause", "investigat",
                                    "race condition", "deadlock", "leak", "crash", "segfault", "concurren", "thread",
                                    "optimi", "performance", "slow", "security", "vulnerab", "migrat", "algorithm", "prove",
                                    "proof", "tradeoff", "trade-off", "step by step", "carefully", "flaky", "intermittent",
                                    "regression", "bottleneck", "complexity", "scalab", "rewrite", "figure out", "diagnos"]
    /// Whole words or phrases.
    private static let lightWords = ["typo", "rename", "format", "reformat", "list", "what is", "what's", "show me", "print",
                                     "quick", "simple", "translate", "spelling", "thanks", "thank you", "ok", "okay", "yes",
                                     "continue", "go on", "hello", "hi", "hey", "lowercase", "uppercase", "capitalize",
                                     "bump the version", "add a comment", "one-liner", "run the tests", "default port"]
    private static let failureMarkers = ["error:", "failed", "failure", "traceback", "exception", "exit code", "(exit ", "fatal",
                                         "assertionerror", "panicked", "segmentation fault", "✗", "not ok"]

    private static func matches(_ text: String, _ words: [String], wholeWord: Bool) -> [String] {
        words.filter { w in
            let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: w) + (wholeWord ? "(?![a-z0-9])" : "")
            return text.range(of: pattern, options: .regularExpression) != nil
        }
    }

    /// Scores a turn: below 0 is Low, 2 and above is XHigh, in between Medium.
    static func score(_ text: String, attachments: Int, tools: Bool, failingLastTurn: Bool) -> Score {
        let lower = text.lowercased()
        var v = 0.0
        var reasons: [String] = []
        let deep = matches(lower, deepWords, wholeWord: false)
        let light = matches(lower, lightWords, wholeWord: true)
        let n = text.count
        if !deep.isEmpty { v += min(3, 2 + 0.5 * Double(deep.count - 1)); reasons.append("asks to " + deep.prefix(2).joined(separator: ", ")) }
        // A light word decides a short request; in a longer one it's usually incidental ("email format").
        if !light.isEmpty {
            v -= min(2, 1.0 + 0.5 * Double(light.count - 1)) * (n <= 80 ? 1 : 0.4)
            reasons.append("light: " + light.prefix(2).joined(separator: ", "))
        }
        if n > 1500 { v += 1.5; reasons.append("long request") } else if n > 600 { v += 0.75; reasons.append("detailed request") }
        if n < 40 && deep.isEmpty { v -= 1; reasons.append("short") }
        let questions = text.filter { $0 == "?" }.count
        if questions >= 3 { v += 0.5; reasons.append("several questions") }
        if attachments >= 3 { v += 1; reasons.append("\(attachments) files attached") } else if attachments > 0 { v += 0.25 }
        if failingLastTurn { v += 1; reasons.append("checks failed last turn") }
        // Plain chat stays Low or Medium.
        if !tools { v = min(v, 1.5); if reasons.isEmpty { reasons.append("plain chat") } }
        else if deep.isEmpty && light.isEmpty && n >= 40 { v += 0.5; reasons.append("agentic task") }
        let ambiguous = (!deep.isEmpty && !light.isEmpty) || abs(v - 2) < 0.3 || abs(v) < 0.3 && n > 200
        return Score(value: v, reasons: reasons, ambiguous: ambiguous)
    }

    static func level(for score: Double) -> Effort {
        score >= 2 ? .xhigh : score < 0 ? .low : .medium
    }

    // MARK: Finding user turns

    /// The real user turns of a request (tool results in Messages and Responses don't count as turns).
    static func userTurns(_ proto: WireProtocol, _ body: [String: Any]) -> [Turn] {
        var out: [Turn] = []
        var previous = ""
        func add(_ i: Int, _ text: String, _ attachments: Int) {
            let clean = stripNote(text)
            out.append(Turn(index: i, text: clean, attachments: attachments, key: hash(clean + "\u{1}" + String(previous.prefix(300)))))
        }
        switch proto {
        case .chat, .messages:
            let messages = body["messages"] as? [[String: Any]] ?? []
            for (i, m) in messages.enumerated() {
                let role = m["role"] as? String ?? ""
                let (text, files, toolOnly) = contentText(m["content"])
                if role == "user" && !toolOnly { add(i, text, files) }
                if !text.isEmpty { previous = stripNote(text) }
            }
        case .responses:
            if let s = body["input"] as? String { add(0, s, 0); break }
            for (i, item) in (body["input"] as? [[String: Any]] ?? []).enumerated() {
                let type = item["type"] as? String ?? "message"
                guard type == "message" else { continue }
                let (text, files, _) = contentText(item["content"])
                if item["role"] as? String == "user" { add(i, text, files) }
                if !text.isEmpty { previous = stripNote(text) }
            }
        }
        return out
    }

    /// Text, attachment count, and whether the content is only tool results.
    static func contentText(_ content: Any?) -> (String, Int, Bool) {
        if let s = content as? String { return (s, s.components(separatedBy: "<file path=").count - 1, false) }
        guard let parts = content as? [[String: Any]] else { return ("", 0, false) }
        var text: [String] = []
        var files = 0
        var toolResults = 0
        for p in parts {
            switch p["type"] as? String ?? "" {
            case "text", "input_text": if let t = p["text"] as? String { text.append(t); files += t.components(separatedBy: "<file path=").count - 1 }
            case "image", "image_url", "input_image", "document", "input_file": files += 1
            case "tool_result": toolResults += 1
            default: break
            }
        }
        return (text.joined(separator: "\n"), files, toolResults > 0 && text.isEmpty)
    }

    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    static func note(_ level: Effort) -> String? { level.instruction.map { notePrefix + $0 } }

    static func stripNote(_ text: String) -> String {
        guard let r = text.range(of: "\n\n" + notePrefix) else { return text }
        return String(text[..<r.lowerBound])
    }

    // MARK: Failures

    /// Did the tools of the turn before the latest one report failures? And how many verify rounds in a row failed?
    static func failures(_ proto: WireProtocol, _ body: [String: Any], turns: [Turn]) -> (lastTurn: Bool, verifyRounds: Int) {
        let verifyMarker = "The project checks failed"
        var rounds = 0
        for t in turns.reversed() { if t.text.contains(verifyMarker) { rounds += 1 } else { break } }
        guard turns.count >= 2 else { return (rounds > 0, rounds) }
        let from = turns[turns.count - 2].index, to = turns[turns.count - 1].index
        let key = proto == .responses ? "input" : "messages"
        let items = (body[key] as? [[String: Any]]) ?? []
        var failing = false
        for i in items.indices where i > from && i < to {
            let item = items[i]
            var outputs: [String] = []
            if item["role"] as? String == "tool", let c = item["content"] as? String { outputs.append(c) }
            if let blocks = item["content"] as? [[String: Any]] {
                for b in blocks where b["type"] as? String == "tool_result" {
                    if let c = b["content"] as? String { outputs.append(c) }
                    if (b["is_error"] as? Bool) == true { failing = true }
                }
            }
            if let o = item["output"] as? String { outputs.append(o) }
            if outputs.contains(where: { o in let l = o.lowercased(); return failureMarkers.contains { l.contains($0) } }) { failing = true }
        }
        return (failing || rounds > 0, rounds)
    }

    // MARK: Applying

    /// Appends each remembered turn's note to its user message. Notes never change once written.
    static func applyNotes(_ proto: WireProtocol, _ body: inout [String: Any], turns: [Turn], levels: [String: Effort]) {
        let key = proto == .responses ? "input" : "messages"
        guard var items = body[key] as? [[String: Any]] else {
            if proto == .responses, let s = body["input"] as? String, let t = turns.first, let l = levels[t.key], let n = note(l) {
                body["input"] = stripNote(s) + "\n\n" + n
            }
            return
        }
        for t in turns {
            guard t.index < items.count, let level = levels[t.key], let n = note(level) else { continue }
            items[t.index]["content"] = appended(items[t.index]["content"], n, responses: proto == .responses)
        }
        body[key] = items
    }

    private static func appended(_ content: Any?, _ note: String, responses: Bool) -> Any? {
        if let s = content as? String { return stripNote(s) + "\n\n" + note }
        guard var parts = content as? [[String: Any]] else { return content }
        if let i = parts.lastIndex(where: { ["text", "input_text"].contains($0["type"] as? String ?? "") }), let t = parts[i]["text"] as? String {
            parts[i]["text"] = stripNote(t) + "\n\n" + note
        } else {
            parts.append(["type": responses ? "input_text" : "text", "text": note])
        }
        return parts
    }
}

/// Remembers each user turn's chosen level (by message hash), on disk, so notes stay identical across requests
/// and restarts. Only hashes and levels are stored, never text.
final class EffortMemory {
    private let lock = NSLock()
    private var levels: [String: Effort] = [:]
    private var order: [String] = []
    private let file: URL?
    private let cap = 4000

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let keys = d["order"] as? [String], let map = d["levels"] as? [String: String] {
            order = keys.filter { map[$0] != nil }
            for (k, v) in map { levels[k] = Effort(rawValue: v) }
        }
    }

    func level(_ key: String) -> Effort? { lock.withLock { levels[key] } }

    func all(_ keys: [String]) -> [String: Effort] {
        lock.withLock { Dictionary(uniqueKeysWithValues: keys.compactMap { k in levels[k].map { (k, $0) } }) }
    }

    func remember(_ key: String, _ level: Effort) {
        lock.withLock {
            if levels[key] == nil { order.append(key) }
            levels[key] = level
            if order.count > cap {
                for k in order.prefix(order.count - cap) { levels.removeValue(forKey: k) }
                order.removeFirst(order.count - cap)
            }
        }
        save()
    }

    private func save() {
        guard let file else { return }
        let snapshot = lock.withLock { (order, levels.mapValues(\.rawValue)) }
        if let data = try? JSONSerialization.data(withJSONObject: ["order": snapshot.0, "levels": snapshot.1]) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
