import Foundation

/// The apply_patch format (Codex's, also used by DeepSeek Harness): one call changes several files, or several far
/// apart places in one file, all or nothing.
///
///     *** Begin Patch
///     *** Update File: src/app.py
///     @@ def main():
///      context line
///     -old line
///     +new line
///     *** Add File: src/new.py
///     +every line of the new file
///     *** Delete File: src/old.py
///     *** End Patch
///
/// An Update may be followed by `*** Move to: new/path`. Hunks are found by their context and removed lines (exact,
/// then ignoring trailing spaces, then ignoring indentation), searched after the previous hunk and after the `@@` line.
enum Patch {
    enum Op: Equatable {
        case add(path: String, content: String)
        case delete(path: String)
        case update(path: String, moveTo: String?, hunks: [Hunk])

        var path: String {
            switch self { case .add(let p, _), .delete(let p), .update(let p, _, _): return p }
        }
    }

    struct Hunk: Equatable {
        var anchor: String?
        var old: [String] = []
        var new: [String] = []
        var endOfFile = false
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func paths(_ text: String) -> [String] {
        ((try? parse(text)) ?? []).flatMap { op -> [String] in
            if case .update(let p, let to?, _) = op { return [p, to] }
            return [op.path]
        }
    }

    static func parse(_ text: String) throws -> [Op] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Tolerate a fenced block and blank lines around the patch.
        while let f = lines.first, f.trimmingCharacters(in: .whitespaces).isEmpty || f.hasPrefix("```") { lines.removeFirst() }
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty || l.hasPrefix("```") { lines.removeLast() }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "*** Begin Patch" else {
            throw Failure(message: "The patch must start with \"*** Begin Patch\".")
        }
        guard lines.last?.trimmingCharacters(in: .whitespaces) == "*** End Patch" else {
            throw Failure(message: "The patch must end with \"*** End Patch\".")
        }
        lines = Array(lines.dropFirst().dropLast())
        var ops: [Op] = []
        var i = 0
        func header(_ line: String, _ prefix: String) -> String? {
            line.hasPrefix(prefix) ? line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces) : nil
        }
        while i < lines.count {
            let line = lines[i]
            if let p = header(line, "*** Add File:") {
                i += 1
                var body: [String] = []
                while i < lines.count, !lines[i].hasPrefix("*** ") {
                    guard lines[i].hasPrefix("+") else {
                        throw Failure(message: "In \"*** Add File: \(p)\", every line must start with + (line \(i + 2) doesn't).")
                    }
                    body.append(String(lines[i].dropFirst()))
                    i += 1
                }
                ops.append(.add(path: p, content: body.joined(separator: "\n") + (body.isEmpty ? "" : "\n")))
            } else if let p = header(line, "*** Delete File:") {
                ops.append(.delete(path: p))
                i += 1
            } else if let p = header(line, "*** Update File:") {
                i += 1
                var moveTo: String?
                if i < lines.count, let to = header(lines[i], "*** Move to:") { moveTo = to; i += 1 }
                var hunks: [Hunk] = []
                var current: Hunk?
                while i < lines.count, !lines[i].hasPrefix("*** ") || lines[i] == "*** End of File" {
                    let l = lines[i]
                    if l == "*** End of File" {
                        current?.endOfFile = true
                    } else if l.hasPrefix("@@") {
                        if let c = current, !(c.old.isEmpty && c.new.isEmpty) { hunks.append(c) }
                        let a = l.dropFirst(2).trimmingCharacters(in: .whitespaces)
                        current = Hunk(anchor: a.isEmpty ? nil : a)
                    } else {
                        if current == nil { current = Hunk() }
                        if l.hasPrefix("+") { current!.new.append(String(l.dropFirst())) }
                        else if l.hasPrefix("-") { current!.old.append(String(l.dropFirst())) }
                        else if l.hasPrefix(" ") { current!.old.append(String(l.dropFirst())); current!.new.append(String(l.dropFirst())) }
                        else if l.isEmpty { current!.old.append(""); current!.new.append("") }
                        else { throw Failure(message: "In \"*** Update File: \(p)\", line \(i + 2) must start with a space, - or + (or @@).") }
                    }
                    i += 1
                }
                if let c = current, !(c.old.isEmpty && c.new.isEmpty) { hunks.append(c) }
                guard !hunks.isEmpty || moveTo != nil else { throw Failure(message: "\"*** Update File: \(p)\" has no changes.") }
                ops.append(.update(path: p, moveTo: moveTo, hunks: hunks))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                i += 1
            } else {
                throw Failure(message: "Unexpected line \(i + 2): \"\(line.prefix(80))\". Each file starts with *** Add File:, *** Update File: or *** Delete File:.")
            }
        }
        guard !ops.isEmpty else { throw Failure(message: "The patch changes no files.") }
        return ops
    }

    /// Applies an Update's hunks to a file's text.
    static func apply(_ hunks: [Hunk], to text: String, path: String) throws -> String {
        let endsWithNewline = text.hasSuffix("\n")
        var lines = text.components(separatedBy: "\n")
        if endsWithNewline { lines.removeLast() }
        var cursor = 0
        for (n, h) in hunks.enumerated() {
            var start = cursor
            if let anchor = h.anchor {
                let a = anchor.trimmingCharacters(in: .whitespaces)
                if let k = lines[cursor...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == a })
                    ?? lines[cursor...].firstIndex(where: { $0.contains(a) }) {
                    start = k
                } else {
                    throw Failure(message: "\(path), hunk \(n + 1): the @@ line \"\(anchor.prefix(80))\" isn't in the file (after the previous hunk). Read the file and retry.")
                }
            }
            if h.old.isEmpty {
                // Pure insertion: at the anchor, or at the end of the file.
                let at = h.anchor == nil || h.endOfFile ? lines.count : start
                lines.insert(contentsOf: h.new, at: at)
                cursor = at + h.new.count
                continue
            }
            guard let at = find(h.old, in: lines, from: start, atEnd: h.endOfFile) else {
                throw Failure(message: "\(path), hunk \(n + 1): these lines weren't found\(h.anchor == nil ? "" : " after the @@ line"):\n"
                              + h.old.prefix(6).map { "  " + $0 }.joined(separator: "\n")
                              + "\nCopy the context and removed lines exactly from the file (read it again), then retry.")
            }
            lines.replaceSubrange(at..<(at + h.old.count), with: h.new)
            cursor = at + h.new.count
        }
        return lines.joined(separator: "\n") + (endsWithNewline || lines.isEmpty ? "\n" : "")
    }

    private static func find(_ block: [String], in lines: [String], from: Int, atEnd: Bool) -> Int? {
        guard block.count <= lines.count else { return nil }
        let normalizers: [(String) -> String] = [
            { $0 },
            { s in var t = s; while t.last?.isWhitespace == true { t.removeLast() }; return t },
            { $0.trimmingCharacters(in: .whitespaces) },
        ]
        for norm in normalizers {
            let want = block.map(norm)
            let candidates = atEnd ? [lines.count - block.count] : Array(stride(from: max(0, from), through: lines.count - block.count, by: 1))
            for i in candidates where i >= 0 {
                if (0..<block.count).allSatisfy({ norm(lines[i + $0]) == want[$0] }) { return i }
            }
        }
        return nil
    }
}

/// When each file was last read, by its real path: the same file can be spelled through a link (/tmp and /private/tmp, or
/// a folder that is an alias), and a read under one spelling counts for the other.
struct ReadStamps {
    private var at: [String: Date] = [:]
    private static func key(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    subscript(path: String) -> Date? {
        get { at[Self.key(path)] }
        set { at[Self.key(path)] = newValue }
    }
    mutating func removeValue(forKey path: String) { at.removeValue(forKey: Self.key(path)) }
    mutating func removeAll() { at.removeAll() }
}

/// Checks a tool call's arguments against its schema before it runs, and fixes the common slips of local models:
/// numbers and booleans sent as strings, arrays or objects sent as JSON text. What can't be fixed comes back as one
/// line per problem, by path, so the model can correct exactly that.
enum ToolArgs {
    /// One edit sent without its list (`old_string` beside `path`), which local models do often: put it in the list.
    static func wrapEdit(_ args: [String: Any], tool: String) -> [String: Any] {
        guard tool == "edit_file" || tool == "edit_document", args["edits"] == nil, args["old_string"] != nil else { return args }
        var out = args, edit: [String: Any] = [:]
        for k in ["old_string", "new_string", "replace_all"] { edit[k] = out.removeValue(forKey: k) }
        out["edits"] = [edit]
        return out
    }

    static func validate(_ args: [String: Any], schema: [String: Any]) -> (args: [String: Any], problems: [String]) {
        var problems: [String] = []
        let fixed = check(args, schema: schema, path: "", problems: &problems) as? [String: Any] ?? args
        return (fixed, problems)
    }

    private static func check(_ value: Any, schema: [String: Any], path: String, problems: inout [String]) -> Any {
        let type = schema["type"] as? String
        var v = value
        switch type {
        case "integer":
            if let s = v as? String, let n = Int(s.trimmingCharacters(in: .whitespaces)) { v = n }
            else if let d = v as? Double, d == d.rounded() { v = Int(d) }
            if !(v is Int) || v is Bool { problems.append("\(name(path)) must be an integer"); return value }
        case "number":
            if let s = v as? String, let n = Double(s.trimmingCharacters(in: .whitespaces)) { v = n }
            if !(v is NSNumber) || v is Bool { problems.append("\(name(path)) must be a number"); return value }
        case "boolean":
            if let s = v as? String, ["true", "false"].contains(s.lowercased()) { v = s.lowercased() == "true" }
            if !(v is Bool) { problems.append("\(name(path)) must be true or false"); return value }
        case "string":
            if let n = v as? NSNumber, !(v is Bool) { v = n.stringValue }
            guard v is String else { problems.append("\(name(path)) must be a string"); return value }
            if let options = schema["enum"] as? [String], let s = v as? String, !options.contains(s) {
                problems.append("\(name(path)) must be one of: " + options.joined(separator: ", "))
            }
        case "array":
            if let s = v as? String, let parsed = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [Any] { v = parsed }
            guard let list = v as? [Any] else { problems.append("\(name(path)) must be an array"); return value }
            if let items = schema["items"] as? [String: Any] {
                v = list.enumerated().map { check($0.element, schema: items, path: "\(path)[\($0.offset)]", problems: &problems) }
            }
        case "object":
            if let s = v as? String, let parsed = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] { v = parsed }
            guard var obj = v as? [String: Any] else { problems.append("\(name(path)) must be an object"); return value }
            let props = schema["properties"] as? [String: Any] ?? [:]
            for key in schema["required"] as? [String] ?? [] where obj[key] == nil || obj[key] is NSNull {
                problems.append("\(name(path.isEmpty ? key : path + "." + key)) is missing")
            }
            for (key, sub) in obj {
                guard let s = props[key] as? [String: Any] else { continue }
                if sub is NSNull { obj.removeValue(forKey: key); continue }
                obj[key] = check(sub, schema: s, path: path.isEmpty ? key : path + "." + key, problems: &problems)
            }
            v = obj
        default:
            break
        }
        return v
    }

    private static func name(_ path: String) -> String { path.isEmpty ? "the arguments" : path }
}
