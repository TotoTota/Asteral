import Foundation

/// One thing the user explicitly asked for or forbade, pinned for the session so the local model can't lose it in a
/// long context or a compaction. Some kinds are enforced by the harness, not left to the model:
/// - `protect`: these paths must not change. File tools refuse them and the sandbox makes them read-only.
/// - `no_new_dependencies`: dependency manifests may not gain entries (checked at the end of the task).
/// - `forbid_text`: this literal text may not appear in added lines (checked at the end).
/// - `require_file`: these paths must exist when the task ends.
/// - `general`: judged by the fresh-context reviewer.
struct Requirement: Codable, Equatable, Identifiable, Hashable {
    var id: Int
    var text: String
    var kind: String = "general"
    var paths: [String]?
    var pattern: String?
    /// The last review: "pass", "fail" or nil (not checked yet).
    var status: String?
    var note: String?

    var enforced: Bool { kind != "general" }

    var symbol: String {
        switch kind {
        case "protect": return "lock"
        case "no_new_dependencies": return "shippingbox"
        case "forbid_text": return "nosign"
        case "require_file": return "doc.badge.plus"
        default: return "checkmark.circle"
        }
    }

    var kindLabel: String {
        switch kind {
        case "protect": return "Enforced: these paths are read-only"
        case "no_new_dependencies": return "Checked: no new dependencies"
        case "forbid_text": return "Checked: text must not be added"
        case "require_file": return "Checked: file must exist"
        default: return "Checked by a fresh reviewer"
        }
    }
}

enum Requirements {
    // MARK: Extraction

    static let extractSystem = """
    You read a user's message to a coding agent and keep the list of requirements the user stated explicitly. \
    You never add your own ideas. Reply with JSON only, no prose and no code fences.
    """

    static func extractPrompt(current: [Requirement], message: String) -> String {
        let cur = current.isEmpty ? "(none)" : current.map { "- \($0.text)" }.joined(separator: "\n")
        return """
        Requirements pinned from the user's earlier messages:
        \(cur)

        The user's new message:
        \"\"\"
        \(message.trimmedMiddle(12_000))
        \"\"\"

        Return the updated full list as {"requirements":[{"text":"…","kind":"…","paths":["…"],"pattern":"…"}]}.
        Rules:
        - Only what the user explicitly asked for or forbade: exact names, formats, style rules, files or folders to leave \
        alone, libraries to use or avoid, behaviour that must or must not change. Keep the user's own wording, one short line each.
        - Keep earlier items that still apply. Drop items the new message cancels or replaces. Don't duplicate.
        - kind "protect": the user said not to change, touch, edit or delete specific files or folders (paths: project-relative).
        - kind "no_new_dependencies": the user forbade adding dependencies, packages or libraries.
        - kind "forbid_text": the user forbade a specific literal text in the code (pattern: that exact text).
        - kind "require_file": a specific file must exist at the end (paths).
        - Otherwise kind "general" (no paths or pattern).
        - A plain request with no explicit constraints ("fix the bug", "ok, go ahead") keeps the earlier list unchanged.
        - Nothing at all: {"requirements":[]}.
        """
    }

    /// Parses the model's reply; keeps ids of items whose text didn't change. Nil when the reply isn't usable.
    static func parse(_ reply: String, previous: [Requirement]) -> [Requirement]? {
        guard let obj = firstJSONObject(reply), let list = obj["requirements"] as? [[String: Any]] else { return nil }
        var next = (previous.map(\.id).max() ?? 0) + 1
        var out: [Requirement] = []
        for item in list.prefix(24) {
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            var kind = (item["kind"] as? String) ?? "general"
            if !["protect", "no_new_dependencies", "forbid_text", "require_file", "general"].contains(kind) { kind = "general" }
            var paths = (item["paths"] as? [String])?.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains("..") }
            if paths?.isEmpty == true { paths = nil }
            let pattern = (item["pattern"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            // An enforced kind without what it needs is only a general requirement.
            if (kind == "protect" || kind == "require_file") && paths == nil { kind = "general" }
            if kind == "forbid_text" && pattern == nil { kind = "general" }
            let old = previous.first { $0.text == text }
            let id = old?.id ?? { defer { next += 1 }; return next }()
            if out.contains(where: { $0.text == text }) { continue }
            out.append(Requirement(id: id, text: String(text.prefix(300)), kind: kind, paths: paths, pattern: pattern))
        }
        return out
    }

    static func firstJSONObject(_ text: String) -> [String: Any]? {
        var t = text
        if let r = t.range(of: "</think>") { t = String(t[r.upperBound...]) }
        guard let start = t.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        var i = start
        while i < t.endIndex {
            let c = t[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" { inString = true }
            else if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 {
                    return (try? JSONSerialization.jsonObject(with: Data(t[start...i].utf8))) as? [String: Any]
                }
            }
            i = t.index(after: i)
        }
        return nil
    }

    /// The reminder appended (permanently, so the prompt cache keeps hitting) near the end of a long context.
    static func reminder(_ pins: [Requirement]) -> String {
        "\n\n<pinned-requirements>\nReminder from Asteral (not a new request): the user's requirements for this work still apply.\n"
            + pins.map { "- " + $0.text + ($0.kind == "protect" ? " [enforced: read-only]" : "") }.joined(separator: "\n")
            + "\n</pinned-requirements>"
    }

    // MARK: Protected paths

    /// Absolute, canonical paths the user asked to leave unchanged.
    static func protectedPaths(_ pins: [Requirement], root: URL) -> [String] {
        pins.filter { $0.kind == "protect" }.flatMap { $0.paths ?? [] }.map { p in
            SafetyStore.canonical(p.hasPrefix("/") ? p : root.appendingPathComponent(p).path)
        }
    }

    static func violates(_ path: String, pins: [Requirement], root: URL) -> Requirement? {
        let c = SafetyStore.canonical(path)
        return pins.first { r in
            r.kind == "protect" && (r.paths ?? []).contains { p in
                SafetyStore.within(c, SafetyStore.canonical(p.hasPrefix("/") ? p : root.appendingPathComponent(p).path))
            }
        }
    }

    // MARK: Mechanical checks at the end of a task

    /// Failures of the enforced kinds, by requirement id, measured from the task's checkpoint.
    static func mechanical(_ pins: [Requirement], report: ChangeReport, checkpoint: ProjectCheckpoint, root: URL) -> [Int: String] {
        var fail: [Int: String] = [:]
        let base = root.path
        let changed = report.created + report.modified + report.moved.map(\.to)
        func old(_ rel: String) -> String { (try? String(contentsOf: checkpoint.filesDir.appendingPathComponent(rel), encoding: .utf8)) ?? "" }
        func now(_ rel: String) -> String { (try? String(contentsOf: URL(fileURLWithPath: base + "/" + rel), encoding: .utf8)) ?? "" }
        for r in pins {
            switch r.kind {
            case "protect":
                let prot = protectedPaths([r], root: root)
                let hit = (changed + report.deleted + report.moved.map(\.from)).filter { rel in
                    prot.contains { SafetyStore.within(SafetyStore.canonical(base + "/" + rel), $0) }
                }
                if !hit.isEmpty { fail[r.id] = "Changed despite the rule: " + hit.prefix(5).joined(separator: ", ") }
            case "require_file":
                let missing = (r.paths ?? []).filter { !FileManager.default.fileExists(atPath: $0.hasPrefix("/") ? $0 : base + "/" + $0) }
                if !missing.isEmpty { fail[r.id] = "Missing: " + missing.joined(separator: ", ") }
            case "forbid_text":
                guard let pattern = r.pattern else { continue }
                var hits: [String] = []
                for rel in changed.prefix(400) {
                    let before = Set(old(rel).components(separatedBy: "\n"))
                    for (i, line) in now(rel).components(separatedBy: "\n").enumerated() where line.contains(pattern) && !before.contains(line) {
                        hits.append("\(rel):\(i + 1)")
                        if hits.count >= 8 { break }
                    }
                }
                if !hits.isEmpty { fail[r.id] = "Added \"\(pattern)\" at " + hits.joined(separator: ", ") }
            case "no_new_dependencies":
                var added: [String] = []
                for rel in changed {
                    added += newDependencies(rel, old: old(rel), new: now(rel)).map { "\(rel): \($0)" }
                }
                if !added.isEmpty { fail[r.id] = "New dependencies: " + added.prefix(8).joined(separator: ", ") }
            default: break
            }
        }
        return fail
    }

    /// Dependencies a manifest gained (package.json, requirements*.txt, pyproject.toml, Cargo.toml, go.mod,
    /// Package.swift, Gemfile, Podfile).
    static func newDependencies(_ rel: String, old: String, new: String) -> [String] {
        let name = (rel as NSString).lastPathComponent.lowercased()
        func lines(_ s: String) -> Set<String> {
            Set(s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") })
        }
        switch name {
        case "package.json":
            func deps(_ s: String) -> Set<String> {
                guard let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return [] }
                return Set(["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"]
                    .flatMap { ((o[$0] as? [String: Any]) ?? [:]).keys })
            }
            return Array(deps(new).subtracting(deps(old))).sorted()
        case "go.mod", "gemfile", "podfile", "package.swift":
            let marker = name == "go.mod" ? "" : name == "package.swift" ? ".package(" : name == "gemfile" ? "gem " : "pod "
            return Array(lines(new).subtracting(lines(old)).filter { marker.isEmpty ? !$0.hasPrefix("module ") && !$0.hasPrefix("go ") && $0 != ")" && $0 != "require (" : $0.contains(marker) }).sorted()
        case _ where name.hasPrefix("requirements") && name.hasSuffix(".txt"):
            return Array(lines(new).subtracting(lines(old))).sorted()
        case "pyproject.toml", "cargo.toml":
            // Lines added inside a dependencies section.
            func depLines(_ s: String) -> Set<String> {
                var inDeps = false
                var out = Set<String>()
                for raw in s.components(separatedBy: "\n") {
                    let l = raw.trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("[") { inDeps = l.lowercased().contains("dependencies"); continue }
                    if l.lowercased().hasPrefix("dependencies") { inDeps = true }
                    if inDeps, !l.isEmpty, !l.hasPrefix("#") { out.insert(l) }
                }
                return out
            }
            return Array(depLines(new).subtracting(depLines(old))).sorted()
        default:
            return []
        }
    }

    // MARK: Fresh-context review

    static let reviewSystem = """
    You are a strict reviewer. You did not write this change. You get the user's request, the requirements they stated, \
    and the exact changes (measured by the tools, not described by the author). Judge each requirement only from this \
    evidence. When the evidence doesn't show a requirement is met, it fails. Reply with JSON only, no prose and no code fences.
    """

    static func reviewPrompt(request: String, pins: [Requirement], mechanical: [Int: String], changes: String) -> String {
        let list = pins.map { r -> String in
            var line = "\(r.id). \(r.text)"
            if let m = mechanical[r.id] { line += "  [the harness already found it FAILS: \(m)]" }
            else if r.enforced { line += "  [checked by the harness: passes]" }
            return line
        }.joined(separator: "\n")
        return """
        The user's request:
        \"\"\"
        \(request.trimmedMiddle(6_000))
        \"\"\"

        Requirements:
        \(list)

        The changes:
        \(changes)

        Return {"results":[{"id":1,"pass":true,"why":"one short sentence citing the evidence"}]} with one entry per requirement.
        """
    }

    struct Verdict { let id: Int; let pass: Bool; let why: String }

    static func parseReview(_ reply: String) -> [Verdict]? {
        guard let obj = firstJSONObject(reply), let list = obj["results"] as? [[String: Any]] else { return nil }
        let out = list.compactMap { d -> Verdict? in
            guard let id = (d["id"] as? Int) ?? Int("\(d["id"] ?? "")"), let pass = d["pass"] as? Bool else { return nil }
            return Verdict(id: id, pass: pass, why: (d["why"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return out.isEmpty ? nil : out
    }

    /// What changed, for the reviewer: the harness's own report plus unified diffs against the checkpoint.
    static func changes(report: ChangeReport, checkpoint: ProjectCheckpoint, root: URL, budget: Int = 60_000) -> String {
        var parts: [String] = []
        if !report.deleted.isEmpty { parts.append("Deleted: " + report.deleted.prefix(40).joined(separator: ", ")) }
        if !report.moved.isEmpty { parts.append("Moved: " + report.moved.prefix(40).map { "\($0.from) → \($0.to)" }.joined(separator: ", ")) }
        var used = parts.joined().count
        for rel in (report.modified + report.created + report.moved.map(\.to)).prefix(80) {
            let newURL = URL(fileURLWithPath: root.path + "/" + rel)
            guard let new = try? String(contentsOf: newURL, encoding: .utf8), new.count < 400_000 else { parts.append("\(rel): (binary or very large file changed)"); continue }
            let oldText = (try? String(contentsOf: checkpoint.filesDir.appendingPathComponent(rel), encoding: .utf8)) ?? ""
            let diff = LineDiff.diff(old: oldText, new: new, context: 3).map { l -> String in
                switch l.kind {
                case .added: return "+" + l.text
                case .removed: return "-" + l.text
                case .hunk: return l.text
                case .context: return " " + l.text
                }
            }.joined(separator: "\n")
            let block = "--- \(rel)\(oldText.isEmpty ? " (new file)" : "")\n\(diff)"
            if used + block.count > budget {
                parts.append("\(rel): changed (diff left out: the change is too large to show in full)")
                continue
            }
            used += block.count
            parts.append(block)
        }
        return parts.isEmpty ? "(no file changes)" : parts.joined(separator: "\n\n")
    }
}
