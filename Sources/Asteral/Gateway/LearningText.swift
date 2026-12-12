import Foundation

/// The text side of Asteral's learning (inspired by Songe's Quick Dream): what to record from a request, masking
/// private details, the dream prompt, and reading the dream's answer. No dependencies, so it can be tested alone.
enum LearningText {
    /// What the user just wrote, and the end of the assistant's reply before it (for a correction's context).
    struct Moment: Codable, Equatable {
        var date: Date
        var user: String
        var before: String?
        var harness: String?
    }

    /// The user's newest message when it is the last message of the request (not a tool-result continuation).
    /// Returns nil for requests that shouldn't be learned from.
    static func extract(_ json: [String: Any], protocolName: String) -> (user: String, before: String?)? {
        var turns: [(role: String, text: String)] = []
        switch protocolName {
        case "chat", "messages":
            for m in json["messages"] as? [[String: Any]] ?? [] {
                turns.append((m["role"] as? String ?? "", text(of: m["content"])))
            }
        case "responses":
            if let s = json["input"] as? String { turns.append(("user", s)) }
            for item in json["input"] as? [[String: Any]] ?? [] {
                turns.append((item["role"] as? String ?? (item["type"] as? String ?? ""), text(of: item["content"])))
            }
        default: return nil
        }
        guard let last = turns.last, last.role == "user" else { return nil }
        let user = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard user.count >= 3, !user.lowercased().contains("#nolearn") else { return nil }
        if turns.contains(where: { $0.text.lowercased().contains("#nolearn") }) { return nil }
        let before = turns.dropLast().last { $0.role == "assistant" }?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(user.prefix(1500)), before.flatMap { $0.isEmpty ? nil : String($0.suffix(400)) })
    }

    /// Text of a message's content: a string, or the text parts of an array (images and tool blocks are skipped).
    static func text(of content: Any?) -> String {
        if let s = content as? String { return s }
        guard let parts = content as? [[String: Any]] else { return "" }
        return parts.compactMap { p -> String? in
            let type = p["type"] as? String ?? ""
            guard type == "text" || type == "input_text" || type == "output_text" else { return nil }
            return p["text"] as? String
        }.joined(separator: "\n")
    }

    /// Emails, keys, tokens and long numbers are masked before anything is kept.
    static func redact(_ s: String) -> String {
        var t = s
        let rules: [(String, String)] = [
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[EMAIL]"),
            (#"(?i)\b(sk|pk|rk|ghp|gho|xox[abp]|AKIA|hf)[-_][A-Za-z0-9_\-]{12,}"#, "[KEY]"),
            (#"\b[A-Za-z0-9_\-]{32,}\b"#, "[TOKEN]"),
            (#"(?i)(password|passwd|secret|api[_ -]?key|token)\s*[:=]\s*\S+"#, "$1: [SECRET]"),
            (#"\b\d[\d \-]{9,}\d\b"#, "[NUMBER]"),
        ]
        for (pattern, replacement) in rules {
            t = t.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return t
    }

    /// The dream: recent moments and what's already learned → what to add and what to drop.
    static func dreamPrompt(moments: [Moment], learned: [(id: String, text: String)]) -> (system: String, user: String) {
        let system = """
        You learn how one user wants AI assistants to work, from the messages they wrote. Find durable preferences: \
        how they want answers (language, length, format, tone), how they want work done (tools, conventions, style, \
        things to always or never do), and corrections that apply beyond the one task they were about. Ignore one-off \
        task details, facts about a particular file, bug or document, and requests that are simply the task itself. \
        Write each preference as one short, specific instruction to an assistant ("Answer in Finnish when the user \
        writes in Finnish.", "Never commit without asking."). Add nothing already covered by the learned list. Drop a \
        learned preference only when the new messages clearly contradict it. At most 5 additions.
        Reply with JSON only: {"add":[{"text":"…","evidence":"the user's own words, at most 15 words"}],"drop":["id"]}. \
        If there is nothing to learn, reply {"add":[],"drop":[]}.
        """
        let list = learned.isEmpty ? "(nothing yet)" : learned.map { "\($0.id): \($0.text)" }.joined(separator: "\n")
        let lines = moments.map { m -> String in
            var s = "- User: " + m.user.replacingOccurrences(of: "\n", with: " ")
            if let b = m.before, !b.isEmpty { s = "- (after the assistant said: …" + b.replacingOccurrences(of: "\n", with: " ").suffix(200) + ")\n  " + s.dropFirst(2) }
            return s
        }
        return (system, "Already learned:\n\(list)\n\nRecent messages from the user:\n" + lines.joined(separator: "\n"))
    }

    struct Dream: Equatable {
        var add: [(text: String, evidence: String)]
        var drop: [String]
        static func == (a: Dream, b: Dream) -> Bool {
            a.drop == b.drop && a.add.map(\.text) == b.add.map(\.text) && a.add.map(\.evidence) == b.add.map(\.evidence)
        }
    }

    /// The JSON in the model's answer (it may come in a code fence or after some words), or nil.
    static func parseDream(_ answer: String) -> Dream? {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end,
              let obj = try? JSONSerialization.jsonObject(with: Data(answer[start...end].utf8)) as? [String: Any] else { return nil }
        let add = (obj["add"] as? [[String: Any]] ?? []).compactMap { a -> (String, String)? in
            let t = (a["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count >= 6, t.count <= 300 else { return nil }
            return (t, String((a["evidence"] as? String ?? "").prefix(160)))
        }
        return Dream(add: Array(add.prefix(5)), drop: (obj["drop"] as? [Any] ?? []).map { "\($0)" })
    }

    /// The note every request gets (nil when nothing is learned).
    static let marker = "Preferences learned from the user's earlier conversations"
    static func note(_ preferences: [String]) -> String? {
        let p = preferences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !p.isEmpty else { return nil }
        return marker + " (follow them unless the user says otherwise now):\n" + p.map { "- " + $0 }.joined(separator: "\n")
    }

    /// Roughly the same preference (so a dream doesn't add it twice).
    static func similar(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
        }
        let wa = words(a), wb = words(b)
        guard !wa.isEmpty, !wb.isEmpty else { return a.lowercased() == b.lowercased() }
        return Double(wa.intersection(wb).count) / Double(min(wa.count, wb.count)) >= 0.8
    }
}
