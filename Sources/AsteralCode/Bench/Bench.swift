import AppKit
import Foundation

/// `AsteralCode --bench`: runs the tasks in bench/tasks through the real agent against Asteral's engine at each
/// effort, scores them with each task's hidden checks, measures raw speed, and writes an HTML report.
/// Everything it creates stays in data/bench.
@MainActor
enum Bench {
    struct Options {
        var efforts = ["medium", "xhigh"]
        var tasks: [String]? = nil
        var repeats = 1
        var speed = true
        var agents = true
        var speedSizes = [1_000, 8_000, 32_000, 64_000]
        var validate = false
        var label = ""
        /// nil: the user's settings. "full": checks, tests and final review. "checks": build checks only. "none": nothing.
        var verify: String? = nil

        init(_ args: [String]) {
            func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
            if let e = value("--effort") { efforts = e.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
            if let t = value("--tasks") { tasks = t.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } }
            if let r = value("--repeat"), let n = Int(r) { repeats = max(1, n) }
            if let s = value("--speed-sizes") { speedSizes = s.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
            if let l = value("--label") { label = l }
            if let v = value("--verify")?.lowercased(), ["full", "checks", "none"].contains(v) { verify = v }
            if args.contains("--no-speed") { speed = false }
            if args.contains("--speed-only") { agents = false }
            validate = args.contains("--validate")
        }
    }

    struct Task_: Decodable {
        var id = ""
        var title: String
        var category: String
        var language: String
        var prompt: String
        var timeoutMinutes: Double?
        var kind: String?
        var designKind: String?
        var designSystem: String?
        var checks: DesignChecks?
        enum CodingKeys: String, CodingKey { case title, category, language, prompt, timeoutMinutes, kind, designKind, designSystem, checks }
        var folder: URL { Bench.tasksRoot.appendingPathComponent(id, isDirectory: true) }
        var isDesign: Bool { kind == "design" }

        struct DesignChecks: Decodable {
            var frames: Int?
            var mustContain: [String]?
            var minTweaks: Int?
        }
    }

    struct Check: Codable { var name: String; var required: Bool; var passed: Bool; var detail: String }

    struct Run: Codable {
        var task: String
        var title: String
        var category: String
        var language: String
        var effort: String
        var attempt: Int
        var passed = false
        var checks: [Check] = []
        var seconds: Double = 0
        var timedOut = false
        var failure: String?
        var requests = 0
        var completionTokens = 0
        var peakPromptTokens = 0
        var toolCalls = 0
        var failedToolCalls = 0
        var fixRounds = 0
        var compactions = 0
        var permissionsAllowed = 0
        var permissionsDenied = 0
        var filesChanged: [String] = []
        var answer = ""
        var tools: [String] = []
        var screenshots: [String] = []
        var folder = ""
        var score: String { "\(checks.filter(\.passed).count)/\(checks.count)" }
    }

    struct Speed: Codable {
        var targetTokens: Int
        var promptTokens: Int
        var completionTokens: Int
        var timeToFirstToken: Double
        var total: Double
        var prefillPerSecond: Double
        var decodePerSecond: Double
        var error: String?
    }

    struct Report: Codable {
        var started: Date
        var finished: Date
        var label: String
        var machine: [String: String]
        var engine: [String: String]
        var settings: [String: String]
        var speed: [Speed]
        var runs: [Run]
        var validate: Bool
    }

    nonisolated(unsafe) static var verifyMode: String?

    nonisolated static var tasksRoot: URL { CodePaths.root.appendingPathComponent("bench/tasks", isDirectory: true) }
    nonisolated static var dataRoot: URL { CodePaths.dir(CodePaths.root.appendingPathComponent("data/bench", isDirectory: true)) }

    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let options = Options(args)
        Task { @MainActor in
            let code = await main(options)
            exit(code)
        }
        NSApplication.shared.run()
        exit(0)
    }

    // MARK: Main

    static func main(_ o: Options) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        let started = Date()
        let stamp = { let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; return f.string(from: started) }()
        let runRoot = CodePaths.dir(dataRoot.appendingPathComponent("runs/\(stamp)", isDirectory: true))
        let reportDir = CodePaths.dir(dataRoot.appendingPathComponent("reports/\(stamp)", isDirectory: true))
        isolate()
        verifyMode = o.verify

        var tasks = loadTasks()
        if let only = o.tasks { tasks = tasks.filter { only.contains($0.id) } }
        guard !tasks.isEmpty || !o.agents else { print("No tasks match. Available: \(loadTasks().map(\.id).joined(separator: ", "))"); return 2 }

        let engine = EngineConnection()
        var runs: [Run] = []
        var speed: [Speed] = []
        var engineInfo: [String: String] = [:]

        if o.validate {
            print("Validating \(tasks.count) tasks (no model): checks must fail on the starting project and pass on the reference solution.\n")
            for t in tasks { runs += await validate(t, root: runRoot) }
        } else {
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            guard engine.state == .ready else {
                print("Asteral's engine isn't running. Open Asteral, start the engine, then run the benchmark again.")
                try? FileManager.default.removeItem(at: runRoot); try? FileManager.default.removeItem(at: reportDir)
                return 2
            }
            engineInfo = await modelInfo(engine)
            print("Asteral benchmark · \(engineInfo["model"] ?? "model") · context \(engine.context) · vision \(engine.supportsImages ? "on" : "off")")
            if o.speed {
                print("\nSpeed (prompt read-in and answer generation, low effort)")
                for size in o.speedSizes {
                    let s = await speedTest(engine, tokens: size)
                    speed.append(s)
                    if let e = s.error { print("  \(size.formatted()) tokens: failed: \(e)") }
                    else { print(String(format: "  %@ tokens: read in %.1f s (%.0f tok/s), first token after %.1f s, answer %.1f tok/s",
                                        s.promptTokens.formatted(), s.timeToFirstToken, s.prefillPerSecond, s.timeToFirstToken, s.decodePerSecond)) }
                }
            }
            if o.agents {
                let total = tasks.count * o.efforts.count * o.repeats
                print("\nAgent tasks: \(tasks.count) tasks × \(o.efforts.map { $0.capitalized }.joined(separator: ", ")) × \(o.repeats) = \(total) runs")
                var n = 0
                for effort in o.efforts {
                    for t in tasks {
                        for attempt in 1...o.repeats {
                            n += 1
                            print("\n[\(n)/\(total)] \(t.title) · \(effort.capitalized)\(o.repeats > 1 ? " · run \(attempt)" : "")")
                            let r = await runTask(t, effort: effort, attempt: attempt, engine: engine, root: runRoot)
                            runs.append(r)
                            print("  \(r.passed ? "PASS" : "FAIL") \(r.score) checks · \(Int(r.seconds)) s · \(r.requests) requests · \(r.completionTokens.formatted()) tokens out · \(r.toolCalls) tool calls\(r.timedOut ? " · timed out" : "")\(r.failure.map { " · \($0)" } ?? "")")
                        }
                    }
                }
            }
        }

        let s = CodeSettings()
        let verification = o.verify.map { "verification: \($0)" }
            ?? "verification: \(s.verifyAfterEdits ? "checks" : "off")\(s.verifyAfterEdits && s.runTests ? " + tests" : "")\(s.finalReview ? " + final review" : "")"
        let report = Report(started: started, finished: Date(), label: [o.label, verification].filter { !$0.isEmpty }.joined(separator: " · "), machine: machine(), engine: engineInfo,
                            settings: settingsSnapshot(), speed: speed, runs: runs, validate: o.validate)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        try? enc.encode(report).write(to: reportDir.appendingPathComponent("results.json"))
        let html = BenchReport.html(report, reportDir: reportDir)
        try? html.write(to: reportDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        summary(report)
        print("\nReport: \(reportDir.appendingPathComponent("index.html").path)")
        try? FileManager.default.removeItem(at: dataRoot.appendingPathComponent("tmp"))
        if o.validate { return runs.allSatisfy(\.passed) ? 0 : 1 }
        return 0
    }

    /// The agent's commands get their own HOME, temp folder and caches inside data/bench.
    static func isolate() {
        let home = CodePaths.dir(dataRoot.appendingPathComponent("home", isDirectory: true))
        let tmp = CodePaths.dir(dataRoot.appendingPathComponent("tmp", isDirectory: true))
        Shell.overrides = [
            "HOME": home.path, "TMPDIR": tmp.path + "/", "PYTHONDONTWRITEBYTECODE": "1",
            "PYTHONPYCACHEPREFIX": tmp.appendingPathComponent("pycache").path, "npm_config_cache": tmp.appendingPathComponent("npm").path,
            "XDG_CACHE_HOME": tmp.appendingPathComponent("cache").path, "PIP_NO_INPUT": "1", "ASTERAL_BENCH": "1",
        ]
    }

    static func loadTasks() -> [Task_] {
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: tasksRoot.path)) ?? []).sorted()
        return ids.compactMap { id in
            guard let data = FileManager.default.contents(atPath: tasksRoot.appendingPathComponent("\(id)/task.json").path),
                  var t = try? JSONDecoder().decode(Task_.self, from: data) else { return nil }
            t.id = id
            return t
        }.sorted { ($0.isDesign ? 1 : 0, $0.id) < ($1.isDesign ? 1 : 0, $1.id) }
    }

    // MARK: Agent runs

    /// Commands the benchmark never allows: installs, network access, privilege and destructive deletes.
    static let denied = #"(\bpip3?\s+install|\bnpm\s+(i|install|add|ci)\b|\bnpx\b|\byarn\s+add|\bbrew\b|\bcurl\b|\bwget\b|\bgit\s+clone|\bsudo\b|rm\s+-[a-z]*r[a-z]*f?\s+(/|~)|\bssh\b)"#

    static func runTask(_ t: Task_, effort: String, attempt: Int, engine: EngineConnection, root: URL) async -> Run {
        let fm = FileManager.default
        let folder = CodePaths.dir(root.appendingPathComponent("\(t.id)-\(effort)-\(attempt)", isDirectory: true))
        var run = Run(task: t.id, title: t.title, category: t.category, language: t.language, effort: effort, attempt: attempt)
        run.folder = folder.path
        CodeSettings.readOnly = true
        let settings = CodeSettings()
        switch verifyMode {
        case "full"?: settings.verifyAfterEdits = true; settings.runTests = true; settings.finalReview = true
        case "checks"?: settings.verifyAfterEdits = true; settings.runTests = false; settings.finalReview = false
        case "none"?: settings.verifyAfterEdits = false; settings.runTests = false; settings.finalReview = false
        default: break
        }

        var design: DesignProject?
        var system: DesignSystem?
        let workspace: URL
        if t.isDesign {
            let systems = DesignStore.loadSystems()
            system = systems.first { $0.id == (t.designSystem ?? "builtin-nebula") } ?? systems.first
            guard let sys = system else { run.failure = "no design system"; return run }
            let d = DesignStore.create(title: "Benchmark: \(t.title)", kind: DesignKind(rawValue: t.designKind ?? "slides") ?? .slides, system: sys)
            design = d
            workspace = d.folder
        } else {
            workspace = folder.appendingPathComponent("workspace", isDirectory: true)
            try? fm.removeItem(at: workspace)
            try? fm.copyItem(at: t.folder.appendingPathComponent("fixture"), to: workspace)
        }

        var record = SessionRecord(title: "Benchmark: \(t.title)", project: workspace.path)
        record.mode = .acceptEdits
        record.effort = effort
        if design != nil { record.purpose = "design" }
        let session = AgentSession(record: record, engine: engine, settings: settings, mcp: MCPManager())
        if let d = design {
            session.design = DesignContext(design: d, system: system) { engine.supportsImages }
            session.writeRoot = d.folder
            session.markRead(["index.html", "styles.css", "script.js", "design-system.css"].map { d.folder.appendingPathComponent($0) })
        }

        let limit = (t.timeoutMinutes ?? 20) * 60 * (effort == "xhigh" ? 2 : 1)
        let started = Date()
        session.send(t.prompt)
        while session.running {
            if let p = session.pendingPermission {
                let item = session.record.items.first { $0.id == p.itemID }
                let command = item?.detail ?? ""
                let deny = p.reason.lowercased().contains("outside") || (item?.toolName == "bash" && command.range(of: denied, options: [.regularExpression, .caseInsensitive]) != nil)
                if deny { run.permissionsDenied += 1; print("  denied: \(p.reason): \(command.prefix(100))") } else { run.permissionsAllowed += 1 }
                session.answer(deny ? .deny : .once)
            }
            if session.pendingPlan != nil { session.answerPlan(approve: true) }
            if Date().timeIntervalSince(started) > limit { run.timedOut = true; session.stop() }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        run.seconds = Date().timeIntervalSince(started)
        session.jobs.stopAll()

        let items = session.record.items
        run.requests = session.usage.requests
        run.completionTokens = session.usage.completionTokens
        run.peakPromptTokens = session.usage.peakPromptTokens
        let tools = items.filter { $0.kind == .tool }
        run.toolCalls = tools.count
        run.failedToolCalls = tools.filter { $0.status == .failed || $0.status == .denied }.count
        run.tools = tools.map { [$0.title ?? $0.toolName ?? "tool", $0.detail.map { String($0.prefix(90)) }].compactMap { $0 }.joined(separator: " ") + ($0.status == .failed ? " (failed)" : "") }
        run.fixRounds = max(0, items.filter { $0.kind == .verify }.count - 1)
        run.compactions = items.filter { $0.kind == .notice && $0.text.contains("compacted") }.count
        if let failed = items.last(where: { $0.kind == .notice && $0.text.hasPrefix("The model request failed") }) { run.failure = failed.text }
        run.answer = items.last(where: { $0.kind == .assistant && !$0.text.isEmpty })?.text ?? ""
        run.filesChanged = session.changes.map { session.relative($0.path) }
        let answerFile = folder.appendingPathComponent("answer.md")
        try? run.answer.write(to: answerFile, atomically: true, encoding: .utf8)
        // Keep the transcript with the run, not in Asteral Code's session list.
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted]; enc.dateEncodingStrategy = .iso8601
        try? enc.encode(session.record).write(to: folder.appendingPathComponent("transcript.json"))
        SessionStore.delete(session.id)

        if let d = design {
            (run.checks, run.screenshots) = await designChecks(t, design: d, folder: folder)
            try? fm.removeItem(at: folder.appendingPathComponent("design"))
            try? fm.copyItem(at: d.folder, to: folder.appendingPathComponent("design"))
            DesignStore.delete(d)
        } else {
            run.checks = await runChecks(t, workspace: workspace, scratch: folder, answer: answerFile)
        }
        run.passed = !run.checks.isEmpty && run.checks.filter(\.required).allSatisfy(\.passed) && !run.timedOut
        try? enc.encode(run).write(to: folder.appendingPathComponent("result.json"))
        return run
    }

    /// Runs the task's check.sh in the finished workspace and parses its PASS/FAIL lines.
    static func runChecks(_ t: Task_, workspace: URL, scratch: URL, answer: URL) async -> [Check] {
        let tmp = CodePaths.dir(scratch.appendingPathComponent("check-tmp", isDirectory: true))
        var env = Shell.effectiveEnvironment
        env["TASK_DIR"] = t.folder.path
        env["BENCH_LIB"] = CodePaths.root.appendingPathComponent("bench/lib").path
        env["WORK_TMP"] = tmp.path
        env["ANSWER_FILE"] = answer.path
        let script = t.folder.appendingPathComponent("check.sh").path
        let out = await Task.detached { try? Workspace.run("/bin/sh", [script], cwd: workspace, env: env, timeout: 300) }.value
        try? FileManager.default.removeItem(at: tmp)
        let text = out?.text ?? "check.sh didn't run"
        try? text.write(to: scratch.appendingPathComponent("checks.txt"), atomically: true, encoding: .utf8)
        var checks: [Check] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let m = line.range(of: #"^(PASS|FAIL) \[(required|bonus)\] "#, options: .regularExpression) {
                checks.append(Check(name: String(line[m.upperBound...]), required: line.contains("[required]"), passed: line.hasPrefix("PASS"), detail: ""))
            } else if line.hasPrefix("    "), !checks.isEmpty {
                checks[checks.count - 1].detail += String(line.dropFirst(4)) + "\n"
            }
        }
        if checks.isEmpty { checks = [Check(name: "check.sh", required: true, passed: false, detail: String(text.suffix(1500)))] }
        return checks
    }

    /// Automatic checks for a design, plus screenshots for judging it by eye.
    static func designChecks(_ t: Task_, design d: DesignProject, folder: URL) async -> ([Check], [String]) {
        let renderer = DesignRenderer()
        let html = ((try? String(contentsOf: d.entry, encoding: .utf8)) ?? "")
        let css = ((try? String(contentsOf: d.folder.appendingPathComponent("styles.css"), encoding: .utf8)) ?? "")
        var checks: [Check] = []
        func add(_ name: String, _ required: Bool, _ ok: Bool, _ detail: String = "") { checks.append(Check(name: name, required: required, passed: ok, detail: detail)) }
        let frames = await renderer.frameCount(d)
        if let want = t.checks?.frames { add("\(want) \(d.kind == .slides ? "slides" : "frames")", true, frames == want, "found \(frames)") }
        let report = await renderer.inspect(d)
        add("layout inspection is clean (no overflow, clipping, low contrast or tiny text)", true, report.contains("No layout issues found."), report)
        let text = html.lowercased()
        for s in t.checks?.mustContain ?? [] { add("mentions \"\(s)\"", true, text.contains(s.lowercased())) }
        let placeholder = html.range(of: #"(?i)lorem|ipsum|feature \d|your company|placeholder text|\bTBD\b"#, options: .regularExpression)
        add("no placeholder copy", true, placeholder == nil, placeholder.map { String(html[$0]) } ?? "")
        let (withHeading, total) = await renderer.framesWithHeadings(d)
        add("every frame has a heading", false, total > 0 && withHeading == total, "\(withHeading) of \(total)")
        add("uses the design system's tokens", false, css.contains("var(--"))
        let tweaks = DesignEditing.loadTweaks(d).count
        if let min = t.checks?.minTweaks { add("exposes at least \(min) tweak controls", false, tweaks >= min, "\(tweaks) tweaks") }
        var shots: [String] = []
        let dir = CodePaths.dir(folder.appendingPathComponent("screens", isDirectory: true))
        for (label, img) in await renderer.images(d) {
            guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            let url = dir.appendingPathComponent("\(label).png")
            if (try? png.write(to: url)) != nil { shots.append(url.path) }
        }
        return (checks, shots)
    }

    // MARK: Validation (no model)

    static func validate(_ t: Task_, root: URL) async -> [Run] {
        var out: [Run] = []
        for variant in ["starting project", "reference solution"] {
            let folder = CodePaths.dir(root.appendingPathComponent("\(t.id)-\(variant == "starting project" ? "fixture" : "reference")", isDirectory: true))
            var run = Run(task: t.id, title: t.title, category: t.category, language: t.language, effort: variant, attempt: 1)
            run.folder = folder.path
            let reference = variant == "reference solution"
            if t.isDesign {
                guard let sys = DesignStore.loadSystems().first(where: { $0.id == (t.designSystem ?? "builtin-nebula") }) else { continue }
                let d = DesignStore.create(title: "Benchmark check", kind: DesignKind(rawValue: t.designKind ?? "slides") ?? .slides, system: sys)
                if reference { copyContents(of: t.folder.appendingPathComponent("reference"), into: d.folder) }
                (run.checks, run.screenshots) = await designChecks(t, design: d, folder: folder)
                DesignStore.delete(d)
            } else {
                let ws = folder.appendingPathComponent("workspace", isDirectory: true)
                try? FileManager.default.removeItem(at: ws)
                try? FileManager.default.copyItem(at: t.folder.appendingPathComponent("fixture"), to: ws)
                if reference { copyContents(of: t.folder.appendingPathComponent("reference"), into: ws) }
                let answer = folder.appendingPathComponent("answer.md")
                try? "Changed billing/policies/tiers.py, api/serializers.py, web/src/pricing/plans.ts and docs/pricing.md.".write(to: answer, atomically: true, encoding: .utf8)
                run.checks = await runChecks(t, workspace: ws, scratch: folder, answer: answer)
            }
            let required = run.checks.filter(\.required)
            let passes = !required.isEmpty && required.allSatisfy(\.passed)
            // Correct when the starting project fails and the reference passes every check.
            run.passed = reference ? run.checks.allSatisfy(\.passed) : !passes
            print("  \(run.passed ? "ok  " : "BAD ") \(t.id) · \(variant): \(run.score) checks pass")
            out.append(run)
        }
        return out
    }

    /// Copies a reference overlay into a folder; `.bench-delete` lists files the solution removes.
    static func copyContents(of src: URL, into dest: URL) {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for case let url as URL in e {
            let rel = String(url.standardizedFileURL.path.dropFirst(src.standardizedFileURL.path.count + 1))
            let target = dest.appendingPathComponent(rel)
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { try? fm.createDirectory(at: target, withIntermediateDirectories: true); continue }
            if rel == ".bench-delete" {
                for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n") { try? fm.removeItem(at: dest.appendingPathComponent(String(line))) }
                continue
            }
            try? fm.removeItem(at: target)
            try? fm.copyItem(at: url, to: target)
        }
    }

    // MARK: Speed

    /// One streamed request with about `tokens` of real source code as the prompt.
    static func speedTest(_ engine: EngineConnection, tokens: Int) async -> Speed {
        var s = Speed(targetTokens: tokens, promptTokens: 0, completionTokens: 0, timeToFirstToken: 0, total: 0, prefillPerSecond: 0, decodePerSecond: 0)
        let code = sourceText(chars: Int(Double(tokens) * 3.3))
        // A unique first line so a cached prefix from an earlier run can't flatter the numbers.
        let prompt = "Run \(UUID().uuidString)\n\n```\n\(code)\n```\n\nIn three sentences, what does this code do?"
        let (base, key) = EngineConnection.endpoint()
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"), timeoutInterval: 1800)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("client", forHTTPHeaderField: "X-Asteral-Effort")
        var body: [String: Any] = [
            "model": "asteral", "stream": true, "stream_options": ["include_usage": true], "max_tokens": 300, "reasoning_effort": "low",
            "messages": [["role": "system", "content": "You are a concise assistant."], ["role": "user", "content": prompt]],
        ]
        if let server = InferenceEndpoint.current() { await server.adapt(&body) }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let start = Date()
        var first: Date?
        var chunks = 0
        do {
            let (bytes, response) = try await Net.session.bytes(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 { s.error = "HTTP \(http.statusCode)"; return s }
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                if let usage = obj["usage"] as? [String: Any] {
                    s.promptTokens = usage["prompt_tokens"] as? Int ?? s.promptTokens
                    s.completionTokens = usage["completion_tokens"] as? Int ?? s.completionTokens
                }
                if let delta = ((obj["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any] {
                    let text = ((delta["content"] as? String) ?? "") + ((delta["reasoning_content"] ?? delta["reasoning"]) as? String ?? "")
                    if !text.isEmpty { chunks += 1; if first == nil { first = Date() } }
                }
            }
        } catch { s.error = error.localizedDescription; return s }
        let end = Date()
        s.total = end.timeIntervalSince(start)
        s.timeToFirstToken = (first ?? end).timeIntervalSince(start)
        if s.promptTokens == 0 { s.promptTokens = Int(Double(prompt.count) / 3.3) }
        if s.completionTokens == 0 { s.completionTokens = chunks }
        s.prefillPerSecond = Double(s.promptTokens) / max(0.001, s.timeToFirstToken)
        s.decodePerSecond = Double(max(0, s.completionTokens - 1)) / max(0.001, end.timeIntervalSince(first ?? end))
        return s
    }

    /// Asteral's own Swift sources: realistic code to fill a prompt.
    static func sourceText(chars: Int) -> String {
        let root = CodePaths.root.appendingPathComponent("Sources", isDirectory: true)
        let files = (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }.sorted()
        var out = ""
        while out.count < chars {
            for f in files {
                out += "// \(f)\n" + ((try? String(contentsOf: root.appendingPathComponent(f), encoding: .utf8)) ?? "") + "\n"
                if out.count >= chars { break }
            }
            if files.isEmpty { break }
        }
        return String(out.prefix(chars))
    }

    // MARK: Context for the report

    static func modelInfo(_ engine: EngineConnection) async -> [String: String] {
        var info = ["context": "\(engine.context)", "vision": engine.supportsImages ? "on" : "off"]
        let (base, key) = EngineConnection.endpoint()
        var r = URLRequest(url: base.appendingPathComponent("v1/models"), timeoutInterval: 5)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let (data, _) = try? await Net.session.data(for: r), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let m = (j["data"] as? [[String: Any]])?.first {
            info["model"] = (m["root"] as? String) ?? (m["id"] as? String) ?? "asteral"
        }
        return info
    }

    static func machine() -> [String: String] {
        func sysctl(_ k: String) -> String { ((try? Workspace.run("/usr/sbin/sysctl", ["-n", k], timeout: 5))?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let mem = (Double(sysctl("hw.memsize")) ?? 0) / 1_073_741_824
        return ["chip": sysctl("machdep.cpu.brand_string"), "model": sysctl("hw.model"), "memory": String(format: "%.0f GB", mem),
                "macOS": ProcessInfo.processInfo.operatingSystemVersionString]
    }

    /// Asteral's engine settings and Asteral Code's agent settings, without secrets or paths.
    static func settingsSnapshot() -> [String: String] {
        var out: [String: String] = [:]
        for (prefix, file) in [("Asteral", CodePaths.root.appendingPathComponent("data/settings.json")), ("Asteral Code", CodePaths.data.appendingPathComponent("settings.json"))] {
            guard let data = try? Data(contentsOf: file), let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for (k, v) in d {
                let l = k.lowercased()
                if l.hasPrefix("inferenceurl") || l.contains("key") || l.contains("token") || l.contains("secret") || l.contains("recent") || l.contains("path") || l.contains("dir") { continue }
                if v is String || v is NSNumber { out["\(prefix): \(k)"] = "\(v)" }
            }
        }
        return out
    }

    static func summary(_ r: Report) {
        guard !r.runs.isEmpty else { return }
        print("\nSummary")
        let efforts = r.runs.map(\.effort).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for e in efforts {
            let rs = r.runs.filter { $0.effort == e }
            let time = rs.reduce(0) { $0 + $1.seconds }
            print("  \(e.capitalized): \(rs.filter(\.passed).count)/\(rs.count) passed" + (r.validate ? "" : String(format: " · %.0f min total · %@ tokens out", time / 60, rs.reduce(0) { $0 + $1.completionTokens }.formatted())))
        }
    }
}
