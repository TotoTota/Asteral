import AsteralBrand
import CryptoKit
import Darwin
import Foundation

/// Where the harness keeps what protects the user's files, and which paths the model may never touch.
///
/// Everything lives inside the Asteral folder (`data/code/safety/`), never outside it:
///   journal/      append-only, hash-chained log of every tool call, decision and file operation (one file per day)
///   trash/        what delete_file (and undo) moved away, by session, preserving relative paths
///   backups/      a clone of every file before a harness tool overwrote it
///   checkpoints/  a clone of the project before each task, with its manifest
///   intents/      undo operations in progress (a leftover one means the app stopped mid-undo)
///   safeagents/   SafeAgents' own call journal
/// None of it is writable or readable by the model's shell (the Seatbelt profile denies it) or its file tools
/// (`SafetyStore.isProtected`). Only the user empties the trash, from Settings → Safety.
enum SafetyStore {
    static let root = CodePaths.dir(CodePaths.data.appendingPathComponent("safety", isDirectory: true))
    static let journalDir = CodePaths.dir(root.appendingPathComponent("journal", isDirectory: true))
    static let trash = CodePaths.dir(root.appendingPathComponent("trash", isDirectory: true))
    static let backups = CodePaths.dir(root.appendingPathComponent("backups", isDirectory: true))
    static let checkpoints = CodePaths.dir(root.appendingPathComponent("checkpoints", isDirectory: true))
    static let intents = CodePaths.dir(root.appendingPathComponent("intents", isDirectory: true))
    static let safeAgents = CodePaths.dir(root.appendingPathComponent("safeagents", isDirectory: true))

    /// The user's real home (the app runs with CFFIXED_USER_HOME pointing into the Asteral folder).
    static var realHome: String { Containment.realHome }

    /// Canonical form of a path: symlinks resolved, `..` removed. Missing tails are kept as given.
    static func canonical(_ path: String) -> String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(path, &buf) != nil { return String(cString: buf) }
        // Resolve the deepest existing ancestor, keep the rest.
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let parent = url.deletingLastPathComponent().path
        if parent == path || parent.isEmpty { return url.path }
        return (canonical(parent) as NSString).appendingPathComponent(url.lastPathComponent)
    }

    /// Paths inside the Asteral folder the model can never write: the harness's state, config, logs, backups, engines
    /// and the apps themselves. Workspaces that live inside `data/code` (Duo computers, Cowork work folders) stay
    /// writable for their own sessions.
    static func protectedWrite() -> [String] {
        let r = canonical(CodePaths.root.path)
        let code = canonical(CodePaths.data.path)
        var list = ["\(r)/data/settings.json", "\(r)/data/tools", "\(r)/data/engines", "\(r)/data/engine-home",
                    "\(r)/data/macos-home", "\(r)/data/logs", "\(r)/data/kvcache", "\(r)/data/metrics", "\(r)/dist",
                    "\(r)/models", "\(r)/scripts", "\(r)/Package.swift", "\(r)/.build", "\(r)/SECURITY.md",
                    // The apps (and the scripts they run outside any sandbox), wherever they sit.
                    "\(r)/Asteral.app", "\(r)/Asteral Code.app", canonical(Bundle.main.bundleURL.path)]
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: code)) ?? [] {
            switch name {
            case "duo": for n in (try? fm.contentsOfDirectory(atPath: code + "/duo")) ?? [] where n != "computers" { list.append("\(code)/duo/\(n)") }
            case "cowork": for n in (try? fm.contentsOfDirectory(atPath: code + "/cowork")) ?? [] where n != "work" { list.append("\(code)/cowork/\(n)") }
            // Design-system and older design folders are workspaces of their own sessions.
            case "design-systems", "designs": continue
            default: list.append("\(code)/\(name)")
            }
        }
        // Folders that may not exist yet but must never be created by the model.
        for n in ["safety", "sessions", "snapshots", "settings.json", "mcp.json", "mcp-auth", "mcp-home"] where !list.contains("\(code)/\(n)") {
            list.append("\(code)/\(n)")
        }
        return list
    }

    /// Credential and private stores in the user's home, plus the harness's secrets: never readable by the model.
    static func protectedRead() -> [String] {
        let h = canonical(realHome)
        let home = [".ssh", ".aws", ".gnupg", ".config/gh", ".config/gcloud", ".config/hub", ".azure", ".kube", ".docker",
                    ".netrc", ".npmrc", ".yarnrc", ".pypirc", ".gem/credentials", ".cargo/credentials", ".cargo/credentials.toml",
                    ".git-credentials", ".config/git/credentials", ".password-store", ".vault-token", ".terraform.d",
                    ".zsh_history", ".bash_history", ".python_history", ".node_repl_history", ".lesshst", ".oci", ".fly",
                    ".config/op", ".config/1Password", "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Messages",
                    "Library/Safari", "Library/Group Containers", "Library/Containers", "Library/Accounts",
                    "Library/Application Support/Google", "Library/Application Support/Firefox", "Library/Application Support/BraveSoftware",
                    "Library/Application Support/Microsoft Edge", "Library/Application Support/Arc", "Library/Application Support/com.apple.TCC",
                    "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB", "Library/Calendars",
                    "Library/Mobile Documents", "Library/HTTPStorages", "Library/Application Support/Claude",
                    "Library/Application Support/Code/User/globalStorage"].map { "\(h)/\($0)" }
        let code = canonical(CodePaths.data.path), r = canonical(CodePaths.root.path)
        return home + ["/Library/Keychains", "/private/var/db/SystemPolicyConfiguration",
                       "\(code)/safety", "\(code)/sessions", "\(code)/mcp-auth", "\(code)/mcp-home", "\(code)/settings.json",
                       // Keys and tokens: web search, Figma, and the MCP servers' env and headers.
                       "\(code)/websearch.json", "\(code)/figma-token", "\(code)/mcp.json",
                       "\(r)/data/settings.json", "\(r)/data/macos-home", "\(r)/data/tools/safeagents/home"]
    }

    /// Case-insensitive prefix test (APFS volumes are case-insensitive by default; being stricter is safe).
    static func within(_ path: String, _ base: String) -> Bool {
        let p = path.lowercased(), b = base.lowercased()
        return p == b || p.hasPrefix(b.hasSuffix("/") ? b : b + "/")
    }

    static func isProtected(_ path: String, write: Bool) -> Bool {
        let c = canonical(path)
        return (write ? protectedWrite() : protectedRead()).contains { within(c, $0) || within(path, $0) }
    }

    /// Files that run later outside any sandbox (the user's terminal, editor, git): changes to them are flagged.
    static func executionSensitive(_ rel: String) -> Bool {
        let name = (rel as NSString).lastPathComponent.lowercased()
        let lower = rel.lowercased()
        if lower.hasPrefix(".git/hooks/") || lower == ".git/config" || lower.hasPrefix(".husky/") || lower.hasPrefix(".vscode/")
            || lower.hasPrefix(".idea/") || lower.hasPrefix(".github/workflows/") || lower.hasPrefix(".asteral/") { return true }
        return [".envrc", ".env", "makefile", "package.json", ".npmrc", ".mcp.json", "pyproject.toml", "setup.py", "conftest.py",
                ".pre-commit-config.yaml", "justfile", "rakefile", "gemfile", "cargo.toml", "build.rs", "package.swift",
                ".zshrc", ".bashrc", ".profile", ".gitattributes", ".gitmodules", ".tool-versions", ".nvmrc", "asteral.md", "agents.md",
                "claude.md"].contains(name)
            || name.hasSuffix(".command") || name.hasSuffix(".plist") || name.hasSuffix(".workflow")
    }

    /// Free bytes on the volume holding `url`.
    static func freeBytes(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage { return n }
        return Int64(v?.volumeAvailableCapacity ?? 0)
    }

    /// Same volume (APFS clones only work within one volume).
    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        var sa = stat(), sb = stat()
        guard stat(a.path, &sa) == 0, stat(b.path, &sb) == 0 else { return false }
        return sa.st_dev == sb.st_dev
    }

    static func isAPFS(_ url: URL) -> Bool {
        var s = statfs()
        guard statfs(url.path, &s) == 0 else { return false }
        let name = withUnsafeBytes(of: s.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return name == "apfs"
    }

    /// Short stable id for a project path.
    static func projectKey(_ root: URL) -> String { KVHash.short(canonical(root.path)) }

    /// Empties the trash and old backups. Only the user calls this (Settings → Safety); the model has no tool for it.
    static func emptyTrash() {
        Journal.shared.log("user.empty_trash", [:])
        for d in [trash, backups] {
            for item in (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }

    static func size(of dir: URL) -> Int64 {
        var total: Int64 = 0
        let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: [])
        while let u = e?.nextObject() as? URL {
            total += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}

/// Append-only, hash-chained operation log. Every line is a JSON object with `seq`, `prev` (the previous line's hash)
/// and `hash` = SHA-256(prev + the line without `hash`), so a removed or edited line breaks the chain.
/// Files are opened O_APPEND|O_NOFOLLOW and marked user-append-only (UF_APPEND): even the app can only add lines
/// until the flag is cleared by hand (`chflags nouappnd`). The model's shell can't reach the folder at all.
final class Journal: @unchecked Sendable {
    static let shared = Journal()
    private let queue = DispatchQueue(label: "asteral.journal")
    private var fd: Int32 = -1
    private var day = ""
    private var prev = "genesis"
    private var seq = 0

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f
    }()

    /// Writes one entry synchronously (before the logged action proceeds). Never throws: a journal failure is
    /// reported on stderr and in the next entry, but must not take the app down.
    func log(_ kind: String, session: UUID? = nil, _ fields: [String: Any]) {
        queue.sync {
            let now = Date()
            let today = Self.dayFormat.string(from: now)
            if today != day || fd < 0 { open(today) }
            seq += 1
            var entry: [String: Any] = ["t": ISO8601DateFormatter().string(from: now), "seq": seq, "kind": kind, "prev": prev]
            if let session { entry["session"] = session.uuidString }
            // Floats become text so re-serializing a line for verification gives the same bytes.
            for (k, v) in fields { entry[k] = v is Double || v is Float ? "\(v)" : JSONSerialization.isValidJSONObject([k: v]) ? v : "\(v)" }
            guard let body = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
            let hash = Self.sha(Data(prev.utf8) + body)
            entry["hash"] = hash
            guard var line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
            line.append(0x0A)
            let ok = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == line.count
            if ok { prev = hash } else { FileHandle.standardError.write(Data("[asteral] journal write failed: \(errno)\n".utf8)) }
        }
    }

    private func open(_ today: String) {
        if fd >= 0 { close(fd) }
        day = today
        let path = SafetyStore.journalDir.appendingPathComponent("\(today).jsonl").path
        // Continue the chain from the last line of today's file (or the newest earlier file).
        if let last = Self.lastLine(path) ?? Self.newestEarlierLastLine(before: today),
           let obj = try? JSONSerialization.jsonObject(with: Data(last.utf8)) as? [String: Any] {
            prev = obj["hash"] as? String ?? prev
            seq = obj["seq"] as? Int ?? seq
        }
        fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd >= 0 {
            var st = stat()
            if fstat(fd, &st) == 0, st.st_flags & UInt32(UF_APPEND) == 0 { _ = fchflags(fd, st.st_flags | UInt32(UF_APPEND)) }
        }
    }

    private static func lastLine(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
        let text = String(decoding: data.suffix(65_536), as: UTF8.self)
        return text.split(separator: "\n").last.map(String.init)
    }

    private static func newestEarlierLastLine(before today: String) -> String? {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: SafetyStore.journalDir.path)) ?? [])
            .filter { $0.hasSuffix(".jsonl") && $0 < "\(today).jsonl" }.sorted()
        return files.last.flatMap { lastLine(SafetyStore.journalDir.appendingPathComponent($0).path) }
    }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Checks every journal file's chain. Returns the first broken place, or nil when intact.
    static func verify() -> String? {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: SafetyStore.journalDir.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
        var prev: String?
        for f in files {
            guard let text = try? String(contentsOf: SafetyStore.journalDir.appendingPathComponent(f), encoding: .utf8) else { return "\(f): unreadable" }
            for (i, line) in text.split(separator: "\n").enumerated() {
                guard var obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let hash = obj.removeValue(forKey: "hash") as? String, let p = obj["prev"] as? String else { return "\(f) line \(i + 1): unreadable" }
                if let prev, p != prev { return "\(f) line \(i + 1): chain broken (a line before it was removed or changed)" }
                guard let body = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]), sha(Data(p.utf8) + body) == hash else {
                    return "\(f) line \(i + 1): contents changed"
                }
                prev = hash
            }
        }
        return nil
    }
}
