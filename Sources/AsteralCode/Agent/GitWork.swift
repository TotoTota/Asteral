import Foundation

/// A session's own copy of the project: a git worktree on its own branch, so two sessions can't overwrite each other.
struct Worktree: Codable, Equatable {
    var path: String
    var branch: String
    /// The branch it started from, and where its work goes back to.
    var base: String
}

/// Git, only ever run because the user clicked: commit, push, a pull request, and worktrees.
/// - Reading runs in the harness's read-only sandbox (`Workspace.git`).
/// - Commits, merges and worktrees run in a sandbox that can write the repository but not its hooks or config, and
///   has no internet. The project's commit hooks run inside it too.
/// - Push and `gh` need the user's own sign-in, so they run outside it, from the main folder, and never through hooks
///   or a git config a chat could have written.
enum GitWork {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    struct File: Equatable, Identifiable {
        /// From the repository's top folder.
        let path: String
        let status: String
        var id: String { path }
    }

    struct State: Equatable {
        var top: String
        /// The main folder's top: the same, except in a worktree.
        var main: String
        var branch: String
        var files: [File]
        /// Commits that no remote has yet.
        var unpushed: Int
        var behind: Int
        var remote: String?
    }

    // MARK: Reading

    static func read(_ root: URL, _ args: [String]) -> String? {
        guard let o = Workspace.git(root, args, timeout: 20), o.status == 0 else { return nil }
        return o.text
    }
    private static func line(_ root: URL, _ args: [String]) -> String? {
        read(root, args)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func hasCommits(_ root: URL) -> Bool { line(root, ["rev-parse", "--verify", "-q", "HEAD"])?.isEmpty == false }

    static func state(_ root: URL) -> State? {
        guard let top = line(root, ["rev-parse", "--show-toplevel"]), !top.isEmpty else { return nil }
        let common = line(root, ["rev-parse", "--path-format=absolute", "--git-common-dir"]) ?? top + "/.git"
        let main = common.hasSuffix("/.git") ? String(common.dropLast(5)) : top
        // A repository without a commit has a branch too, just nothing on it.
        let branch = line(root, ["symbolic-ref", "--short", "-q", "HEAD"]) ?? ""
        var files: [File] = []
        let parts = (read(root, ["status", "--porcelain=v1", "-z", "--untracked-files=all"]) ?? "").components(separatedBy: "\0")
        var i = 0
        while i < parts.count {
            let p = parts[i]; i += 1
            guard p.count > 3 else { continue }
            let code = String(p.prefix(2))
            files.append(File(path: String(p.dropFirst(3)), status: code.trimmingCharacters(in: .whitespaces)))
            // A rename lists its old path next; it's committed with the new one.
            if code.hasPrefix("R") || code.hasPrefix("C"), i < parts.count { files.append(File(path: parts[i], status: "D")); i += 1 }
        }
        let remote = line(root, ["remote"])?.split(separator: "\n").map(String.init)
        return State(top: top, main: main, branch: branch, files: files,
                     unpushed: Int(line(root, ["rev-list", "--count", "HEAD", "--not", "--remotes"]) ?? "") ?? 0,
                     behind: Int(line(root, ["rev-list", "--count", "HEAD..@{upstream}"]) ?? "") ?? 0,
                     remote: remote.flatMap { $0.contains("origin") ? "origin" : $0.first })
    }

    /// Commits on a branch that `base` doesn't have.
    static func ahead(_ root: URL, _ branch: String, of base: String) -> Int {
        Int(line(root, ["rev-list", "--count", "refs/heads/\(branch)", "^refs/heads/\(base)"]) ?? "") ?? 0
    }

    static func diff(_ root: URL, files: [String]) -> String {
        read(root, ["--literal-pathspecs", "diff", "HEAD", "--no-ext-diff", "--no-textconv", "--"] + files) ?? ""
    }

    // MARK: Writing (sandboxed)

    @discardableResult
    private static func write(_ main: String, _ args: [String], timeout: TimeInterval = 120) throws -> String {
        guard Sandbox.available else { throw Sandbox.Unavailable() }
        let policy = Sandbox.Policy(workspace: URL(fileURLWithPath: main), strict: false, proxyPort: nil, proxyToken: nil)
        var env = Sandbox.environment(Shell.environment, policy: policy)
        env["GIT_TERMINAL_PROMPT"] = "0"; env["GIT_EDITOR"] = "true"; env["LC_ALL"] = "C"
        for k in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"] { env[k] = nil }
        let out = try Workspace.run(Sandbox.exe, ["-p", Sandbox.profile(policy), "/usr/bin/git", "-c", "core.fsmonitor=false", "-c", "core.pager=cat"] + args,
                                    cwd: URL(fileURLWithPath: main), env: env, timeout: timeout)
        guard out.status == 0 else { throw Failure(message: explain(out.text)) }
        return out.text
    }

    /// Names the folder and the repository outright, so a changed `.git` file in a worktree can't point git elsewhere.
    private static func place(_ s: State) throws -> [String] {
        guard s.top != s.main else { return ["-C", s.main] }
        let admin = URL(fileURLWithPath: s.main).appendingPathComponent(".git/worktrees")
        for n in (try? FileManager.default.contentsOfDirectory(atPath: admin.path)) ?? [] {
            let dir = admin.appendingPathComponent(n)
            let points = (try? String(contentsOf: dir.appendingPathComponent("gitdir"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let points, SafetyStore.canonical((points as NSString).deletingLastPathComponent) == SafetyStore.canonical(s.top) {
                return ["--git-dir=\(dir.path)", "--work-tree=\(s.top)"]
            }
        }
        throw Failure(message: "This session's copy isn't connected to the project any more.")
    }

    /// Commits just these files, whatever else is staged. Returns the commit's short id.
    static func commit(_ s: State, files: [String], message: String) throws -> String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure(message: "Write a message first.") }
        guard !files.isEmpty else { throw Failure(message: "Choose at least one file.") }
        let at = try place(s)
        // `add` refuses a path that is gone from both the disk and the index (a deletion or rename that is already
        // staged); `commit --only` records deletions by itself.
        let present = files.filter { (try? FileManager.default.attributesOfItem(atPath: s.top + "/" + $0)) != nil }
        if !present.isEmpty { try write(s.main, at + ["--literal-pathspecs", "add", "-A", "--"] + present) }
        try write(s.main, at + ["--literal-pathspecs", "commit", "-m", text, "--only", "--"] + files, timeout: 600)
        return line(URL(fileURLWithPath: s.top), ["rev-parse", "--short", "HEAD"]) ?? ""
    }

    // MARK: Worktrees

    static func slug(_ name: String) -> String {
        let s = String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).split(separator: "-").joined(separator: "-")
        return s.isEmpty ? "session" : String(s.prefix(32)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func addWorktree(project: URL, name: String) throws -> Worktree {
        guard let s = state(project) else { throw Failure(message: "This folder isn't a git repository, so a session can't get its own copy.") }
        guard hasCommits(project) else { throw Failure(message: "Make a first commit, then a session can get its own copy.") }
        guard !s.branch.isEmpty else { throw Failure(message: "The project isn't on a branch right now.") }
        guard s.top == s.main else { throw Failure(message: "This folder is already a separate copy.") }
        let folder = URL(fileURLWithPath: s.main).appendingPathComponent(".asteral/worktrees")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Out of the project's own git status.
        let ignore = folder.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) { try "*\n".write(to: ignore, atomically: true, encoding: .utf8) }
        let base = slug(name)
        var id = base, n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(id).path) || line(project, ["rev-parse", "--verify", "-q", "refs/heads/asteral/\(id)"])?.isEmpty == false {
            id = "\(base)-\(n)"; n += 1
        }
        let path = folder.appendingPathComponent(id).path
        try write(s.main, ["-C", s.main, "-c", "core.hooksPath=/dev/null", "worktree", "add", "--no-track", "-b", "asteral/\(id)", path, "HEAD"], timeout: 300)
        // The project may be a folder inside the repository: the session works in the same folder of its copy.
        let sub = SafetyStore.canonical(project.path).dropFirst(SafetyStore.canonical(s.main).count)
        return Worktree(path: path + sub, branch: "asteral/\(id)", base: s.branch)
    }

    /// What deleting a session's copy would lose: files not committed, and commits its project doesn't have.
    static func leftovers(_ w: Worktree) -> (files: Int, commits: Int) {
        let root = URL(fileURLWithPath: w.path)
        guard let s = state(root) else { return (0, 0) }
        return (s.files.count, ahead(root, w.branch, of: w.base))
    }

    /// Takes the copy away. Git refuses while files aren't committed, unless `force`; the branch stays while it holds
    /// commits its project doesn't have.
    static func removeWorktree(_ w: Worktree, project: URL, force: Bool = false) throws {
        guard let s = state(project) else { return }
        let top = state(URL(fileURLWithPath: w.path))?.top ?? w.path
        guard SafetyStore.canonical(top).hasPrefix(SafetyStore.canonical(s.main) + "/.asteral/worktrees/") else { throw Failure(message: "That isn't a session's copy.") }
        // The sandbox's own home and caches in it aren't work.
        try write(s.main, ["-C", s.main, "worktree", "remove"] + (force ? ["--force"] : []) + [top])
        _ = try? write(s.main, ["-C", s.main, "branch", "-d", w.branch])
    }

    /// Brings a copy's commits into the project's branch. Nothing changes when they don't fit together.
    static func merge(_ w: Worktree, project: URL) throws {
        guard let s = state(project) else { throw Failure(message: "The project isn't a git repository any more.") }
        guard s.branch == w.base else { throw Failure(message: "The project is on “\(s.branch)” now; this session started from “\(w.base)”. Switch back to it first.") }
        do {
            try write(s.main, ["-C", s.main, "-c", "core.hooksPath=/dev/null", "merge", "--no-edit", w.branch], timeout: 300)
        } catch {
            // Only undo a merge this started (one that stopped before it began has nothing to undo).
            if FileManager.default.fileExists(atPath: s.main + "/.git/MERGE_HEAD") {
                _ = try? write(s.main, ["-C", s.main, "merge", "--abort"])
                throw Failure(message: "The same lines changed in both places, so nothing was brought over. Ask Nova here to merge “\(w.base)” into its work, then try again.")
            }
            throw error
        }
    }

    // MARK: Push and pull requests (the user's own sign-in)

    private static func outside(_ exe: String, _ args: [String], in main: String, timeout: TimeInterval) throws -> Workspace.Output {
        var env = Shell.environment
        env["HOME"] = SafetyStore.realHome
        env["GIT_TERMINAL_PROMPT"] = "0"; env["GH_PROMPT_DISABLED"] = "1"; env["GH_NO_UPDATE_NOTIFIER"] = "1"; env["NO_COLOR"] = "1"; env["LC_ALL"] = "C"
        if env["GIT_SSH_COMMAND"] == nil { env["GIT_SSH_COMMAND"] = "ssh -oBatchMode=yes" }
        return try Workspace.run(exe, args, cwd: URL(fileURLWithPath: main), env: env, timeout: timeout)
    }

    /// A repository made while a chat worked has a config the chat could have written, and pushing would run it.
    static func trusted(_ s: State, since: Date) -> Bool {
        let made = (try? FileManager.default.attributesOfItem(atPath: s.main + "/.git"))?[.creationDate] as? Date
        return made.map { $0 < since } ?? false
    }

    /// Returns a note when the project's own push checks were left out.
    @discardableResult
    static func push(_ s: State, since: Date) throws -> String? {
        guard let remote = s.remote else { throw Failure(message: "This repository has no remote to push to.") }
        guard !s.branch.isEmpty else { throw Failure(message: "The project isn't on a branch right now.") }
        guard trusted(s, since: since) else { throw Failure(message: "This repository was created during this session. Push it the first time from your own terminal.") }
        // Hooks kept in the project's files can be edited by a chat; `.git/hooks` can't.
        let hooks = line(URL(fileURLWithPath: s.main), ["config", "--get", "core.hooksPath"]) ?? ""
        let own = !hooks.isEmpty && !hooks.hasPrefix("/") && !hooks.hasPrefix("~")
        let out = try outside("/usr/bin/git", ["-C", s.main, "-c", "core.fsmonitor=false"] + (own ? ["-c", "core.hooksPath=/dev/null"] : [])
                              + ["push", "-u", remote, "refs/heads/\(s.branch):refs/heads/\(s.branch)"], in: s.main, timeout: 300)
        guard out.status == 0 else { throw Failure(message: explain(out.text)) }
        return own ? "Pushed. The project's own push checks (\(hooks)) don't run from here." : nil
    }

    struct PullRequest: Equatable {
        var number: Int
        var url: String
        var state: String
        var passed = 0, failed = 0, running = 0
        var checks: String {
            if failed > 0 { return "\(failed) check\(failed == 1 ? "" : "s") failed" }
            if running > 0 { return "\(running) check\(running == 1 ? "" : "s") running" }
            return passed > 0 ? "Checks passed" : ""
        }
    }

    /// Tests use a stand-in.
    nonisolated(unsafe) static var ghPath: String?
    static var gh: String? { ghPath ?? ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// GitHub's own tool is installed, signed in, and knows this repository.
    static func ghReady(_ s: State, since: Date) -> Bool {
        guard let gh, s.remote != nil, trusted(s, since: since) else { return false }
        return (try? outside(gh, ["repo", "view", "--json", "name"], in: s.main, timeout: 15))?.status == 0
    }

    static func pullRequest(_ s: State) -> PullRequest? {
        guard let gh, let o = try? outside(gh, ["pr", "view", s.branch, "--json", "number,url,state,statusCheckRollup"], in: s.main, timeout: 20), o.status == 0 else { return nil }
        return parse(o.text)
    }

    static func parse(_ json: String) -> PullRequest? {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any], let n = d["number"] as? Int,
              let u = d["url"] as? String, u.hasPrefix("https://") else { return nil }
        var p = PullRequest(number: n, url: u, state: d["state"] as? String ?? "OPEN")
        for c in d["statusCheckRollup"] as? [[String: Any]] ?? [] {
            // Check runs have a conclusion once they're done; commit statuses have a state.
            switch (c["conclusion"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? c["state"] as? String ?? "" {
            case "SUCCESS", "NEUTRAL", "SKIPPED": p.passed += 1
            case "FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE": p.failed += 1
            default: p.running += 1
            }
        }
        return p
    }

    static func openPullRequest(_ s: State, title: String, body: String, base: String?) throws -> String {
        guard let gh else { throw Failure(message: "GitHub's command-line tool (gh) isn't installed.") }
        let o = try outside(gh, ["pr", "create", "--head", s.branch, "--title", title, "--body", body] + (base.map { ["--base", $0] } ?? []), in: s.main, timeout: 60)
        guard o.status == 0 else { throw Failure(message: explain(o.text)) }
        return o.text.split(whereSeparator: \.isWhitespace).map(String.init).last { $0.hasPrefix("https://") } ?? ""
    }

    // MARK: Messages

    /// Git's message without its hints, and in plain words for the usual cases.
    static func explain(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("user.name") || t.contains("who you are") { return "Git doesn't know your name and email yet. Set them once in a terminal: git config --global user.name and user.email." }
        if t.contains("gpg failed to sign") || t.contains("failed to sign") { return "Your commits are signed, and the key can't be used from here. Commit this one from your terminal." }
        if t.contains("non-fast-forward") || t.contains("fetch first") { return "The remote has newer commits. Pull them first, then push." }
        if t.contains("permission denied (publickey)") || t.contains("could not read username") || t.contains("authentication failed") { return "Git couldn't sign in to the remote. Push once from your terminal so it remembers you." }
        if t.contains("contains modified or untracked files") { return "The copy still has files that aren't committed." }
        if t.contains("would be overwritten by merge") { return "The project has changes of its own in the same files. Commit or undo those first." }
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("hint:") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return lines.suffix(6).joined(separator: "\n").replacingOccurrences(of: "fatal: ", with: "").replacingOccurrences(of: "error: ", with: "")
    }
}
