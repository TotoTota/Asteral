import AppKit
import AsteralBrand
import SwiftUI
import WebKit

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

    /// Imagine demo chats (for the pictures only): little landscapes drawn into `<out>/imagine-demo`.
    @MainActor
    static func imagineDemo(_ out: URL) -> [ImagineChat] {
        let folder = out.appendingPathComponent("imagine-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        ImagineStore.imagesOverride = folder
        func rgb(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        func scene(_ name: String, _ w: CGFloat, _ h: CGFloat, sky: (Int, Int), sun: Int, hills: [Int], sunAt: CGPoint = CGPoint(x: 0.68, y: 0.62)) -> String {
            let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { r in
                NSGradient(starting: rgb(sky.1), ending: rgb(sky.0))?.draw(in: r, angle: 90)
                rgb(sun).setFill()
                let d = min(w, h) * 0.2
                NSBezierPath(ovalIn: NSRect(x: w * sunAt.x - d / 2, y: h * sunAt.y - d / 2, width: d, height: d)).fill()
                for (i, c) in hills.enumerated() {
                    let base = h * (0.42 - CGFloat(i) * 0.12)
                    let p = NSBezierPath()
                    p.move(to: NSPoint(x: 0, y: 0))
                    p.line(to: NSPoint(x: 0, y: base))
                    var x: CGFloat = 0
                    while x <= w {
                        p.line(to: NSPoint(x: x, y: base + sin(x / w * .pi * (2 + CGFloat(i)) + CGFloat(i)) * h * 0.06))
                        x += w / 60
                    }
                    p.line(to: NSPoint(x: w, y: 0))
                    p.close()
                    rgb(c).setFill(); p.fill()
                }
                return true
            }
            let url = folder.appendingPathComponent("\(name).png")
            if let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) { try? rep.representation(using: .png, properties: [:])?.write(to: url) }
            return url.lastPathComponent
        }
        func done(_ prompt: String, _ image: String, _ w: Int, _ h: Int, ago: Double, style: String = "none", gif: Bool = false, edit: Bool = false) -> ImagineItem {
            var i = ImagineItem(prompt: prompt, date: Date().addingTimeInterval(-ago), status: .done, image: image, width: w, height: h,
                                seconds: 52 + ago.truncatingRemainder(dividingBy: 17), seed: 4242, style: style, gif: gif)
            if edit { i.editOf = UUID() }
            return i
        }
        var a = ImagineChat(title: "Lighthouse at dusk", created: Date().addingTimeInterval(-5400), updated: Date().addingTimeInterval(-60))
        a.params.style = "pixel"
        a.items = [done("A lighthouse on a cliff at dusk, calm sea", scene("light-1", 1024, 1024, sky: (0x6E5BB8, 0xF5B9A4), sun: 0xFFE3A3, hills: [0x4A3F7A, 0x2E2850]), 1024, 1024, ago: 4800, style: "pixel"),
                   done("Wider, with the town lights along the coast", scene("light-2", 1344, 768, sky: (0x5B4AA6, 0xF3A8B5), sun: 0xFFF0C2, hills: [0x5A4C8F, 0x3A3266, 0x241F40], sunAt: CGPoint(x: 0.3, y: 0.66)), 1344, 768, ago: 2400, style: "pixel"),
                   done("Make the sky a little more violet", scene("light-3", 1344, 768, sky: (0x4B3A9A, 0xD7A2E8), sun: 0xFFE8B8, hills: [0x5A4C8F, 0x3A3266, 0x241F40], sunAt: CGPoint(x: 0.3, y: 0.66)), 1344, 768, ago: 900, style: "pixel", edit: true),
                   ImagineItem(prompt: "Same scene at night, with stars", status: .generating, style: "pixel")]
        var b = ImagineChat(title: "Cozy reading nook", created: Date().addingTimeInterval(-90_000), updated: Date().addingTimeInterval(-7200))
        b.items = [done("A cozy reading nook with plants, warm afternoon light", scene("nook-1", 960, 1280, sky: (0xF6D7A7, 0xFBEBD0), sun: 0xFFFFFF, hills: [0xC9A27A, 0x8C6B4F]), 960, 1280, ago: 9000, style: "illustration"),
                   done("Add a sleeping cat on the cushion", scene("nook-2", 960, 1280, sky: (0xF2C98F, 0xFBE6C4), sun: 0xFFFDF4, hills: [0xB98E66, 0x7A5A41]), 960, 1280, ago: 7200, style: "illustration")]
        var c = ImagineChat(title: "Tiny robot gardener", created: Date().addingTimeInterval(-200_000), updated: Date().addingTimeInterval(-86_400 * 2))
        c.items = [done("A tiny robot watering a sprout, pastel colors", scene("robot-1", 1024, 1024, sky: (0xA8E0E6, 0xE9F7F2), sun: 0xFFF2B0, hills: [0x9BD3A8, 0x6CB383]), 1024, 1024, ago: 190_000, style: "3d"),
                   done("Closer, morning dew on the leaves", scene("robot-2", 1024, 1024, sky: (0x9AD6E0, 0xF0FAF5), sun: 0xFFF6C9, hills: [0x8FCB9E, 0x5FA676]), 1024, 1024, ago: 180_000, style: "3d"),
                   done("Make it loop: the robot nods", scene("robot-3", 1024, 1024, sky: (0xB2E4EA, 0xF4FBF7), sun: 0xFFF2B0, hills: [0x9BD3A8, 0x6CB383]), 1024, 1024, ago: 172_800, style: "3d", gif: true)]
        var d = ImagineChat(title: "Fox in a snowy forest", created: Date().addingTimeInterval(-500_000), updated: Date().addingTimeInterval(-86_400 * 6))
        d.items = [done("A fox curled up in a snowy forest at dawn", scene("fox-1", 1280, 960, sky: (0xC9D6F2, 0xF7E6EE), sun: 0xFFD9C2, hills: [0xE8EEF8, 0xD3DDF0, 0xBCC8E6]), 1280, 960, ago: 520_000, style: "watercolor")]
        let e = ImagineChat(title: "New imagination", created: Date().addingTimeInterval(-30), updated: Date().addingTimeInterval(-30))
        return [a, b, e, c, d]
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
            // The harness's change report (pinned requirements were removed).
            var report = TranscriptItem(kind: .safety, title: "What changed", status: .done)
            var rep = ChangeReport()
            rep.modified = ["hello.py", "requirements.txt"]; rep.created = ["cli.py"]; rep.deleted = ["old_greeting.py"]
            rep.sensitive = ["requirements.txt"]; rep.outsideAttempts = 1; rep.blockedHosts = ["example.com"]; rep.checkpointID = "demo"
            report.safety = rep
            r.items = [r.items[0], report]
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
        if args.contains("--gaps") { gapsShots(app: app, out: out, project: project) }
        var demoArtifacts: [String: String] = [:]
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
            // The four artifact kinds (ArtifactKinds.swift), with their exports written next to the pictures.
            demoArtifacts = ArtifactDemo.make(project: project, exportTo: out)
            ArtifactDemo.presentPicture(to: out.appendingPathComponent("artifact-present.png"))
            shots += ArtifactKind.allCases.map { ("artifact-\($0.rawValue)", SidePaneTab.files, nil) }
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
            shots = [("shell-code", .files, nil), ("code-new", .files, nil), ("cowork-new", .files, nil), ("shell-projects", .files, nil), ("shell-customize", .files, nil),
                     ("cowork-staged", .files, nil), ("imagine-page", .files, nil), ("imagine-chat", .files, nil), ("imagine-chats", .files, nil), ("imagine-images", .files, nil), ("imagine-switcher", .files, nil), ("duo-page", .files, nil), ("duo-tasks", .files, nil), ("duo-computer", .files, nil), ("cowork-live", .files, nil), ("cowork-browser", .files, nil), ("cowork-menu-model", .files, nil), ("cowork-menu-folder", .files, nil), ("chat-menu-add", .files, nil)]
        }
        // What a Cowork task made: the cards in the chat, then a deck and a workbook open beside it (`--made`).
        if args.contains("--made") {
            shots = [("cowork-made-cards", .files, nil), ("cowork-made-deck", .files, nil), ("cowork-made-sheet", .files, nil), ("cowork-made-artifact", .files, nil),
                     ("code-made-sheet", .files, nil), ("code-artifacts", .files, nil)]
        }
        // The new box, picker, menus and conversation (`--box`).
        if args.contains("--box") {
            shots = [("cowork-new", .files, nil), ("cowork-menu-model", .files, nil), ("cowork-menu-add", .files, nil), ("cowork-menu-ask", .files, nil),
                     ("cowork-flow", .files, nil), ("cowork-flow-steps", .files, nil), ("code-chat", .files, nil), ("duo-page", .files, nil)]
        }
        // Panes, a chat beside, the commit form and the start screen (`--layout`, in a git repository).
        if args.contains("--layout") {
            shots = [("layout-panes", .changes, nil), ("layout-files", .files, nil), ("layout-beside", .changes, nil), ("layout-btw", .files, nil), ("layout-new", .files, nil), ("layout-verbose", .files, nil),
                     ("layout-general", .files, nil), ("layout-welcome", .files, nil), ("layout-quick", .files, nil), ("layout-panel", .files, nil), ("layout-companion", .files, nil)]
            for (i, t) in ["Login fix", "Docs", "Faster search"].enumerated() {
                var d = SessionRecord(title: t, project: project.path); d.updated = Date().addingTimeInterval(-Double(i + 1) * 4000)
                d.items = [TranscriptItem(kind: .user, text: t), TranscriptItem(kind: .assistant, text: "Done.")]
                SessionStore.save(d)
            }
            app.shell.reload(app)
        }
        if args.contains("--simulator") {
            SimulatorModel.frozen = true
            shots = [("code-simulator-noxcode", .simulator, nil), ("code-simulator-noruntime", .simulator, nil), ("code-simulator-ready", .simulator, nil)]
        }
        for (name, tab, palette) in shots {
            app.panes = PaneLayout(); app.sidePane = tab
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
            if name == "code-artifacts" { app.page = .artifacts; app.artifacts.reload(project: project) }
            if name.hasPrefix("artifact-"), let id = demoArtifacts[String(name.dropFirst(9))] {
                // Each picture shows the viewer's controls in use: the slide editor, a selected passage, a picked
                // area, a formula Nova proposed with the version history open.
                DeckViewer.snapshotEditing = name == "artifact-deck"
                DocViewer.snapshotSelect = name == "artifact-doc" ? "a four-week trial" : nil
                BoardViewer.snapshotPick = name == "artifact-whiteboard" ? ["orders", "bar"] : []
                SheetViewer.snapshotProposal = name == "artifact-sheet" ? ("B8", "=average cups per drink", "=ROUND(AVERAGE(B2:B6),0)") : nil
                app.page = .artifacts
                app.artifacts.open(id)
                app.artifacts.historyShown = name == "artifact-sheet"
                if name == "artifact-deck" { app.artifacts.selection = ArtifactSelection(label: "Slide 2", detail: "slide 2") }
            }
            if name == "code-images" { app.page = .artifacts }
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
            if name.hasPrefix("imagine") {
                app.page = .imagine
                ImagineMain.snapshotSwitcher = name == "imagine-switcher"
                // In memory only: demo images are drawn into the output folder, nothing is saved to Imagine's data.
                if name == "imagine-page" { app.imagine.useDemo([], tab: .chat) }
                else { app.imagine.useDemo(imagineDemo(out), tab: name == "imagine-chats" ? .chats : name == "imagine-images" ? .images : .chat) }
            }
            if name == "shell-projects" { app.page = .projects }
            CoworkHome.snapshotMenu = name == "cowork-menu-model" ? .model : name == "cowork-menu-folder" ? .folder : name == "cowork-menu-add" ? .add : name == "cowork-menu-ask" ? .ask : nil
            if name.hasPrefix("cowork-menu") || name.hasPrefix("chat-menu") { app.coworkCurrent = nil; app.space = .cowork }
            if name.hasPrefix("cowork-made") { app.space = .cowork; app.page = nil; madeDemo(app: app, project: project, name: name) }
            if name == "code-made-sheet" { app.space = nil; app.page = nil; app.openFile(project.appendingPathComponent("invoices.xlsx")) }
            if name.hasPrefix("cowork-flow") {
                var t = SessionRecord(project: project.path)
                t.purpose = "cowork"; t.title = "Invoice reminders"; t.mode = .acceptEdits; t.model = "qwen4"
                t.cowork = CoworkOptions(search: true, staged: true, flow: true)
                func tool(_ n: String, _ title: String, _ d: String, _ out: String) -> TranscriptItem {
                    TranscriptItem(kind: .tool, toolName: n, title: title, detail: d, output: out, status: .done)
                }
                t.items = [TranscriptItem(kind: .user, text: "What's a fair late fee on an invoice in France?"),
                           tool("web_search", "Search the web", "“late payment penalty rate France invoices”", "6 results"),
                           tool("fetch_url", "Read a page", "https://service-public.example.com/late-fees", "4,120 characters"),
                           TranscriptItem(kind: .assistant, text: "Between businesses, the rate on the invoice applies, and there's a fixed charge on top. Check the current rate before you send anything: it changes twice a year ([source](https://service-public.example.com/late-fees)).")]
                if name == "cowork-flow-steps" {
                    t.items += [TranscriptItem(kind: .user, text: "Write a reminder for each late client, and a sheet with the totals"),
                                tool("find", "Find", "layout", "4 entries"), tool("todo_write", "Update tasks", "", "0 of 3 done"),
                                TranscriptItem(kind: .notice, text: "Step 1 of 3: Find the late invoices"), tool("read_document", "Read", "invoices.xlsx", "42 words"),
                                TranscriptItem(kind: .assistant, text: "Two are late: Acme and Globex."),
                                TranscriptItem(kind: .notice, text: "Step 2 of 3: Write the reminders"),
                                TranscriptItem(kind: .tool, toolName: "write_document", title: "Write", detail: "acme-reminder.docx", status: .running)]
                    t.todos = [TodoItem(content: "Find the late invoices", status: "completed"), TodoItem(content: "Write the reminders", status: "in_progress"),
                               TodoItem(content: "Write totals.xlsx", status: "pending")]
                    t.cowork?.approved = true
                }
                let live = AgentSession(record: t, engine: app.engine, settings: app.settings, mcp: app.mcp)
                if name == "cowork-flow-steps" { live.running = true; live.activity = .tool("write_document") }
                app.space = .cowork; app.page = nil; app.coworkCurrent = live
            }
            if name == "cowork-staged" || name == "cowork-live" || name == "cowork-browser" {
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
                if name == "cowork-browser" {
                    // Nova comparing prices on a site: its browser in the task panel.
                    t.items = Array(items.prefix(5)) + [tool("browser_open", "Browse", "https://northwind.example/pricing", "Northwind — Plans"),
                                                       tool("browser_act", "Browser", "click [7] “Compare plans”", "click [7]"),
                                                       TranscriptItem(kind: .tool, toolName: "browser_read", title: "Read the page", detail: "“Team”", status: .running)]
                    t.todos = [TodoItem(content: "Collect Northwind's plans", status: "in_progress"), TodoItem(content: "Write the comparison", status: "pending")]
                    t.items[0].ended = nil
                }
                let live = AgentSession(record: t, engine: app.engine, settings: app.settings, mcp: app.mcp)
                if name == "cowork-live" { live.running = true; live.activity = .tool("write_document") }
                if name == "cowork-browser" {
                    live.running = true; live.activity = .tool("browser_read")
                    let b = PreviewModel(registerShared: false)
                    b.address = "https://northwind.example/pricing"
                    b.webView.loadHTMLString("""
                    <body style="margin:0;font:15px -apple-system;background:#16302b;color:#fff"><div style="padding:28px 24px">
                    <div style="opacity:.7;font-size:13px">Northwind · Pricing</div><h1 style="font:500 34px Georgia;margin:14px 0 6px">One price.<br><i style="color:#9fe0c5">No surprises.</i></h1>
                    <p style="opacity:.8;margin:0 0 18px">Simple pricing, billed monthly.</p><div style="display:flex;gap:10px">
                    <div style="flex:1;background:#b5553b;border-radius:10px;padding:14px">Starter<br><b style="font:500 26px Georgia">$12</b>/mo</div>
                    <div style="flex:1;background:#3d7a70;border-radius:10px;padding:14px;outline:3px solid #f3c6a0">Team<br><b style="font:500 26px Georgia">$29</b>/mo</div>
                    <div style="flex:1;background:#c4913a;border-radius:10px;padding:14px">Business<br><b style="font:500 26px Georgia">$79</b>/mo</div></div></div></body>
                    """, baseURL: URL(string: "https://northwind.example/pricing"))
                    live.browser = b
                }
                app.coworkCurrent = live
            }
            if name == "shell-customize" { app.page = .customize }
            if name == "code-new" {
                // The sidebar's New row in Code: must open an empty code session.
                app.newInMode()
                print("code-new: mode \(app.mode) page \(String(describing: app.page)) current \(app.current?.record.purpose ?? "none") items \(app.current?.record.items.count ?? -1)")
            }
            if name.hasPrefix("layout") {
                app.space = nil; app.beside = nil; app.panes = PaneLayout(); app.settings.transcriptView = name == "layout-verbose" ? .verbose : .normal
                if name == "layout-panes" { app.sidePane = .changes; app.panes.move(.terminal, to: .bottom, of: .changes); app.current?.pendingPlan = nil }
                if name == "layout-panel" { app.sidePane = .changes }
                if name == "layout-files" { app.sidePane = .files; app.filesMode = .problems }
                if name == "layout-beside", let i = app.shell.items.first(where: { $0.title == "Login fix" }) { app.openBeside(i) }
                if name == "layout-btw" {
                    var q = AgentSession.SideQuestion(question: "And which one is faster?")
                    q.earlier = [.init(question: "What does print do here?", answer: "It writes the greeting to the terminal.")]
                    q.answer = "They're the same: `print` is the only call."; q.running = false; q.ended = q.started.addingTimeInterval(3)
                    app.current?.btw = q
                }
                if name == "layout-new" { app.current?.btw = nil; app.newSession(); app.shell.reload(app) }
                if name == "layout-verbose" { app.select(r.id) }
            }
            let root: AnyView
            switch name {
            case "layout-general": root = AnyView(CodeSettingsSheet().frame(height: 820))
            case "layout-companion": root = AnyView(HStack(spacing: 30) { ForEach(0..<4) { FloatingCompanion.sample($0, settings: app.settings) } }.background(Color.white))
            case "layout-welcome": root = AnyView(WelcomeSheet())
            case "layout-quick": QuickEntry.shared.text = "What's on my list today?"; root = AnyView(QuickEntryView(model: .shared))
            default: root = AnyView(CodeRootView())
            }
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

    /// A finished Cowork task that wrote a deck and a workbook and made a spreadsheet artifact.
    @MainActor
    private static func madeDemo(app: CodeApp, project: URL, name: String) {
        let deck = "# Q3 results\nHarbor Coffee · October 2026\n\n## Revenue grew 12% in Q3\n- Revenue **1.24 M€**, up from 1.10 M€ in Q2\n- Three new stores opened on time\n- Online orders now 18% of sales\n\n"
            + "## Two columns: Before and after the loyalty app\n- 2.1 visits a month\n---\n- 3.4 visits a month"
        let book = "## Sheet: Invoices\nClient,Date,Amount,Paid\nAcme,2026-10-01,1200,yes\nGlobex,2026-10-05,2450.5,no\nInitech,2026-10-09,980,yes\nTotal,,=SUM(C2:C4),\n## Sheet: Clients\nClient,City\nAcme,Helsinki\nGlobex,Tampere"
        try? DocumentWriter.pptx(deck, theme: DocTheme.current(), to: project.appendingPathComponent("q3.pptx"), root: project)
        try? DocumentWriter.xlsx(book, theme: DocTheme.current(), to: project.appendingPathComponent("invoices.xlsx"))
        let art = try? ArtifactKinds.save(.sheet, id: nil, title: "Invoices by client", summary: "", content: book, project: project, locked: true).artifact
        var t = SessionRecord(project: project.path)
        t.purpose = "cowork"; t.title = "Q3 pack"; t.mode = .acceptEdits
        t.cowork = CoworkOptions(staged: true); t.cowork?.approved = true
        func tool(_ n: String, _ title: String, _ d: String, _ made: String?) -> TranscriptItem {
            var i = TranscriptItem(kind: .tool, toolName: n, title: title, detail: d, output: "24 KB", status: .done)
            i.made = made.map { [$0] }
            return i
        }
        let user = TranscriptItem(kind: .user, text: "Make a Q3 deck and an invoice workbook")
        t.items = [user, TranscriptItem(kind: .notice, text: "Step 1 of 2: Write the deck"), tool("write_document", "Write", "q3.pptx", "file:q3.pptx"),
                   TranscriptItem(kind: .assistant, text: "Wrote the deck: three slides on revenue and the loyalty app."),
                   TranscriptItem(kind: .notice, text: "Step 2 of 2: Write the workbook"), tool("write_document", "Write", "invoices.xlsx", "file:invoices.xlsx")]
            + (art.map { [tool("create_artifact", "Artifact", $0.title, "artifact:" + $0.id)] } ?? [])
            + [TranscriptItem(kind: .assistant, text: "The invoices come to **4,630.5** in total.")]
        var cp = Checkpoint(itemID: user.id, itemCount: 0, messageCount: 0, todos: [], prompt: user.text)
        cp.shell = [ShellChange(time: 1, command: "Write q3.pptx", created: ["q3.pptx"]), ShellChange(time: 2, command: "Write invoices.xlsx", created: ["invoices.xlsx"])]
        t.checkpoints = [cp]
        t.todos = [TodoItem(content: "Write the deck", status: "completed"), TodoItem(content: "Write the workbook", status: "completed")]
        let live = AgentSession(record: t, engine: app.engine, settings: app.settings, mcp: app.mcp)
        switch name {
        case "cowork-made-deck": live.showMade = MadeRequest(thing: .file(project.appendingPathComponent("q3.pptx")))
        case "cowork-made-sheet":
            let u = project.appendingPathComponent("invoices.xlsx")
            live.showMade = MadeRequest(thing: .file(u))
            live.pointed = Pointed(thing: .file(u), name: "invoices.xlsx", selection: ArtifactSelection(label: "B2:B4", detail: "cells B2:B4"))
        case "cowork-made-artifact": if let art { live.showMade = MadeRequest(thing: .artifact(art.id)) }
        default: break
        }
        app.coworkCurrent = live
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

    /// The board: three options (two drawn), a phone view, a frame picked and one with problems; then a frame with its
    /// layers, really selected, dragged and resized in the page.
    @MainActor
    static func boardShots(app: CodeApp, _ d: DesignProject, out: URL) -> Never {
        DesignCanvas.initialPanel = nil; DesignCanvas.initialMode = .view; DesignCanvas.initialPick = nil; DesignCanvas.initialDraft = nil
        func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        let system = app.systems.first { $0.id == d.systemID }
        var land = d; land.kind = .landing
        DesignStore.save(land)
        DesignStore.writeStarter(in: d.folder, title: "x", kind: .landing)
        app.designs = [land]
        app.open(design: land)
        var board = DesignBoard.load(land)
        let options = board.addOptions(3, land, kind: .landing, system: system)
        func page(_ f: BoardFrame, _ title: String, _ bg: String, _ ink: String, _ font: String) {
            let dir = DesignBoard.folder(f.id, land)
            try? """
            <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(title)</title><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css"><link rel="stylesheet" href="styles.css"></head>
            <body data-kind="landing"><header class="top"><strong>Harbor Coffee</strong><nav><a href="#">Beans</a><a href="#">Visit</a></nav></header>
            <section class="hero"><h1>\(title)</h1><p class="lead">Small-batch coffee, roasted by the water every Tuesday.</p><a class="button" href="#">See this week's beans</a></section>
            <section class="row"><div class="card"><h3>Light</h3><p>Citrus and honey</p></div><div class="card"><h3>Medium</h3><p>Cocoa and plum</p></div><div class="card"><h3>Dark</h3><p>Smoke and molasses</p></div></section>
            <script src="asteral-runtime.js"></script></body></html>
            """.write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
            try? "body{margin:0;background:\(bg);color:\(ink);font-family:\(font)}.top{display:flex;justify-content:space-between;padding:32px 64px}nav{display:flex;gap:24px}a{color:inherit}.hero{padding:110px 64px 90px}h1{font-size:96px;margin:0 0 24px;max-width:900px;line-height:1}.lead{font-size:26px;max-width:560px}.button{display:inline-block;margin-top:24px;padding:16px 28px;border-radius:99px;background:\(ink);color:\(bg);text-decoration:none}.row{display:flex;gap:24px;padding:0 64px;flex-wrap:wrap}.card{flex:1;min-width:220px;border:1px solid currentColor;border-radius:16px;padding:24px}@media(max-width:600px){h1{font-size:54px}.top,.hero,.row{padding-left:24px;padding-right:24px}}"
                .write(to: dir.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
        }
        page(options[0], "Morning at the pier", "#F6EFE4", "#3B2A20", "Georgia, serif")
        page(options[1], "Night roast", "#14202B", "#F2D8A7", "'Helvetica Neue', sans-serif")
        FrameCheck(issues: ["Low contrast text: frame 1: a \"Visit\" ratio 3.1", "At 390 wide (mobile) the page scrolls horizontally: make the layout responsive."]).save(DesignBoard.folder(options[1].id, land))
        _ = board.nameOptions(land)
        board.save(land)
        app.openFrame = nil
        let host = NSHostingView(rootView: CodeRootView().environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 860)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func shot(_ name: String, web: WKWebView? = nil) {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
            guard let web else { return }
            // Page content isn't in cacheDisplay's picture: the web view's own snapshot goes beside it.
            var img: NSImage?, done = false
            web.takeSnapshot(with: nil) { i, _ in img = i; done = true }
            let t = Date(); while !done, Date().timeIntervalSince(t) < 4 { wait(0.05) }
            try? img?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + "-page.png"))
        }
        wait(6); shot("board-options")
        // Picked, with a phone view beside it and an empty post.
        for i in board.frames.indices where board.frames[i].id == options[1].id { board.frames[i].picked = true; board.frames[i].option = nil }
        if let b = board.frames.first(where: { $0.id == options[1].id }) { board.addView(of: b, width: 390) }
        board.add(land, name: "Launch post", kind: .social, system: system)
        board.save(land)
        wait(4); shot("board-set")
        DesignCanvas.initialMode = .edit
        app.openFrame = options[0].id
        wait(3)
        func find(_ v: NSView) -> WKWebView? { if let w = v as? WKWebView { return w }; for s in v.subviews { if let w = find(s) { return w } }; return nil }
        if let web = find(host) {
            web.evaluateJavaScript("typeof __asteralCanvas + ' ' + document.documentElement.className + ' ' + document.scripts.length + ' ' + location.href.slice(-60)") { r, e in print("page:", r ?? "", e ?? "") }
            web.evaluateJavaScript("__asteralCanvas.select(0, [['section',1],['h1',1]], false); __asteralCanvas.layers(); 'ok'") { r, e in print("select:", r ?? "", (e as NSError?)?.userInfo ?? "") }
            wait(1); shot("board-edit", web: web)
            web.evaluateJavaScript("""
            (() => { const h = document.querySelector('h1'), r = h.getBoundingClientRect();
              const ev = (t, x, y) => h.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0, metaKey: true }));
              ev('mousedown', r.left + 20, r.top + 20); ev('mousemove', r.left + 60, r.top + 45); ev('mousemove', r.left + 80, r.top + 60); ev('mouseup', r.left + 80, r.top + 60); })()
            """, completionHandler: nil)
            wait(0.8)
            print("moved:", CanvasEdits.load(land).map { "\($0.selector) \($0.props)" })
            web.evaluateJavaScript("""
            (() => { const s = document.querySelector('.asteral-handle.se'), r = s.getBoundingClientRect();
              const ev = (t, x, y, el) => el.dispatchEvent(new MouseEvent(t, { bubbles: true, cancelable: true, clientX: x, clientY: y, button: 0, metaKey: true }));
              ev('mousedown', r.left, r.top, s); ev('mousemove', r.left - 100, r.top + 40, document.body); ev('mouseup', r.left - 100, r.top + 40, document.body); })()
            """, completionHandler: nil)
            wait(0.8)
            print("resized:", CanvasEdits.load(land).map { "\($0.selector) \($0.props)" })
            shot("board-edited", web: web)
        } else { print("no page") }
        DesignStore.delete(land); DesignHistory.delete(land)
        exit(0)
    }

    @MainActor
    static func designShot(app: CodeApp, out: URL, dark: Bool, args: [String]) -> Never {
        if args.contains("--home") { DesignHomeSnapshot.run(app: app, out: out, dark: dark, args: args) }
        app.enterDesign()
        if args.contains("--system-generating") || args.contains("--system-review") { DesignSystemShots.run(app: app, out: out, dark: dark, args: args) }
        let system = app.systems.first { $0.id == "builtin-nebula" }!
        let d = app.newDesign(title: args.contains("--landing") ? "Tidewater landing page" : args.contains("--motion") ? "Pixel sting" : "Asteral pitch",
                              kind: args.contains("--landing") ? .landing : args.contains("--motion") ? .motion : .slides, system: system, prompt: "")
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css"><link rel="stylesheet" href="styles.css"></head>
        <body data-kind="slides">
        <section class="slide title"><div class="kicker">Asteral · 2026</div><h1>Your models.<br>Your Mac.</h1><p>A private AI studio for code and design, running Qwen 4 locally.</p><aside class="notes"><p>Open with the promise: everything runs on your own Mac.</p><p>Pause after the tagline.</p></aside></section>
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
        if args.contains("--motion") { try? MotionTest.pixelPiece().write(to: d.entry, atomically: true, encoding: .utf8) }
        else if !args.contains("--empty") { try? html.write(to: d.entry, atomically: true, encoding: .utf8) }
        DesignEditing.saveComments([
            DesignComment(frame: 2, path: "div.grid > div.card:nth-of-type(2) > b", label: "b \"132K\"", text: "Make the middle stat the hero: larger and lilac"),
            DesignComment(frame: 1, path: "h1", label: "h1 \"Your models. Your Mac.\"", text: "Tighten the line height a little", status: .sent),
            DesignComment(frame: 1, path: "p", label: "p \"A private AI studio…\"", text: "Shorter subtitle, one line"),
        ], d)
        if !args.contains("--asktweaks") { try? DesignEditing.tweaksJSON([
            DesignTweak(name: "--hero-size", label: "Title size", type: "range", min: 96, max: 200, step: 2, unit: "px", options: nil, value: "150"),
            DesignTweak(name: "--color-accent", label: "Accent", type: "color", min: nil, max: nil, step: nil, unit: nil, options: nil, value: "#D6C8F4"),
            DesignTweak(name: "--card-radius", label: "Card radius", type: "range", min: 0, max: 48, step: 2, unit: "px", options: nil, value: "28"),
        ]).write(to: DesignEditing.tweaksURL(d), atomically: true, encoding: .utf8) }
        DesignCanvas.initialPanel = args.contains("--nopanel") || args.contains("--edit") ? nil : args.contains("--tweaks") || args.contains("--asktweaks") ? .tweaks : .comments
        DesignCanvas.initialMode = args.contains("--comment") ? .comment : args.contains("--edit") ? .edit : .view
        DesignCanvas.initialPick = args.contains("--edit") ? CanvasPick(["chain": [["h1", 1]], "frame": 1, "label": "h1 \"Your models. Your Mac.\"", "text": false,
            "x": 60, "y": 120, "w": 420, "h": 140,
            "styles": ["color": "rgb(58, 47, 94)", "background": "rgba(0, 0, 0, 0)", "fontSize": 150, "fontWeight": 600, "lineHeight": 153,
                       "letterSpacing": 0, "paddingV": 0, "paddingH": 0, "radius": 0, "opacity": 1, "width": 1640, "translate": "none"]], zoom: 1) : nil
        if args.contains("--edit") {
            CanvasEdits.save([CanvasEdits.Rule(selector: "[data-asteral-frame=\"1\"] > h1:nth-of-type(1)", label: "h1", props: ["color": "#5B3FB0", "letter-spacing": "-2px"])], d)
        }
        DesignCanvas.initialWidth = args.firstIndex(of: "--device").flatMap { i in i + 1 < args.count ? Double(args[i + 1]).map { CGFloat($0) } : nil }
        DesignCanvas.initialDraft = args.contains("--comment")
            ? (DesignComment(frame: 2, path: "div.grid > div.card:nth-of-type(1) > b", label: "b \"64 tok/s\"", text: "Add a small up-arrow icon"), CGRect(x: 70, y: 420, width: 90, height: 24))
            : nil
        try? css.write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
        if let s = app.designSession, !args.contains("--empty") {
            s.record.items = [
                TranscriptItem(kind: .user, text: args.contains("--landing")
                    ? "A landing page for \"Tidewater\", an iPhone app that gives small-boat sailors tide and current predictions that work offline.\n\nAudience: weekend sailors and kayakers, 30–60, who care about safety more than gadgets."
                    : "A two-slide teaser deck for Asteral"),
                TranscriptItem(kind: .tool, toolName: "write_file", title: "Write", detail: "index.html", status: .done, added: 9),
                TranscriptItem(kind: .tool, toolName: "inspect_design", title: "Inspect layout", output: "No layout issues found.", status: .done),
                TranscriptItem(kind: .assistant, text: "Made a two-slide teaser on the Nebula system: a lilac title slide and a three-stat slide. Next, we could add a product screenshot slide or try a darker cover."),
            ]
            if args.contains("--todos") {
                s.record.todos = [
                    TodoItem(content: "Title slide with the tagline", status: "completed"),
                    TodoItem(content: "Three-stat slide", status: "completed"),
                    TodoItem(content: "Product screenshot slide", status: "in_progress"),
                    TodoItem(content: "Check the layout", status: "pending"),
                ]
            }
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
                ("sheet-new-design", AnyView(NewDesignSheet()), CGSize(width: 640, height: 640)),
                ("sheet-new-design-options", AnyView(NewDesignSheet.withOptions()), CGSize(width: 640, height: 640)),
                ("sheet-new-system", AnyView(NewSystemSheet()), CGSize(width: 720, height: 720)),
                ("sheet-new-system-filled", AnyView(NewSystemSheet.demo()), CGSize(width: 720, height: 720)),
                ("sheet-handoff", AnyView(HandoffSheet(design: d)), CGSize(width: 580, height: 480)),
                ("sheet-handoff-agents", AnyView(HandoffSheet(design: d, target: .agents)), CGSize(width: 580, height: 560)),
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
        if args.contains("--board") { boardShots(app: app, d, out: out) }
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
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("design\(args.contains("--motion") ? "-motion" : "")\(args.contains("--empty") ? "-empty" : "")\(args.contains("--tweaks") ? "-tweaks" : "")\(args.contains("--asktweaks") ? "-asktweaks" : "")\(args.contains("--comment") ? "-comment" : "")\(args.contains("--edit") ? "-edit" : "")\(args.contains("--todos") ? "-todos" : "")\(args.contains("--inputs") ? "-inputs" : "")\(args.contains("--nopanel") ? "-nopanel" : "")-\(Int(dw))\(dark ? "-dark" : "").png"))
        }
        let renderer = DesignRenderer()
        let sem = Task { @MainActor in
            let images = await renderer.images(d)
            for (label, img) in images {
                if let t = img.tiffRepresentation, let r = NSBitmapImageRep(data: t) {
                    try? r.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("design-\(label).png"))
                }
            }
            if args.contains("--presenter") {
                // The speaker's window while presenting with notes.
                let m = PresenterNotesModel(title: d.title, count: max(2, images.count),
                                            notes: ["Open with the promise: everything runs on your own Mac.\n\nPause after the tagline.", ""])
                // Offscreen web captures can come back empty here: draw stand-in slides so the layout shows.
                for i in 0..<max(2, images.count) {
                    m.images[i] = NSImage(size: NSSize(width: 1920, height: 1080), flipped: false) { r in
                        (i == 0 ? Palette.nsHex(0xD6C8F4) : Palette.nsHex(0xFBFAF7)).setFill(); r.fill()
                        ("Slide \(i + 1)" as NSString).draw(at: NSPoint(x: 140, y: 820), withAttributes: [.font: NSFont.systemFont(ofSize: 120, weight: .semibold), .foregroundColor: Palette.nsHex(0x3A2F5E)])
                        return true
                    }
                }
                m.started = Date().addingTimeInterval(-754)
                let host = NSHostingView(rootView: PresenterNotesView(model: m))
                host.frame = NSRect(x: 0, y: 0, width: 1200, height: 720)
                let w = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = host
                w.appearance = NSAppearance(named: .darkAqua)
                try? await Task.sleep(nanoseconds: 800_000_000)
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("design-presenter-notes.png"))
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
