import AppKit
import AsteralBrand
import SwiftUI

/// `Asteral\ Code --snapshot <out-dir> <project> [--dark]`: renders the window with a demo session to PNG.
enum CodeSnapshot {
    /// Streams thinking into a long chat and checks the scroll: it follows at the bottom, stays put after the
    /// user scrolls up, and follows again once they're back at the bottom.
    @MainActor
    static func followTest(app: CodeApp) -> Never {
        guard let s = app.current else { exit(1) }
        s.pendingPlan = nil
        s.running = true
        s.record.items.append(TranscriptItem(kind: .user, text: "Think out loud"))
        s.record.items.append(TranscriptItem(kind: .assistant, text: "", thinking: "Start."))
        let view = ConversationView(session: s).environmentObject(app).environmentObject(app.settings).environmentObject(app.engine)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func pump(_ t: Double = 0.25) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        func scrollView(_ v: NSView) -> NSScrollView? {
            if let sv = v as? NSScrollView, (sv.documentView?.frame.height ?? 0) > sv.contentView.bounds.height + 200 { return sv }
            for sub in v.subviews { if let f = scrollView(sub) { return f } }
            return nil
        }
        // (The answer text grows the page the same way expanded thinking does.)
        func stream(_ n: Int) { for _ in 0..<n { s.record.items[s.record.items.count - 1].text += String(repeating: "more reasoning here ", count: 12) + "\n\n"; pump(0.05) } }
        pump(1)
        stream(30)
        guard let sv = scrollView(host) else { print("FAIL no scroll view"); exit(1) }
        func gap() -> CGFloat { (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.maxY }
        var ok = true
        func check(_ name: String, _ cond: Bool) { print((cond ? "PASS " : "FAIL ") + name + "  (gap \(Int(gap())), y \(Int(sv.contentView.bounds.minY)))"); ok = ok && cond }
        check("follows while streaming", gap() < 40)
        // The user scrolls up.
        // A real scroll-wheel gesture upwards (as from a trackpad or mouse).
        func wheel(_ dy: Int32) {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
            cg.location = CGPoint(x: 300, y: 300)
            if let e = NSEvent(cgEvent: cg) { sv.scrollWheel(with: e) }
        }
        print("before wheel y", Int(sv.contentView.bounds.minY), "doc", Int(sv.documentView?.frame.height ?? 0), "clip", Int(sv.contentView.bounds.height), "flipped", sv.contentView.isFlipped)
        for _ in 0..<8 { wheel(50); pump(0.03) }
        pump(0.5)
        let y = sv.contentView.bounds.minY
        print("after wheel y", Int(y))
        stream(20)
        check("stays put after scrolling up", abs(sv.contentView.bounds.minY - y) < 4)
        // Back to the bottom: following resumes.
        for _ in 0..<40 { wheel(-80); pump(0.03) }
        pump(0.5)
        stream(20)
        check("follows again at the bottom", gap() < 40)
        print(ok ? "follow test passed" : "follow test FAILED")
        exit(ok ? 0 : 1)
    }

    @MainActor
    static func run(_ args: [String]) -> Never {
        let out = URL(fileURLWithPath: args.first ?? ".")
        let project = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
        let dark = args.contains("--dark")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let app = CodeApp()
        if args.contains("--design") { designShot(app: app, out: out, dark: dark, args: args) }
        if args.contains("--docs") { docsShot(out: out, folder: project) }
        if args.contains("--fade") { fadeShot(out: out) }
        app.project = project
        var r = SessionRecord(project: project.path)
        r.title = "Fix the greeting typo"
        r.mode = .acceptEdits
        r.effort = "xhigh"
        r.promptTokens = 41_200
        let diff = LineDiff.diff(old: "def main():\n    print(\"helo world\")\n\nmain()\n", new: "def main():\n    print(\"hello world\")\n\nmain()\n", context: 1)
        r.items = [
            TranscriptItem(kind: .user, text: "The greeting in hello.py is misspelled, fix it and make sure it runs"),
            TranscriptItem(kind: .assistant, text: "", thinking: "I should look at the file first."),
            TranscriptItem(kind: .tool, toolName: "read_file", title: "Read", detail: "hello.py", output: "5 lines", status: .done),
            TranscriptItem(kind: .tool, toolName: "grep", title: "Search", detail: "\"helo\"", output: "1 matches", status: .done),
            TranscriptItem(kind: .tool, toolName: "edit_file", title: "Edit", detail: "hello.py", status: .done, diff: diff, added: 1, removed: 1),
            TranscriptItem(kind: .tool, toolName: "bash", title: "Run the script", detail: "python3 hello.py", output: "hello world", status: .done),
            TranscriptItem(kind: .tool, toolName: "task", title: "Explore", detail: "find where main is called",
                           output: "`main()` is defined at `hello.py:1` and called once at `hello.py:4`. Nothing else imports it.", status: .done),
            TranscriptItem(kind: .verify, title: "Checks passed", detail: "Python compile · Ruff", status: .done),
            TranscriptItem(kind: .assistant, text: "Fixed the typo in `hello.py:2` and ran it: it now prints **hello world**.\n\n```python\nprint(\"hello world\")  # was \"helo\"\n```",
                           thinking: "Output verified.", stats: "142 tokens · 64 tok/s · 3.1 s"),
        ]
        r.todos = [TodoItem(content: "Find the misspelled greeting", status: "completed"),
                   TodoItem(content: "Fix it", status: "completed"), TodoItem(content: "Run the script", status: "in_progress")]
        r.originals[project.appendingPathComponent("hello.py").path] = .some("def main():\n    print(\"helo world\")\n\nmain()\n")
        var plan = TranscriptItem(kind: .plan, text: "## Goal\nPrint a farewell after the greeting.\n\n1. Add `print(\"bye\")` after `main()` in `hello.py`\n2. Run `python3 hello.py` to verify", status: .awaitingPermission)
        plan.toolName = "exit_plan_mode"
        r.items.append(plan)
        r.items[0].ended = r.items[0].date.addingTimeInterval(134)
        if args.contains("--library") {
            // Demo images drawn into the output folder.
            func demo(_ name: String, _ a: NSColor, _ b: NSColor, _ w: CGFloat, _ h: CGFloat) -> String {
                let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
                    NSGradient(starting: a, ending: b)?.draw(in: rect, angle: 35)
                    NSColor.white.withAlphaComponent(0.8).setFill()
                    NSBezierPath(ovalIn: NSRect(x: w * 0.62, y: h * 0.55, width: w * 0.18, height: w * 0.18)).fill()
                    return true
                }
                let url = out.appendingPathComponent("demo-\(name).png")
                if let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) { try? rep.representation(using: .png, properties: [:])?.write(to: url) }
                return url.path
            }
            var g = TranscriptItem(kind: .tool, toolName: "generate_image", title: "Generate image", detail: "assets/hero.png", output: "1024×1024 · 41 s", status: .done)
            g.images = [demo("hero", .systemTeal, .systemIndigo, 1024, 1024)]
            var g2 = TranscriptItem(kind: .tool, toolName: "generate_image", title: "Generate image", detail: "assets/menu-banner.png", output: "1344×768 · 38 s", status: .done)
            g2.images = [demo("banner", .systemOrange, .systemPink, 1344, 768)]
            var u = TranscriptItem(kind: .user, text: "Match the spacing in this mockup")
            u.images = [demo("mockup", .systemGray, .systemBlue, 900, 1400)]
            u.ended = u.date.addingTimeInterval(47)
            r.items.insert(contentsOf: [g, g2], at: 5)
            r.items.append(u)
            r.items.append(TranscriptItem(kind: .assistant, text: "Done: the cards now use 24 px gutters like the mockup."))
        }
        if args.contains("--pins") {
            // Pinned requirements, a fresh review and the harness's change report.
            r.pinned = [Requirement(id: 1, text: "Keep the output format exactly \"hello world\"", status: "pass", note: "The diff prints \"hello world\" unchanged otherwise."),
                        Requirement(id: 2, text: "Don't touch tests/", kind: "protect", paths: ["tests"], status: "pass", note: "Checked by Asteral"),
                        Requirement(id: 3, text: "No new dependencies", kind: "no_new_dependencies", status: "fail", note: "New dependencies: requirements.txt: rich")]
            var pins = TranscriptItem(kind: .pins, title: "Pinned requirements", status: .done)
            pins.pins = r.pinned
            var review = TranscriptItem(kind: .verify, title: "Fresh review: 1 requirement not met", detail: "A reviewer that didn't write the code checks your pinned requirements", status: .failed)
            review.output = "✓ Keep the output format\n✓ Don't touch tests/\n✗ No new dependencies (requirements.txt: rich)"
            var report = TranscriptItem(kind: .safety, title: "What changed", status: .done)
            var rep = ChangeReport()
            rep.modified = ["hello.py", "requirements.txt"]; rep.created = ["cli.py"]; rep.deleted = ["old_greeting.py"]
            rep.sensitive = ["requirements.txt"]; rep.outsideAttempts = 1; rep.blockedHosts = ["example.com"]; rep.checkpointID = "demo"
            report.safety = rep
            r.items = [r.items[0], review, report, pins]
        }
        if args.contains("--timing") {
            var u1 = TranscriptItem(kind: .user, text: "Rename `main` to `run` everywhere")
            u1.date = Date().addingTimeInterval(-400); u1.ended = u1.date.addingTimeInterval(134)
            let u2 = TranscriptItem(kind: .user, text: "Now add a --name flag", date: Date().addingTimeInterval(-83))
            r.items = [u1, TranscriptItem(kind: .tool, toolName: "edit_file", title: "Edit", detail: "hello.py", status: .done),
                       TranscriptItem(kind: .assistant, text: "Renamed `main` to `run` in `hello.py`.", stats: "38 tokens · 61 tok/s · 1.2 s"),
                       u2, TranscriptItem(kind: .assistant, text: "", thinking: "The user wants a --name flag. I'll use argparse, default to world, and keep the output format the same so nothing else breaks. Then run it with and without the flag.")]
            r.todos = []
        }
        app.sessions = [r, SessionRecord(title: "Add a CLI flag", project: project.path), SessionRecord(title: "Write tests for main", project: project.path)]
        app.select(r.id)
        if args.contains("--stuck"), let session = app.current {
            // The reasoning-loop pause, with its hint box.
            var item = TranscriptItem(kind: .safety, title: "Nova seems stuck in its reasoning", status: .awaitingPermission)
            item.output = "It repeated \"maybe the issue is in the parser\" 6 times."
            session.record.items = [session.record.items[0], item]
            session.pendingPause = .init(itemID: item.id, title: item.title ?? "", detail: "It repeated \"maybe the issue is in the parser\" 6 times in its recent thinking.\n\nIt kept circling after being asked to act and after a restart. Give it a hint, let it act now, or stop.",
                                         continueLabel: "Act now", stopLabel: "Stop", allowsHint: true)
        }
        app.current?.pendingPlan = AgentSession.PendingPlan(itemID: plan.id)
        app.problems = [
            Problem(file: project.appendingPathComponent("hello.py").path, line: 2, column: 5, severity: .error, message: "NameError: name 'pritn' is not defined"),
            Problem(file: project.appendingPathComponent("hello.py").path, line: 1, column: 1, severity: .warning, message: "Missing function docstring (D103)"),
        ]
        app.checkedAt = Date()
        var shots: [(String, SidePaneTab, PaletteKind?)] = [("code-changes", .changes, nil), ("code-files", .files, nil), ("code-problems", .problems, nil),
                                                            ("code-search", .search, nil), ("code-palette", .changes, .commands),
                                                            ("code-preview", .preview, nil)]
        if args.contains("--narrow") { shots = [("code-files-narrow", .files, nil)] }
        if args.contains("--pane380") {
            app.project = project
            app.openFile(project.appendingPathComponent("hello.py"))
            for tab in [SidePaneTab.files, .problems, .changes] {
                app.sidePane = tab
                let h = NSHostingView(rootView: HStack(spacing: 0) { Color.red.frame(width: 20); SidePane(tab: tab).frame(width: 380).clipped(); Color.red.frame(width: 20) }
                    .environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
                h.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
                let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = h
                RunLoop.main.run(until: Date().addingTimeInterval(1))
                if let rep = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                    h.cacheDisplay(in: h.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("pane-\(tab.rawValue).png"))
                }
                print("pane \(tab.rawValue) fitting \(Int(h.fittingSize.width))")
            }
            let c = NSHostingView(rootView: HStack(spacing: 0) { Color.red.frame(width: 20); ConversationView(session: app.current!).frame(width: 460).clipped(); Color.red.frame(width: 20) }
                .environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
            c.frame = NSRect(x: 0, y: 0, width: 500, height: 820)
            let cw = NSWindow(contentRect: c.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            cw.contentView = c
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            if let rep = c.bitmapImageRepForCachingDisplay(in: c.bounds) {
                c.cacheDisplay(in: c.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("chat-460.png"))
            }
            exit(0)
        }
        if args.contains("--artifacts") {
            CodeSettings.readOnly = true
            app.settings.setLocked(project.path, true)
            _ = try? ArtifactStore.save(id: nil, title: "Weekly sales dashboard", summary: "Revenue, orders and top drinks for the week of 3 November.",
                                        html: "<h1>Sales</h1>", project: project, locked: false)
            let r = try? ArtifactStore.save(id: nil, title: "Harbor Coffee site map", summary: "Pages, sections and how they link.",
                                            html: "<h1>Map</h1>", project: project, locked: false)
            if let r { _ = try? ArtifactStore.save(id: r.id, title: "", summary: "", html: "<h1>Map v2</h1>", project: project, locked: false) }
            shots = [("code-artifacts", .files, nil), ("code-images", .files, nil)]
        }
        if args.contains("--library") {
            var q = AgentSession.SideQuestion(question: "which python version does this project need?")
            q.answer = "Python **3.9 or newer**: `hello.py` uses f-strings and nothing newer, and `pyproject.toml` says `requires-python = \">=3.9\"`."
            q.running = false
            q.ended = q.started.addingTimeInterval(6)
            app.current?.btw = q
            shots = [("code-chat-btw", .files, nil), ("code-images", .files, nil)]
        }
        if args.contains("--follow-test") { followTest(app: app) }
        var demoCowork: SessionRecord?
        if args.contains("--m5") {
            // Rewind on every message: the demo's first message gets a checkpoint.
            app.current?.pendingPlan = nil
            if let s = app.current, let first = s.record.items.first {
                s.record.checkpoints = [Checkpoint(itemID: first.id, itemCount: 0, messageCount: 0, todos: [], prompt: first.text)]
            }
            var demo = MetricsSnapshot()
            demo.engine = "llama"; demo.engineState = "ready"
            demo.samples = (0..<40).map { (i: Int) -> MetricsSnapshot.Sample in
                let d = 52.0 + Double(i % 7) * 2.5, p = 640.0 + Double((i * 37) % 120), t = 380.0 + Double((i * 53) % 400)
                return MetricsSnapshot.Sample(time: Double(i), decodeTPS: d, prefillTPS: p, ttftMs: t, promptTokens: 30_000, cachedTokens: 28_800)
            }
            demo.cacheHitRate = 0.96; demo.memoryBytes = 16_200_000_000; demo.memoryCapBytes = 20_401_094_656; demo.kvDiskBytes = 6_400_000_000
            demo.kvSaves = 4; demo.kvRestores = 2; demo.requests = 182; demo.inFlight = 1; demo.imagePauses = 1; demo.imagePauseSeconds = 48
            demo.requestsPerHarness = ["Asteral Code": 121, "Claude Code": 38, "Codex": 15, "OpenCode": 8]
            demo.effortChosen = ["low": 9, "medium": 22, "xhigh": 7]; demo.tokensSaved = 41_200; demo.outputsPruned = 36
            demo.toolCallsValid = 412; demo.toolCallsRepaired = 3; demo.toolCallsFailed = 0
            demo.compactions = [.init(time: 0, before: 112_000, after: 38_000)]
            MetricsFeed.demo = demo
            // A Cowork task with results and changes to review.
            let folder = project.appendingPathComponent("clients", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder.appendingPathComponent("Acme"), withIntermediateDirectories: true)
            try? "x".write(to: folder.appendingPathComponent("Acme/Acme summary.docx"), atomically: true, encoding: .utf8)
            var cw = SessionRecord(project: folder.path)
            cw.purpose = "cowork"; cw.title = "Sort the files by client"; cw.cowork = CoworkOptions()
            let u = TranscriptItem(kind: .user, text: "Sort these files by client and write a one-page summary per client")
            cw.items = [u, TranscriptItem(kind: .tool, toolName: "search_documents", title: "Search documents", detail: "client", output: "20 matches", status: .done),
                        TranscriptItem(kind: .tool, toolName: "make_folder", title: "New folder", detail: "Acme", status: .done),
                        TranscriptItem(kind: .assistant, text: "Sorted 20 files into **Acme**, **Globex** and **Initech**, and wrote a one-page summary in each folder.")]
            var cp = Checkpoint(itemID: u.id, itemCount: 0, messageCount: 0, todos: [], prompt: u.text)
            cp.shell = [ShellChange(time: 1, command: "New folder Acme", createdDirs: ["Acme"]),
                        ShellChange(time: 2, command: "Move acme-notes.md → Acme/acme-notes.md", created: ["Acme/acme-notes.md"]),
                        ShellChange(time: 3, command: "Move acme-invoice.xlsx → Acme/acme-invoice.xlsx", created: ["Acme/acme-invoice.xlsx"]),
                        ShellChange(time: 4, command: "Write Acme/Acme summary.docx", created: ["Acme/Acme summary.docx"])]
            cw.checkpoints = [cp]
            cw.cowork?.kept = [1]
            app.coworkSessions = [cw]
            demoCowork = cw
            shots = [("code-m5-chat", .files, nil), ("code-dashboard", .files, nil), ("cowork-new", .files, nil), ("cowork-task", .files, nil)]
        }
        if args.contains("--timing") {
            app.current?.pendingPlan = nil
            app.current?.running = true
            app.current?.activity = .thinking
            shots = [("code-chat-timing", .files, nil)]
        }
        // The layout shell: Code, the Cowork home, and the Projects and Customize pages.
        if args.contains("--shell") {
            shots = [("shell-code", .files, nil), ("cowork-new", .files, nil), ("shell-projects", .files, nil), ("shell-customize", .files, nil),
                     ("cowork-staged", .files, nil), ("imagine-page", .files, nil), ("duo-page", .files, nil), ("duo-tasks", .files, nil), ("duo-computer", .files, nil), ("cowork-live", .files, nil), ("cowork-menu-model", .files, nil), ("cowork-menu-folder", .files, nil), ("chat-menu-add", .files, nil)]
        }
        if args.contains("--simulator") {
            SimulatorModel.frozen = true
            shots = [("code-simulator-noxcode", .simulator, nil), ("code-simulator-noruntime", .simulator, nil), ("code-simulator-ready", .simulator, nil)]
        }
        for (name, tab, palette) in shots {
            app.sidePane = tab
            app.palette = palette
            if name == "code-simulator-noxcode" { app.simulator.state = .noXcode }
            if name == "code-simulator-noruntime" { app.simulator.state = .noRuntime(XcodeEnv.Install(app: URL(fileURLWithPath: "/Applications/Xcode.app"), version: "26.1")) }
            if name == "code-simulator-ready" {
                // Demo data: what the tab looks like with Xcode (this Mac doesn't have it).
                let sim = app.simulator
                sim.state = .ready(XcodeEnv.Install(app: URL(fileURLWithPath: "/Applications/Xcode.app"), version: "26.1"))
                sim.runtimes = [SimParse.Runtime(id: "ios26", name: "iOS 26.1", version: "26.1", platform: "iOS")]
                sim.devices = [SimParse.Device(id: "demo", name: "iPhone 17 Pro", state: "Booted", runtime: "ios26", typeID: "")]
                sim.selected = "demo"
                sim.container = project.appendingPathComponent("Tidewater.xcodeproj")
                sim.schemes = ["Tidewater"]; sim.scheme = "Tidewater"
                sim.buildLog = ["Compiling ContentView.swift", "Compiling TideChart.swift", "Linking Tidewater", "** BUILD SUCCEEDED **"]
                sim.running = ("com.example.tidewater", "Tidewater")
                let img = NSImage(size: NSSize(width: 402, height: 874), flipped: true) { r in
                    NSColor(calibratedRed: 0.08, green: 0.27, blue: 0.36, alpha: 1).setFill(); r.fill()
                    NSColor.white.withAlphaComponent(0.92).setFill()
                    NSBezierPath(roundedRect: NSRect(x: 24, y: 140, width: 354, height: 220), xRadius: 22, yRadius: 22).fill()
                    let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: NSColor.white]
                    ("Tidewater" as NSString).draw(at: NSPoint(x: 24, y: 70), withAttributes: title)
                    let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor(calibratedRed: 0.08, green: 0.27, blue: 0.36, alpha: 1)]
                    ("High tide 14:32 · 3.4 m" as NSString).draw(at: NSPoint(x: 44, y: 170), withAttributes: body)
                    ("Low tide 20:51 · 0.6 m" as NSString).draw(at: NSPoint(x: 44, y: 210), withAttributes: body)
                    return true
                }
                sim.screen = img
            }
            if tab == .files { app.openFile(project.appendingPathComponent("hello.py")) }
            app.page = nil
            app.area = .code
            if name == "code-dashboard" { app.page = .dashboard }
            if name == "cowork-new" { app.coworkCurrent = nil }
            if name == "cowork-task" {
                if let r = demoCowork {
                    app.coworkCurrent = AgentSession(record: r, engine: app.engine, settings: app.settings, mcp: app.mcp)
                }
            }
            if name == "code-artifacts" { app.page = .artifacts(.pages); app.artifacts.reload(project: project) }
            if name == "code-images" { app.page = .artifacts(.images) }
            // Cowork is a mode; Duo and Imagine are pages of the main window.
            app.space = name.hasPrefix("cowork") ? .cowork : nil
            if name.hasPrefix("duo") { app.page = .duo }
            DuoAgentPage.snapshotTab = name == "duo-tasks" ? .tasks : name == "duo-computer" ? .computer : nil
            if name == "duo-tasks", let a = app.duo.agents.first, !app.duo.todos.contains(where: { $0.agent == a.id }) {
                // Demo tasks for the picture only (not saved).
                app.duo.todos = [DuoTodo(title: "Summarize today's important emails", detail: "Skip newsletters; flag anything from clients.", agent: a.id, started: Date().addingTimeInterval(-180)),
                                 DuoTodo(title: "Draft replies to the two client questions", detail: "Keep them short; don't send.", due: Date().addingTimeInterval(7200), agent: a.id),
                                 DuoTodo(title: "Tidy the Downloads folder", detail: "", agent: a.id)]
            }
            if name.hasPrefix("imagine") { app.page = .imagine }
            if name == "shell-projects" { app.page = .projects }
            CoworkHome.snapshotMenu = name == "cowork-menu-model" ? .model : name == "cowork-menu-folder" ? .folder : name == "chat-menu-add" ? .add : nil
            CoworkHome.snapshotKind = name.hasPrefix("chat") ? .chat : nil
            if name.hasPrefix("cowork-menu") || name.hasPrefix("chat-menu") { app.coworkCurrent = nil; app.space = .cowork }
            if name == "cowork-staged" || name == "cowork-live" {
                // A task after its steps: the plan, two folded steps and the report, with the task panel.
                var t = SessionRecord(project: project.path)
                t.purpose = "cowork"; t.title = "Invoice overview"; t.mode = .acceptEdits
                t.cowork = CoworkOptions(staged: true); t.cowork?.approved = true
                func tool(_ n: String, _ title: String, _ d: String, _ out: String) -> TranscriptItem {
                    TranscriptItem(kind: .tool, toolName: n, title: title, detail: d, output: out, status: .done)
                }
                var plan = TranscriptItem(kind: .plan, text: "1. Read the invoices\n2. Write overview.md with a table and the total")
                plan.status = .done
                let start = Date().addingTimeInterval(-300)
                var items = [TranscriptItem(kind: .user, text: "Make an overview of the invoices in this folder"),
                             tool("find", "Find", "layout", "4 entries"), tool("read_document", "Read", "invoices.md", "42 words"),
                             tool("todo_write", "Update tasks", "", "0 of 2 done"), plan,
                             TranscriptItem(kind: .notice, text: "Step 1 of 2: Read the invoices"),
                             tool("find", "Find", "\"Invoice\"", "1 match:"), tool("note", "Note", "Three invoices, 3600", ""),
                             TranscriptItem(kind: .assistant, text: "Read the three invoices: 1,200 each, 3,600 in total. Noted for the next step."),
                             TranscriptItem(kind: .notice, text: "Step 2 of 2: Write overview.md"),
                             tool("write_document", "Write", "overview.md", "1 KB"),
                             TranscriptItem(kind: .assistant, text: "Wrote **overview.md**: a table of the three invoices and the total."),
                             TranscriptItem(kind: .notice, text: "Checking the work and reporting"),
                             tool("read_document", "Read", "overview.md", "30 words"),
                             TranscriptItem(kind: .assistant, text: "Done. **overview.md** lists the three invoices (1,200 each) with a total of 3,600. Nothing needs your decision.")]
                for i in items.indices { items[i].date = start.addingTimeInterval(Double(i) * 20) }
                items[0].ended = Date()
                t.items = items
                t.todos = [TodoItem(content: "Read the invoices", status: "completed"), TodoItem(content: "Write overview.md", status: "completed")]
                if name == "cowork-live" {
                    // Working on step 2: its actions so far, step 1 done.
                    t.items = Array(items.prefix(10)) + [tool("use_skill", "Skill", "docx", "Word documents"), tool("read_document", "Read", "invoices.md", "42 words"),
                                                        TranscriptItem(kind: .tool, toolName: "write_document", title: "Write", detail: "overview.docx", status: .running)]
                    t.todos = [TodoItem(content: "Read the invoices", status: "completed"), TodoItem(content: "Write overview.md", status: "in_progress")]
                    t.items[0].ended = nil
                }
                let live = AgentSession(record: t, engine: app.engine, settings: app.settings, mcp: app.mcp)
                if name == "cowork-live" { live.running = true; live.activity = .tool("write_document") }
                app.coworkCurrent = live
            }
            if name == "shell-customize" { app.page = .customize }
            let root = AnyView(CodeRootView())
            let view = root.environmentObject(app).environmentObject(app.settings).environmentObject(app.engine)
            let host = NSHostingView(rootView: view)
            let w = args.firstIndex(of: "--width").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 1320
            host.frame = NSRect(x: 0, y: 0, width: w, height: 820)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            RunLoop.main.run(until: Date().addingTimeInterval(1.5))
            host.layoutSubtreeIfNeeded()
            if CommandLine.arguments.contains("--debug-editor") {
                func find(_ v: NSView) -> NSTextView? { if let t = v as? NSTextView, t.string.hasPrefix("def") { return t }; for s in v.subviews { if let t = find(s) { return t } }; return nil }
                if let tv = find(host), tv.textStorage!.length > 0 {
                    let c = tv.textStorage!.attribute(.foregroundColor, at: 0, effectiveRange: nil)
                    print("editor[\(tv.string.prefix(12))] color0=\(String(describing: c)) keyword=\(Highlighter.keyword) usesTK2=\(tv.textLayoutManager != nil) rich=\(tv.isRichText)")
                }
            }
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
                print("wrote \(name)")
            }
        }
        // The floating companion in a few states (`--floating`).
        if args.contains("--floating") {
            let states: [(String, NovaMood, Bool, Bool, String, String?)] = [
                ("working", .fetching(nil), false, false, "Editing Login.swift", "Fix the login redirect"),
                ("needs-you", .ready, true, true, "Needs your OK", "Fix the login redirect"),
                ("done", .ready, false, true, "Done", "Fix the login redirect"),
                ("engine-off", .napping, false, false, "Engine is off", nil)]
            for (name, mood, waiting, attention, line, detail) in states {
                let m = CompanionModel()
                m.mood = mood; m.waiting = waiting; m.attention = attention; m.line = line; m.detail = detail
                let v = NSHostingView(rootView: FloatingCompanionView(model: m, settings: app.settings, controller: FloatingCompanion.shared)
                    .background(Color(nsColor: dark ? .black : .windowBackgroundColor)))
                v.frame = NSRect(origin: .zero, size: v.fittingSize)
                let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = v
                w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("floating-\(name)\(dark ? "-dark" : "").png"))
                }
            }
            print("wrote floating")
            exit(0)
        }
        // Settings sheet, rendered on its own.
        app.mcp.load(project: project)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        if args.contains("--mcp") { CodeSettingsSheet.initialTab = "MCP servers" }
        if args.contains("--safety") { CodeSettingsSheet.initialTab = "Safety" }
        let sheet = NSHostingView(rootView: CodeSettingsSheet().environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
        sheet.frame = NSRect(x: 0, y: 0, width: 880, height: 640)
        let sw = NSWindow(contentRect: sheet.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        sw.contentView = sheet
        sw.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        if let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) {
            sheet.cacheDisplay(in: sheet.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("code-settings\(dark ? "-dark" : "").png"))
            print("wrote code-settings")
        }
        app.mcp.stopAll()
        exit(0)
    }

    /// `--fade`: a reply mid-stream, its last pieces at different ages, drawn once (`<out>/fade.png`).
    @MainActor
    static func fadeShot(out: URL) -> Never {
        let text = "Here's the overview you asked for. The three invoices come to **3,600** in total, and the newest one is still open"
        let now = Date()
        let chunks = [FadeChunk(length: 18, born: now.addingTimeInterval(-0.3)), FadeChunk(length: 14, born: now.addingTimeInterval(-0.15)),
                      FadeChunk(length: 18, born: now.addingTimeInterval(-0.02))]
        let view = MarkdownView(text: text, fade: chunks).frame(width: 520).padding(24).background(Palette.canvas)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 568, height: 120)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("fade.png"))
            print("wrote fade")
        }
        // Settled text through the fade renderer vs. plain selectable text: any difference is a jump at the end.
        func draw(_ chunks: [FadeChunk]) -> Data? {
            let v = MarkdownView(text: text, fade: chunks).frame(width: 520).padding(24).background(Palette.canvas)
            let h = NSHostingView(rootView: v)
            h.frame = NSRect(x: 0, y: 0, width: 568, height: 120)
            let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = h
            h.layoutSubtreeIfNeeded()
            guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }
            h.cacheDisplay(in: h.bounds, to: r)
            return r.representation(using: .png, properties: [:])
        }
        let settled = draw([FadeChunk(length: 30, born: Date().addingTimeInterval(-5))]), plain = draw([])
        try? settled?.write(to: out.appendingPathComponent("fade-settled.png"))
        try? plain?.write(to: out.appendingPathComponent("fade-plain.png"))
        print("settled == plain: \(settled == plain)")
        exit(0)
    }

    /// `--docs`: a sample deck, workbook, Word file and PDF in `<project>`, and each slide drawn as it lays out
    /// (background and text boxes) to `<out>/deck-N.png`.
    @MainActor
    static func docsShot(out: URL, folder: URL) -> Never {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let chart = NSImage(size: NSSize(width: 800, height: 450), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            for (i, h) in [120.0, 210.0, 260.0, 330.0].enumerated() {
                NSColor(srgbRed: 0.79, green: 0.72, blue: 0.94, alpha: 1).setFill()
                NSBezierPath(rect: NSRect(x: 80 + Double(i) * 170, y: 40, width: 110, height: h)).fill()
            }
            return true
        }
        if let t = chart.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("revenue.png"))
        }
        let deck = """
        # Q3 results
        Harbor Coffee · October 2026

        ## Section: Results

        ## Revenue grew 12% in Q3
        - Revenue **1.24 M€**, up from 1.10 M€ in Q2
        - Three new stores opened on time
        - Online orders now 18% of sales
        Source: q3-report.pdf

        ## Two columns: Before and after the loyalty app
        - 2.1 visits a month
        - 14% repeat customers
        ---
        - 3.4 visits a month
        - 31% repeat customers

        ## Figure: Revenue by quarter
        ![Revenue by quarter, M€](revenue.png)
        - Growth every quarter
        - Q3 is the best so far
        """
        let sheet = "## Sheet: Invoices\nClient,Date,Amount,Paid\nAcme,2026-10-01,1200,yes\nGlobex,2026-10-05,2450.5,no\nInitech,2026-10-09,980,yes\nTotal,,=SUM(C2:C4),\n## Sheet: Clients\nClient,City\nAcme,Helsinki\nGlobex,Tampere"
        let doc = "# Q3 summary\n\nRevenue grew **12%** to 1.24 M€.\n\n## Stores\n\n- Three opened\n- One renovated\n\n| Store | Revenue |\n|---|---|\n| Harbor | 420 k€ |\n| Old town | 380 k€ |"
        let sem = DispatchSemaphore(value: 0)
        Task { @MainActor in
            do {
                try await DocumentWriter.write(deck, format: "pptx", to: folder.appendingPathComponent("q3.pptx"), root: folder)
                try await DocumentWriter.write(sheet, format: "xlsx", to: folder.appendingPathComponent("invoices.xlsx"), root: folder)
                try await DocumentWriter.write(doc, format: "docx", to: folder.appendingPathComponent("summary.docx"), root: folder)
                try await DocumentWriter.write(doc, format: "pdf", to: folder.appendingPathComponent("summary.pdf"), root: folder)
            } catch { print("error: \(error.localizedDescription)") }
            let frames = DeckBuilder.frames(DeckBuilder.parse(deck), theme: DocTheme.current(), base: folder, root: folder)
            for (i, f) in frames.enumerated() {
                let img = NSImage(size: f.size, flipped: true) { r in
                    NSImage(data: f.png)?.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    for b in f.boxes {
                        let s = NSMutableAttributedString()
                        for run in b["runs"] as? [[String: Any]] ?? [] {
                            if run["br"] as? Bool == true { s.append(NSAttributedString(string: "\n")); continue }
                            let size = run["size"] as? Double ?? 16
                            let font = NSFont(name: run["bold"] as? Bool == true ? "HelveticaNeue-Bold" : "HelveticaNeue", size: size) ?? .systemFont(ofSize: size)
                            let c = PPTXExport.color(run["color"] as? String ?? "").map { DocTheme.ns("#" + $0.0) } ?? .black
                            let ps = NSMutableParagraphStyle()
                            if let lh = b["lineHeight"] as? Double { ps.minimumLineHeight = lh; ps.maximumLineHeight = lh }
                            if b["align"] as? String == "right" { ps.alignment = .right }
                            s.append(NSAttributedString(string: run["text"] as? String ?? "", attributes: [.font: font, .foregroundColor: c, .paragraphStyle: ps]))
                        }
                        s.draw(in: NSRect(x: b["x"] as? Double ?? 0, y: b["y"] as? Double ?? 0, width: b["w"] as? Double ?? 100, height: b["h"] as? Double ?? 40))
                    }
                    return true
                }
                if let t = img.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: out.appendingPathComponent("deck-\(i + 1).png"))
                }
            }
            print("wrote \(frames.count) slides")
            // What look_at shows the model.
            for name in ["q3.pptx", "summary.docx", "invoices.xlsx", "summary.pdf"] {
                let r = await LookAt.render(folder.appendingPathComponent(name), pages: nil)
                for (i, img) in r.images.enumerated() {
                    if let t = img.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                        try? png.write(to: out.appendingPathComponent("look-\(name)-\(i + 1).png"))
                    }
                }
                print("look_at \(name): \(r.total) pages, notes: \(r.notes)")
            }
            sem.signal()
        }
        while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        exit(0)
    }

    @MainActor
    static func designShot(app: CodeApp, out: URL, dark: Bool, args: [String]) -> Never {
        app.enterDesign()
        let system = app.systems.first { $0.id == "builtin-nebula" }!
        let d = app.newDesign(title: args.contains("--landing") ? "Tidewater landing page" : "Asteral pitch",
                              kind: args.contains("--landing") ? .landing : .slides, system: system, prompt: "")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css"><link rel="stylesheet" href="styles.css"></head>
        <body data-kind="slides">
        <section class="slide title"><div class="kicker">Asteral · 2026</div><h1>Your models.<br>Your Mac.</h1><p>A private AI studio for code and design, running Qwen 4 locally.</p></section>
        <section class="slide"><h2>Why now</h2><div class="grid"><div class="card"><b>64 tok/s</b><span>Qwen 4 on an M5 Pro</span></div><div class="card"><b>132K</b><span>context in 24 GB</span></div><div class="card"><b>0 bytes</b><span>leave your machine</span></div></div></section>
        <script src="asteral-runtime.js"></script></body></html>
        """
        let css = """
        .slide{padding:140px;background:var(--color-bg);color:var(--color-text);font-family:var(--font-body)}
        .title{background:var(--color-accent)} .kicker{font-size:32px;color:var(--color-text);opacity:.7}
        h1{font-family:var(--font-display);font-size:150px;line-height:1.02;margin:40px 0} p{font-size:44px;max-width:1100px}
        h2{font-family:var(--font-display);font-size:96px;margin:0 0 80px} .grid{display:grid;grid-template-columns:repeat(3,1fr);gap:48px}
        .card{background:var(--color-surface);border:2px solid var(--color-border);border-radius:28px;padding:56px;display:flex;flex-direction:column;gap:16px}
        .card b{font-family:var(--font-display);font-size:88px} .card span{font-size:36px;color:var(--color-text-muted)}
        """
        try? html.write(to: d.entry, atomically: true, encoding: .utf8)
        DesignEditing.saveComments([
            DesignComment(frame: 2, path: "div.grid > div.card:nth-of-type(2) > b", label: "b \"132K\"", text: "Make the middle stat the hero: larger and lilac"),
            DesignComment(frame: 1, path: "h1", label: "h1 \"Your models. Your Mac.\"", text: "Tighten the line height a little", status: .sent),
        ], d)
        try? DesignEditing.tweaksJSON([
            DesignTweak(name: "--hero-size", label: "Title size", type: "range", min: 96, max: 200, step: 2, unit: "px", options: nil, value: "150"),
            DesignTweak(name: "--color-accent", label: "Accent", type: "color", min: nil, max: nil, step: nil, unit: nil, options: nil, value: "#D6C8F4"),
            DesignTweak(name: "--card-radius", label: "Card radius", type: "range", min: 0, max: 48, step: 2, unit: "px", options: nil, value: "28"),
        ]).write(to: DesignEditing.tweaksURL(d), atomically: true, encoding: .utf8)
        DesignCanvas.initialPanel = args.contains("--nopanel") ? nil : args.contains("--tweaks") ? .tweaks : .comments
        try? css.write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
        if let s = app.designSession {
            s.record.items = [
                TranscriptItem(kind: .user, text: args.contains("--landing")
                    ? "A landing page for \"Tidewater\", an iPhone app that gives small-boat sailors tide and current predictions that work offline.\n\nAudience: weekend sailors and kayakers, 30–60, who care about safety more than gadgets."
                    : "A two-slide teaser deck for Asteral"),
                TranscriptItem(kind: .tool, toolName: "write_file", title: "Write", detail: "index.html", status: .done, added: 9),
                TranscriptItem(kind: .tool, toolName: "inspect_design", title: "Inspect layout", output: "No layout issues found.", status: .done),
                TranscriptItem(kind: .assistant, text: "Made a two-slide teaser on the Nebula system: a lilac title slide and a three-stat slide. Next, we could add a product screenshot slide or try a darker cover."),
            ]
            if args.contains("--inputs") {
                s.designInputs = [
                    DesignInput(name: "Q3 results.pptx", kind: "PowerPoint deck", path: "inputs/Q3-results.md", detail: "12 slides, 4 images"),
                    DesignInput(name: "linear.app", kind: "Website look", path: "inputs/linear.app-look.md", detail: "2 fonts, 6 text colors"),
                ]
                s.draft = "Turn the Q3 results into three more slides in this style"
            }
        }
        if args.contains("--sheets") {
            let sheets: [(String, AnyView, CGSize)] = [
                ("sheet-new-design", AnyView(NewDesignSheet()), CGSize(width: 640, height: 600)),
                ("sheet-new-system", AnyView(NewSystemSheet()), CGSize(width: 560, height: 470)),
                ("sheet-handoff", AnyView(HandoffSheet(design: d)), CGSize(width: 540, height: 470)),
            ]
            for (name, view, size) in sheets {
                let host = NSHostingView(rootView: view.environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
                host.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
                }
            }
        }
        let view = CodeRootView().environmentObject(app).environmentObject(app.settings).environmentObject(app.engine)
        let host = NSHostingView(rootView: view)
        let dw = args.firstIndex(of: "--width").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 1440
        host.frame = NSRect(x: 0, y: 0, width: dw, height: 860)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        // WKWebView content isn't captured by cacheDisplay; composite a snapshot of the canvas web view.
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("design\(args.contains("--tweaks") ? "-tweaks" : "")\(args.contains("--inputs") ? "-inputs" : "")\(args.contains("--nopanel") ? "-nopanel" : "")-\(Int(dw))\(dark ? "-dark" : "").png"))
        }
        let renderer = DesignRenderer()
        let sem = Task { @MainActor in
            for (label, img) in await renderer.images(d) {
                if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) {
                    try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("design-\(label).png"))
                }
            }
            app.delete(design: d)
            print("wrote design shots")
            exit(0)
        }
        _ = sem
        RunLoop.main.run()
        exit(0)
    }
}
