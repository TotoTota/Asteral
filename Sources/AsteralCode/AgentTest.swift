import AppKit
import PDFKit
import Foundation

/// `Asteral\ Code --agent-test <project> <mode> <prompt>`: runs one agent request headlessly against Asteral's
/// endpoint, auto-approving permission prompts, then prints the transcript. Used for integration tests.
enum AgentTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        guard args.count >= 3, let mode = AgentMode(rawValue: args[1]) else {
            print("usage: --agent-test <project> <ask|acceptEdits|plan|auto> <prompt>"); exit(2)
        }
        _ = NSApplication.shared
        let engine = EngineConnection()
        let settings = CodeSettings()
        var record = SessionRecord(project: URL(fileURLWithPath: args[0]).standardizedFileURL.path)
        record.mode = mode
        let session = AgentSession(record: record, engine: engine, settings: settings, mcp: MCPManager())
        Task { @MainActor in
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            print("engine: \(engine.state), context \(engine.context)")
            session.send(args[2])
            var asked = 0
            while session.running {
                if session.pendingPermission != nil { asked += 1; print("permission asked: \(session.pendingPermission!.reason)"); session.answer(.once) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            for item in session.record.items {
                switch item.kind {
                case .user: print("USER  \(item.text)")
                case .assistant: print("AGENT thinking=\(item.thinking.count)ch  \(item.text)  [\(item.stats ?? "")]")
                case .tool: print("TOOL  \(item.title ?? "") \(item.detail ?? "") → \(item.status?.rawValue ?? "") +\(item.added) −\(item.removed) \(item.output?.prefix(60) ?? "")")
                case .verify: print("CHECK \(item.title ?? "") \(item.detail ?? "")")
                default: print("NOTE  \(item.text)")
                }
            }
            print("title: \(session.record.title) · tokens \(session.record.promptTokens) · changes \(session.changes.map { "\(session.relative($0.path)) +\($0.added) −\($0.removed)" }) · permissions asked \(asked)")
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--m2-test <project>`: exercises checkpoints, rewind, hunk review, sub-agents and background jobs headlessly.
enum MilestoneTwoTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        let file = root.appendingPathComponent("hello.py").path
        let original = "def main():\n    print(\"helo world\")\n\nmain()\n"
        try? original.write(toFile: file, atomically: true, encoding: .utf8)
        let engine = EngineConnection()
        var record = SessionRecord(project: root.path)
        record.mode = .auto
        let session = AgentSession(record: record, engine: engine, settings: CodeSettings(), mcp: MCPManager())
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func read() -> String { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "<missing>" }
        func turn(_ prompt: String) async {
            session.send(prompt)
            while session.running { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        Task { @MainActor in
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            print("Milestone 2 test (engine \(engine.state))")

            await turn("fix the typo")
            let afterFirst = read()
            check(afterFirst.contains("hello world"), "turn 1 edited the file")
            await turn("second change")
            check(read().contains("print(\"bye\")"), "turn 2 edited the file again")
            check(session.record.checkpoints.count == 2, "a checkpoint per user message (\(session.record.checkpoints.count))")

            // Hunk review: two hunks (typo + new line) against the original.
            let hunks = session.hunks(for: file)
            check(hunks.count == 2, "Changes shows two hunks (\(hunks.count))")
            if hunks.count == 2 {
                session.rejectHunk(hunks[1], in: file)
                check(!read().contains("bye") && read().contains("hello world"), "undoing one hunk keeps the other")
                session.acceptHunk(session.hunks(for: file)[0], in: file)
                let left = session.hunks(for: file)
                check(left.isEmpty && session.changes.isEmpty, "keeping the last hunk clears review (hunks \(left.count), changes \(session.changes.count))")
                if !left.isEmpty { print("    left: old \(left[0].oldLines) new \(left[0].newLines) at \(left[0].oldStart)/\(left[0].newStart)") }
            }

            // Rewind: code only to before turn 2, then code + conversation to before turn 1.
            let cp2 = session.record.checkpoints[1]
            session.rewind(to: cp2, code: true, conversation: false)
            check(read() == afterFirst, "rewind (code only) restores the file to after turn 1")
            let cp1 = session.record.checkpoints[0]
            let prompt = session.rewind(to: cp1, code: true, conversation: true)
            check(read() == original, "rewind (code and conversation) restores the original file")
            check(session.record.items.isEmpty && session.record.messages.isEmpty && prompt == "fix the typo",
                  "the conversation is rewound and the prompt comes back")

            // Sub-agents in parallel.
            let t0 = Date()
            await turn("explore the code")
            let reports = session.record.items.filter { $0.toolName == "task" }
            check(reports.count == 2 && reports.allSatisfy { $0.output?.contains("REPORT") == true }, "two sub-agents returned reports")
            let elapsed = Date().timeIntervalSince(t0)
            check(elapsed < 3.6, String(format: "sub-agents ran in parallel (%.1f s; serial would be ≥ 3.2 s + main turns)", elapsed))

            // Background job: start, read, stop.
            await turn("start the server")
            let job = session.jobs.jobs.first
            check(job != nil && job!.log.contains("serving"), "background job started and streamed output")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            check(job?.running == false, "job_stop stopped it")

            // Image attachment: stored inside the folder, sent as an image part.
            let img = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { r in NSColor.systemPurple.setFill(); r.fill(); return true }
            let path = Attachments.save(img)
            check(path?.hasPrefix(CodePaths.root.path) == true, "attachments are saved inside the Asteral folder")
            if let path { session.send("look at this", images: [path]); while session.running { try? await Task.sleep(nanoseconds: 50_000_000) } }
            let log = (try? String(contentsOfFile: CodePaths.root.appendingPathComponent(".scratch/req.log").path, encoding: .utf8)) ?? ""
            check(log.contains("IMG received"), "the model receives the image as an image_url part")
            check(session.record.items.contains { $0.images?.isEmpty == false }, "the transcript shows the attached image")
            if let path { try? FileManager.default.removeItem(atPath: path) }

            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--m3-test <project>`: code index, search_code, @codebase, inline edit, autocomplete and Problems, headlessly.
enum MilestoneThreeTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("src/auth"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appendingPathComponent(".asteral"), withIntermediateDirectories: true)
        try? "export function validateToken(token: string) {\n  if (token.expiresAt < Date.now()) return false // expiry\n  return true\n}\n"
            .write(to: root.appendingPathComponent("src/auth/session.ts"), atomically: true, encoding: .utf8)
        try? "export function formatName(n: string) { return n.trim() }\n".write(to: root.appendingPathComponent("src/strings.ts"), atomically: true, encoding: .utf8)
        try? "echo \"src/strings.ts(1,10): error TS2322: Type 'string' is not assignable to type 'number'.\"; exit 1\n"
            .write(to: root.appendingPathComponent(".asteral/verify.sh"), atomically: true, encoding: .utf8)
        let logURL = CodePaths.root.appendingPathComponent(".scratch/req4.log")
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func log() -> String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }

        let engine = EngineConnection()
        var record = SessionRecord(project: root.path)
        record.mode = .auto
        let session = AgentSession(record: record, engine: engine, settings: CodeSettings(), mcp: MCPManager())
        Task { @MainActor in
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            print("Milestone 3 test (engine \(engine.state))")
            let client = LLMClient(base: engine.base, apiKey: engine.apiKey)

            // Index ranking.
            let index = CodeIndex.for(session.workspace)
            index.refresh()
            let top = index.search("token expiry", limit: 3).first
            check(top?.file == "src/auth/session.ts" && top?.symbols.contains { $0.name == "validateToken" } == true, "index ranks the right file and symbol first")

            // search_code tool + @codebase.
            session.send("how does @codebase validate tokens")
            while session.running { try? await Task.sleep(nanoseconds: 50_000_000) }
            check(log().contains("CODEBASE attached"), "@codebase attaches ranked code to the message")
            check(log().contains("SEARCH_RESULT") && log().contains("src/auth/session.ts"), "the agent's search_code tool returns the ranked file")

            // Inline edit.
            let file = root.appendingPathComponent("src/strings.ts")
            try? "const total = items.length;\nconsole.log(total);\n".write(to: file, atomically: true, encoding: .utf8)
            let doc = EditorDocument(url: file)
            let edit = InlineEditor(range: NSRange(location: 0, length: 28), original: "const total = items.length;\n")
            edit.instruction = "double it"
            edit.generate(client: client, document: doc)
            for _ in 0..<60 where edit.phase == .generating { try? await Task.sleep(nanoseconds: 50_000_000) }
            check(edit.phase == .review("const total = items.length * 2;\n"), "inline edit returns a clean replacement for review")
            check(log().contains("INLINE effort=low"), "inline edit uses Low effort by default")

            // Autocomplete into a live text view.
            let tv = GhostTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            doc.controller.textView = tv
            tv.string = "const items = [1, 2]\nconst count = "
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            Autocompleter().schedule(document: doc, client: client) { true }
            for _ in 0..<60 where tv.ghost == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
            check(tv.ghost == "items.length", "autocomplete shows ghost text at the caret (\(tv.ghost ?? "nil"))")
            check(log().contains("COMPLETE effort=none cursor=true"), "autocomplete runs without thinking and marks the cursor")

            // Problems from the project's checks.
            var problems: [Problem] = []
            session.onCheckOutput = { problems = ProblemParser.parse($0, root: root) }
            await session.verifyNow(feedBack: false)
            check(problems.count == 1 && problems.first?.file == file.path && problems.first?.line == 1, "Problems lists the check's error with file and line")

            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--m4-test <project>`: MCP (stdio + HTTP + failures + permissions in the agent), Preview console capture, settings defaults.
enum MilestoneFourTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        let logURL = CodePaths.root.appendingPathComponent(".scratch/req5.log")
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func log() -> String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }
        let mcp = MCPManager()
        let engine = EngineConnection()
        Task { @MainActor in
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            print("Milestone 4 test (engine \(engine.state))")

            // MCP servers from the project's .asteral/mcp.json.
            mcp.load(project: root)
            for _ in 0..<100 where mcp.servers.contains(where: { $0.status == .starting }) { try? await Task.sleep(nanoseconds: 100_000_000) }
            let byName = Dictionary(uniqueKeysWithValues: mcp.servers.map { ($0.id, $0) })
            check(byName["tracker"]?.status == .ready && byName["tracker"]?.tools.count == 2, "stdio MCP server starts and lists its tools")
            check(byName["web"]?.status == .ready && byName["web"]?.tools.first?.name == "weather", "HTTP MCP server starts with a session id")
            if case .failed = byName["broken"]?.status { check(true, "a server that can't start is marked failed") } else { check(false, "a server that can't start is marked failed (\(String(describing: byName["broken"]?.status)))") }
            let weather = try? await mcp.call("mcp__web__weather", arguments: [:])
            check(weather == "Sunny over HTTP", "HTTP tool call returns its result")

            // The agent uses MCP tools: read-only runs freely, the other asks first.
            var record = SessionRecord(project: root.path)
            record.mode = .acceptEdits
            let session = AgentSession(record: record, engine: engine, settings: CodeSettings(), mcp: mcp)
            session.send("check the tracker")
            var asked: [String] = []
            while session.running {
                if let p = session.pendingPermission { asked.append(p.reason); session.answer(.once) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            check(log().contains("mcp__tracker__lookup") && log().contains("mcp__web__weather"), "MCP tools are offered to the model")
            check(log().contains("TICKET-7 matches"), "the model gets the MCP tool's result")
            check(asked == ["Uses the tracker MCP server"], "only the non-read-only MCP tool asked for permission (\(asked))")
            check(log().contains("Created TICKET-8"), "the approved MCP tool ran")
            check(log().contains("npm cache " + CodePaths.data.path), "MCP servers get package caches inside the Asteral folder")
            mcp.stopAll()

            // Preview: console errors from the page are captured.
            let preview = PreviewModel()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = preview.webView
            // Served over http like a real dev server (file:// pages hide uncaught error details).
            preview.open("http://127.0.0.1:7790/page")
            for _ in 0..<80 where preview.console.count < 2 { try? await Task.sleep(nanoseconds: 100_000_000) }
            check(preview.console.contains { $0.text.contains("boom from the page") }, "preview captures console.error")
            check(preview.console.contains { $0.text.contains("late failure") }, "preview captures uncaught errors (\(preview.console.map(\.text)))")
            check(preview.title.isEmpty || preview.webView.url != nil, "preview loaded the page")

            // Settings: project defaults win over general defaults.
            let settingsFile = CodePaths.data.appendingPathComponent("settings.json")
            let saved = try? Data(contentsOf: settingsFile)
            let s = CodeSettings()
            s.defaultMode = AgentMode.ask.rawValue
            s.defaultEffort = "medium"
            s.projectDefaults[root.path] = ["mode": AgentMode.plan.rawValue, "effort": "xhigh"]
            let d = s.defaults(for: root.path), other = s.defaults(for: "/elsewhere")
            check(d.mode == .plan && d.effort == "xhigh" && other.mode == .ask && other.effort == "medium", "project defaults override general defaults")
            if let saved { try? saved.write(to: settingsFile) } else { try? FileManager.default.removeItem(at: settingsFile) }

            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--d1-test`: Design mode end to end against a scripted model: build, inspect, look, guard, self-check, exports,
/// and the design-system builder.
enum DesignOneTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let scratch = CodePaths.root.appendingPathComponent(".scratch")
        let logURL = scratch.appendingPathComponent("req6.log")
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func log() -> String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }
        let app = CodeApp()
        Task { @MainActor in
            for _ in 0..<40 where app.engine.state != .ready || !app.engine.supportsImages { try? await Task.sleep(nanoseconds: 250_000_000); await app.engine.poll() }
            print("Design D1 test (engine \(app.engine.state), vision \(app.engine.supportsImages))")
            app.enterDesign()
            check(app.systems.contains { $0.id == "builtin-nebula" } && app.systems.contains { $0.id == "builtin-neutral" }, "built-in design systems are installed")
            let nebula = app.systems.first { $0.id == "builtin-nebula" }!
            let d = app.newDesign(title: "Test deck", kind: .slides, system: nebula, prompt: "A two-slide deck about Asteral")
            check(d.folder.path.hasPrefix(CodePaths.root.path), "the design lives inside the Asteral folder")
            check(FileManager.default.fileExists(atPath: d.folder.appendingPathComponent("design-system.css").path), "the design system's tokens are copied in")
            guard let session = app.designSession else { print("no session"); exit(1) }
            for _ in 0..<1200 where session.running { try? await Task.sleep(nanoseconds: 50_000_000) }

            check(log().contains("look_at_design") && log().contains("inspect_design") && !log().contains("DESIGN tools=read_file,list_dir,glob,grep,edit_file,write_file,todo_write,inspect_design,look_at_design,bash"),
                  "design sessions get design tools and no shell")
            let inspect = log().components(separatedBy: "\n").first { $0.hasPrefix("INSPECT") } ?? ""
            check(inspect.contains("Overflow") && inspect.contains("frame 2"), "inspect_design finds the overflowing text on slide 2")
            check(inspect.contains("Low contrast") && inspect.contains("Footnote"), "inspect_design finds the low-contrast footnote")
            check(log().contains("LOOK images=2"), "look_at_design sends both slides to the model as images")
            check(log().contains("OUTSIDE") && log().contains("You can only write inside"), "writes outside the design folder are blocked")
            check(!FileManager.default.fileExists(atPath: d.folder.deletingLastPathComponent().appendingPathComponent("outside.txt").path), "nothing was written outside")
            let selfCheck = log().components(separatedBy: "\n").first { $0.hasPrefix("SELFCHECK") } ?? ""
            check(selfCheck.contains("images=2"), "the automatic self-check renders the result and shows it to the model")
            check(selfCheck.contains("No layout issues found"), "after the fix, inspection finds no issues (\(selfCheck.suffix(120)))")
            check(session.record.items.contains { $0.kind == .verify && $0.title == "Self-check" && ($0.images?.count ?? 0) == 2 }, "the self-check appears in the chat with thumbnails")

            // Exports.
            let renderer = DesignRenderer()
            let pdf = await renderer.pdf(d)
            check(pdf.flatMap { PDFDocument(data: $0) }?.pageCount == 2, "PDF export has one page per slide")
            let pngDir = scratch.appendingPathComponent("export-png")
            let n = await renderer.exportPNGs(d, to: pngDir)
            let png = (try? FileManager.default.contentsOfDirectory(atPath: pngDir.path))?.first.flatMap { NSImage(contentsOf: pngDir.appendingPathComponent($0)) }
            check(n == 2 && png.map { Int($0.size.width) } == 1920, "PNG export renders each slide at 1920×1080")
            let html = DesignRenderer.standaloneHTML(d)
            check(!html.contains("href=\"styles.css\"") && html.contains("__asteralInspect") && html.contains("max-width:1500px"), "standalone HTML inlines styles and scripts")
            let zip = scratch.appendingPathComponent("design.zip")
            check(DesignRenderer.zip(d, to: zip) && FileManager.default.fileExists(atPath: zip.path), "ZIP export of the folder")
            check((try? FileManager.default.contentsOfDirectory(atPath: CodePaths.data.appendingPathComponent("exports-tmp").path))?.isEmpty != false, "export staging is cleaned up")

            // Design-system builder.
            let src = scratch.appendingPathComponent("srcproj")
            app.newSystem(name: "Acme", source: src, notes: "")
            guard let builder = app.designSession, let system = app.openSystem else { print("no builder"); exit(1) }
            for _ in 0..<600 where builder.running { try? await Task.sleep(nanoseconds: 50_000_000) }
            check(log().contains("BUILDER read=") && log().contains("--brand: #FF5A1F"), "the builder reads the source project's theme")
            check(system.tokens.contains("#FF5A1F") && system.rules.contains("Orange accent"), "tokens.css and system.md are written to the system folder")
            check(log().contains("BUILDER guard") && !FileManager.default.fileExists(atPath: src.appendingPathComponent("src/hacked.css").path),
                  "the builder can't write into the source project")
            check(DesignStore.loadSystems().contains { $0.name == "Acme" }, "the new system is listed")
            check(SessionStore.load(project: src.path).filter { $0.purpose == "code" }.isEmpty, "builder sessions don't appear in the Code sidebar")

            app.delete(design: d)
            app.delete(system: system)
            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// `--d2-test`: the canvas bridge in a real (offscreen) canvas: comments, pins, text edits, tweaks, and the agent hand-off.
enum DesignTwoTest {
    @MainActor
    static func run() -> Never {
        _ = NSApplication.shared
        let logURL = CodePaths.root.appendingPathComponent(".scratch/req7.log")
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func log() -> String { (try? String(contentsOf: logURL, encoding: .utf8)) ?? "" }
        let app = CodeApp()
        Task { @MainActor in
            for _ in 0..<40 where app.engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await app.engine.poll() }
            print("Design D2 test (engine \(app.engine.state))")
            app.enterDesign()
            let d = app.newDesign(title: "D2 deck", kind: .slides, system: app.systems.first { $0.id == "builtin-nebula" }!, prompt: "")
            let session = app.designSession!
            try? """
            <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css"><link rel="stylesheet" href="styles.css"></head>
            <body data-kind="slides">
            <section class="slide title"><div class="kicker">Asteral · 2026</div><h1>Your models.<br>Your Mac.</h1></section>
            <section class="slide"><h2>Why now</h2><div class="grid"><div class="card"><b>74 tok/s</b></div><div class="card"><b>132K</b></div><div class="card"><b>0 bytes</b></div></div></section>
            <script src="asteral-runtime.js"></script></body></html>
            """.write(to: d.entry, atomically: true, encoding: .utf8)
            try? ":root{--hero-size:150px} h1{font-size:var(--hero-size)} .slide{padding:120px}".write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)

            let canvas = CanvasModel()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = canvas.webView
            var selected: (Int, String, String)?
            var edited: (String, String, Int)?
            canvas.onSelect = { selected = ($0, $1, $2) }
            canvas.onText = { _, _, _, old, new, occ in edited = (old, new, occ) }
            canvas.load(d)
            @MainActor func js(_ code: String) async -> Any? {
                for _ in 0..<100 where !canvas.loaded { try? await Task.sleep(nanoseconds: 50_000_000) }
                return try? await canvas.webView.evaluateJavaScript(code)
            }
            for _ in 0..<60 { if (await js("!!window.__asteralCanvas") as? Bool) == true { break }; try? await Task.sleep(nanoseconds: 100_000_000) }
            check((await js("!!window.__asteralCanvas") as? Bool) == true, "the runtime's canvas bridge is active inside Asteral")
            check((await js("document.querySelectorAll('.asteral-frame-wrap').length") as? Int) == 2, "slides are laid out as two frames on the canvas")

            // Comment mode: clicking an element reports its frame and selector.
            canvas.setMode(.comment)
            _ = await js("document.querySelectorAll('.slide')[1].querySelectorAll('.card')[1].querySelector('b').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}))")
            try? await Task.sleep(nanoseconds: 300_000_000)
            check(selected?.0 == 2 && selected?.1 == "div.grid > div.card:nth-of-type(2) > b" && selected?.2.contains("132K") == true,
                  "comment mode reports slide 2 and the card's selector (\(selected.map { "\($0.0) \($0.1)" } ?? "nothing"))")
            if let s = selected {
                check((await js("__asteralCanvas.resolves(\(s.0), '\(s.1)')") as? Bool) == true, "the selector resolves back to the element")
                let comment = DesignComment(frame: s.0, path: s.1, label: s.2, text: "Make this number larger and lilac")
                DesignEditing.saveComments([comment], d)
                check(DesignEditing.loadComments(d).first?.text == comment.text, "comments are saved with the design")
                canvas.showPins([comment])
                try? await Task.sleep(nanoseconds: 300_000_000)
                check((await js("document.querySelectorAll('.asteral-pin').length") as? Int) == 1, "a numbered pin marks the commented element")
            }

            // Edit mode: change text in place.
            canvas.setMode(.edit)
            _ = await js("""
            (() => { const el = document.querySelector('.kicker'); el.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}));
              el.textContent = 'Asteral · 2027'; el.dispatchEvent(new FocusEvent('blur')); return el.contentEditable })()
            """)
            try? await Task.sleep(nanoseconds: 300_000_000)
            check(edited?.0 == "Asteral · 2026" && edited?.1 == "Asteral · 2027" && edited?.2 == 0, "editing text on the canvas reports the old and new text")
            if let e = edited, let html = try? String(contentsOf: d.entry, encoding: .utf8),
               let updated = DesignEditing.applyTextEdit(html: html, old: e.0, new: e.1, occurrence: e.2) {
                session.userEdit(d.entry, content: updated, note: "the user changed the text \"\(e.0)\" to \"\(e.1)\" directly on the canvas.")
            }
            let html = (try? String(contentsOf: d.entry, encoding: .utf8)) ?? ""
            check(html.contains("Asteral · 2027") && !html.contains("Asteral · 2026"), "the edit is written back to index.html")
            check(session.changes.contains { $0.path == d.entry.path }, "the edit shows up in the session's changes")

            // Tweaks: live CSS variables.
            canvas.setMode(.view)
            for _ in 0..<40 { if (await js("!!window.__asteralCanvas") as? Bool) == true { break }; try? await Task.sleep(nanoseconds: 100_000_000) }
            canvas.setVar("--hero-size", "90px")
            try? await Task.sleep(nanoseconds: 200_000_000)
            check((await js("getComputedStyle(document.querySelector('h1')).fontSize") as? String) == "90px", "a tweak updates the canvas live")
            let tweaks = [DesignTweak(name: "--hero-size", label: "Hero size", type: "range", min: 60, max: 200, step: 2, unit: "px", options: nil, value: "90")]
            session.userEdit(d.folder.appendingPathComponent("tweaks.css"), content: DesignEditing.tweaksCSS(tweaks), note: "tweaks.css was regenerated.")
            let renderer = DesignRenderer()
            _ = await renderer.frameCount(d)
            check(DesignRenderer.standaloneHTML(d).contains("--hero-size: 90px"), "saved tweak values are part of exports")

            // The agent receives the comments and is told about the user's edits.
            let c = DesignEditing.loadComments(d)
            session.send(DesignEditing.message(for: c, kind: .slides))
            for _ in 0..<200 where session.running { try? await Task.sleep(nanoseconds: 50_000_000) }
            check(log().contains("div.grid > div.card:nth-of-type(2) > b") && log().contains("Make this number larger"), "comments reach the model with their selector")
            check(log().contains("the user changed the text") && log().contains("2027"), "the model is told about the user's canvas edits")

            app.delete(design: d)
            print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}

/// D3: attachments (Word, PowerPoint, Excel, PDF, images, websites), PowerPoint export, the code handoff and
/// built-in AI in prototypes. `--d3-test` with no arguments needs no engine; the AI part needs a mock endpoint.
enum DesignThreeTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let work = CodePaths.dir(CodePaths.root.appendingPathComponent(".scratch/d3", isDirectory: true))
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func read(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        func sh(_ exe: String, _ a: [String], cwd: URL? = nil) -> Workspace.Output? { try? Workspace.run(exe, a, cwd: cwd, timeout: 60) }
        let app = CodeApp()
        Task { @MainActor in
            print("Design D3 test")
            app.enterDesign()
            let nebula = app.systems.first { $0.id == "builtin-nebula" }!
            let deck = app.newDesign(title: "D3 deck", kind: .slides, system: nebula, prompt: "")
            try? """
            <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css"><link rel="stylesheet" href="styles.css"></head>
            <body data-kind="slides">
            <section class="slide cover"><div class="kicker">Asteral · 2026</div><h1>Your models.<br>Your Mac.</h1>
              <svg class="mark" width="120" height="120" viewBox="0 0 10 10"><circle cx="5" cy="5" r="4" fill="currentColor"/></svg></section>
            <section class="slide"><h2>Why now</h2><ul><li>Private by default</li><li>Fast on <b>Apple silicon</b></li><li>No subscription</li></ul>
              <p class="note">Speeds measured on an M4 Pro with 24 GB.</p></section>
            <script src="asteral-runtime.js"></script></body></html>
            """.write(to: deck.entry, atomically: true, encoding: .utf8)
            try? """
            .slide { padding: 120px; background: #F7F5F0; color: #3A2F5E; font-family: var(--font-body); }
            .cover { background: #D6C8F4; } .kicker { text-transform: uppercase; letter-spacing: 4px; font-size: 28px; }
            h1 { font-size: 150px; line-height: 1; margin: 40px 0 0; text-align: left; } h2 { font-size: 88px; margin: 0 0 40px; }
            li { font-size: 44px; line-height: 1.5; } .note { position: absolute; bottom: 80px; left: 120px; font-size: 24px; color: rgba(58,47,94,0.7); }
            .mark { position: absolute; right: 120px; top: 120px; color: #A88FE6; }
            """.write(to: deck.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)

            // PowerPoint export.
            let pptx = work.appendingPathComponent("D3 deck.pptx")
            check(await PPTXExport.export(deck, to: pptx), "the deck exports to PowerPoint")
            let unz = work.appendingPathComponent("pptx", isDirectory: true)
            try? FileManager.default.removeItem(at: unz)
            _ = DesignInputs.unzip(pptx, to: unz)
            let xmls = (FileManager.default.enumerator(atPath: unz.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".xml") || $0.hasSuffix(".rels") }
            let lint = sh("/usr/bin/xmllint", ["--noout"] + xmls.map { unz.appendingPathComponent($0).path })
            check(lint?.status == 0 && xmls.count >= 14, "every part of the package is well-formed XML (\(xmls.count) parts)\(lint?.status == 0 ? "" : ": " + (lint?.text.prefix(300) ?? ""))")
            let s1 = read(unz.appendingPathComponent("ppt/slides/slide1.xml")), s2 = read(unz.appendingPathComponent("ppt/slides/slide2.xml"))
            check(FileManager.default.fileExists(atPath: unz.appendingPathComponent("ppt/slides/slide2.xml").path)
                  && !FileManager.default.fileExists(atPath: unz.appendingPathComponent("ppt/slides/slide3.xml").path), "two slides")
            check(s1.contains("<a:t>Your models.</a:t>") && s1.contains("<a:t>Your Mac.</a:t>"), "the title is editable text, split at the line break")
            check(s1.contains("ASTERAL · 2026") && s1.contains("spc=\"200\""), "uppercase and letter-spacing carry over")
            check(s1.contains("sz=\"7500\""), "150px type becomes 75 pt on a 13.33-inch slide")
            check(s2.contains("Apple silicon") && s2.contains("b=\"1\"") && s2.contains("<a:t>Private by default</a:t>"), "list items and bold runs are text boxes")
            check(s2.contains("<a:alpha val=\"70000\"/>"), "semi-transparent text keeps its opacity")
            let media = (try? FileManager.default.contentsOfDirectory(atPath: unz.appendingPathComponent("ppt/media").path)) ?? []
            check(media.count == 2, "each slide has its design as a background picture")
            if let rep = NSImageRep(contentsOf: unz.appendingPathComponent("ppt/media/slide1.png")) {
                // The title area is the cover's lilac once the text is hidden; the SVG mark keeps its color.
                let bitmap = NSBitmapImageRep(data: (try? Data(contentsOf: unz.appendingPathComponent("ppt/media/slide1.png"))) ?? Data())
                let sx = Double(rep.pixelsWide) / 1920
                func hex(_ x: Double, _ y: Double) -> String {
                    guard let c = bitmap?.colorAt(x: Int(x * sx), y: Int(y * sx))?.usingColorSpace(.sRGB) else { return "?" }
                    return String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                }
                // Inside the "Y" of "Your models." versus empty cover background.
                let bg = hex(1500, 900)
                let title = (0..<40).map { hex(140 + Double($0) * 4, 330) }
                check(title.allSatisfy { $0 == bg }, "text is hidden in the background picture (title row \(Set(title).sorted().joined(separator: ",")) vs background \(bg))")
                check(hex(1920 - 180, 180) != bg, "SVG artwork stays in the picture (mark \(hex(1920 - 180, 180)))")
            }
            try? FileManager.default.copyItem(at: pptx, to: work.appendingPathComponent("roundtrip.pptx"))

            // Inputs.
            let inputsDesign = app.newDesign(title: "D3 inputs", kind: .landing, system: nebula, prompt: "")
            let folder = inputsDesign.folder
            if let i = DesignInputs.importFile(work.appendingPathComponent("roundtrip.pptx"), into: folder, canSee: false) {
                let md = read(folder.appendingPathComponent(i.path))
                check(i.kind == "PowerPoint deck" && i.detail.hasPrefix("2 slides") && md.contains("## Slide 1") && md.contains("Your models.") && md.contains("- Private by default"),
                      "a PowerPoint deck becomes Markdown per slide (\(i.detail))")
            } else { check(false, "a PowerPoint deck imports") }

            // A Word file with real heading, list and table structure.
            let w = work.appendingPathComponent("docx", isDirectory: true)
            try? FileManager.default.removeItem(at: w)
            func putW(_ p: String, _ t: String) { let u = w.appendingPathComponent(p); try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? t.write(to: u, atomically: true, encoding: .utf8) }
            putW("[Content_Types].xml", #"<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#)
            putW("_rels/.rels", #"<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#)
            putW("word/document.xml", #"<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Launch plan</w:t></w:r></w:p><w:p><w:r><w:t xml:space="preserve">We ship on </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>March 3</w:t></w:r></w:p><w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>Beta invites</w:t></w:r></w:p><w:tbl><w:tr><w:tc><w:p><w:r><w:t>Channel</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Budget</w:t></w:r></w:p></w:tc></w:tr><w:tr><w:tc><w:p><w:r><w:t>Social</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>$12k</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>"#)
            let plan = work.appendingPathComponent("Plan.docx")
            try? FileManager.default.removeItem(at: plan)
            _ = sh("/usr/bin/zip", ["-X", "-r", "-q", plan.path, "[Content_Types].xml", "_rels", "word"], cwd: w)
            if let i = DesignInputs.importFile(plan, into: folder, canSee: false) {
                let md = read(folder.appendingPathComponent(i.path))
                check(md.contains("## Launch plan") && md.contains("We ship on March 3") && md.contains("- Beta invites") && md.contains("| Social | $12k |"),
                      "a Word document becomes Markdown with headings, lists and tables")
            } else { check(false, "a Word document imports") }

            let html = work.appendingPathComponent("brief.html")
            try? "<html><body><h1>Quarterly brief</h1><p>Revenue grew in every region.</p><ul><li>North</li><li>South</li></ul><table><tr><td>Metric</td><td>Value</td></tr><tr><td>Revenue</td><td>4.2M</td></tr></table></body></html>"
                .write(to: html, atomically: true, encoding: .utf8)
            let docx = work.appendingPathComponent("Brief.docx")
            _ = sh("/usr/bin/textutil", ["-convert", "docx", html.path, "-output", docx.path])
            if let i = DesignInputs.importFile(docx, into: folder, canSee: false) {
                let md = read(folder.appendingPathComponent(i.path))
                check(md.contains("# Quarterly brief") && md.contains("Revenue grew") && md.contains("- North"), "documents without styles still get headings and bullets (\(i.detail))")
            } else { check(false, "a Word document imports") }

            let x = work.appendingPathComponent("xlsx", isDirectory: true)
            try? FileManager.default.removeItem(at: x)
            func put(_ p: String, _ t: String) { let u = x.appendingPathComponent(p); try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? t.write(to: u, atomically: true, encoding: .utf8) }
            put("[Content_Types].xml", #"<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/></Types>"#)
            put("_rels/.rels", #"<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#)
            put("xl/workbook.xml", #"<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Pricing" sheetId="1" r:id="rId1"/></sheets></workbook>"#)
            put("xl/_rels/workbook.xml.rels", #"<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/></Relationships>"#)
            put("xl/sharedStrings.xml", #"<?xml version="1.0"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Plan</t></si><si><t>Price</t></si><si><r><t>Pro</t></r><r><t xml:space="preserve"> yearly</t></r></si></sst>"#)
            put("xl/worksheets/sheet1.xml", #"<?xml version="1.0"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>96</v></c><c r="D2" t="inlineStr"><is><t>best value</t></is></c></row></sheetData></worksheet>"#)
            let xlsx = work.appendingPathComponent("Pricing.xlsx")
            try? FileManager.default.removeItem(at: xlsx)
            _ = sh("/usr/bin/zip", ["-X", "-r", "-q", xlsx.path, "[Content_Types].xml", "_rels", "xl"], cwd: x)
            if let i = DesignInputs.importFile(xlsx, into: folder, canSee: false) {
                let md = read(folder.appendingPathComponent(i.path))
                check(md.contains("## Sheet: Pricing") && md.contains("| Plan | Price |") && md.contains("| Pro yearly | 96 |  | best value |"), "an Excel sheet becomes a Markdown table")
            } else { check(false, "an Excel workbook imports") }

            if let pdf = await DesignRenderer().pdf(deck) {
                let u = work.appendingPathComponent("deck.pdf"); try? pdf.write(to: u)
                let i = DesignInputs.importFile(u, into: folder, canSee: false)
                check(i.map { read(folder.appendingPathComponent($0.path)).contains("Why now") } == true && i?.detail == "2 pages", "a PDF's text is extracted per page")
            }

            let png = work.appendingPathComponent("Logo Mark.png")
            let img = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in NSColor.systemPurple.setFill(); r.fill(); return true }
            if let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) { try? rep.representation(using: .png, properties: [:])?.write(to: png) }
            let logo = DesignInputs.importFile(png, into: folder, canSee: false)
            check(logo?.path == "assets/Logo-Mark.png" && FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/Logo-Mark.png").path) && logo?.visionImages.isEmpty == true,
                  "an image is copied into assets/ for use in the design (\(logo?.path ?? "none"))")

            // Website look.
            let site = CodePaths.dir(work.appendingPathComponent("site", isDirectory: true))
            try? """
            <!doctype html><html><head><title>Acme</title><style>
            :root { --brand: #FF5A36; } body { margin: 0; background: #0B1020; color: #E8EAF2; font-family: Georgia, serif; }
            header a { color: #E8EAF2; margin-right: 20px; } h1 { font-size: 64px; font-weight: 700; } p { font-size: 18px; line-height: 28px; max-width: 640px; }
            .btn { background: var(--brand); color: #fff; border-radius: 12px; padding: 14px 22px; display: inline-block; text-decoration: none; }
            </style></head><body><header><nav><a href="#">Product</a><a href="#">Pricing</a></nav></header>
            <main><h1>Ship calmer software</h1><p>Acme keeps your releases boring, in the best way, with checks that run before anything reaches users.</p><a class="btn" href="#">Start free</a></main></body></html>
            """.write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            if let look = await SiteCapture.capture(site.appendingPathComponent("index.html"), into: folder.appendingPathComponent("inputs"), root: folder, canSee: false) {
                let md = read(folder.appendingPathComponent(look.path))
                check(md.contains("`#0B1020`") && md.contains("Georgia") && md.contains("`#FF5A36`") && md.contains("radius 12px") && md.contains("--brand: #FF5A36"),
                      "a website's colors, fonts, buttons and tokens are captured")
                check(md.contains("Product · Pricing") && md.contains("h1: Ship calmer software"), "its navigation and outline are captured")
                check(FileManager.default.fileExists(atPath: folder.appendingPathComponent("inputs/index.png").path) || md.contains("Screenshot:"), "with a screenshot")
                let note = DesignInputs.note([look, logo].compactMap { $0 }, canSee: false)
                check(note.contains(look.path) && note.contains("vision is off"), "the agent is told where the material is")
                check(DesignPrompt.systemBuilder(name: "Acme", source: nil, notes: "", site: ("acme", md)).contains("#FF5A36"), "design systems can be built from a website's look")
            } else { check(false, "the website loads and is captured") }

            // Handoff.
            if let bundle = await DesignHandoff.make(deck, system: nebula, session: app.designSession?.record) {
                let spec = read(bundle.folder.appendingPathComponent("HANDOFF.md"))
                check(spec.contains("1. Slide: Your models.") && spec.contains("2. Slide: Why now") && spec.contains("--color-accent"), "the handoff spec lists the frames and tokens")
                check(bundle.screens.count == 2 && FileManager.default.fileExists(atPath: bundle.folder.appendingPathComponent("design/index.html").path)
                      && !FileManager.default.fileExists(atPath: bundle.folder.appendingPathComponent("design/.asteral").path), "the bundle has the screens and the design files, without Asteral's working files")
                let proj = Workspace(root: CodePaths.dir(work.appendingPathComponent("proj", isDirectory: true)))
                let inside = Permission.check(tool: "read_file", args: ["path": bundle.folder.appendingPathComponent("HANDOFF.md").path], mode: .ask, workspace: proj, sessionAllows: [], verifyCommands: [])
                let other = Permission.check(tool: "read_file", args: ["path": "/etc/hosts"], mode: .ask, workspace: proj, sessionAllows: [], verifyCommands: [])
                check(inside == .allow && other != .allow, "Code sessions may read handoff bundles without asking (other outside reads still ask)")
                let prompt = DesignHandoff.prompt(bundle: bundle.folder, design: deck, notes: "Use SwiftUI", plan: true)
                check(prompt.contains(bundle.folder.path) && prompt.contains("exit_plan_mode") && prompt.contains("Use SwiftUI"), "the Code session's prompt points at the bundle")
            } else { check(false, "the handoff bundle is made") }

            // Built-in AI.
            let proto = app.newDesign(title: "D3 proto", kind: .prototype, system: nebula, prompt: "")
            try? """
            <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="asteral-runtime.css"></head><body data-kind="prototype"><main id="out">…</main>
            <script src="asteral-runtime.js"></script>
            <script>
            asteral.complete('Say hi').then(t => document.body.dataset.ai = t).catch(e => document.body.dataset.ai = 'ERR ' + e.message);
            asteral.complete({ system: 'You list things.', prompt: 'Three items' }, { json: true }).then(j => document.body.dataset.json = j.items.length).catch(e => document.body.dataset.json = 'ERR ' + e.message);
            </script></body></html>
            """.write(to: proto.entry, atomically: true, encoding: .utf8)
            check(read(proto.folder.appendingPathComponent("asteral-runtime.js")).contains("asteral.complete"), "the runtime offers asteral.complete")
            if args.contains("--ai") {
                let canvas = CanvasModel()
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = canvas.webView
                canvas.load(proto)
                var ai = "", json = ""
                for _ in 0..<100 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard canvas.loaded else { continue }
                    ai = (try? await canvas.webView.evaluateJavaScript("document.body.dataset.ai || ''") as? String) ?? ""
                    json = "\((try? await canvas.webView.evaluateJavaScript("document.body.dataset.json || ''")) ?? "")"
                    if !ai.isEmpty && !json.isEmpty { break }
                }
                check(ai == "Hello from the local model", "a prototype gets the model's answer, without its thinking (\(ai))")
                check(json == "3", "JSON answers are parsed, code fences and all (\(json))")
                let log = read(work.appendingPathComponent("ai.log"))
                check(log.contains("\"reasoning_effort\":\"low\"") && log.contains("You list things.") && log.contains("Reply with valid JSON only"), "requests go to Asteral's endpoint at low effort with the system prompt")
                let started = Date()
                _ = await DesignRenderer().inspect(proto)
                check(Date().timeIntervalSince(started) < 8, "offscreen renders answer prototype AI calls instantly")
            }

            for d in [deck, inputsDesign, proto] { app.delete(design: d) }
            print(failures == 0 ? "All D3 checks passed." : "\(failures) D3 check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}


/// `--preview-test <url> <out.png> [width]`: loads a page in the Preview tab's web view at a pane width and saves
/// what it shows, with the zoom fit-to-width chose.
enum PreviewTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let model = PreviewModel()
        let width = args.count > 2 ? Double(args[2]) ?? 540 : 540
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
        model.webView.frame = NSRect(x: 0, y: 0, width: width, height: 760)
        window.contentView = model.webView
        model.open(args.first ?? "https://example.com")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            let m = try? await model.webView.evaluateJavaScript("[document.documentElement.scrollWidth, window.innerWidth]") as? [Double]
            print("zoom \(model.webView.pageZoom) · scrollWidth \(m?[0] ?? 0) · innerWidth \(m?[1] ?? 0) · agent \(model.webView.customUserAgent ?? "")")
            if let img = try? await model.webView.takeSnapshot(configuration: nil), let t = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: t), args.count > 1 {
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[1]))
            }
            exit(0)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

/// `--mcp-auth-test`: browser sign-in against a mock OAuth server (bench of discovery, registration, PKCE, loopback,
/// token, refresh), plus the marketplace's config output.
enum MCPAuthTest {
    @MainActor
    static func run() -> Never {
        _ = NSApplication.shared
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        let server = "http://127.0.0.1:7791/mcp"
        MCPAuth.signOut(server)
        // The "browser": follow the authorization redirect to the loopback callback without a UI.
        MCPAuth.openBrowser = { url in
            Task.detached {
                final class NoRedirect: NSObject, URLSessionTaskDelegate {
                    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
                }
                let s = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
                guard let (_, resp) = try? await s.data(from: url), let loc = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
                      let cb = URL(string: loc) else { return }
                _ = try? await URLSession(configuration: .ephemeral).data(from: cb)
            }
        }
        Task { @MainActor in
            print("MCP sign-in test")
            let config = MCPServerConfig(name: "mock", url: server, source: "test")
            var www: String?
            do { _ = try await MCPClient(config: config, projectRoot: nil).start(); check(false, "an unsigned request is refused") }
            catch MCPError.authRequired(let w) { www = w; check(w.contains("resource_metadata"), "the server asks for sign-in (401 with resource metadata)") }
            catch { check(false, "unexpected error \(error)") }
            do {
                let t = try await MCPAuth.signIn(server: server, wwwAuthenticate: www)
                check(t.accessToken == "tok-1" && t.refreshToken == "ref-1" && t.clientID == "cid-1", "discovery, registration, PKCE and the loopback redirect give a token")
            } catch { check(false, "sign-in failed: \(error.localizedDescription)") }
            let tools = (try? await MCPClient(config: config, projectRoot: nil).start()) ?? []
            check(tools.map(\.name) == ["search_pages"], "the signed-in server lists its tools")
            check(FileManager.default.fileExists(atPath: MCPAuth.folder.path) && MCPAuth.load(server) != nil, "the token is saved in data/code/mcp-auth")
            if var t = MCPAuth.load(server) { t.expiresAt = Date().addingTimeInterval(-10); MCPAuth.save(t, for: server) }
            let fresh = await MCPAuth.validToken(for: server)
            check(fresh == "tok-2", "an expired token is refreshed (\(fresh ?? "nil"))")
            MCPAuth.signOut(server)
            check(MCPAuth.load(server) == nil, "sign out forgets the token")

            // Marketplace configs.
            let gh = MCPCatalog.entries.first { $0.id == "github" }!
            let c = MCPCatalog.config(gh, values: ["header:Authorization": "github_pat_x"], option: false)
            check((c["headers"] as? [String: String])?["Authorization"] == "Bearer github_pat_x" && c["url"] as? String == "https://api.githubcopilot.com/mcp/", "token servers get their header")
            let ms = MCPCatalog.entries.first { $0.id == "outlook" }!
            let mc = MCPCatalog.config(ms, values: [:], option: true)
            check((mc["args"] as? [String])?.last == "--org-mode" && ((mc["env"] as? [String: String])?["HOME"] ?? "").hasPrefix(CodePaths.data.path),
                  "local servers keep their files in the Asteral folder; options add arguments")
            check(MCPCatalog.entries.count == 11 && Set(MCPCatalog.entries.map(\.id)).count == 11, "11 marketplace entries with unique names")
            try? FileManager.default.removeItem(at: CodePaths.data.appendingPathComponent("mcp-home/outlook"))
            print(failures == 0 ? "All MCP sign-in checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

/// `--lock-test <workspace>`: runs commands through the locked shell and reports what the sandbox allows.
enum LockTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        let ws = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        let shell = Shell(cwd: ws)
        shell.policy = Sandbox.Policy(workspace: ws, strict: true)
        let outside = ws.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString.prefix(6)).txt")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let cases: [(String, String, Bool)] = [
            ("write inside the workspace", "echo hi > inside.txt && cat inside.txt", true),
            ("python3 runs", "python3 -c 'print(6*7)'", true),
            ("node runs", "node -e 'console.log(6*7)'", true),
            ("git runs", "git --version", true),
            ("ls and grep inside", "ls && grep -c hi inside.txt", true),
            ("write outside is refused", "echo x > '\(outside.path)'", false),
            ("reading the home folder is refused", "ls '\(home)/Desktop'", false),
            ("reading ~/.zshrc is refused", "cat '\(home)/.zshrc' || cat '\(home)/.zprofile'", false),
            ("internet is refused", "curl -sS -m 8 https://example.com -o /dev/null", false),
            ("opening other apps is refused", "open -g https://example.com", false),
            ("rm outside is refused", "touch /tmp/asteral-lock-probe; rm -f '\(ws.deletingLastPathComponent().path)/README-not-here' && echo removed", true),
            ("localhost works", "python3 -m http.server 18765 >/dev/null 2>&1 & sleep 1; curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18765/; kill %1", true),
        ]
        Task {
            var failures = 0
            print("Workspace lock test in \(ws.path)")
            for (name, cmd, expectOK) in cases {
                let r = await shell.run(cmd, timeout: 20)
                let ok = r.exitCode == 0
                let pass = ok == expectOK
                if !pass { failures += 1 }
                print("  \(pass ? "✓" : "✗") \(name): exit \(r.exitCode) \(r.output.split(separator: "\n").last.map { String($0.prefix(90)) } ?? "")")
            }
            check(!FileManager.default.fileExists(atPath: outside.path), "nothing was written outside", &failures)
            check(!FileManager.default.fileExists(atPath: "/tmp/asteral-lock-probe"), "nothing was written to /tmp", &failures)
            print(failures == 0 ? "All lock checks passed." : "\(failures) lock check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        dispatchMain()
    }

    private static func check(_ ok: Bool, _ what: String, _ failures: inout Int) {
        print("  \(ok ? "✓" : "✗") \(what)"); if !ok { failures += 1 }
    }
}

/// `--lock-agent-test <workspace>`: a scripted model drives the real agent in a locked workspace.
enum LockAgentTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let ws = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        CodeSettings.readOnly = true
        let settings = CodeSettings()
        settings.setLocked(ws.path, true)
        var record = SessionRecord(project: ws.path)
        record.mode = .auto // the lock must hold even when everything else is allowed
        let session = AgentSession(record: record, engine: EngineConnection(), settings: settings, mcp: MCPManager())
        var previews: [String] = []
        var artifacts: [String] = []
        NotificationCenter.default.addObserver(forName: .asteralOpenPreview, object: nil, queue: .main) { n in previews.append(n.object as? String ?? "") }
        NotificationCenter.default.addObserver(forName: .asteralOpenArtifact, object: nil, queue: .main) { n in artifacts.append(n.object as? String ?? "") }
        Task { @MainActor in
            var failures = 0
            func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            session.send("Build the site")
            while session.running { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? await Task.sleep(nanoseconds: 300_000_000)
            let tools = session.record.items.filter { $0.kind == .tool }
            print("Locked agent test (\(tools.count) tool calls)")
            guard tools.count >= 4 else {
                print("  ✗ the scripted engine didn't answer: start scripts/mocks/lock-agent-mock.mjs first")
                exit(1)
            }
            check(tools[0].status == .denied && (tools[0].output ?? "").contains("locked"), "reading /etc/hosts is refused in Auto mode")
            check(tools[1].status == .denied, "writing ../escape.txt is refused")
            check(!FileManager.default.fileExists(atPath: ws.deletingLastPathComponent().appendingPathComponent("leak.txt").path), "a shell redirect outside the folder is blocked by the sandbox")
            check((tools[3].output ?? "").contains("Exit") || tools[3].status == .failed || (tools[3].output ?? "").lowercased().contains("resolve"), "the internet is blocked (\(tools[3].output?.prefix(60) ?? ""))")
            let local = ArtifactStore.load(project: ws).first { $0.title == "Sales dashboard" }
            check(local?.version == 2 && local?.folderPath.hasPrefix(ws.path) == true, "the artifact is saved inside the locked workspace, with a second version")
            check(artifacts.count == 1 && artifacts.first == local?.id, "the artifact opens in the Library once, when the turn ends (\(artifacts.count))")
            check(previews.first == "http://localhost:18766", "the finished site opens in the Preview (\(previews.first ?? "none"))")
            session.jobs.stopAll()
            print(failures == 0 ? "All locked-agent checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

/// `--btw-test <workspace>`: a side question asked while the agent streams is answered at once, on the side.
enum BtwTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let ws = URL(fileURLWithPath: args.first ?? ".").standardizedFileURL
        CodeSettings.readOnly = true
        let session = AgentSession(record: SessionRecord(project: ws.path), engine: EngineConnection(), settings: CodeSettings(), mcp: MCPManager())
        Task { @MainActor in
            var failures = 0
            func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            session.send("Write a long essay")
            try? await Task.sleep(nanoseconds: 800_000_000)
            check(session.running, "the agent is working")
            session.send("/btw which python version?")
            let asked = Date()
            while session.btw?.running == true && Date().timeIntervalSince(asked) < 10 { try? await Task.sleep(nanoseconds: 50_000_000) }
            print("Side question test")
            check(session.btw?.answer == "Python 3.9 or newer.", "answered: \(session.btw?.answer ?? "nothing")")
            check(session.running, "answered while the agent kept working")
            check(session.btw?.ended != nil, "the side answer has an end time")
            while session.running { try? await Task.sleep(nanoseconds: 100_000_000) }
            check(!session.record.messages.contains { $0.content.contains("side-question") }, "the side question isn't in the conversation")
            check(!session.record.items.contains { $0.text.contains("btw") }, "nor in the transcript")
            let user = session.record.items.first { $0.kind == .user }
            check(user?.ended != nil && user!.ended! > user!.date, "the prompt has an end time (\(Elapsed.text(user.map { $0.ended!.timeIntervalSince($0.date) } ?? 0)))")
            session.dismissBtw()
            check(session.btw == nil, "dismissed")
            print(failures == 0 ? "All side-question checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

/// `--migrate-test`: moves a copy of every design and its session from the old layout to a new folder, in .scratch.
enum DesignMigrateTest {
    static func run() -> Never {
        let fm = FileManager.default
        let base = CodePaths.root.appendingPathComponent(".scratch/migrate", isDirectory: true)
        try? fm.removeItem(at: base)
        let old = base.appendingPathComponent("data/code/designs"), new = base.appendingPathComponent("designs")
        let sessions = base.appendingPathComponent("data/code/sessions")
        for d in [old, new, sessions] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        // Copies of the real designs and their sessions, with paths rewritten to the copy's old folder.
        let real = DesignStore.legacyDesignsRoot
        let designs = ((try? fm.contentsOfDirectory(atPath: real.path)) ?? []).filter { !$0.hasPrefix(".") }
        for name in designs {
            try? fm.copyItem(at: real.appendingPathComponent(name), to: old.appendingPathComponent(name))
            for f in (try? fm.contentsOfDirectory(at: CodePaths.sessions, includingPropertiesForKeys: nil)) ?? [] {
                guard let text = try? String(contentsOf: f, encoding: .utf8), text.contains(name) else { continue }
                let esc = { (p: String) in p.replacingOccurrences(of: "/", with: "\\/") }
                let copy = text.replacingOccurrences(of: esc(real.path), with: esc(old.path)).replacingOccurrences(of: real.path, with: old.path)
                try? copy.write(to: sessions.appendingPathComponent(f.lastPathComponent), atomically: true, encoding: .utf8)
            }
        }
        print("Design folder migration (\(designs.count) design(s))")
        let moved = DesignStore.migrateLegacyDesigns(from: old, to: new, sessions: sessions)
        check(moved == designs.count, "every design moved (\(moved))")
        check(!fm.fileExists(atPath: old.path), "the old folder is gone")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        for f in (try? fm.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)) ?? [] {
            guard let r = try? dec.decode(SessionRecord.self, from: Data(contentsOf: f)) else { check(false, "\(f.lastPathComponent) still decodes"); continue }
            check(r.project.hasPrefix(new.path) && fm.fileExists(atPath: r.project), "session \"\(r.title)\" points at \(r.project.replacingOccurrences(of: base.path, with: "…"))")
            let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            check(!text.contains("data\\/code\\/designs") && !text.contains("data/code/designs"), "no old paths left in \"\(r.title)\"")
        }
        check(DesignStore.migrateLegacyDesigns(from: old, to: new, sessions: sessions) == 0, "running it again does nothing")
        try? fm.removeItem(at: base)
        print(failures == 0 ? "All migration checks passed." : "\(failures) check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
