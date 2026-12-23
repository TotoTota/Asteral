import AppKit
import AsteralBrand
import CryptoKit
import Foundation

/// `--m5-test <dir>`: milestone 5 behaviour of Asteral Code, headlessly, against the scripted mock in
/// scripts/m5-mock.mjs (started and stopped by the test). Everything it creates lives in <dir>, which is wiped first.
enum M5Test {
    nonisolated(unsafe) static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }

    /// Every file under `root` (except .asteral) → SHA-256 of its bytes; folders → "dir".
    static func tree(_ root: URL) -> [String: String] {
        var out: [String: String] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return out }
        let base = root.standardizedFileURL.path
        for case let u as URL in e {
            if u.lastPathComponent == ".asteral" { e.skipDescendants(); continue }
            let rel = String(u.standardizedFileURL.path.dropFirst(base.count + 1))
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { out[rel] = "dir"; continue }
            let data = (try? Data(contentsOf: u)) ?? Data()
            out[rel] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return out
    }

    static func write(_ text: String, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func mockLog(_ url: URL) -> [[String: Any]] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: args.first ?? CodePaths.root.appendingPathComponent(".scratch/m5").path).standardizedFileURL
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let log = dir.appendingPathComponent("mock.log")
        let started = Date()
        CodeSettings.readOnly = true
        ProjectMemory.userFileOverride = dir.appendingPathComponent("user/ASTERAL.md")

        let mock = Process()
        mock.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        mock.arguments = ["node", CodePaths.root.appendingPathComponent("scripts/m5-mock.mjs").path, "7777", log.path]
        mock.standardOutput = FileHandle.nullDevice
        try? mock.run()
        var created: [UUID] = []

        func session(_ project: URL, effort: String = "medium", mode: AgentMode = .auto) -> AgentSession {
            var r = SessionRecord(project: project.path)
            r.mode = mode
            r.effort = effort
            created.append(r.id)
            return AgentSession(record: r, engine: engine, settings: settings, mcp: MCPManager())
        }
        let engine = EngineConnection()
        let settings = CodeSettings()
        settings.verifyAfterEdits = false
        settings.finalReview = false

        func turn(_ s: AgentSession, _ prompt: String) async {
            s.send(prompt)
            while s.running {
                if s.pendingPermission != nil { s.answer(.once) }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }

        Task { @MainActor in
            for _ in 0..<40 where engine.state != .ready { try? await Task.sleep(nanoseconds: 250_000_000); await engine.poll() }
            print("Milestone 5 test (engine \(engine.state))")

            // 2. Auto effort from Asteral Code: "auto" goes to the gateway, its choice comes back, overrides last one turn.
            do {
                let p = dir.appendingPathComponent("effort"); try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                let s = session(p, effort: "auto")
                await turn(s, "m5 effort: hello")
                // The agent's requests only (the title request runs alongside and may land last).
                var entries = mockLog(log).filter { $0["scenario"] as? String == "m5 effort" && ($0["tools"] as? Int ?? 0) > 0 }
                check(entries.last?["effort"] as? String == "auto" && s.turnEffort == .xhigh && s.displayEffort == .xhigh,
                      "auto effort: Asteral Code sends auto and shows the gateway's choice (\(s.turnEffort?.rawValue ?? "none"))")
                s.effortOverride = .low
                await turn(s, "m5 effort: again")
                entries = mockLog(log).filter { $0["scenario"] as? String == "m5 effort" && ($0["tools"] as? Int ?? 0) > 0 }
                check(entries.last?["override"] as? String == "low" && s.effortOverride == nil && s.turnEffort == .low,
                      "auto effort: a one-turn override is sent with that turn and cleared after it")
            }

            // 5. Rewind: five edited files and a command that creates and deletes files, restored byte for byte.
            do {
                let p = dir.appendingPathComponent("rewind")
                for i in 1...5 { write("line one\nline two \(i)\n", p.appendingPathComponent("f\(i).txt")) }
                var bytes = Data(count: 4096); for i in 0..<4096 { bytes[i] = UInt8((i * 37 + 11) % 256) }
                try? bytes.write(to: p.appendingPathComponent("old.bin"))
                write("keep me\n", p.appendingPathComponent("olddir/x.txt"))
                let before = tree(p)
                let s = session(p)
                await turn(s, "m5 rewind: edit and shuffle")
                let after = tree(p)
                let edited = (1...5).allSatisfy { ((try? String(contentsOf: p.appendingPathComponent("f\($0).txt"), encoding: .utf8)) ?? "").contains("LINE ONE edited") }
                check(edited && after["gen/deep/new.txt"] != nil && after["old.bin"] == nil && after["f2.bak"] != nil && after["olddir"] == nil,
                      "the turn edited 5 files and its command created and deleted files")
                let cp = s.record.checkpoints.last
                check((cp?.shell?.count ?? 0) == 1 && (cp?.files.count ?? 0) == 5, "the checkpoint holds the 5 edits and the command's changes")
                let prompt = s.undoLastTurn()
                let restored = tree(p)
                check(restored == before, "Undo last turn restores the tree byte for byte (\(restored.count) of \(before.count) entries match: \(restored == before))")
                if restored != before {
                    let diff = Set(restored.keys).symmetricDifference(before.keys).union(before.keys.filter { restored[$0] != before[$0] })
                    print("    differing: \(diff.sorted().prefix(8))")
                }
                check(prompt == "m5 rewind: edit and shuffle" && s.record.items.isEmpty, "the conversation is rewound and the prompt comes back")
                s.redoRewind()
                check(tree(p) == after && s.record.items.count > 1, "Redo brings the turn back, files and conversation")
                _ = s.undoLastTurn()
                s.send("a new message")
                while s.running { try? await Task.sleep(nanoseconds: 30_000_000) }
                check(s.redo == nil, "sending a new message ends Redo")
            }

            // 8. ASTERAL.md: precedence, @imports, user file, nested folders as messages, # notes, frozen prefix.
            do {
                let p = dir.appendingPathComponent("memory")
                write("# Rules\nUse tabs.\n@docs/style.md\n", p.appendingPathComponent("ASTERAL.md"))
                write("STYLE-IMPORTED: wrap at 100 columns.\n", p.appendingPathComponent("docs/style.md"))
                write("AGENTS-IGNORED\n", p.appendingPathComponent("AGENTS.md"))
                write("NESTED-RULE: files in sub use snake_case.\n", p.appendingPathComponent("sub/ASTERAL.md"))
                write("inner\n", p.appendingPathComponent("sub/inner.txt"))
                write("USER-LEVEL: answer in British English.\n", ProjectMemory.userFile)
                let s = session(p)
                await turn(s, "m5 memory: read the inner file")
                let system = s.record.systemPrompt ?? ""
                check(system.contains("STYLE-IMPORTED") && system.contains("USER-LEVEL") && !system.contains("AGENTS-IGNORED"),
                      "ASTERAL.md wins over AGENTS.md, @imports expand, and the user-level file loads")
                let tools = s.record.messages.filter { $0.role == "tool" }.map(\.content)
                check(tools.count == 2 && tools[0].contains("NESTED-RULE") && !tools[1].contains("NESTED-RULE"),
                      "a subfolder's ASTERAL.md arrives once, appended to the tool result")
                check(s.record.memoryFiles.contains { $0.hasSuffix("sub/ASTERAL.md") } && s.record.memoryFiles.count == 3,
                      "the context popover lists the loaded memory files (\(s.record.memoryFiles.count))")
                s.send("# always run make lint before finishing")
                let memory = (try? String(contentsOf: p.appendingPathComponent("ASTERAL.md"), encoding: .utf8)) ?? ""
                check(memory.hasSuffix("- always run make lint before finishing\n"), "# note appends the line to ASTERAL.md")
                await turn(s, "m5 memory: again")
                let entries = mockLog(log).filter { $0["scenario"] as? String == "m5 memory" && ($0["tools"] as? Int ?? 0) > 0 }
                let systems = Set(entries.compactMap { $0["system"] as? String })
                check(systems.count == 1 && entries.count >= 5, "the system prompt stayed byte-identical across \(entries.count) requests")
                check((entries.last?["lastUser"] as? String ?? "").contains("always run make lint"),
                      "the note reaches the model as part of the next message, not the system prompt")
            }

            // 7. Verify loop: quick check per edit batch, structured failures, a strategy change on a repeat.
            do {
                let p = dir.appendingPathComponent("verify")
                write("x = 1\nBUG = True\n", p.appendingPathComponent("app.py"))
                write("grep -q BUG app.py && { echo 'app.py:2: error: BUG is still defined'; exit 1; } || exit 0\n",
                      p.appendingPathComponent(".asteral/verify.sh"))
                settings.verifyAfterEdits = true
                settings.runTests = false
                settings.quickChecks = true
                let s = session(p, effort: "auto")
                await turn(s, "m5 verify: fix the bug")
                settings.verifyAfterEdits = false
                let entries = mockLog(log).filter { $0["scenario"] as? String == "m5 verify" && ($0["tools"] as? Int ?? 0) > 0 }
                let quick = entries.contains { ($0["lastTool"] as? String ?? "").contains("[Quick check after these edits: failed]") }
                check(quick && s.record.items.contains { $0.title == "Quick check failed" }, "a syntax error is caught by the quick check right after its edit batch")
                let feedback = entries.compactMap { $0["lastUser"] as? String }.filter { $0.contains("The project checks failed") }
                check(Set(feedback).count == 2 && feedback[0].contains("`app.py:2`") && feedback[0].contains("> 2 | BUG = True"),
                      "check failures come back structured: file, line, message and the failing code")
                let messages = s.record.messages.filter { $0.role == "user" }.map(\.content)
                check(messages.contains { $0.contains("What your previous attempt changed") && $0.contains("+ x = 2") },
                      "the report says what the previous attempt changed")
                let repeated = messages.contains { $0.contains("same failure as before") && $0.contains("Change strategy") }
                let escalated = entries.filter { ($0["lastUser"] as? String ?? "").contains("x = 2") }.allSatisfy { $0["override"] as? String == "xhigh" }
                check(repeated && escalated,
                      "the same failure twice changes strategy and escalates Auto to XHigh")
                check(s.record.items.last { $0.kind == .verify }?.title == "Checks passed" && s.verifyStats.fixRounds == 2,
                      "the third attempt passes (\(s.verifyStats.fixRounds) fix rounds)")
            }

            // 6. preview_screenshot: element and full-page captures, downscaled, shown in the tool card and Images,
            // sent to the model with vision on; text and an outline with vision off.
            do {
                let p = dir.appendingPathComponent("preview")
                write("<!doctype html><html><head><link rel=stylesheet href=style.css></head><body><header><nav><a href='#'>Home</a></nav></header>" +
                      "<main><h1>Hello tides</h1><p>" + String(repeating: "Tide tables for the harbour. ", count: 200) + "</p><button>Book</button></main></body></html>",
                      p.appendingPathComponent("index.html"))
                write("h1 { color: red; font-size: 64px; }\n", p.appendingPathComponent("style.css"))
                let s = session(p)
                await turn(s, "m5 preview: make the heading blue and check it")
                let shots = s.record.items.filter { $0.toolName == "preview_screenshot" }
                let images = shots.compactMap { $0.images?.first }.compactMap { NSImage(contentsOfFile: $0) }
                let sizes = images.map { img -> CGFloat in let r = img.representations.first!; return CGFloat(max(r.pixelsWide, r.pixelsHigh)) }
                check(shots.count == 2 && images.count == 2 && sizes.allSatisfy { $0 <= 1024 && $0 > 100 },
                      "preview_screenshot captures an element and a full phone-width page, about 1024 px on the long edge (\(sizes.map { Int($0) }))")
                // The element shot is the h1: mostly blue text now.
                if let rep = images.first.flatMap({ NSBitmapImageRep(data: $0.tiffRepresentation ?? Data()) }) {
                    var blue = 0, red = 0
                    for x in stride(from: 0, to: rep.pixelsWide, by: 2) { for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
                        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if c.blueComponent > 0.6 && c.redComponent < 0.4 { blue += 1 }
                        if c.redComponent > 0.6 && c.blueComponent < 0.4 { red += 1 }
                    } }
                    check(blue > 50 && red == 0, "the capture shows the CSS change (blue pixels \(blue), red \(red))")
                }
                let entries = mockLog(log).filter { $0["scenario"] as? String == "m5 preview" && ($0["tools"] as? Int ?? 0) > 0 }
                check(entries.contains { ($0["images"] as? Int ?? 0) >= 1 }, "with vision on, the screenshot reaches the model in the next message")
                let library = LibraryImage.collect([s.record]).filter { $0.source == .screenshot }
                check(library.count == 2, "screenshots appear in Library → Images (\(library.count))")
                let off = await PreviewShot().capture(url: p.appendingPathComponent("index.html"), width: 1280, height: 800, phone: false, mode: "viewport", selector: nil)
                check(off.outline.contains("h1: Hello tides") && off.outline.contains("button: Book") && off.outline.contains("link: Home") && off.text.contains("Tide tables"),
                      "with vision off, the page's text and an accessibility outline stand in")
            }

            // 9. Design tokens: tokens.json as the source, CSS/JSON/Tailwind out, lint and swap, live propagation.
            do {
                let nebula = DesignTokens.parse(css: BuiltInSystems.nebula.tokens)
                let again = DesignTokens.parse(css: nebula.css())
                check(!nebula.color.isEmpty && !nebula.space.isEmpty && !nebula.text.isEmpty && again == nebula,
                      "tokens: Nebula's tokens.css parses into structured tokens and regenerates identically (\(nebula.all.count) tokens)")
                let sysFolder = dir.appendingPathComponent("system"); try? fm.createDirectory(at: sysFolder, withIntermediateDirectories: true)
                write(":root { --color-text: #3A2F5E; --color-accent: #C9B8F0; --space-2: 8px; --space-4: 16px; --text-base: 16px; --text-lg: 20px; }\n" +
                      "@media (prefers-color-scheme: dark) { :root { --color-text: #EFEAFB; } }\n", sysFolder.appendingPathComponent("tokens.css"))
                var tokens = DesignTokens.sync(sysFolder)
                check(fm.fileExists(atPath: sysFolder.appendingPathComponent("tokens.json").path) && tokens?.color["text"]?.dark == "#EFEAFB",
                      "tokens: an existing tokens.css becomes tokens.json, light and dark")
                tokens?.color["accent"]?.light = "#7B61C9"
                try? tokens!.json().write(to: DesignTokens.file(sysFolder))
                try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: DesignTokens.file(sysFolder).path)
                DesignTokens.sync(sysFolder)
                let css = (try? String(contentsOf: sysFolder.appendingPathComponent("tokens.css"), encoding: .utf8)) ?? ""
                check(css.contains("--color-accent: #7B61C9;") && css.contains("prefers-color-scheme: dark"), "tokens: tokens.css is regenerated when tokens.json changes")
                let tw = tokens!.tailwind()
                check(tw.contains("'accent': 'var(--color-accent)'") && tw.contains("'4': 'var(--space-4)'") && tw.contains("fontSize"),
                      "tokens: exports CSS variables, JSON and a Tailwind config")
                let designDir = dir.appendingPathComponent("tokendesign"); try? fm.createDirectory(at: designDir, withIntermediateDirectories: true)
                write(".title { color: #3a2f5e; padding: 13px 16px; font-size: 15px; background: #FF0000; }\n.ok { margin: var(--space-2); }\n",
                      designDir.appendingPathComponent("styles.css"))
                write("<p style=\"color: #C9B8F0\">x</p>", designDir.appendingPathComponent("index.html"))
                let issues = TokenLint.scan(folder: designDir, tokens: tokens!)
                let kinds = Set(issues.map(\.kind))
                check(kinds == [.color, .spacing, .fontSize] && issues.count == 5 && issues.first { $0.value == "#3a2f5e" }?.exact == true,
                      "inspect: raw hex colors, off-scale spacing and unknown font sizes are flagged (\(issues.count): \(issues.map(\.value)))")
                for (file, group) in Dictionary(grouping: issues, by: \.file) {
                    let u = designDir.appendingPathComponent(file)
                    try? TokenLint.applied(group, to: (try? String(contentsOf: u, encoding: .utf8)) ?? "").write(to: u, atomically: true, encoding: .utf8)
                }
                let fixed = (try? String(contentsOf: designDir.appendingPathComponent("styles.css"), encoding: .utf8)) ?? ""
                check(TokenLint.scan(folder: designDir, tokens: tokens!).isEmpty && fixed.contains("color: var(--color-text)") && fixed.contains("padding: var(--space-4) 16px"),
                      "inspect: one click swaps each value for its token")
                check(TokenLint.report(issues).contains("use var(--color-text)"), "inspect_design reports the issues with the token to use")
            }

            // 10. Live canvas: an edit lands on the canvas in place within 500 ms, no reload, scroll kept, highlighted.
            do {
                var d = DesignProject(title: "M5 live", kind: .landing, systemID: "builtin-nebula", sessionID: UUID())
                d.id = UUID()
                try? fm.createDirectory(at: d.folder, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: d.folder) }
                let body = (1...40).map { "<section><h2>Section \($0)</h2><p>Text for section \($0).</p></section>" }.joined()
                write("<!doctype html><html><head><title>Live</title><link rel=stylesheet href=styles.css></head><body>\(body)</body></html>", d.entry)
                write("h2 { color: rgb(255, 0, 0); }\n", d.folder.appendingPathComponent("styles.css"))
                let canvas = CanvasModel()
                let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1200, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
                canvas.webView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
                window.contentView = canvas.webView
                canvas.load(d)
                for _ in 0..<100 where !canvas.loaded { try? await Task.sleep(nanoseconds: 50_000_000) }
                func js(_ code: String) async -> Any? { try? await canvas.webView.evaluateJavaScript(code) }
                _ = await js("window.scrollTo(0, 900); window.__marker = 42; 1")
                let loadsBefore = canvas.loads
                write("<!doctype html><html><head><title>Live</title><link rel=stylesheet href=styles.css></head><body><h1 id=\"fresh\">Fresh heading</h1>\(body)</body></html>", d.entry)
                let t0 = Date()
                canvas.apply(d.entry, design: d)
                var seen = false
                for _ in 0..<100 { if (await js("!!document.getElementById('fresh')") as? Bool) == true { seen = true; break }; try? await Task.sleep(nanoseconds: 10_000_000) }
                let ms = Date().timeIntervalSince(t0) * 1000
                let marker = await js("window.__marker") as? Int
                let scrollY = await js("window.scrollY") as? Double ?? 0
                let flashed = await js("document.getElementById('fresh').classList.contains('asteral-changed')") as? Bool
                check(seen && ms < 500, String(format: "live canvas: a new h1 shows %.0f ms after the edit lands (limit 500)", ms))
                check(marker == 42 && canvas.loads == loadsBefore, "live canvas: patched in place, no reload and no flash")
                check(abs(scrollY - 900) < 120, "live canvas: no scroll jump (scrollY \(Int(scrollY)) after 900)")
                check(flashed == true, "live canvas: the new element is briefly highlighted")
                // A file still streaming in: the last complete state, marked as updating.
                let partial = #"{"path": "index.html", "content": "<!doctype html><html><body><h1 id=\"fresh\">Fresh heading</h1><h2 id=\"half\">Streaming tit"#
                canvas.stream(tool: "write_file", arguments: partial, design: d)
                try? await Task.sleep(nanoseconds: 400_000_000)
                let half = await js("(document.getElementById('half') || {}).textContent") as? String
                let marker2 = await js("window.__marker") as? Int
                check(half == "Streaming tit" && canvas.updating && marker2 == 42,
                      "live canvas: a file still being written renders its last complete state, marked as updating")
                canvas.apply(d.entry, design: d)
                try? await Task.sleep(nanoseconds: 200_000_000)
                let halfGone = await js("!!document.getElementById('half')") as? Bool
                check(!canvas.updating && halfGone == false, "live canvas: the finished write replaces the streamed preview")
                write("h2 { color: rgb(0, 0, 255); }\n", d.folder.appendingPathComponent("styles.css"))
                canvas.apply(d.folder.appendingPathComponent("styles.css"), design: d)
                try? await Task.sleep(nanoseconds: 400_000_000)
                let color = await js("getComputedStyle(document.querySelector('h2')).color") as? String
                let marker3 = await js("window.__marker") as? Int
                check(color == "rgb(0, 0, 255)" && marker3 == 42, "live canvas: a stylesheet edit swaps in place (\(color ?? "?"))")
                check(LivePreview.closeOpenTags("<main><section><h2>Hi</h2><p>Par") == "<main><section><h2>Hi</h2><p>Par</p></section></main>"
                      && LivePreview.closeOpenTags("<div><img src=a.png><p>x</p><spa") == "<div><img src=a.png><p>x</p></div>",
                      "live canvas: open tags are closed in a copy, an unfinished tag is cut")
            }

            // 11. Cowork: 20 mixed files, "sort these by client and write a one-page summary per client".
            do {
                let p = dir.appendingPathComponent("cowork")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                for client in ["acme", "globex", "initech"] {
                    let name = client.capitalized
                    for f in ["contract.docx", "invoice.xlsx", "notes.md", "report.pdf", "data.csv", "memo.txt", "brief.docx"] where !(client == "initech" && f == "brief.docx") {
                        let url = p.appendingPathComponent("\(client)-\(f)")
                        let md = "# \(name) \(f)\n\nClient: \(name). This \(f) belongs to the client \(name).\n"
                        switch url.pathExtension {
                        case "docx", "pdf": try? await DocumentWriter.write(md, format: url.pathExtension, to: url)
                        case "xlsx": try? await DocumentWriter.write("Client,Amount\n\(name),1200\n", format: "xlsx", to: url)
                        case "csv": write("client,amount\n\(name),300\n", url)
                        default: write(md, url)
                        }
                    }
                }
                let before = tree(p)
                check(before.count == 20, "cowork: a folder of 20 mixed files (docx, xlsx, pdf, md, csv, txt)")
                check(DocumentText.markdown(p.appendingPathComponent("acme-invoice.xlsx"))?.contains("Acme") == true
                      && DocumentText.markdown(p.appendingPathComponent("globex-report.pdf"))?.contains("Globex") == true
                      && DocumentText.markdown(p.appendingPathComponent("initech-contract.docx"))?.contains("Initech") == true,
                      "cowork: Word, Excel and PDF files are read as text")
                var r = SessionRecord(project: p.path)
                r.purpose = "cowork"; r.mode = .ask; r.cowork = CoworkOptions()
                created.append(r.id)
                let s = AgentSession(record: r, engine: engine, settings: settings, mcp: MCPManager())
                var asked = 0
                s.send("m5 cowork: sort these by client and write a one-page summary per client")
                while s.running {
                    if s.pendingPermission != nil { asked += 1; s.answer(.once) }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                let names = s.record.items.filter { $0.kind == .tool }.compactMap(\.toolName)
                check(!names.contains("bash") && s.record.systemPrompt?.contains("There is no web access") == true,
                      "cowork: no shell and no web unless the task enables it")
                check(asked == 26, "cowork: every write, move and new folder asked first (\(asked) of 26)")
                let changes = s.coworkChanges
                check(changes.count == 26, "cowork: the changes form a reviewable list (\(changes.count): 3 folders, 20 moves, 3 summaries)")
                let after = tree(p)
                let sorted = ["Acme": 8, "Globex": 8, "Initech": 7].allSatisfy { client, n in after.keys.filter { $0.hasPrefix(client + "/") }.count == n }
                check(sorted && after.keys.filter { !$0.contains("/") && $0 != "Acme" && $0 != "Globex" && $0 != "Initech" }.isEmpty,
                      "cowork: every file is sorted into its client's folder")
                let summary = DocumentText.markdown(p.appendingPathComponent("Acme/Acme summary.docx")) ?? ""
                check(s.coworkResults.count == 3 && summary.contains("Acme summary") && summary.contains("1200"),
                      "cowork: the summaries are real Word files in each folder (\(s.coworkResults.map(\.lastPathComponent)))")
                if let move = changes.first(where: { $0.title.hasPrefix("Move globex-memo") }) {
                    s.undo(move)
                    check(fm.fileExists(atPath: p.appendingPathComponent("globex-memo.txt").path) && s.coworkChanges.count == 25, "cowork: Undo on one change puts that file back")
                    s.keep(s.coworkChanges[0])
                    check(s.coworkChanges[0].kept, "cowork: Keep marks a change as reviewed")
                    s.record.cowork?.kept = []
                }
                s.undoAll()
                let restored = tree(p)
                check(restored == before, "cowork: Undo all restores the folder byte for byte (\(restored.count) of \(before.count) entries)")
                if restored != before { print("    differing: \(Set(restored.keys).symmetricDifference(before.keys).sorted().prefix(8))") }
            }

            // 11a. Code plan mode: approving a plan starts the work at once, from the same prompt prefix.
            do {
                let p = dir.appendingPathComponent("plan")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                write("hello\n", p.appendingPathComponent("f.txt"))
                let s = session(p, mode: .plan)
                s.send("m5 plan: change hello to bye")
                let deadline = Date().addingTimeInterval(60)
                var approved = false
                while (s.running || !approved) && Date() < deadline {
                    if s.pendingPlan != nil { approved = true; s.answerPlan(approve: true, mode: .acceptEdits) }
                    if s.pendingPermission != nil { s.answer(.once) }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                let entries = mockLog(log).filter { $0["scenario"] as? String == "m5 plan" && ($0["tools"] as? Int ?? 0) > 0 }
                let systems = Set(entries.compactMap { $0["system"] as? String }), toolSets = Set(entries.compactMap { $0["tools"] as? Int })
                let text = (try? String(contentsOf: p.appendingPathComponent("f.txt"), encoding: .utf8)) ?? ""
                check(approved && text.contains("bye"), "plan: after approval the work starts in the same turn (f.txt: \(text.trimmingCharacters(in: .whitespacesAndNewlines)))")
                check(systems.count == 1 && toolSets.count == 1 && entries.count >= 4,
                      "plan: plan and act share one system prompt and tool list, so approval keeps the engine's cache (\(systems.count) prompt, \(toolSets) tools)")
                check(entries.contains { ($0["lastUser"] as? String ?? "").hasPrefix("Go ahead now") }
                      && (entries.first?["lastUser"] as? String ?? "").hasPrefix("(Plan mode"),
                      "plan: the mode travels with the message, and a reply that only talks after approval gets one nudge to act")
            }

            // 11a2. Chat: a plain conversation, no tools; a document's text goes with the message.
            do {
                let p = dir.appendingPathComponent("chat")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                write("Quarterly revenue was 1.24 M€.\n", p.appendingPathComponent("q3.md"))
                var r = SessionRecord(project: p.path)
                r.purpose = "cowork"; r.mode = .ask; r.cowork = CoworkOptions(template: "chat")
                created.append(r.id)
                let s = AgentSession(record: r, engine: engine, settings: settings, mcp: MCPManager())
                let (images, text) = ChatAttachments.prepare([p.appendingPathComponent("q3.md")])
                s.attachContext(text)
                s.send("m5 chat: what does this say?", images: images)
                let deadline = Date().addingTimeInterval(30)
                while s.running && Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
                let entry = mockLog(log).last { ($0["lastUser"] as? String ?? "").contains("m5 chat") || ($0["lastUser"] as? String ?? "").contains("[Attached document: q3.md]") }
                check(entry?["tools"] as? Int == 0 && (entry?["lastUser"] as? String ?? "").contains("[Attached document: q3.md]"),
                      "chat: a chat sends no tools, and an attached document's text goes with the message")
            }

            // 11b. Cowork tasks: plan (read-only), approval, each step in a fresh context with the notes, then a check.
            do {
                let p = dir.appendingPathComponent("cowork-staged")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                write("Invoice A 1200\nInvoice B 1200\nInvoice C 1200\n", p.appendingPathComponent("invoices.md"))
                var r = SessionRecord(project: p.path)
                r.purpose = "cowork"; r.mode = .plan; r.cowork = CoworkOptions(staged: true); r.cowork?.fasterSteps = true; r.effort = "xhigh"
                created.append(r.id)
                let s = AgentSession(record: r, engine: engine, settings: settings, mcp: MCPManager())
                var finished = false, planned = false, wroteEarly = false
                s.onTaskFinished = { finished = true }
                s.send("m5 staged: make an overview of the invoices")
                let deadline = Date().addingTimeInterval(90)
                while !finished && Date() < deadline {
                    if s.pendingPlan != nil {
                        planned = true
                        wroteEarly = fm.fileExists(atPath: p.appendingPathComponent("overview.md").path)
                        s.answerPlan(approve: true, mode: .acceptEdits)
                    }
                    if s.pendingPermission != nil { s.answer(.once) }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                let notes = CoworkNotes.read(s.id)
                check(planned && !wroteEarly && s.record.cowork?.approved == true, "cowork task: it plans first and changes nothing before approval")
                check(finished && fm.fileExists(atPath: p.appendingPathComponent("overview.md").path)
                      && s.record.todos.count == 2 && s.record.todos.allSatisfy { $0.status == "completed" },
                      "cowork task: after approval every step runs and is ticked off (\(s.record.todos.map(\.status)))")
                check(notes.contains("3600 in total") && notes.contains("## Step 2: Write overview.md"),
                      "cowork task: notes.md collects what each step found and did")
                let findOut = s.record.items.filter { $0.toolName == "find" }.compactMap(\.output)
                let overview = (try? String(contentsOf: p.appendingPathComponent("overview.md"), encoding: .utf8)) ?? ""
                check(findOut.count == 2 && findOut[0].contains("1 match") && findOut[1].contains("file name"),
                      "cowork task: find searches inside documents and by file name (\(findOut))")
                check(overview.contains("Total: 3600 (three invoices).") && s.coworkChanges.contains { $0.title == "Edit overview.md" },
                      "cowork task: edit_document changes part of a text file, and the edit is in Changes with Undo")
                let toolCounts = Set(mockLog(log).filter { ($0["scenario"] as? String ?? "").hasPrefix("Do step") }.compactMap { $0["tools"] as? Int })
                let log2 = mockLog(log).filter { ($0["tools"] as? Int ?? 0) > 0 }
                let stepEfforts = Set(log2.filter { ($0["scenario"] as? String ?? "").hasPrefix("Do step") }.compactMap { $0["effort"] as? String })
                let otherEfforts = Set(log2.filter { ["m5 staged", "Check the work"].contains($0["scenario"] as? String ?? "") }.compactMap { $0["effort"] as? String })
                check(stepEfforts == ["medium"] && otherEfforts == ["xhigh"],
                      "cowork task: Faster steps runs the steps at Medium, planning and the check at the task's effort (\(stepEfforts), \(otherEfforts))")
                // find … create_artifact: the task list in CoworkTools, without video, web or connectors.
                check(toolCounts == [CoworkTools.taskDefinitions(web: false, video: false).count] && toolCounts.max() ?? 99 <= 15, "cowork task: new tasks get the smaller tool set (\(toolCounts) tools)")
                let looked = mockLog(log).filter { ($0["scenario"] as? String) == "Check the work" && ($0["images"] as? Int ?? 0) > 0 }
                check(!looked.isEmpty && s.record.items.contains { $0.toolName == "look_at" && $0.images?.isEmpty == false },
                      "cowork task: the check step looks at what it wrote (the page images reach the model)")
                check(s.record.items.contains { $0.toolName == "use_skill" && ($0.output ?? "").contains("Word") },
                      "cowork task: use_skill loads a skill in the step that needs it")
                let briefs = mockLog(log).filter { ($0["lastUser"] as? String ?? "").hasPrefix("# Task") }
                let stepTwo = mockLog(log).first { $0["scenario"] as? String == "Do step 2 of 2" }
                check(briefs.count >= 3 && (stepTwo?["messages"] as? Int ?? 99) == 2,
                      "cowork task: each step starts from a fresh context (system and its brief: \(stepTwo?["messages"] as? Int ?? -1) messages)")
                CoworkNotes.delete(s.id)
            }

            // 11b2. One conversation: a question, small work and a job of several steps from the same box.
            do {
                let p = dir.appendingPathComponent("cowork-flow")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                write("Invoice A 1200\n", p.appendingPathComponent("invoices.md"))
                var r = SessionRecord(project: p.path)
                r.purpose = "cowork"; r.mode = .acceptEdits; r.cowork = CoworkOptions(staged: true, flow: true)
                created.append(r.id)
                let s = AgentSession(record: r, engine: engine, settings: settings, mcp: MCPManager())
                var asked: [String] = []
                @MainActor func turn(_ text: String) async {
                    var finished = false
                    s.onTaskFinished = { finished = true }
                    s.send(text)
                    let deadline = Date().addingTimeInterval(45)
                    while !finished && Date() < deadline {
                        if s.pendingPermission != nil { asked.append(s.record.items.last { $0.status == .awaitingPermission }?.detail ?? "?"); s.answer(.once) }
                        if s.pendingPlan != nil { asked.append("plan"); s.answerPlan(approve: true) }
                        try? await Task.sleep(nanoseconds: 20_000_000)
                    }
                    check(finished, "one conversation: \"\(text)\" ends")
                }
                await turn("m5 flow ask: what is an invoice?")
                check(asked.isEmpty && s.record.todos.isEmpty && s.record.cowork?.approved == false && !s.record.items.contains { $0.kind == .tool || $0.kind == .plan },
                      "one conversation: a question is just answered, without a plan")
                check(CoworkSteps.rows(s.record.items, flow: true).allSatisfy { if case .item = $0 { return true }; return false }, "one conversation: the answer isn't folded into a step")
                await turn("m5 flow small: write new.md and fix invoices.md")
                check(asked == ["invoices.md"] && fm.fileExists(atPath: p.appendingPathComponent("new.md").path),
                      "one conversation: new files and changes to them just happen; a file you already had asks first (\(asked))")
                asked = []
                await turn("m5 flow big: list the invoices and write a letter")
                check(asked.isEmpty && s.record.todos.count == 3 && s.record.todos.allSatisfy { $0.status == "completed" }
                      && ["list.md", "letter.md"].allSatisfy { fm.fileExists(atPath: p.appendingPathComponent($0).path) },
                      "one conversation: three steps run one by one and are ticked off (\(s.record.todos.map(\.status)))")
                await turn("m5 flow ask: thanks, one more question")
                check(s.record.todos.isEmpty && s.record.cowork?.approved == false, "one conversation: the next question starts clean")
                CoworkNotes.delete(s.id)
            }

            // 11c. Skills and documents: themed decks with layouts, styled workbooks with sheets and formulas.
            do {
                let p = dir.appendingPathComponent("cowork-docs")
                try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                let skills = CoworkSkills.all()
                check(["pptx", "docx", "xlsx", "pdf", "organize", "notes", "inbox", "calendar"].allSatisfy { n in skills.contains { $0.name == n } }
                      && CoworkSkills.skill("pptx")?.body.contains("## Figure:") == true,
                      "skills: the built-in skills are files, with their instructions (\(skills.count))")
                let deck = "# Q3 results\nHarbor Coffee\n\n## Section: Results\n\n## Revenue grew 12%\n- **1.24 M€**\n\n## Two columns: Before and after\n- 2.1 visits\n---\n- 3.4 visits\n\n## Figure: Chart\n![Chart](nothing.png)\n- Growth"
                let layouts = DeckBuilder.parse(deck).map(\.layout)
                check(layouts == [.title, .section, .content, .twoColumns, .figure], "decks: title, section, content, two-column and figure layouts (\(layouts))")
                try? await DocumentWriter.write(deck, format: "pptx", to: p.appendingPathComponent("q3.pptx"), root: p)
                let deckText = DocumentText.markdown(p.appendingPathComponent("q3.pptx")) ?? ""
                check(deckText.contains("Revenue grew 12%") && deckText.contains("3.4 visits"), "decks: every slide's text is editable text in the file")
                try? await DocumentWriter.write("## Sheet: Invoices\nClient,Amount\nAcme,1200\nGlobex,2450.5\nTotal,=SUM(B2:B3)\n## Sheet: Clients\nClient,City\nAcme,Helsinki",
                                                format: "xlsx", to: p.appendingPathComponent("inv.xlsx"), root: p)
                let sheetText = DocumentText.markdown(p.appendingPathComponent("inv.xlsx")) ?? ""
                check(sheetText.contains("Sheet: Invoices") && sheetText.contains("Sheet: Clients") && sheetText.contains("=SUM(B2:B3)") && sheetText.contains("2450.5"),
                      "workbooks: several sheets, numbers as numbers and formulas as formulas")
                try? await DocumentWriter.write("# Q3 summary\n\n| Store | Revenue |\n|---|---|\n| Harbor | 420 |", format: "docx", to: p.appendingPathComponent("s.docx"), root: p)
                let docText = DocumentText.markdown(p.appendingPathComponent("s.docx")) ?? ""
                check(docText.contains("Q3 summary") && docText.contains("| Harbor | 420 |"), "documents: Word files keep their headings and real tables (\(docText.count) chars)")

                // The viewer: a workbook is a grid with its formulas worked out, and rows keep their numbers.
                let grid = SheetBook(await OfficeFile.sheet(p.appendingPathComponent("inv.xlsx")) ?? "")
                let total = SheetFormula.Evaluator(grid.sheets[0].rows).value(CellRef(row: 3, col: 1)).display
                check(grid.sheets.map(\.name) == ["Invoices", "Clients"] && grid.sheets[0].rows.count == 4 && total.contains("3") && !total.contains("SUM"),
                      "viewer: a workbook opens as sheets with its total worked out (\(total))")
                let gap = SheetBook(OfficeFile.source([("One", [["Name"], [""], ["A"]])]))
                check(gap.sheets[0].rows.count == 3 && gap.sheets[0].rows[2][0] == "A", "viewer: an empty row keeps its place")
                let shownDeck = await OfficeFile.deck(p.appendingPathComponent("q3.pptx"))
                check(shownDeck.placed && shownDeck.images.count == 5, "viewer: a deck opens as its slides (\(shownDeck.images.count))")

                // look_at: every kind of document becomes page images, and the layout report catches overflow.
                let deckLook = await LookAt.render(p.appendingPathComponent("q3.pptx"), pages: nil)
                check(deckLook.total == 5 && deckLook.images.count == 5 && deckLook.notes.isEmpty, "look_at: a deck is drawn slide by slide, with a clean layout report (\(deckLook.notes))")
                let long = String(repeating: "A slide title that goes on and on ", count: 8)
                try? await DocumentWriter.write("# Deck\n\n## \(long)\n- one", format: "pptx", to: p.appendingPathComponent("long.pptx"), root: p)
                let longLook = await LookAt.render(p.appendingPathComponent("long.pptx"), pages: [2])
                check(longLook.notes.contains { $0.hasPrefix("Slide 2: text runs past its box") } && longLook.shown == [2],
                      "look_at: text running past its box is reported, and pages picks the slides (\(longLook.notes.first ?? "none"))")
                let docLook = await LookAt.render(p.appendingPathComponent("s.docx"), pages: nil)
                let sheetLook = await LookAt.render(p.appendingPathComponent("inv.xlsx"), pages: nil)
                try? await DocumentWriter.write("# A\n\ntext", format: "pdf", to: p.appendingPathComponent("a.pdf"), root: p)
                let pdfLook = await LookAt.render(p.appendingPathComponent("a.pdf"), pages: nil)
                check(!docLook.images.isEmpty && !sheetLook.images.isEmpty && !pdfLook.images.isEmpty,
                      "look_at: Word, Excel and PDF files are drawn as pages (\(docLook.images.count), \(sheetLook.images.count), \(pdfLook.images.count))")
            }

            do {
                // Cowork tasks: older records (no staged/approved/queued fields) still load; the notes file collects steps.
                let old = #"{"web":true,"template":"presentation","unseen":false,"kept":[],"brief":"x"}"#
                let o = try? JSONDecoder().decode(CoworkOptions.self, from: Data(old.utf8))
                check(o?.web == true && o?.staged == false && o?.queued == nil, "cowork: options from older chats still load")
                let nid = UUID()
                CoworkNotes.append(nid, "## Step 1: Read\nThree invoices.")
                CoworkNotes.append(nid, "## Step 2: Write\noverview.xlsx")
                let notes = CoworkNotes.read(nid)
                let brief = CoworkPrompt.step(task: "Make an overview", todos: [TodoItem(content: "Read", status: "completed"),
                                                                             TodoItem(content: "Write", status: "pending")], index: 1, notes: notes)
                check(notes.contains("Three invoices") && notes.contains("overview.xlsx") && brief.contains("Do step 2 of 2: Write")
                      && brief.contains("1. [x] Read"), "cowork: each step's brief has the task, the plan and the notes so far")
                CoworkNotes.delete(nid)
            }

            // describe_video: frames without a model, Whisper speech, chunked requests, a text-only final pass, the cache.
            if VideoTools.hasFFmpeg && VideoTools.hasWhisper("base") {
                let p = dir.appendingPathComponent("video"); try? fm.createDirectory(at: p, withIntermediateDirectories: true)
                let speech = p.appendingPathComponent("speech.aiff")
                _ = try? Workspace.run("/usr/bin/say", ["-o", speech.path, "The red screen turns blue, and then the test pattern starts moving."], timeout: 60)
                let clip = p.appendingPathComponent("clip.mp4")
                let make = try? Workspace.run(VideoTools.ffmpeg.path, ["-hide_banner", "-y", "-f", "lavfi", "-i", "color=red:s=1280x720:d=4:r=25",
                    "-f", "lavfi", "-i", "color=blue:s=1280x720:d=4:r=25", "-f", "lavfi", "-i", "testsrc2=s=1280x720:d=6:r=25",
                    "-f", "lavfi", "-i", "color=green:s=1280x720:d=4:r=25", "-i", speech.path,
                    "-filter_complex", "[0][1][2][3]concat=n=4:v=1:a=0[v]", "-map", "[v]", "-map", "4:a", "-c:v", "mpeg4", "-q:v", "4", "-c:a", "aac", clip.path],
                    env: VideoTools.environment, timeout: 120)
                let silent = p.appendingPathComponent("silent.mp4")
                _ = try? Workspace.run(VideoTools.ffmpeg.path, ["-hide_banner", "-y", "-f", "lavfi", "-i", "testsrc2=s=640x360:d=3:r=25", "-c:v", "mpeg4", silent.path],
                                       env: VideoTools.environment, timeout: 60)
                check(make?.status == 0, "video: a test clip (red, blue, moving pattern, green, with speech) is made with the local FFmpeg")
                var requests: [(String, Int)] = []
                let c = LLMClient(base: engine.base, apiKey: engine.apiKey)
                func describer(_ vs: VideoSettings) -> VideoDescriber {
                    VideoDescriber(settings: vs, ask: { prompt, images, max in
                        requests.append((prompt, images.count))
                        return try await c.complete(messages: [APIMessage(role: "user", content: prompt, images: images.isEmpty ? nil : images)], maxTokens: max)
                    })
                }
                try? fm.removeItem(at: VideoDescriber.cacheRoot) // a clean start for this file's cache
                let t0 = Date()
                var r1: VideoDescriber.Result?
                do { r1 = try await describer(VideoSettings()).describe(clip, detail: false, question: nil, timeline: true) }
                catch { print("    describe failed: \(error)") }
                let first = Date().timeIntervalSince(t0)
                let hash = (try? VideoTools.sha256(clip)).map { String($0.prefix(24)) } ?? ""
                let meta = (try? JSONDecoder().decode(VideoDescriber.Cache.self, from: Data(contentsOf: VideoDescriber.cacheRoot.appendingPathComponent("\(hash)/meta.json"))))
                let frames = meta?.frames.values.first ?? []
                let times = frames.map(\.time)
                print("    frames at: \(times.map { String(format: "%.1f", $0) }.joined(separator: ", "))")
                let firstJPG = frames.first.flatMap { NSImage(contentsOf: VideoDescriber.cacheRoot.appendingPathComponent("\(hash)/\($0.file)")) }
                let edge = firstJPG.map { r in max(r.representations.first!.pixelsWide, r.representations.first!.pixelsHigh) } ?? 0
                check(times.contains { $0 < 0.5 } && times.contains { abs($0 - 4) < 0.5 } && times.contains { abs($0 - 8) < 0.5 } && times.contains { abs($0 - 14) < 0.5 },
                      "video: every change of picture is kept (red 0 s, blue 4 s, pattern 8 s, green 14 s)")
                check(!(times.contains { abs($0 - 2) < 0.3 }) && !(times.contains { abs($0 - 6) < 0.3 }), "video: identical frames in still stretches are dropped (perceptual hash)")
                check(edge == 448, "video: frames are 448 px on the long edge (\(edge))")
                let speechText = (meta?.transcript ?? []).map(\.text).joined(separator: " ").lowercased()
                check(speechText.contains("blue") && speechText.contains("pattern"), "video: the speech is transcribed locally by OpenAI's Whisper, with timestamps (\"\(speechText.prefix(70))\")")
                let parts = requests.filter { $0.1 > 0 }, finals = requests.filter { $0.1 == 0 }
                check(!parts.isEmpty && parts.allSatisfy { $0.1 <= 8 } && parts.allSatisfy { $0.0.contains("Max 80 words") && $0.0.contains("Say 'unclear' instead of guessing") },
                      "video: frames go in parts of up to 8, each its own request with the per-part prompt (\(parts.map(\.1)))")
                check(finals.count == 1 && finals[0].0.contains("Notes:") && finals[0].0.contains("Transcript:") && (r1?.text.contains("FINAL") ?? false),
                      "video: the final pass is text only (notes and transcript) and gives one description")
                check(VideoDescriber.chunks(17, size: 8, overlap: 1) == [Array(0...7), Array(7...14), Array(14...16)], "video: parts overlap by one frame")
                requests = []
                let t1 = Date()
                let r2 = try? await describer(VideoSettings()).describe(clip, detail: false, question: "When does it turn blue?", timeline: false)
                check(requests.isEmpty && r2?.cached == true && r2?.text.contains(r1.map { String($0.text.split(separator: "\n").dropFirst(1).first ?? "") } ?? "x") == true,
                      String(format: "video: asking again costs nothing: cached by file hash (%.1f s first, %.2f s again, 0 requests)", first, Date().timeIntervalSince(t1)))
                let detail = try? await describer(VideoSettings()).describe(clip, detail: true, question: nil, timeline: false)
                let dmeta = (try? JSONDecoder().decode(VideoDescriber.Cache.self, from: Data(contentsOf: VideoDescriber.cacheRoot.appendingPathComponent("\(hash)/meta.json"))))
                let dframe = dmeta?.frames.first { $0.key.hasPrefix("e768") }?.value.first.flatMap { NSImage(contentsOf: VideoDescriber.cacheRoot.appendingPathComponent("\(hash)/\($0.file)")) }
                check(detail != nil && dframe.map { max($0.representations.first!.pixelsWide, $0.representations.first!.pixelsHigh) } == 768, "video: detail raises frames to 768 px")
                var small = VideoSettings(); small.frameBudget = 4
                _ = try? await describer(small).describe(clip, detail: false, question: nil, timeline: false)
                let bmeta = (try? JSONDecoder().decode(VideoDescriber.Cache.self, from: Data(contentsOf: VideoDescriber.cacheRoot.appendingPathComponent("\(hash)/meta.json"))))
                check((bmeta?.frames.first { $0.key.contains("-b4-") }?.value.count ?? 99) <= 4, "video: the frame budget caps the frames (setting)")
                let quiet = try? await describer(VideoSettings()).describe(silent, detail: false, question: nil, timeline: false)
                check(quiet?.text.contains("no audio") == true, "video: no audio track, no transcription")
                // Through the agent: the tool runs, shows thumbnails, and answers from the description.
                let s = session(p)
                await turn(s, "m5 video: when does it turn blue?")
                let tool = s.record.items.first { $0.toolName == "describe_video" }
                let toolOut = s.record.messages.first { $0.role == "tool" }?.content ?? ""
                check(tool?.status == .done && (tool?.images?.count ?? 0) > 0 && toolOut.contains("FINAL") && toolOut.contains("When does it turn blue?"),
                      "video: describe_video works in a session, with frame thumbnails in its card (\(tool?.output ?? "-"))")
                check(!s.record.messages.contains { ($0.images?.count ?? 0) > 0 }, "video: no frame ever enters the conversation's context")
                try? fm.removeItem(at: VideoDescriber.cacheRoot)
            } else {
                print("  - video: skipped (install the video tools: scripts/install-video-tools.sh)")
            }

            mock.terminate()
            // Leave nothing behind: test sessions, their snapshots and metrics, and screenshots taken during the run.
            for id in created {
                let projects = SessionStore.loadAll(purpose: "code") + SessionStore.loadAll(purpose: "cowork")
                if let r = projects.first(where: { $0.id == id }) {
                    try? fm.removeItem(at: CodePaths.root.appendingPathComponent("data/metrics/code/\(KVHash.short(r.project))"))
                }
                SessionStore.delete(id)
                try? fm.removeItem(at: CodePaths.snapshots.appendingPathComponent("shell/\(id.uuidString)"))
            }
            for f in (try? fm.contentsOfDirectory(at: Attachments.folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                if let d = (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate, d >= started { try? fm.removeItem(at: f) }
            }
            print(failures == 0 ? "All milestone 5 checks passed." : "\(failures) check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(0)
    }
}
