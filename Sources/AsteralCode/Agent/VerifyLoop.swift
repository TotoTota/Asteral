import AsteralBrand
import Foundation

/// The verify loop's helpers: fast per-file checks after each edit batch, and failures turned into a structured
/// report (file, line, message, the failing code, what the last attempt changed) that the model can act on.
enum VerifyLoop {
    /// A fast syntax or lint check for one changed file, when the language has one that runs in well under a second.
    static func quickCommand(for file: URL, root: URL) -> String? {
        let fm = FileManager.default
        let p = "'" + file.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        func has(_ tool: String) -> Bool { fm.isExecutableFile(atPath: root.appendingPathComponent("node_modules/.bin/\(tool)").path) }
        switch file.pathExtension.lowercased() {
        case "py": return "python3 -m py_compile \(p) && (command -v ruff >/dev/null && ruff check --quiet \(p) || true)"
        case "js", "mjs", "cjs": return has("eslint") ? "node --check \(p) && node_modules/.bin/eslint --quiet \(p)" : "node --check \(p)"
        case "ts", "tsx", "jsx": return has("eslint") ? "node_modules/.bin/eslint --quiet \(p)" : nil
        case "json": return "python3 -m json.tool \(p) >/dev/null"
        case "sh", "bash", "zsh": return "bash -n \(p)"
        case "swift": return "swiftc -parse \(p)"
        case "rb": return "ruby -c \(p) >/dev/null"
        case "go": return "gofmt -l -e \(p) >/dev/null"
        case "php": return "php -l \(p) >/dev/null"
        default: return nil
        }
    }

    struct Report {
        var text: String
        /// The failures' identity, to notice the same failure twice in a row.
        var signature: Set<String>
    }

    /// Structured failures from a check's output: each problem with its location and the failing lines.
    static func structured(_ output: String, root: URL, limit: Int = 12) -> Report {
        let clean = OutputCleaner.clean(output)
        let problems = ProblemParser.parse(clean, root: root).filter { $0.severity == .error }
        guard !problems.isEmpty else {
            // Nothing parseable: the end of the output, which is where errors usually are.
            let tail = clean.split(separator: "\n", omittingEmptySubsequences: false).suffix(60).joined(separator: "\n")
            let sig = Set(tail.split(separator: "\n").suffix(20).map { $0.replacingOccurrences(of: #"[0-9.]+ ?(ms|s)\b"#, with: "", options: .regularExpression) })
            return Report(text: tail.trimmedMiddle(4000), signature: sig)
        }
        var lines: [String] = []
        var sig = Set<String>()
        let ws = Workspace(root: root)
        for p in problems.prefix(limit) {
            let rel = ws.relative(URL(fileURLWithPath: p.file))
            sig.insert("\(rel):\(p.line):\(p.message)")
            lines.append("- `\(rel):\(p.line)`: \(p.message)")
            if let text = try? String(contentsOfFile: p.file, encoding: .utf8) {
                let all = text.components(separatedBy: "\n")
                let from = max(1, p.line - 2), to = min(all.count, p.line + 2)
                if from <= to {
                    let snippet = (from...to).map { n in "\(n == p.line ? ">" : " ") \(n) | \(all[n - 1])" }.joined(separator: "\n")
                    lines.append("  ```\n" + snippet.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n") + "\n  ```")
                }
            }
        }
        if problems.count > limit { lines.append("- … and \(problems.count - limit) more") }
        return Report(text: lines.joined(separator: "\n"), signature: sig)
    }

    /// What the edits since the last check changed, compactly (for "what your previous attempt changed").
    static func changes(in items: ArraySlice<TranscriptItem>, root: URL, limit: Int = 1800) -> String {
        var out: [String] = []
        for item in items where item.kind == .tool && (item.diff?.isEmpty == false) {
            out.append("\(item.detail ?? "file") (+\(item.added) −\(item.removed))")
            let changed = (item.diff ?? []).filter { $0.kind == .added || $0.kind == .removed }.prefix(14)
            out += changed.map { ($0.kind == .added ? "+ " : "- ") + $0.text }
        }
        return out.joined(separator: "\n").trimmedMiddle(limit)
    }

    /// The same feedback format for the user's own feedback: rejected hunks, comments, Problems items.
    static func feedback(file: String, line: Int?, message: String, snippet: String? = nil) -> String {
        var s = "- `\(file)\(line.map { ":\($0)" } ?? "")`: \(message)"
        if let snippet, !snippet.isEmpty {
            s += "\n  ```\n" + snippet.split(separator: "\n", omittingEmptySubsequences: false).prefix(20).map { "  " + $0 }.joined(separator: "\n") + "\n  ```"
        }
        return s
    }
}
