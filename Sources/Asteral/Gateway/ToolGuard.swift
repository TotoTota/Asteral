import Foundation

/// Tool schemas of a request and validation of the calls a model makes against them.
enum ToolSchema {
    /// name → JSON schema of the arguments, for every tool in the request.
    static func catalog(_ proto: WireProtocol, _ body: [String: Any]) -> [String: [String: Any]] {
        var out: [String: [String: Any]] = [:]
        for t in body["tools"] as? [[String: Any]] ?? [] {
            switch proto {
            case .chat:
                if let f = t["function"] as? [String: Any], let n = f["name"] as? String { out[n] = f["parameters"] as? [String: Any] ?? [:] }
            case .messages:
                if let n = t["name"] as? String { out[n] = t["input_schema"] as? [String: Any] ?? [:] }
            case .responses:
                if let n = t["name"] as? String { out[n] = t["parameters"] as? [String: Any] ?? [:] }
            }
        }
        return out
    }

    /// Why a call is invalid, or nil when it is valid: a known tool, a JSON object, required fields, types, enums.
    static func problem(name: String, arguments: Any?, catalog: [String: [String: Any]]) -> String? {
        guard let schema = catalog[name] else { return "unknown tool \(name)" }
        var value = arguments
        if let s = arguments as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { value = [String: Any]() }
            else {
                guard let v = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [.fragmentsAllowed]) else {
                    return "\(name): arguments are not valid JSON"
                }
                value = v
            }
        }
        guard value is [String: Any] else { return "\(name): arguments must be a JSON object" }
        return check(value!, schema, path: name)
    }

    private static func isBool(_ v: Any) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    private static func matches(_ v: Any, type: String) -> Bool {
        switch type {
        case "string": return v is String
        case "boolean": return isBool(v)
        case "integer": if isBool(v) { return false }; if let n = v as? NSNumber { return n.doubleValue.rounded() == n.doubleValue }; return false
        case "number": return !isBool(v) && v is NSNumber
        case "array": return v is [Any]
        case "object": return v is [String: Any]
        case "null": return v is NSNull
        default: return true
        }
    }

    static func check(_ v: Any, _ schema: [String: Any], path: String) -> String? {
        if let any = (schema["anyOf"] ?? schema["oneOf"]) as? [[String: Any]], !any.isEmpty {
            return any.contains { check(v, $0, path: path) == nil } ? nil : "\(path): matches none of the allowed shapes"
        }
        if let t = schema["type"] as? String, !matches(v, type: t) { return "\(path): expected \(t)" }
        if let ts = schema["type"] as? [String], !ts.contains(where: { matches(v, type: $0) }) { return "\(path): expected \(ts.joined(separator: " or "))" }
        if let e = schema["enum"] as? [Any], !e.contains(where: { "\($0)" == "\(v)" }) {
            return "\(path): must be one of \(e.map { "\($0)" }.joined(separator: ", "))"
        }
        if let obj = v as? [String: Any] {
            for r in schema["required"] as? [String] ?? [] where obj[r] == nil || obj[r] is NSNull && !(((schema["properties"] as? [String: Any])?[r] as? [String: Any])?["type"] as? [String] ?? []).contains("null") {
                return "\(path).\(r) is required"
            }
            for (k, sub) in schema["properties"] as? [String: [String: Any]] ?? [:] {
                if let child = obj[k], !(child is NSNull), let p = check(child, sub, path: "\(path).\(k)") { return p }
            }
        }
        if let arr = v as? [Any], let items = schema["items"] as? [String: Any] {
            for (i, x) in arr.enumerated() { if let p = check(x, items, path: "\(path)[\(i)]") { return p } }
        }
        return nil
    }

}

/// Watches a response for tool calls. Streamed calls are held back until the call is complete; a call that
/// doesn't match its schema is retried once (non-streaming, same prompt, so the prefix cache serves it) and the
/// retry's calls are sent instead. Thinking and text pass straight through.
final class ToolGuard {
    enum Outcome: Equatable { case none, valid, repaired, failed }

    private let proto: WireProtocol
    private let catalog: [String: [String: Any]]
    private let streaming: Bool
    private var buffer = ""
    /// The start of a line that isn't complete yet.
    private var pending = Data()
    /// Events held until the calls are checked (tool calls and everything after the first of them).
    private var held: [String] = []
    private var holding = false
    // Chat: index → (id, name, arguments). Messages: block index → (id, name, partial JSON).
    private var calls: [Int: (id: String, name: String, args: String)] = [:]
    private var raw = Data()
    private(set) var outcome: Outcome = .none
    private(set) var problem: String?

    init(proto: WireProtocol, catalog: [String: [String: Any]], streaming: Bool) {
        self.proto = proto; self.catalog = catalog; self.streaming = streaming
    }

    /// Bytes to send on now.
    func feed(_ data: Data) -> Data {
        guard streaming else { raw.append(data); return Data() }
        // Whole lines only: a letter like ä can be split between two pieces of the stream.
        pending.append(data)
        guard let end = pending.lastIndex(of: 0x0A) else { return Data() }
        buffer += String(decoding: pending[...end], as: UTF8.self)
        pending = Data(pending[pending.index(after: end)...])
        var out = ""
        while let r = buffer.range(of: "\n\n") {
            let event = String(buffer[..<r.upperBound])
            buffer.removeSubrange(..<r.upperBound)
            if consume(event) { held.append(event) } else { out += event }
        }
        return Data(out.utf8)
    }

    /// True when the event must be held.
    private func consume(_ event: String) -> Bool {
        let dataLine = event.split(separator: "\n").first { $0.hasPrefix("data:") }.map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) } ?? ""
        let obj = (try? JSONSerialization.jsonObject(with: Data(dataLine.utf8))) as? [String: Any]
        switch proto {
        case .chat:
            let choice = (obj?["choices"] as? [[String: Any]])?.first
            if let tc = (choice?["delta"] as? [String: Any])?["tool_calls"] as? [[String: Any]] {
                for c in tc {
                    let i = c["index"] as? Int ?? calls.count
                    var e = calls[i] ?? ("", "", "")
                    if let id = c["id"] as? String, !id.isEmpty { e.id = id }
                    if let f = c["function"] as? [String: Any] {
                        if let n = f["name"] as? String, !n.isEmpty { e.name = n }
                        if let a = f["arguments"] as? String { e.args += a }
                    }
                    calls[i] = e
                }
                holding = true
                return true
            }
            // After the first call, hold the rest (finish reason, usage, [DONE]) until the calls are checked.
            return holding
        case .messages:
            let type = obj?["type"] as? String
            if type == "content_block_start", let block = obj?["content_block"] as? [String: Any], block["type"] as? String == "tool_use" {
                calls[obj?["index"] as? Int ?? calls.count] = (block["id"] as? String ?? "", block["name"] as? String ?? "", "")
                holding = true
                return true
            }
            if type == "content_block_delta", let i = obj?["index"] as? Int, calls[i] != nil,
               let d = obj?["delta"] as? [String: Any], d["type"] as? String == "input_json_delta" {
                calls[i]!.args += d["partial_json"] as? String ?? ""
                return true
            }
            return holding
        case .responses:
            return false
        }
    }

    /// Checks the calls; returns nil when they're fine, or the reason.
    func validate() -> String? {
        if !streaming { parseRaw() }
        guard !calls.isEmpty else { outcome = .none; return nil }
        for (_, c) in calls.sorted(by: { $0.key < $1.key }) {
            if let p = ToolSchema.problem(name: c.name, arguments: c.args, catalog: catalog) { problem = p; return p }
        }
        outcome = .valid
        return nil
    }

    private func parseRaw() {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
        switch proto {
        case .chat:
            let msg = ((obj["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) ?? [:]
            for (i, c) in (msg["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                let f = c["function"] as? [String: Any] ?? [:]
                calls[i] = (c["id"] as? String ?? "", f["name"] as? String ?? "", f["arguments"] as? String ?? "")
            }
        case .messages:
            for (i, b) in (obj["content"] as? [[String: Any]] ?? []).enumerated() where b["type"] as? String == "tool_use" {
                let input = b["input"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                calls[i] = (b["id"] as? String ?? "", b["name"] as? String ?? "", input)
            }
        case .responses:
            for (i, item) in (obj["output"] as? [[String: Any]] ?? []).enumerated() where item["type"] as? String == "function_call" {
                calls[i] = (item["call_id"] as? String ?? "", item["name"] as? String ?? "", item["arguments"] as? String ?? "")
            }
        }
    }

    /// What to send when the calls are fine (or no retry helped): everything held, unchanged.
    func flush() -> Data {
        if !streaming { return raw }
        let out = held.joined() + buffer + String(decoding: pending, as: UTF8.self)
        held = []; buffer = ""; pending = Data()
        return Data(out.utf8)
    }

    /// Given a non-streaming retry's body, the bytes to send instead of the held calls (nil if it isn't valid either).
    func replacement(from retry: Data) -> Data? {
        let check = ToolGuard(proto: proto, catalog: catalog, streaming: false)
        _ = check.feed(retry)
        guard check.validate() == nil, check.outcome == .valid else { outcome = .failed; return nil }
        outcome = .repaired
        guard streaming else { return retry }
        let obj = (try? JSONSerialization.jsonObject(with: retry) as? [String: Any]) ?? [:]
        func event(_ o: [String: Any], name: String? = nil) -> String {
            let json = (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return (name.map { "event: \($0)\n" } ?? "") + "data: \(json)\n\n"
        }
        var out = ""
        let ordered = check.calls.sorted { $0.key < $1.key }.map(\.value)
        switch proto {
        case .chat:
            for (i, c) in ordered.enumerated() {
                out += event(["choices": [["index": 0, "delta": ["tool_calls": [["index": i, "id": c.id.isEmpty ? "call_\(UUID().uuidString.prefix(8))" : c.id,
                                                                                   "type": "function", "function": ["name": c.name, "arguments": c.args]]]]]]])
            }
            var finish: [String: Any] = ["choices": [["index": 0, "delta": [String: Any](), "finish_reason": "tool_calls"]]]
            if let u = obj["usage"] { finish["usage"] = u }
            out += event(finish) + "data: [DONE]\n\n"
        case .messages:
            let first = calls.keys.min() ?? 0
            for (k, c) in ordered.enumerated() {
                let i = first + k
                out += event(["type": "content_block_start", "index": i, "content_block": ["type": "tool_use", "id": c.id, "name": c.name, "input": [String: Any]()]], name: "content_block_start")
                out += event(["type": "content_block_delta", "index": i, "delta": ["type": "input_json_delta", "partial_json": c.args]], name: "content_block_delta")
                out += event(["type": "content_block_stop", "index": i], name: "content_block_stop")
            }
            out += event(["type": "message_delta", "delta": ["stop_reason": "tool_use", "stop_sequence": NSNull()],
                          "usage": ["output_tokens": (obj["usage"] as? [String: Any])?["output_tokens"] ?? 0]], name: "message_delta")
            out += event(["type": "message_stop"], name: "message_stop")
        case .responses:
            return retry
        }
        held = []; buffer = ""
        return Data(out.utf8)
    }
}
