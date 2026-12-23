import Foundation

/// Project memory, like CLAUDE.md in Claude Code, with ASTERAL.md as the primary format.
///
/// - In each folder the first of ASTERAL.md, AGENTS.md, CLAUDE.md is used (the others are ignored there).
/// - A user-level `data/code/ASTERAL.md` loads in every project.
/// - `@path` lines import another file (relative to the memory file; inside the project or the user folder).
/// - Memory in a subfolder loads when the agent first works there, appended to that tool result as a new
///   message, so the system prompt (and the engine's prefix cache) never changes mid-session.
enum ProjectMemory {
    static let names = ["ASTERAL.md", "AGENTS.md", "CLAUDE.md"]
    static var userFile: URL { userFileOverride ?? CodePaths.data.appendingPathComponent("ASTERAL.md") }
    /// Tests point the user-level file elsewhere, so they never touch the real one.
    nonisolated(unsafe) static var userFileOverride: URL?

    /// The memory file a folder uses, by precedence.
    static func file(in dir: URL) -> URL? {
        names.lazy.map { dir.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The file's text with `@path` imports expanded (depth 4, no cycles, only files under `allowed`).
    static func expand(_ url: URL, allowed: [URL], depth: Int = 0, seen: Set<String> = []) -> String {
        guard let text = read(url, allowed: allowed) else { return "" }
        guard depth < 4 else { return text }
        var seen = seen
        seen.insert(url.standardizedFileURL.path)
        let dir = url.deletingLastPathComponent()
        var out: [String] = []
        var inFence = false
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { inFence.toggle() }
            // `@path` on its own line (optionally a list item) imports that file.
            let candidate = t.hasPrefix("- @") ? String(t.dropFirst(2)) : t
            if !inFence, candidate.hasPrefix("@"), !candidate.contains(" "), candidate.count > 1 {
                let target = URL(fileURLWithPath: String(candidate.dropFirst()), relativeTo: dir).standardizedFileURL
                let inside = allowed.contains { target.path.hasPrefix($0.standardizedFileURL.path + "/") }
                if inside, !seen.contains(target.path), FileManager.default.fileExists(atPath: target.path) {
                    out.append("<!-- imported from \(candidate) -->\n" + expand(target, allowed: allowed, depth: depth + 1, seen: seen))
                    continue
                }
            }
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    /// A memory file's text. A link in a downloaded project can't bring in a file from outside it, or a protected one.
    private static func read(_ url: URL, allowed: [URL]) -> String? {
        let own = url.standardizedFileURL == userFile.standardizedFileURL // the user's own file may be a link to anywhere
        for root in allowed {
            if let d = try? SafeFS.read(url, root: root, insideOnly: !own).data { return String(data: d, encoding: .utf8) }
        }
        return nil
    }

    struct Loaded { var section: String; var files: [String] }

    /// The memory that goes into a session's system prompt: the user file, then the project root's file and rules.
    static func initial(_ root: URL) -> Loaded? {
        var sections: [String] = []
        var files: [String] = []
        if FileManager.default.fileExists(atPath: userFile.path) {
            let text = expand(userFile, allowed: [userFile.deletingLastPathComponent(), root])
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## Your instructions (all projects)\n" + text.trimmedMiddle(6_000)); files.append(userFile.path)
            }
        }
        if let f = file(in: root) {
            let text = expand(f, allowed: [root])
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sections.append("## \(f.lastPathComponent)\n" + text.trimmedMiddle(12_000)); files.append(f.path)
            }
        }
        let rules = root.appendingPathComponent(".asteral/rules.md")
        if let text = read(rules, allowed: [root]), !text.isEmpty {
            sections.append("## .asteral/rules.md\n" + text.trimmedMiddle(6_000)); files.append(rules.path)
        }
        let dir = root.appendingPathComponent(".asteral/rules")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.sorted() ?? [] where name.hasSuffix(".md") {
            let u = dir.appendingPathComponent(name)
            if let text = read(u, allowed: [root]) {
                sections.append("## .asteral/rules/\(name)\n" + text.trimmedMiddle(6_000)); files.append(u.path)
            }
        }
        guard !sections.isEmpty else { return nil }
        return Loaded(section: "# Project instructions\nFollow these instructions; they override the defaults above.\n\n"
                      + sections.joined(separator: "\n\n"), files: files)
    }

    /// Memory files in the folders between the project root and `path` (excluding the root), not loaded yet.
    static func nested(for path: URL, root: URL, loaded: Set<String>) -> [URL] {
        let r = root.standardizedFileURL.path
        var dir = path.standardizedFileURL
        var isDir: ObjCBool = false
        if !(FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue) { dir.deleteLastPathComponent() }
        var out: [URL] = []
        while dir.path.hasPrefix(r + "/") {
            if let f = file(in: dir), !loaded.contains(f.path) { out.append(f) }
            dir.deleteLastPathComponent()
        }
        return out.reversed()
    }

    /// `# note` from the chat: appended to the project's ASTERAL.md as a bullet (creating the file if needed).
    /// Works on the file's bytes: a file that isn't UTF-8 gets the line added, never replaced.
    static func remember(_ note: String, root: URL) throws -> URL {
        let url = file(in: root).flatMap { $0.lastPathComponent == "ASTERAL.md" ? $0 : nil } ?? root.appendingPathComponent("ASTERAL.md")
        let target = try SafeFS.target(url.path, root: root)
        var data = Data("# Project notes\n".utf8)
        if FileManager.default.fileExists(atPath: url.path) { data = try SafeFS.read(url, root: root, insideOnly: true).data }
        if let last = data.last, last != 0x0A { data.append(0x0A) }
        data.append(Data(("- " + note.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8))
        try SafeFS.write(data, to: target, session: nil, op: "remember")
        return url
    }
}
