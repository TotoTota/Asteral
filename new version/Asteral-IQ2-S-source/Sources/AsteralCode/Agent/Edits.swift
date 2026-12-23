import Foundation

/// Applies `old_string → new_string` edits the way a careful engineer would, and explains failures
/// in a way the model can act on.
enum EditEngine {
    struct Edit {
        var old: String
        var new: String
        var replaceAll: Bool
    }

    enum EditError: LocalizedError {
        case notFound(String)
        case ambiguous(Int, [Int])
        case noChange
        var errorDescription: String? {
            switch self {
            case .notFound(let hint): return "old_string was not found in the file.\(hint)"
            case .ambiguous(let n, let lines):
                return "old_string matches \(n) places (lines \(lines.prefix(8).map(String.init).joined(separator: ", "))). Include more surrounding lines to make it unique, or set replace_all to true."
            case .noChange: return "old_string and new_string are identical; nothing to change."
            }
        }
    }

    /// Applies all edits in order; all succeed or the file is left untouched.
    static func apply(_ edits: [Edit], to text: String) throws -> (String, [String]) {
        var current = text
        var notes: [String] = []
        for (i, e) in edits.enumerated() {
            let label = edits.count > 1 ? "Edit \(i + 1): " : ""
            do {
                let (next, note) = try applyOne(e, to: current)
                current = next
                if let note { notes.append(label + note) }
            } catch let error as EditError {
                throw NSError(domain: "edit", code: i, userInfo: [NSLocalizedDescriptionKey: label + (error.errorDescription ?? "")])
            }
        }
        return (current, notes)
    }

    private static func applyOne(_ e: Edit, to text: String) throws -> (String, String?) {
        if e.old == e.new { throw EditError.noChange }
        if e.old.isEmpty {
            // Empty old_string on an empty file means "write this".
            if text.isEmpty { return (e.new, nil) }
            throw EditError.notFound(" old_string is empty; use write_file to replace a whole file.")
        }
        let count = text.components(separatedBy: e.old).count - 1
        if count == 1 || (count > 1 && e.replaceAll) {
            return (text.replacingOccurrences(of: e.old, with: e.new), nil)
        }
        if count > 1 { throw EditError.ambiguous(count, lineNumbers(of: e.old, in: text)) }

        // Fallback 1: line endings / trailing whitespace differences.
        if let r = matchIgnoringTrailingWhitespace(e, in: text) { return (r, "matched after ignoring trailing whitespace") }
        // Fallback 2: indentation differences (common with tabs vs spaces or re-indented snippets).
        if let r = matchIgnoringIndentation(e, in: text) { return (r, "matched after ignoring indentation; new_string was re-indented to fit") }
        throw EditError.notFound(closestHint(e.old, in: text))
    }

    private static func lineNumbers(of needle: String, in text: String) -> [Int] {
        var lines: [Int] = []
        var search = text.startIndex..<text.endIndex
        while let r = text.range(of: needle, range: search) {
            lines.append(text[..<r.lowerBound].filter { $0 == "\n" }.count + 1)
            search = r.upperBound..<text.endIndex
        }
        return lines
    }

    private static func matchIgnoringTrailingWhitespace(_ e: Edit, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        let needle = e.old.components(separatedBy: "\n").map { $0.replacingOccurrences(of: "\r", with: "").trimmingTrailing() }
        guard let start = uniqueWindow(lines.map { $0.replacingOccurrences(of: "\r", with: "").trimmingTrailing() }, needle) else { return nil }
        var out = lines
        out.replaceSubrange(start..<(start + needle.count), with: e.new.components(separatedBy: "\n"))
        return out.joined(separator: "\n")
    }

    private static func matchIgnoringIndentation(_ e: Edit, in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        let needleRaw = e.old.components(separatedBy: "\n")
        let needle = needleRaw.map { $0.trimmingCharacters(in: .whitespaces) }
        guard needle.contains(where: { !$0.isEmpty }),
              let start = uniqueWindow(lines.map { $0.trimmingCharacters(in: .whitespaces) }, needle) else { return nil }
        // Re-indent new_string by the difference between the file's and old_string's first non-empty line.
        let firstIdx = needle.firstIndex { !$0.isEmpty } ?? 0
        let fileIndent = lines[start + firstIdx].prefix { $0 == " " || $0 == "\t" }
        let oldIndent = needleRaw[firstIdx].prefix { $0 == " " || $0 == "\t" }
        let newLines = e.new.components(separatedBy: "\n").map { line -> String in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            let body = line.hasPrefix(oldIndent) ? String(line.dropFirst(oldIndent.count)) : line.drop { $0 == " " || $0 == "\t" }.description
            return fileIndent + body
        }
        var out = lines
        out.replaceSubrange(start..<(start + needle.count), with: newLines)
        return out.joined(separator: "\n")
    }

    private static func uniqueWindow(_ hay: [String], _ needle: [String]) -> Int? {
        guard !needle.isEmpty, needle.count <= hay.count else { return nil }
        var found: Int?
        for i in 0...(hay.count - needle.count) where hay[i] == needle[0] {
            if Array(hay[i..<(i + needle.count)]) == needle {
                if found != nil { return nil }
                found = i
            }
        }
        return found
    }

    /// Shows the model the region that most resembles what it tried to replace.
    private static func closestHint(_ old: String, in text: String) -> String {
        let first = old.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        guard !first.isEmpty else { return " Read the file again and copy old_string exactly." }
        let lines = text.components(separatedBy: "\n")
        let key = String(first.prefix(40))
        // Exact first line, else the line sharing the longest prefix with it (catches small typos).
        var best = lines.firstIndex(where: { $0.contains(key) })
        if best == nil {
            var bestLen = 5
            for (i, l) in lines.enumerated() {
                let n = zip(l.trimmingCharacters(in: .whitespaces), first).prefix { $0 == $1 }.count
                if n > bestLen { bestLen = n; best = i }
            }
        }
        guard let idx = best else {
            return " Its first line does not appear in the file either. Read the file again (it may have changed) and copy old_string exactly, including indentation."
        }
        let lo = max(0, idx - 2), hi = min(lines.count, idx + old.components(separatedBy: "\n").count + 2)
        let excerpt = (lo..<hi).map { String(format: "%6d\t%@", $0 + 1, lines[$0]) }.joined(separator: "\n")
        return " The closest match starts at line \(idx + 1); the file currently reads:\n\(excerpt)\nCopy old_string exactly from this text."
    }
}

extension String {
    func trimmingTrailing() -> String {
        var s = self
        while let last = s.last, last == " " || last == "\t" { s.removeLast() }
        return s
    }
}

/// Line diffs for tool cards and the Changes tab (Swift's Myers implementation underneath).
enum LineDiff {
    static func diff(old: String, new: String, context: Int = 3) -> [DiffLine] {
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let changes = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in changes {
            switch c {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        // Walk both sides to build a full annotated list.
        var full: [DiffLine] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) {
                full.append(DiffLine(kind: .removed, text: a[i], oldLine: i + 1)); i += 1
            } else if j < b.count, inserted.contains(j) {
                full.append(DiffLine(kind: .added, text: b[j], newLine: j + 1)); j += 1
            } else {
                if i < a.count && j < b.count { full.append(DiffLine(kind: .context, text: a[i], oldLine: i + 1, newLine: j + 1)) }
                i += 1; j += 1
            }
        }
        // Keep only changed lines with `context` lines around them, separated by hunk headers.
        var keep = Set<Int>()
        for (k, l) in full.enumerated() where l.kind != .context {
            for x in max(0, k - context)...min(full.count - 1, k + context) { keep.insert(x) }
        }
        var out: [DiffLine] = []
        var last = -2
        for k in keep.sorted() {
            if k != last + 1 {
                let l = full[k]
                out.append(DiffLine(kind: .hunk, text: "@@ line \(l.newLine ?? l.oldLine ?? 0) @@"))
            }
            out.append(full[k])
            last = k
        }
        return out
    }

    static func counts(_ lines: [DiffLine]) -> (Int, Int) {
        (lines.filter { $0.kind == .added }.count, lines.filter { $0.kind == .removed }.count)
    }
}

/// A contiguous change between two versions of a file, in 0-based line positions.
struct Hunk: Identifiable, Equatable {
    var id: String { "\(oldStart):\(oldLines.count)>\(newStart):\(newLines.count)" }
    let oldStart: Int
    let oldLines: [String]
    let newStart: Int
    let newLines: [String]
    /// A few unchanged lines around the change, for display.
    let before: [String]
    let after: [String]
}

extension LineDiff {
    static func lines(_ s: String) -> [String] { s.isEmpty ? [] : s.components(separatedBy: "\n") }

    static func hunks(old: String, new: String, context: Int = 3) -> [Hunk] {
        let a = lines(old), b = lines(new)
        var removed = Set<Int>(), inserted = Set<Int>()
        for c in b.difference(from: a) {
            switch c {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        var out: [Hunk] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            let isRemoved = i < a.count && removed.contains(i)
            let isInserted = j < b.count && inserted.contains(j)
            if !isRemoved && !isInserted { i += 1; j += 1; continue }
            let (oi, nj) = (i, j)
            var oldL: [String] = [], newL: [String] = []
            while (i < a.count && removed.contains(i)) || (j < b.count && inserted.contains(j)) {
                if i < a.count && removed.contains(i) { oldL.append(a[i]); i += 1 }
                if j < b.count && inserted.contains(j) { newL.append(b[j]); j += 1 }
            }
            out.append(Hunk(oldStart: oi, oldLines: oldL, newStart: nj, newLines: newL,
                            before: Array(b[max(0, nj - context)..<nj]), after: Array(b[j..<min(b.count, j + context)])))
        }
        return out
    }

    /// The new text with this hunk undone.
    static func reject(_ h: Hunk, in new: String) -> String {
        var b = lines(new)
        guard h.newStart + h.newLines.count <= b.count else { return new }
        b.replaceSubrange(h.newStart..<(h.newStart + h.newLines.count), with: h.oldLines)
        return b.joined(separator: "\n")
    }

    /// The old text with this hunk applied, so accepting it removes it from review.
    static func accept(_ h: Hunk, in old: String) -> String {
        var a = lines(old)
        guard h.oldStart + h.oldLines.count <= a.count else { return old }
        a.replaceSubrange(h.oldStart..<(h.oldStart + h.oldLines.count), with: h.newLines)
        return a.joined(separator: "\n")
    }
}
