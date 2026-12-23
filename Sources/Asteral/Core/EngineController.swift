import Darwin
import AsteralBrand
import Foundation

/// Installs, starts, watches and stops the inference engine process.
final class EngineController {
    enum Phase: Equatable {
        case stopped
        case starting(String)
        case ready
        case failed(String)
    }

    private var process: Process?
    private let logLock = NSLock()
    private var logLines: [String] = []
    private var logFile: FileHandle?
    private var stopping = false

    var onPhase: ((Phase) -> Void)?
    var onLog: (() -> Void)?

    var recentLog: [String] {
        logLock.lock(); defer { logLock.unlock() }
        return logLines
    }

    var isRunning: Bool { process?.isRunning == true }

    /// The engine's memory footprint (what Activity Monitor shows), for the dashboard.
    var memoryFootprint: Int64? {
        guard let pid = process?.processIdentifier, process?.isRunning == true else { return nil }
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return ok == 0 ? Int64(info.ri_phys_footprint) : nil
    }

    // MARK: Installation

    static func installDir(_ kind: EngineKind) -> URL {
        Paths.engines.appendingPathComponent(kind == .splash ? SplashEngine.folder : Catalog.llama.folder)
    }

    static func llamaServer() -> URL? {
        let url = installDir(.llama).appendingPathComponent("llama-server")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    static func isInstalled(_ kind: EngineKind) -> Bool {
        if kind == .splash { return SplashEngine.binary() != nil }
        // A locally built engine comes with its memory measurer; the build script makes both.
        if Catalog.llama.buildScript != nil, EngineMeasure.tool() == nil { return false }
        return llamaServer() != nil
    }

    static func install(_ kind: EngineKind, progress: @escaping (Downloader.Progress) -> Void) async throws {
        if kind == .splash { try await buildLocally(SplashEngine.buildScript); return }
        let build = Catalog.llama
        if let script = build.buildScript {
            try await buildLocally(script)
            guard isInstalled(kind) else {
                throw NSError(domain: "Asteral", code: 2, userInfo: [NSLocalizedDescriptionKey: "The build finished but llama-server isn't there."])
            }
            return
        }
        let archive = Paths.engines.appendingPathComponent(build.url.lastPathComponent)
        try await Downloader().fetch(build.url, to: archive, expectedSize: nil, sha256: build.sha256, progress: progress)
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.path, "-C", Paths.engines.path]
        try tar.run()
        tar.waitUntilExit()
        try? FileManager.default.removeItem(at: archive)
        guard tar.terminationStatus == 0, isInstalled(kind) else {
            throw NSError(domain: "Asteral", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not unpack \(kind.title)."])
        }
    }

    /// Engines that aren't released yet (Inkling's llama.cpp build) are compiled into the Asteral folder by their
    /// script: the folder's own copy, else the one inside Asteral.app, so a copy of just the apps still works.
    /// Needs the Xcode Command Line Tools; takes several minutes. Output goes to data/logs/engine-build.log.
    static func buildLocally(_ script: String) async throws {
        let name = (script as NSString).lastPathComponent
        let local = Paths.root.appendingPathComponent(script)
        let bundled = Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: "sh")
        guard let url = FileManager.default.fileExists(atPath: local.path) ? local : bundled else {
            throw NSError(domain: "Asteral", code: 3, userInfo: [NSLocalizedDescriptionKey: "The engine's build script (\(name)) is missing."])
        }
        let logs = Paths.root.appendingPathComponent("data/logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appendingPathComponent("engine-build.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [url.path]
        p.currentDirectoryURL = Paths.root
        var env = ProcessInfo.processInfo.environment
        env["ASTERAL_ROOT"] = Paths.root.path
        p.environment = env
        let h = try FileHandle(forWritingTo: log)
        p.standardOutput = h
        p.standardError = h
        try p.run()
        while p.isRunning { try await Task.sleep(nanoseconds: 500_000_000) }
        try? h.close()
        guard p.terminationStatus == 0 else {
            let tail = (try? String(contentsOf: log, encoding: .utf8)).map { String($0.suffix(500)) } ?? ""
            throw NSError(domain: "Asteral", code: 4, userInfo: [NSLocalizedDescriptionKey: "Building the engine failed (data/logs/engine-build.log): \(tail)"])
        }
    }

    // MARK: Launch

    struct LaunchOptions {
        var kind: EngineKind
        var port: Int
        var context: Int
        var memoryCeilingGB: Double
        var effort: Effort
        var vision: Bool
        var keepWarm: Bool
        /// KV cache on disk: the folder (keyed by engine, version, KV format and model) and its cap.
        var kvFolder: URL? = nil
        var kvCapGB: Double = 16
        /// llama.cpp batch size from the memory plan (nil = llama.cpp's default).
        var ubatch: Int? = nil
        /// Streaming: layers whose MoE experts (`--n-cpu-moe`) or dense FFN weights (`--n-cpu-ffn`) stay in the
        /// memory-mapped file and run on the CPU.
        var streamedLayers = 0
        /// Speculative decoding with the model's draft, when Settings has it on (off when it alone doesn't fit).
        var draft = true
        /// Splash's KV format from the memory plan (nil = the model's usual one).
        var kvFormat: String? = nil
    }

    static func arguments(_ o: LaunchOptions) -> (URL, [String], [String: String])? {
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        // Keep everything the engine writes (runtime, prefix cache, crash logs, HF cache) inside the Asteral folder.
        env["HOME"] = Paths.engineHome.path
        env["HF_HOME"] = Paths.engineHome.appendingPathComponent("hf").path
        env["TMPDIR"] = Paths.temp.path + "/"
        if o.kind == .splash {
            guard let exe = SplashEngine.binary() else { return nil }
            // Splash's data, weight cache and Hugging Face cache stay in the Asteral folder too.
            let home = Paths.engineHome.appendingPathComponent("splash")
            env["SPLASH_DATA_DIR"] = home.appendingPathComponent("data").path
            env["SPLASH_WEIGHT_CACHE"] = home.appendingPathComponent("weights").path
            env["HF_HUB_CACHE"] = Paths.engineHome.appendingPathComponent("hf/hub").path
            env["PIP_CACHE_DIR"] = home.appendingPathComponent("pip").path
            env["PYTHONUSERBASE"] = home.appendingPathComponent("python").path
            env["PYTHONDONTWRITEBYTECODE"] = "1"
            return (exe, splashArguments(o), env)
        }
        guard let exe = llamaServer() else { return nil }
        return (exe, llamaArguments(o), env)
    }

    /// splash serve's flags (docs/server.md, 1.9.1): the local GGUF (its first part; the n-gram table is linked as the
    /// last part) or the copy made for Splash, the memory budget and context, the model's KV format, the reasoning effort and the persistent prompt cache.
    static func splashArguments(_ o: LaunchOptions) -> [String] {
        let model = Catalog.model
        let gib = Int((o.memoryCeilingGB * 1024).rounded(.down))
        var args = [
            "serve", "--model", "asteral/\(Catalog.servedName)", "--model-dir", (model.splash?.converted).map(Paths.modelFile)?.path ?? Paths.targetFile.path,
            "--host", "127.0.0.1", "--port", "\(o.port)",
            "--max-memory", "\(gib)M",
            "--kv-format", o.kvFormat ?? model.splash?.kvFormat ?? "int8",
            "--default-reasoning-effort", model.templateEffort(o.effort.templateLevel.rawValue),
            "--idle-release", o.keepWarm ? "off" : "15m",
            "--max-concurrent-requests", "1",
            "--no-webui",
        ]
        if o.context > 0 { args += ["--max-context", "\(o.context / 1024)K"] }
        if o.vision { args += ["--mmproj", Paths.projectorFile.path] }
        // Always: Splash can't run without a draft and would otherwise look for the family's default one.
        if let splash = model.splash { args += ["--draft-model", splash.draftURL.path] }
        if let kv = o.kvFolder {
            args += ["--persistent-cache", "--cache-dir", kv.path, "--max-cache-disk", "\(Int(o.kvCapGB))G"]
        }
        return args
    }

    /// llama-server's flags for the chosen model (separate so the self-test can check them without the binary).
    static func llamaArguments(_ o: LaunchOptions) -> [String] {
        let model = Catalog.model
        var args = [
            "-m", Paths.targetFile.path,
            "--host", "127.0.0.1", "--port", "\(o.port)",
            "-c", "\(o.context)", "-np", "1",
            "-ngl", "999", "-fa", model.llamaFlashAttention,
        ] + model.llamaKVArgs + [
            "--jinja", "--alias", Catalog.servedName,
            "--reasoning-format", "deepseek",
            "--cache-reuse", "256", "--ctx-checkpoints", "4",
        ] + model.llamaSampling + [
            "--chat-template-kwargs", #"{"\#(model.effortKwarg)":"\#(model.templateEffort(o.effort.templateLevel.rawValue))"}"#,
            "--no-webui",
        ]
        args += model.llamaExtraArgs
        // Speculative decoding: the draft on the GPU, its KV at q8_0 like the target's; its type comes from the file.
        if o.draft, let draft = Catalog.activeLlamaDraft, model.llamaDraft != nil {
            args += ["-md", Paths.llamaDraftFile(draft).path, "-ngld", "99", "-ctkd", "q8_0", "-ctvd", "q8_0"]
            args += model.llamaDraftArgs
        }
        // Looped Qwen 4: the loop file next to the model and the passes through its core layers.
        if let loop = model.llamaLoop {
            args += ["--loop-file", Paths.modelFile(loop).path, "--loop", "\(model.loopPasses)"]
        }
        if let ub = o.ubatch { args += ["-ub", "\(ub)"] }
        if o.streamedLayers > 0 { args += [model.streamFlag, "\(o.streamedLayers)"] }
        if o.vision { args += ["--mmproj", Paths.projectorFile.path] }
        // Slot save and restore into the Asteral folder (the gateway decides when).
        if let kv = o.kvFolder { args += ["--slot-save-path", kv.path + "/"] }
        return args
    }

    func start(_ options: LaunchOptions) {
        guard process == nil else { return }
        guard let (exe, args, env) = Self.arguments(options) else {
            onPhase?(.failed("\(options.kind.title) is not installed."))
            return
        }
        Self.killOrphan()
        stopping = false
        logLock.lock(); logLines.removeAll(); logLock.unlock()
        let logURL = Paths.logs.appendingPathComponent("engine.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        logFile = try? FileHandle(forWritingTo: logURL)

        let p = Process()
        p.executableURL = exe
        p.arguments = args
        p.environment = env
        p.currentDirectoryURL = Paths.data
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            self?.append(String(decoding: data, as: UTF8.self))
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                self.process = nil
                try? FileManager.default.removeItem(at: Self.pidFile)
                if self.stopping {
                    self.onPhase?(.stopped)
                } else {
                    let last = self.recentLog.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? ""
                    self.onPhase?(.failed("Engine exited (\(proc.terminationStatus)). \(last)"))
                }
            }
        }
        do {
            append("$ \(exe.lastPathComponent) \(args.joined(separator: " "))\n")
            try p.run()
            process = p
            try? "\(p.processIdentifier)".write(to: Self.pidFile, atomically: true, encoding: .utf8)
            onPhase?(.starting("Loading \(Catalog.displayName) into memory…"))
        } catch {
            onPhase?(.failed(error.localizedDescription))
        }
    }

    func stop() {
        guard let p = process, p.isRunning else { onPhase?(.stopped); return }
        stopping = true
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }

    /// Stops the engine at once (SIGKILL), for the memory safety stop: no time to save anything while loading.
    func killNow() {
        guard let p = process, p.isRunning else { return }
        stopping = true
        kill(p.processIdentifier, SIGKILL)
    }

    /// Synchronous stop used when the app quits.
    func stopNow() {
        guard let p = process, p.isRunning else { return }
        stopping = true
        p.terminate()
        let deadline = Date().addingTimeInterval(5)
        while p.isRunning && Date() < deadline { usleep(100_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }

    private static var pidFile: URL { Paths.data.appendingPathComponent("engine.pid") }

    /// An engine left behind by a crash would hold the port and ~17 GB of memory.
    private static func killOrphan() {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1, kill(pid, 0) == 0 else { return }
        kill(pid, SIGTERM)
        usleep(1_500_000)
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
    }

    private func append(_ text: String) {
        logFile?.write(Data(text.utf8))
        let lines = text.replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        logLock.lock()
        logLines.append(contentsOf: lines)
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
        logLock.unlock()
        if let line = lines.last, case .some = process {
            let lower = line.lowercased()
            if lower.contains("error") || lower.contains("warning") || lower.contains("load") || lower.contains("prepar")
                || lower.contains("memory") || lower.contains("ready") {
                DispatchQueue.main.async { self.onLog?() }
            }
        }
    }

    // MARK: Readiness

    struct Ready {
        let modelID: String
        let context: Int
    }

    /// Polls the engine until it serves, then reads the model id and context it settled on.
    static func waitUntilReady(kind: EngineKind, port: Int, requestedContext: Int,
                               isAlive: @escaping () -> Bool) async -> Ready? {
        let base = URL(string: "http://127.0.0.1:\(port)")!
        let probe = base.appendingPathComponent(kind == .splash ? "ready" : "health")
        while isAlive() {
            if let (status, _) = try? await Upstream.shared.fetch(URLRequest.json(probe, method: "GET", body: nil)),
               status == 200 {
                break
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard isAlive() else { return nil }
        var modelID = Catalog.servedName
        if let (_, data) = try? await Upstream.shared.fetch(URLRequest.json(base.appendingPathComponent("v1/models"), method: "GET", body: nil)),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let first = (json["data"] as? [[String: Any]])?.first {
            modelID = first["id"] as? String ?? modelID
        }
        var context = requestedContext
        // Splash serves what its plan holds (without --max-context, up to the native window): read it back.
        if kind == .splash, let (_, data) = try? await Upstream.shared.fetch(URLRequest.json(base.appendingPathComponent("v1/models"), method: "GET", body: nil)),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let first = (json["data"] as? [[String: Any]])?.first {
            for key in ["context_length", "max_model_len", "max_context"] { if let n = first[key] as? Int, n > 0 { context = n; break } }
        }
        return Ready(modelID: modelID, context: context)
    }
}
