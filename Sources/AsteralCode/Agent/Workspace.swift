import Foundation

/// File access for one project: path resolution, ignore rules, listing, globbing and searching.
struct Workspace {
    let root: URL

    static let ignoredDirs: Set<String> = [
        ".git", ".build", "node_modules", ".swiftpm", "DerivedData", "build", "dist", ".next", ".nuxt", "target",
        "__pycache__", ".venv", "venv", ".mypy_cache", ".pytest_cache", ".gradle", ".idea", ".vscode", "Pods",
        ".turbo", ".cache", "coverage", ".swiftpm-cache",
    ]

    /// Resolves a model-supplied path (absolute, relative or ~) against the project root.
    func resolve(_ path: String) -> URL {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.hasPrefix("~") { p = (p as NSString).expandingTildeInPath }
        let url = p.hasPrefix("/") ? URL(fileURLWithPath: p) : root.appendingPathComponent(p)
        return url.standardizedFileURL
    }

    /// Inside the project after resolving symlinks and `..` (a symlink in the project pointing elsewhere is outside).
    func isInside(_ url: URL) -> Bool {
        SafetyStore.within(SafetyStore.canonical(url.standardizedFileURL.path), SafetyStore.canonical(root.standardizedFileURL.path))
    }

    /// The same file, whatever links its path goes through.
    func isSame(_ a: URL, _ b: URL) -> Bool {
        SafetyStore.canonical(a.standardizedFileURL.path) == SafetyStore.canonical(b.standardizedFileURL.path)
    }

    func relative(_ url: URL) -> String {
        let r = root.standardizedFileURL.path
        let u = url.standardizedFileURL.path
        if u == r { return "." }
        return u.hasPrefix(r + "/") ? String(u.dropFirst(r.count + 1)) : u
    }

    /// All project files, preferring git's view (respects .gitignore) and falling back to a filtered walk.
    func allFiles(limit: Int = 50_000) -> [String] {
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path),
           let out = Self.git(root, ["ls-files", "-co", "--exclude-standard"], timeout: 10),
           out.status == 0 {
            return out.text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }.prefix(limit).map { $0 }
        }
        var files: [String] = []
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) else { return [] }
        for case let url as URL in e {
            let name = url.lastPathComponent
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if Self.ignoredDirs.contains(name) || name.hasPrefix(".") { e.skipDescendants() }
                continue
            }
            if name == ".DS_Store" { continue }
            files.append(relative(url))
            if files.count >= limit { break }
        }
        return files.sorted()
    }

    /// A compact tree for the system prompt and list_dir.
    func tree(of dir: URL? = nil, depth: Int = 2, maxEntries: Int = 200) -> String {
        let base = dir ?? root
        let prefix = relative(base) == "." ? "" : relative(base) + "/"
        let files = allFiles().filter { prefix.isEmpty || $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        // Group by path components up to `depth`.
        var dirs: [String: Int] = [:]
        var shown: [String] = []
        for f in files {
            let parts = f.split(separator: "/")
            if parts.count <= depth {
                shown.append(f)
            } else {
                let d = parts.prefix(depth).joined(separator: "/") + "/"
                dirs[d, default: 0] += 1
            }
            for i in 1..<max(1, min(parts.count, depth + 1)) {
                let d = parts.prefix(i).joined(separator: "/") + "/"
                if dirs[d] == nil { dirs[d] = 0 }
            }
        }
        var lines = dirs.map { $0.value > 0 ? "\($0.key) (\($0.value) more files)" : $0.key } + shown
        lines.sort()
        let total = lines.count
        if total > maxEntries { lines = Array(lines.prefix(maxEntries)) + ["… \(total - maxEntries) more entries"] }
        return lines.joined(separator: "\n")
    }

    /// Glob with `*`, `?` and `**`, relative to `base`; newest first.
    func glob(_ pattern: String, in base: String?) -> [String] {
        let regex = Self.globRegex(pattern)
        let prefix = base.map { relative(resolve($0)) }.flatMap { $0 == "." ? nil : $0 + "/" } ?? ""
        let matches = allFiles().filter { f in
            guard prefix.isEmpty || f.hasPrefix(prefix) else { return false }
            let sub = String(f.dropFirst(prefix.count))
            return sub.range(of: regex, options: .regularExpression) != nil
        }
        let fm = FileManager.default
        return matches.sorted { a, b in
            let da = (try? fm.attributesOfItem(atPath: root.appendingPathComponent(a).path)[.modificationDate] as? Date) ?? .distantPast
            let db = (try? fm.attributesOfItem(atPath: root.appendingPathComponent(b).path)[.modificationDate] as? Date) ?? .distantPast
            return da > db
        }
    }

    static func globRegex(_ pattern: String) -> String {
        var p = pattern
        if !p.contains("/") && !p.hasPrefix("**") { p = "**/" + p }
        var r = "^"
        var i = p.startIndex
        while i < p.endIndex {
            let c = p[i]
            if c == "*" {
                let next = p.index(after: i)
                if next < p.endIndex && p[next] == "*" {
                    let after = p.index(after: next)
                    if after < p.endIndex && p[after] == "/" { r += "(.*/)?"; i = p.index(after: after); continue }
                    r += ".*"; i = after; continue
                }
                r += "[^/]*"
            } else if c == "?" { r += "[^/]" }
            else if c == "{" { r += "(" }
            else if c == "}" { r += ")" }
            else if c == "," { r += "|" }
            else if ".+()^$|[]\\".contains(c) { r += "\\" + String(c) }
            else { r += String(c) }
            i = p.index(after: i)
        }
        return r + "$"
    }

    struct GrepHit { let file: String; let line: Int; let text: String }

    /// Regex search across project files (text files under 2 MB).
    func grep(_ pattern: String, in base: String?, fileGlob: String?, caseInsensitive: Bool, maxHits: Int) throws -> [GrepHit] {
        let regex = try NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
        var files: [String]
        var isDir: ObjCBool = false
        if let base, FileManager.default.fileExists(atPath: resolve(base).path, isDirectory: &isDir), !isDir.boolValue {
            files = [relative(resolve(base))]
        } else {
            let prefix = base.map { relative(resolve($0)) }.flatMap { $0 == "." ? nil : $0 + "/" } ?? ""
            files = allFiles().filter { prefix.isEmpty || $0.hasPrefix(prefix) }
        }
        if let fileGlob {
            let r = Self.globRegex(fileGlob)
            files = files.filter { $0.range(of: r, options: .regularExpression) != nil }
        }
        var hits: [GrepHit] = []
        for f in files {
            let url = root.appendingPathComponent(f)
            guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size < 2_000_000,
                  // Never through a symlink to outside the project or to a credential file.
                  let data = try? SafeFS.read(url, root: root, insideOnly: true).data, !data.prefix(4096).contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }
            var n = 0
            text.enumerateLines { line, stop in
                n += 1
                if regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    hits.append(GrepHit(file: f, line: n, text: String(line.prefix(300))))
                    if hits.count >= maxHits { stop = true }
                }
            }
            if hits.count >= maxHits { break }
        }
        return hits
    }

    // MARK: Processes

    /// git run by the harness itself, on a repo the agent may have written: read-only sandbox, no hooks, no
    /// fsmonitor, no optional locks, so a planted `.git/config` (core.fsmonitor, filters, hooksPath) can't run code
    /// with the user's rights. Returns nil when the sandbox is missing (fail closed; callers fall back to a walk).
    static func git(_ root: URL, _ args: [String], timeout: TimeInterval) -> Output? {
        guard Sandbox.available else { return nil }
        let policy = Sandbox.Policy(workspace: root, strict: false, proxyPort: nil, proxyToken: nil, readOnly: true)
        let hardened = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false",
                        "-c", "diff.external=", "-c", "core.pager=cat", "-C", root.path] + args
        let env = ["PATH": "/usr/bin:/bin", "HOME": SafetyStore.realHome, "GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0",
                   "GIT_CONFIG_NOSYSTEM": "1", "LANG": "en_US.UTF-8"]
        return try? run(Sandbox.exe, ["-p", Sandbox.profile(policy), "/usr/bin/git"] + hardened, env: env, timeout: timeout)
    }

    struct Output { let status: Int32; let text: String }

    static func run(_ exe: String, _ args: [String], cwd: URL? = nil, env: [String: String]? = nil, timeout: TimeInterval) throws -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        if let env { p.environment = env }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let collector = OutputCollector()
        collector.read(pipe)
        try p.run()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        var timedOut = false
        if p.isRunning { timedOut = true; stopTree(p, SIGTERM); usleep(300_000); stopTree(p, SIGKILL) }
        // Poll instead of waitUntilExit(): that spins the run loop and can re-enter SwiftUI on the main thread.
        while p.isRunning { usleep(10_000) }
        collector.settle()
        var text = collector.text
        if timedOut { text += "\n[timed out after \(Int(timeout)) s]" }
        return Output(status: timedOut ? 124 : p.terminationStatus, text: text)
    }
}

extension Workspace {
    /// Signals a process and everything it started. Foundation gives each process its own group, which its children
    /// share, so a script's servers and compilers end with it.
    static func stopTree(_ p: Process, _ signal: Int32) {
        let pid = p.processIdentifier
        guard pid > 1 else { return }
        if killpg(pid, signal) != 0, p.isRunning { kill(pid, signal) }
    }
}

/// Collects a process's output, keeping the first 16 MB and the last 8 MB, so a command that never stops printing
/// can't use up the Mac's memory.
final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var head = Data(), tail = Data()
    private var dropped = 0
    private var last = Date()
    private var ended = false, closed = false
    private static let headLimit = 16 << 20, tailLimit = 8 << 20

    func append(_ d: Data) {
        guard !d.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        last = Date()
        guard !closed else { return }
        let room = Self.headLimit - head.count
        if room > 0 { head.append(d.prefix(room)) }
        if d.count > max(room, 0) { tail.append(d.dropFirst(max(room, 0))) }
        if tail.count > Self.tailLimit * 2 {
            dropped += tail.count - Self.tailLimit
            tail = Data(tail.suffix(Self.tailLimit))
        }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        if dropped == 0 { return String(decoding: head + tail, as: UTF8.self) }
        return String(decoding: head, as: UTF8.self) + "\n[… \(dropped >> 20) MB of output left out …]\n" + String(decoding: tail, as: UTF8.self)
    }

    /// Reads the pipe until every process holding it has closed it.
    func read(_ pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = { [self] h in
            let d = h.availableData
            guard d.isEmpty else { append(d); return }
            // The capture keeps the pipe open for a process left running in the background; it ends here.
            pipe.fileHandleForReading.readabilityHandler = nil
            lock.lock(); ended = true; lock.unlock()
        }
    }

    /// After the process ended: waits for the rest of its output. A server it left in the background keeps the pipe
    /// open, so half a second without output is the end too; what it prints later is read and dropped.
    func settle() {
        let start = Date()
        while true {
            lock.lock()
            let done = ended || Date().timeIntervalSince(max(last, start)) > 0.5 || Date().timeIntervalSince(start) > 5
            if done { closed = true }
            lock.unlock()
            if done { return }
            usleep(5_000)
        }
    }
}

extension String {
    /// Keeps the head and tail of long text, which is where errors and summaries usually are.
    func trimmedMiddle(_ max: Int) -> String {
        guard count > max else { return self }
        let head = max * 2 / 3, tail = max - head
        return String(prefix(head)) + "\n\n[… \(count - max) characters trimmed …]\n\n" + String(suffix(tail))
    }
}
