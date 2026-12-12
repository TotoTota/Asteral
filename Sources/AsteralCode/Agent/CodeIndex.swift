import Foundation

/// A local code index: symbols (functions, types…) per file plus term statistics for BM25 ranking.
/// No embeddings or network: it's rebuilt incrementally from file modification times.
final class CodeIndex: @unchecked Sendable {
    struct Symbol: Hashable {
        let name: String
        let kind: String
        let file: String
        let line: Int
        let signature: String
    }

    struct Result {
        let file: String
        let score: Double
        let symbols: [Symbol]
        let lines: [(Int, String)]
    }

    private struct Entry {
        var modified: Date
        var symbols: [Symbol]
        var terms: [String: Int]
        var length: Int
    }

    private static let lock = NSLock()
    private static var shared: [String: CodeIndex] = [:]

    static func `for`(_ ws: Workspace) -> CodeIndex {
        lock.lock(); defer { lock.unlock() }
        if let i = shared[ws.root.path] { return i }
        let i = CodeIndex(ws)
        shared[ws.root.path] = i
        return i
    }

    let workspace: Workspace
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    private init(_ ws: Workspace) { workspace = ws }

    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "cs", "java", "kt", "kts", "scala", "go", "rs", "py", "rb", "php",
        "js", "jsx", "mjs", "cjs", "ts", "tsx", "vue", "svelte", "dart", "lua", "sh", "zsh", "sql", "ex", "exs", "erl", "zig",
        "md", "json", "yaml", "yml", "toml", "html", "css", "scss",
    ]

    /// Re-indexes files that changed since the last call. Cheap when nothing changed.
    func refresh() {
        let fm = FileManager.default
        let files = workspace.allFiles(limit: 30_000).filter { Self.sourceExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        var updated: [String: Entry] = [:]
        lock.lock(); let old = entries; lock.unlock()
        for f in files {
            let url = workspace.root.appendingPathComponent(f)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let modified = attrs[.modificationDate] as? Date, (attrs[.size] as? Int ?? 0) < 1_000_000 else { continue }
            if let e = old[f], e.modified == modified { updated[f] = e; continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            updated[f] = Self.index(text, file: f, modified: modified)
        }
        lock.lock(); entries = updated; lock.unlock()
    }

    private static func index(_ text: String, file: String, modified: Date) -> Entry {
        var terms: [String: Int] = [:]
        var length = 0
        let ident = try! NSRegularExpression(pattern: "[A-Za-z_][A-Za-z0-9_]{1,}")
        for m in ident.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            for t in tokens(String(text[r])) { terms[t, default: 0] += 1; length += 1 }
        }
        return Entry(modified: modified, symbols: symbols(in: text, file: file), terms: terms, length: max(1, length))
    }

    /// `getUserToken` → ["getusertoken", "get", "user", "token"]
    static func tokens(_ identifier: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var prev: Character?
        for c in identifier {
            if c == "_" || c == "-" || c == "." || c == "/" {
                if !current.isEmpty { parts.append(current) }; current = ""
            } else if c.isUppercase, let p = prev, p.isLowercase || p.isNumber {
                parts.append(current); current = String(c)
            } else {
                current.append(c)
            }
            prev = c
        }
        if !current.isEmpty { parts.append(current) }
        var out = parts.map { $0.lowercased() }.filter { $0.count > 1 }
        let whole = identifier.lowercased()
        if out.count > 1 || out.isEmpty { out.append(whole) }
        return out
    }

    // MARK: Symbols

    private static let patterns: [(Set<String>, String, Int?)] = [
        (["swift"], #"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|private|internal|fileprivate|open|static|class|final|override|mutating|nonisolated|convenience|required|indirect)\s+)*(func|class|struct|enum|protocol|extension|actor|typealias|init)\s*([A-Za-z_][\w.]*)?"#, nil),
        (["js", "jsx", "mjs", "cjs", "ts", "tsx", "vue", "svelte"], #"^\s*(?:export\s+)?(?:default\s+)?(?:declare\s+)?(?:abstract\s+)?(?:async\s+)?(function\*?|class|interface|type|enum)\s+([A-Za-z_$][\w$]*)"#, nil),
        (["js", "jsx", "mjs", "cjs", "ts", "tsx"], #"^\s*(?:export\s+)?(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*(?::[^=]+)?=\s*(?:async\s*)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*(?::[^=]+)?=>"#, 1),
        (["py"], #"^\s*(?:async\s+)?(def|class)\s+([A-Za-z_]\w*)"#, nil),
        (["rs"], #"^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?(?:unsafe\s+)?(fn|struct|enum|trait|impl|type|mod)\s+([A-Za-z_]\w*)"#, nil),
        (["go"], #"^func\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)"#, 1),
        (["go"], #"^type\s+([A-Za-z_]\w*)"#, 1),
        (["java", "kt", "kts", "cs", "scala", "dart", "php"], #"^\s*(?:(?:public|private|protected|internal|static|final|abstract|override|open|data|sealed|suspend|async)\s+)*(class|interface|enum|object|fun|record|trait|function)\s+([A-Za-z_]\w*)"#, nil),
        (["c", "cc", "cpp", "h", "hpp", "m", "mm"], #"^\s*(?:class|struct|enum|@interface|@implementation)\s+([A-Za-z_]\w*)"#, 1),
        (["c", "cc", "cpp", "h", "hpp", "java", "cs"], #"^[A-Za-z_][\w:<>\*&\s]*?\s\**([A-Za-z_]\w*)\s*\([^;]*\)\s*(?:const\s*)?\{?\s*$"#, 1),
        (["rb"], #"^\s*(def|class|module)\s+([A-Za-z_][\w.?!]*)"#, nil),
        (["md"], #"^(#{1,3})\s+(.+)$"#, nil),
    ]

    private static let notNames: Set<String> = ["if", "for", "while", "switch", "return", "else", "catch", "sizeof", "new", "delete"]

    static func symbols(in text: String, file: String) -> [Symbol] {
        let ext = (file as NSString).pathExtension.lowercased()
        let lines = text.components(separatedBy: "\n")
        var out: [Symbol] = []
        for (exts, pattern, nameGroup) in patterns where exts.contains(ext) {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for (i, line) in lines.enumerated() where line.count < 400 {
                guard let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
                var kind = "function", name = ""
                if let g = nameGroup {
                    if let r = Range(m.range(at: g), in: line) { name = String(line[r]) }
                } else {
                    if let r = Range(m.range(at: 1), in: line) { kind = String(line[r]) }
                    if m.numberOfRanges > 2, let r = Range(m.range(at: 2), in: line) { name = String(line[r]) }
                    if kind == "init" && name.isEmpty { name = "init" }
                    if ext == "md" { kind = "heading" }
                }
                guard !name.isEmpty, !notNames.contains(name) else { continue }
                out.append(Symbol(name: name, kind: kind, file: file, line: i + 1,
                                  signature: line.trimmingCharacters(in: .whitespaces).prefix(160).description))
            }
        }
        return out.sorted { $0.line < $1.line }
    }

    func allSymbols() -> [Symbol] {
        lock.lock(); defer { lock.unlock() }
        return entries.values.flatMap(\.symbols)
    }

    /// Symbols ranked by name match (for ⌘P "@" and the agent).
    func symbols(matching query: String, limit: Int = 50) -> [Symbol] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return allSymbols().compactMap { s -> (Symbol, Int)? in
            let n = s.name.lowercased()
            let score = n == q ? 100 : n.hasPrefix(q) ? 80 - n.count : n.contains(q) ? 50 - n.count : Fuzzy.score(q, n).map { 20 + $0 / 4 } ?? -1
            return score >= 0 ? (s, score) : nil
        }
        .sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // MARK: Search

    /// BM25 over identifier words, boosted by matching symbol names and paths.
    func search(_ query: String, limit: Int = 8) -> [Result] {
        let qTerms = Array(Set(query.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.flatMap { Self.tokens(String($0)) }))
            .filter { !Self.stopWords.contains($0) }
        guard !qTerms.isEmpty else { return [] }
        lock.lock(); let snapshot = entries; lock.unlock()
        let n = Double(max(1, snapshot.count))
        let avg = snapshot.values.reduce(0) { $0 + Double($1.length) } / n
        var df: [String: Int] = [:]
        for e in snapshot.values { for t in qTerms where e.terms[t] != nil { df[t, default: 0] += 1 } }
        let k1 = 1.2, b = 0.75
        var scored: [(String, Double, [Symbol])] = []
        for (file, e) in snapshot {
            var score = 0.0
            var matched: [Symbol] = []
            let pathTerms = Set(Self.tokens(file))
            for t in qTerms {
                let idf = log(1 + (n - Double(df[t] ?? 0) + 0.5) / (Double(df[t] ?? 0) + 0.5))
                if let tf = e.terms[t].map(Double.init) {
                    score += idf * tf * (k1 + 1) / (tf + k1 * (1 - b + b * Double(e.length) / avg))
                }
                if pathTerms.contains(t) { score += 1.5 * idf }
                let hits = e.symbols.filter { Self.tokens($0.name).contains(t) }
                if !hits.isEmpty { score += 2.0 * idf; matched += hits }
            }
            if score > 0 { scored.append((file, score, Array(Set(matched)).sorted { $0.line < $1.line })) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { file, score, syms in
            Result(file: file, score: score, symbols: Array(syms.prefix(6)), lines: bestLines(file, qTerms))
        }
    }

    private func bestLines(_ file: String, _ terms: [String]) -> [(Int, String)] {
        guard let text = try? String(contentsOf: workspace.root.appendingPathComponent(file), encoding: .utf8) else { return [] }
        let set = Set(terms)
        var ranked: [(Int, Int, String)] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() where line.count < 300 {
            let words = Set(line.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.flatMap { Self.tokens(String($0)) })
            let hits = set.intersection(words).count
            if hits > 0 { ranked.append((hits, i + 1, line.trimmingCharacters(in: .whitespaces))) }
        }
        return ranked.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.prefix(4).map { ($0.1, $0.2) }.sorted { $0.0 < $1.0 }
    }

    static let stopWords: Set<String> = ["the", "and", "for", "with", "where", "what", "how", "does", "this", "that", "from", "into",
                                         "are", "is", "it", "of", "to", "in", "on", "a", "an", "be", "do", "find", "code", "file", "files"]

    /// Text for the agent (search_code tool and @codebase).
    func report(_ query: String, limit: Int = 8) -> String {
        refresh()
        let results = search(query, limit: limit)
        guard !results.isEmpty else { return "No indexed code matches \"\(query)\". Try grep with a regular expression." }
        return results.enumerated().map { i, r in
            var lines = ["\(i + 1). \(r.file)"]
            if !r.symbols.isEmpty {
                lines.append("   symbols: " + r.symbols.map { "\($0.name) (\($0.kind), :\($0.line))" }.joined(separator: ", "))
            }
            for (n, text) in r.lines { lines.append("   \(n): \(text)") }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}

/// Subsequence matching for quick open: "csv" matches "CodeSessionView.swift".
enum Fuzzy {
    static func score(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased()), c = Array(candidate.lowercased())
        guard !q.isEmpty else { return 0 }
        var qi = 0, score = 0, streak = 0, last = -2
        for (ci, ch) in c.enumerated() where qi < q.count {
            if ch == q[qi] {
                streak = ci == last + 1 ? streak + 1 : 0
                score += 1 + streak * 3
                if ci == 0 || "/._- ".contains(c[ci - 1]) { score += 6 }
                last = ci
                qi += 1
            }
        }
        return qi == q.count ? score - c.count / 8 : nil
    }
}
