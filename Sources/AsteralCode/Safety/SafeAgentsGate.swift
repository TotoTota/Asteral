import Darwin
import Foundation

/// Hugging Face SafeAgents as a proxy between the agent and Asteral's model endpoint, in block mode with Asteral's
/// rule pack (`scripts/safeagents/asteral_rules.py`). It inspects every tool call the model emits **before** the
/// harness sees it and replaces blocked calls with a notice. It is a pre-execution filter, not a sandbox: it only
/// judges calls its scanner flags, and the sandbox, approval gate and checkpoints still apply.
///
/// One proxy per project (the rules need the project folder). Everything it writes stays in the Asteral folder:
/// HOME, temp and caches in `data/tools/safeagents`, its call journal in `data/code/safety/safeagents`.
/// **Fail closed:** when it's enabled and can't start or stops answering, the agent doesn't run.
@MainActor
final class SafeAgentsGate {
    static let shared = SafeAgentsGate()

    static var folder: URL { CodePaths.root.appendingPathComponent("data/tools/safeagents", isDirectory: true) }
    static var executable: URL { folder.appendingPathComponent("bin/safeagents") }
    /// Asteral's rules: the folder's copy, else the one inside Asteral Code.app (a copy of just the apps).
    static var plugin: URL {
        let local = CodePaths.root.appendingPathComponent("scripts/safeagents/asteral_rules.py")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return Bundle.main.url(forResource: "asteral_rules", withExtension: "py") ?? local
    }
    static var installer: URL? {
        let local = CodePaths.root.appendingPathComponent("scripts/install-safeagents.sh")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return Bundle.main.url(forResource: "install-safeagents", withExtension: "sh")
    }

    /// Runs the installer (pinned uv and SafeAgents, all inside the Asteral folder); `progress` gets its "== " lines.
    static func install(progress: @escaping @MainActor (String) -> Void) async throws {
        guard let script = installer else { throw Failure(message: "The SafeAgents installer is missing.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [script.path]
        p.currentDirectoryURL = CodePaths.root
        var env = ProcessInfo.processInfo.environment
        env["ASTERAL_ROOT"] = CodePaths.root.path
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let collector = OutputCollector()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            collector.append(d)
            for line in String(decoding: d, as: UTF8.self).split(separator: "\n") where line.hasPrefix("== ") {
                let text = String(line.dropFirst(3))
                Task { @MainActor in progress(text) }
            }
        }
        try p.run()
        while p.isRunning { try await Task.sleep(nanoseconds: 300_000_000) }
        pipe.fileHandleForReading.readabilityHandler = nil
        Journal.shared.log("safeagents.install", ["status": Int(p.terminationStatus)])
        guard p.terminationStatus == 0 else { throw Failure(message: "The install stopped: " + String(collector.text.suffix(500))) }
    }
    static var installed: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }
    static var commit: String { (try? String(contentsOf: folder.appendingPathComponent("COMMIT"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    private var proxies: [String: (process: Process, port: UInt16)] = [:]
    private(set) var lastError: String?

    private var starting: [String: Task<URL, Error>] = [:]

    /// The base URL the agent should call for this project, starting the proxy if needed. Two chats that start at the
    /// same time share one start (the second used to stop the first one's proxy).
    func base(for project: URL, upstream: URL, blockSeverity: String) async throws -> URL {
        let key = SafetyStore.canonical(project.path)
        if let t = starting[key] { return try await t.value }
        let t = Task { try await self.start(for: project, upstream: upstream, blockSeverity: blockSeverity) }
        starting[key] = t
        defer { starting[key] = nil }
        return try await t.value
    }

    private func start(for project: URL, upstream: URL, blockSeverity: String) async throws -> URL {
        let key = SafetyStore.canonical(project.path)
        if let p = proxies[key], p.process.isRunning, await Self.healthy(port: p.port) {
            return URL(string: "http://127.0.0.1:\(p.port)")!
        }
        proxies[key]?.process.terminate()
        proxies[key] = nil
        guard Self.installed else {
            throw Failure(message: "SafeAgents is turned on but not installed (run scripts/install-safeagents.sh), so the agent won't start. You can turn it off in Settings → Safety.")
        }
        guard FileManager.default.fileExists(atPath: Self.plugin.path) else { throw Failure(message: "Asteral's SafeAgents rules are missing (\(Self.plugin.path)).") }
        let port = try Self.freePort()
        let p = Process()
        p.executableURL = Self.executable
        let root = upstream.absoluteString.hasSuffix("/") ? String(upstream.absoluteString.dropLast()) : upstream.absoluteString
        p.arguments = [root, "127.0.0.1:\(port)", "--plugin", "\(Self.plugin.path):checks", "--block-severity", blockSeverity,
                       "--journal", SafetyStore.safeAgents.appendingPathComponent("calls.jsonl").path]
        let f = Self.folder
        for d in ["home", "tmp", "cache"] { try? FileManager.default.createDirectory(at: f.appendingPathComponent(d), withIntermediateDirectories: true) }
        p.environment = [
            "HOME": f.appendingPathComponent("home").path, "TMPDIR": f.appendingPathComponent("tmp").path + "/",
            "XDG_CACHE_HOME": f.appendingPathComponent("cache").path, "XDG_CONFIG_HOME": f.appendingPathComponent("home/.config").path,
            "XDG_DATA_HOME": f.appendingPathComponent("home/.local/share").path, "PYTHONDONTWRITEBYTECODE": "1",
            "HF_HUB_OFFLINE": "1", "HF_HOME": f.appendingPathComponent("cache/hf").path, "PATH": "/usr/bin:/bin",
            "ASTERAL_SA_ROOTS": key, "ASTERAL_SA_HOME": SafetyStore.realHome, "NO_COLOR": "1",
        ]
        let log = SafetyStore.safeAgents.appendingPathComponent("proxy-\(SafetyStore.projectKey(project)).log")
        if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); p.standardOutput = h; p.standardError = h }
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { throw Failure(message: "SafeAgents didn't start: \(error.localizedDescription)") }
        proxies[key] = (p, port)
        for _ in 0..<60 {
            if !p.isRunning { break }
            if await Self.healthy(port: port) {
                Journal.shared.log("safeagents.start", ["project": key, "port": Int(port), "commit": Self.commit, "block": blockSeverity])
                lastError = nil
                return URL(string: "http://127.0.0.1:\(port)")!
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        p.terminate()
        proxies[key] = nil
        lastError = "SafeAgents didn't come up (see \(log.lastPathComponent) in data/code/safety/safeagents)."
        throw Failure(message: lastError! + " The agent won't run without it while it's turned on.")
    }

    func stopAll() {
        for (_, p) in proxies where p.process.isRunning { p.process.terminate() }
        proxies.removeAll()
    }

    var runningCount: Int { proxies.values.filter { $0.process.isRunning }.count }

    /// Any HTTP answer means the proxy is up (a 502 only means the engine is off, which the agent reports itself).
    private static func healthy(port: UInt16) async -> Bool {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!, timeoutInterval: 2)
        r.httpMethod = "GET"
        guard let (_, resp) = try? await Net.session.data(for: r) else { return false }
        return resp is HTTPURLResponse
    }

    private static func freePort() throws -> UInt16 {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { throw Failure(message: "No socket for SafeAgents.") }
        defer { close(s) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) == 0 && getsockname(s, $0, &len) == 0 }
        }
        guard ok else { throw Failure(message: "No free port for SafeAgents.") }
        return UInt16(bigEndian: addr.sin_port)
    }
}
