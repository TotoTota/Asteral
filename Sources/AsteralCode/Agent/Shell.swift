import Foundation

/// Runs the agent's shell commands in zsh with a working directory that persists between calls.
final class Shell: @unchecked Sendable {
    private(set) var cwd: URL
    private let lock = NSLock()
    private var current: Process?

    /// The sandbox every command runs in. Commands never run without one, except a run the user approved
    /// once (`unsandboxed: true`); when the sandbox is missing nothing runs (fail closed).
    var policy: Sandbox.Policy?

    init(cwd: URL) { self.cwd = cwd }

    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        // A login shell's PATH (Homebrew, nvm, pyenv…) without its interactive output.
        if let out = try? Workspace.run("/bin/zsh", ["-lc", "printf %s \"$PATH\""], timeout: 8), out.status == 0, !out.text.isEmpty {
            env["PATH"] = out.text
        }
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        env["CLICOLOR"] = "0"
        env["PAGER"] = "cat"
        env["GIT_PAGER"] = "cat"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["ASTERAL_CODE"] = "1"
        return env
    }()

    /// Extra variables for every command (the benchmark keeps HOME, caches and temp files in its own folder).
    nonisolated(unsafe) static var overrides: [String: String] = [:]
    static var effectiveEnvironment: [String: String] { environment.merging(overrides) { $1 } }

    struct Result { let exitCode: Int32; let output: String; let timedOut: Bool }

    func run(_ command: String, timeout: TimeInterval, unsandboxed: Bool = false) async -> Result {
        let marker = "__ASTERAL_PWD__"
        let script = """
        cd \(Self.quote(cwd.path)) 2>/dev/null
        \(command)
        __asteral_rc=$?
        printf '\\n\(marker)%s' "$PWD"
        exit $__asteral_rc
        """
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let p = Process()
                if unsandboxed {
                    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                    p.arguments = ["-c", script]
                    p.environment = Self.effectiveEnvironment
                } else {
                    guard let policy, let cmd = try? Sandbox.command(script, policy: policy) else {
                        continuation.resume(returning: Result(exitCode: 126, output: policy == nil
                            ? "Asteral has no sandbox for this command, so it didn't run (fail closed)."
                            : Sandbox.Unavailable().errorDescription ?? "", timedOut: false))
                        return
                    }
                    p.executableURL = URL(fileURLWithPath: cmd.0)
                    p.arguments = cmd.1
                    p.environment = Sandbox.environment(Self.effectiveEnvironment, policy: policy)
                }
                p.currentDirectoryURL = cwd
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                p.standardInput = FileHandle.nullDevice
                let collector = OutputCollector()
                collector.read(pipe)
                do { try p.run() } catch {
                    continuation.resume(returning: Result(exitCode: 127, output: error.localizedDescription, timedOut: false))
                    return
                }
                lock.lock(); current = p; lock.unlock()
                let deadline = Date().addingTimeInterval(timeout)
                while p.isRunning && Date() < deadline { usleep(25_000) }
                let timedOut = p.isRunning
                if timedOut {
                    // The whole group: npm, compilers and test runners the command started end with it.
                    Workspace.stopTree(p, SIGINT); usleep(500_000)
                    Workspace.stopTree(p, SIGTERM); usleep(300_000)
                    Workspace.stopTree(p, SIGKILL)
                }
                while p.isRunning { usleep(10_000) }
                collector.settle()
                lock.lock(); current = nil; lock.unlock()
                var text = collector.text
                if let r = text.range(of: marker, options: .backwards) {
                    let dir = String(text[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !dir.isEmpty { cwd = URL(fileURLWithPath: dir) }
                    text = String(text[..<r.lowerBound])
                    if text.hasSuffix("\n") { text.removeLast() }
                }
                continuation.resume(returning: Result(exitCode: timedOut ? 124 : p.terminationStatus, output: text, timedOut: timedOut))
            }
        }
    }

    func cancel() {
        lock.lock(); let p = current; lock.unlock()
        guard let p else { return }
        Workspace.stopTree(p, SIGINT)
        // Something that ignores ⌃C still stops.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            guard p.isRunning else { return }
            Workspace.stopTree(p, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { Workspace.stopTree(p, SIGKILL) } }
        }
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// Finds the commands that prove a project still builds, and runs them.
enum Verifier {
    struct Check { let name: String; let command: String }

    static func detect(in root: URL) -> [Check] {
        let fm = FileManager.default
        func has(_ f: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(f).path) }
        if has(".asteral/verify.sh") { return [Check(name: "Project checks", command: "sh .asteral/verify.sh")] }
        var checks: [Check] = []
        if has("Package.swift") { checks.append(Check(name: "Swift build", command: "swift build 2>&1 | grep -v '^\\[' | tail -80; exit ${pipestatus[1]}")) }
        if has("package.json"), let data = fm.contents(atPath: root.appendingPathComponent("package.json").path),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let scripts = json["scripts"] as? [String: Any] ?? [:]
            let runner = has("pnpm-lock.yaml") ? "pnpm" : has("yarn.lock") ? "yarn" : has("bun.lockb") ? "bun" : "npm"
            for name in ["typecheck", "type-check", "lint", "build"] where scripts[name] != nil {
                checks.append(Check(name: name, command: "\(runner) run \(name)"))
                if name == "typecheck" || name == "type-check" { break }
            }
            if checks.isEmpty, has("tsconfig.json") { checks.append(Check(name: "TypeScript", command: "npx --no-install tsc --noEmit")) }
        }
        if has("Cargo.toml") { checks.append(Check(name: "Cargo check", command: "cargo check --quiet")) }
        if has("go.mod") { checks.append(Check(name: "Go vet", command: "go build ./... && go vet ./...")) }
        if has("pyproject.toml") || has("requirements.txt") || has("setup.py") {
            checks.append(Check(name: "Python compile", command: "python3 -m compileall -q -x '(\\.venv|venv|node_modules)' ."))
            checks.append(Check(name: "Ruff", command: "command -v ruff >/dev/null && ruff check . || true"))
        }
        if checks.isEmpty, has("Makefile"),
           let make = try? String(contentsOf: root.appendingPathComponent("Makefile"), encoding: .utf8) {
            for target in ["check", "lint", "test"] where make.contains("\n\(target):") || make.hasPrefix("\(target):") {
                checks.append(Check(name: "make \(target)", command: "make \(target)"))
                break
            }
        }
        return checks
    }

    /// The project's test command: `.asteral/test.sh`, the package's test script, or the language's standard runner.
    static func detectTests(in root: URL) -> Check? {
        let fm = FileManager.default
        func has(_ p: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(p).path) }
        func any(_ dir: String, _ test: (String) -> Bool) -> Bool {
            ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(dir).path)) ?? []).contains(where: test)
        }
        if has(".asteral/test.sh") { return Check(name: "Tests", command: "sh .asteral/test.sh") }
        if has("package.json"), let data = fm.contents(atPath: root.appendingPathComponent("package.json").path),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let script = (json["scripts"] as? [String: Any])?["test"] as? String,
           !script.contains("no test specified") {
            let runner = has("pnpm-lock.yaml") ? "pnpm" : has("yarn.lock") ? "yarn" : has("bun.lockb") ? "bun" : "npm"
            return Check(name: "Tests", command: "\(runner) test --silent 2>&1")
        }
        if has("Cargo.toml") { return Check(name: "Tests", command: "cargo test --quiet 2>&1") }
        if has("go.mod") { return Check(name: "Tests", command: "go test ./... 2>&1") }
        if has("Package.swift"), has("Tests") { return Check(name: "Tests", command: "swift test 2>&1 | grep -v '^\\[' | tail -60; exit ${pipestatus[1]}") }
        let pyTest: (String) -> Bool = { $0.hasPrefix("test_") && $0.hasSuffix(".py") || $0.hasSuffix("_test.py") }
        if has("tests") && any("tests", pyTest) || has("test") && any("test", pyTest) || any(".", pyTest) {
            let dir = has("tests") && any("tests", pyTest) ? "tests" : has("test") && any("test", pyTest) ? "test" : "."
            return Check(name: "Tests", command: "if python3 -c 'import pytest' 2>/dev/null; then python3 -m pytest -q -x 2>&1; else python3 -m unittest discover -s \(dir) -t . 2>&1; fi")
        }
        return nil
    }
}
