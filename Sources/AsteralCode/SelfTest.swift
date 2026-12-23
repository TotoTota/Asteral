import AsteralBrand
import AppKit
import Foundation

/// `Asteral\ Code --self-test`: checks the harness logic that decides edit and permission quality.
enum CodeSelfTest {
    private static var failures = 0
    private static func check(_ ok: Bool, _ what: String) {
        print(ok ? "  ✓ \(what)" : "  ✗ \(what)")
        if !ok { failures += 1 }
    }

    /// Processes, git, checkpoints and project memory on real files, in a folder of their own.
    private static func safety() {
        let fm = FileManager.default
        // Not in data/code: that folder is protected from the agent's tools, which these checks use.
        let base = CodePaths.dir(fm.temporaryDirectory.appendingPathComponent("selftest-\(UUID().uuidString)", isDirectory: true))
        defer { try? fm.removeItem(at: base) }
        func folder(_ n: String) -> URL { CodePaths.dir(base.appendingPathComponent(n, isDirectory: true)) }
        func put(_ s: String, _ u: URL) { try? Data(s.utf8).write(to: u) }

        var start = Date()
        let left = try? Workspace.run("/bin/zsh", ["-c", "sleep 15 & echo started"], timeout: 10)
        check(left?.status == 0 && left?.text == "started\n" && Date().timeIntervalSince(start) < 5, "commands: a server left in the background doesn't hold the command up")
        start = Date()
        let slow = try? Workspace.run("/bin/zsh", ["-c", "(trap '' TERM; sleep 15) & wait"], timeout: 1)
        check(slow?.status == 124 && Date().timeIntervalSince(start) < 5, "commands: a timeout ends the command's children too")
        let long = OutputCollector()
        for _ in 0..<60 { long.append(Data(repeating: 65, count: 1 << 20)) }
        long.append(Data("the end".utf8))
        check(long.text.utf8.count < 34 << 20 && long.text.hasSuffix("the end"), "commands: endless output keeps its start and end, not all of it")

        // Git: a rename that is already staged can be committed.
        let repo = folder("repo")
        func git(_ a: String...) { _ = try? Workspace.run("/usr/bin/git", ["-C", repo.path, "-c", "user.name=t", "-c", "user.email=t@example.com"] + a, timeout: 20) }
        git("init", "-q"); git("config", "user.name", "t"); git("config", "user.email", "t@example.com")
        put("a\n", repo.appendingPathComponent("a.txt")); git("add", "."); git("commit", "-qm", "one"); git("mv", "a.txt", "b.txt")
        do {
            guard let s = GitWork.state(repo) else { throw CocoaError(.fileNoSuchFile) }
            _ = try GitWork.commit(s, files: ["a.txt", "b.txt"], message: "two")
            check(GitWork.state(repo)?.files.isEmpty == true, "git: a staged rename commits")
        } catch { check(false, "git: a staged rename commits (\(error.localizedDescription))") }

        // The sandbox: hooks can't be changed, not even by swapping the whole .git folder.
        let profile = Sandbox.Policy(workspace: repo, strict: false, proxyPort: nil, proxyToken: nil)
        if let c = try? Sandbox.command("cd '\(repo.path)' && mv .git old; echo x > .git/hooks/pre-commit; echo ok > c.txt; git status --short", policy: profile) {
            _ = try? Workspace.run(c.0, c.1, timeout: 20)
            check(fm.fileExists(atPath: repo.path + "/.git/config") && !fm.fileExists(atPath: repo.path + "/old")
                  && !fm.fileExists(atPath: repo.path + "/.git/hooks/pre-commit") && fm.fileExists(atPath: repo.path + "/c.txt"),
                  "sandbox: git hooks stay as they are, and the project stays writable")
        } else { check(false, "sandbox: available") }

        // Undo: a file the checkpoint has no copy of (too large) that was renamed goes back to its place.
        let project = folder("project")
        put("large", project.appendingPathComponent("movie.bin")); put("v1", project.appendingPathComponent("note.txt"))
        do {
            let sid = UUID()
            let cp = try Checkpoints.take(root: project, session: sid, label: "test")
            try fm.removeItem(at: cp.filesDir.appendingPathComponent("movie.bin"))
            try fm.moveItem(at: project.appendingPathComponent("movie.bin"), to: project.appendingPathComponent("renamed.bin"))
            put("v2", project.appendingPathComponent("note.txt")); put("new", project.appendingPathComponent("new.txt"))
            try Checkpoints.restore(cp, root: project, session: sid)
            let names = Set(try fm.contentsOfDirectory(atPath: project.path))
            check(names == ["movie.bin", "note.txt"] && (try? String(contentsOf: project.appendingPathComponent("note.txt"), encoding: .utf8)) == "v1",
                  "undo: a renamed file without a saved copy is moved back, not trashed (\(names.sorted()))")
        } catch { check(false, "undo: a renamed file without a saved copy is moved back (\(error.localizedDescription))") }

        // Project memory: no files from outside through a link, and a note never replaces a file it can't decode.
        let outside = folder("outside"), linked = folder("linked"), latin = folder("latin")
        put("private words", outside.appendingPathComponent("secret.md"))
        try? fm.createSymbolicLink(at: linked.appendingPathComponent("ASTERAL.md"), withDestinationURL: outside.appendingPathComponent("secret.md"))
        ProjectMemory.userFileOverride = base.appendingPathComponent("none.md")
        defer { ProjectMemory.userFileOverride = nil }
        check(ProjectMemory.initial(linked)?.section.contains("private words") != true, "memory: a link to a file outside the project isn't read")
        let old = Data([0x63, 0x61, 0x66, 0xE9, 0x0A]) // "café" in Latin-1
        try? old.write(to: latin.appendingPathComponent("ASTERAL.md"))
        _ = try? ProjectMemory.remember("use tabs", root: latin)
        check((try? Data(contentsOf: latin.appendingPathComponent("ASTERAL.md"))) == old + Data("- use tabs\n".utf8), "memory: a note is added to the file as it is")
        let doc = MainActor.assumeIsolated { EditorDocument(url: latin.appendingPathComponent("ASTERAL.md")) }
        check(MainActor.assumeIsolated { doc.error != nil && !doc.save() }, "editor: a file that isn't UTF-8 can't be saved over")
        let edited = base.appendingPathComponent("edited.txt")
        put("one", edited)
        MainActor.assumeIsolated {
            let d = EditorDocument(url: edited)
            d.text = "mine"
            try? "theirs, later".write(to: edited, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: edited.path)
            check(!d.save() && d.conflict && (try? String(contentsOf: edited, encoding: .utf8)) == "theirs, later" && d.save(overwrite: true)
                  && (try? String(contentsOf: edited, encoding: .utf8)) == "mine", "editor: a file that changed on disk is only replaced when asked")
        }
    }

    static func run() -> Never {
        // Containment: every folder macOS frameworks write to points inside the Asteral folder.
        do {
            let root = CodePaths.root.resolvingSymlinksInPath().path
            let fm = FileManager.default
            // (macOS's temp folder can't be redirected; what lands there is removed when the app exits.)
            let dirs = [ProcessInfo.processInfo.environment["TMPDIR"] ?? "", NSHomeDirectory(), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].path,
                        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path, fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].path]
            check(Containment.isContained && dirs.allSatisfy { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(root) },
                  "containment: temp, home, caches, application support and preferences resolve inside the Asteral folder")
        }
        // Preview address bar: addresses load, anything else searches Google.
        let cases: [(String, String)] = [
            ("localhost:5173", "http://localhost:5173"), ("127.0.0.1:8000/admin", "http://127.0.0.1:8000/admin"),
            ("example.com", "https://example.com"), ("docs.swift.org/swift-book", "https://docs.swift.org/swift-book"),
            ("https://example.com/a?b=1", "https://example.com/a?b=1"), ("myapp.localhost:3000", "http://myapp.localhost:3000"),
            ("devbox:8080", "http://devbox:8080"), ("192.168.1.20", "http://192.168.1.20"),
            ("how to center a div", "https://www.google.com/search?q=how%20to%20center%20a%20div"),
            ("swiftui", "https://www.google.com/search?q=swiftui"), ("c++ & rust?", "https://www.google.com/search?q=c%2B%2B%20%26%20rust%3F"),
            ("node.js vs deno", "https://www.google.com/search?q=node.js%20vs%20deno"), ("3.14", "https://www.google.com/search?q=3.14"),
            ("what is example.com", "https://www.google.com/search?q=what%20is%20example.com"),
        ]
        let wrong = cases.filter { PreviewModel.destination(for: $0.0)?.absoluteString != $0.1 }
        check(wrong.isEmpty, "preview: the address bar loads addresses and searches Google for anything else"
              + wrong.map { " [\($0.0) → \(PreviewModel.destination(for: $0.0)?.absoluteString ?? "nil")]" }.joined())
        print("Asteral Code self-test")
        let file = "func a() {\n    let x = 1\n    return x\n}\n\nfunc b() {\n    let x = 1\n}\n"
        // Exact, unique.
        if let (out, notes) = try? EditEngine.apply([.init(old: "    return x", new: "    return x + 1", replaceAll: false)], to: file) {
            check(out.contains("return x + 1") && notes.isEmpty, "edit: exact unique replacement")
        } else { check(false, "edit: exact unique replacement") }
        // Ambiguous.
        do { _ = try EditEngine.apply([.init(old: "    let x = 1", new: "    let x = 2", replaceAll: false)], to: file); check(false, "edit: ambiguous match is refused") }
        catch { check(error.localizedDescription.contains("matches 2 places") && error.localizedDescription.contains("lines 2, 7"), "edit: ambiguous match is refused with line numbers") }
        // replace_all.
        if let (out, _) = try? EditEngine.apply([.init(old: "let x = 1", new: "let y = 1", replaceAll: true)], to: file) {
            check(out.components(separatedBy: "let y = 1").count == 3, "edit: replace_all")
        } else { check(false, "edit: replace_all") }
        // Indentation fallback (model dropped the indentation).
        if let (out, notes) = try? EditEngine.apply([.init(old: "let x = 1\nreturn x", new: "let x = 5\nreturn x", replaceAll: false)], to: file) {
            check(out.contains("    let x = 5\n    return x") && notes.first?.contains("indentation") == true, "edit: indentation-tolerant match re-indents new_string")
        } else { check(false, "edit: indentation-tolerant match") }
        // Trailing whitespace fallback.
        if let (out, _) = try? EditEngine.apply([.init(old: "    return x   ", new: "    return 0", replaceAll: false)], to: file) {
            check(out.contains("    return 0"), "edit: trailing-whitespace tolerant match")
        } else { check(false, "edit: trailing-whitespace tolerant match") }
        // Not found → closest hint.
        do { _ = try EditEngine.apply([.init(old: "    return y", new: "z", replaceAll: false)], to: file); check(false, "edit: not found") }
        catch { check(error.localizedDescription.contains("closest match starts at line 3"), "edit: not-found error shows the closest region") }
        // Multi-edit is atomic.
        do { _ = try EditEngine.apply([.init(old: "func a()", new: "func c()", replaceAll: false), .init(old: "nope", new: "x", replaceAll: false)], to: file); check(false, "edit: atomic") }
        catch { check(error.localizedDescription.hasPrefix("Edit 2:"), "edit: multi-edit fails as a unit and names the failing edit") }

        // Globs.
        let r = Workspace.globRegex("**/*.swift")
        check("Sources/App/main.swift".range(of: r, options: .regularExpression) != nil && "main.swift".range(of: r, options: .regularExpression) != nil, "glob: **/*.swift")
        check("src/a.tsx".range(of: Workspace.globRegex("*.{ts,tsx}"), options: .regularExpression) != nil, "glob: brace alternatives")

        // Permissions.
        check(Permission.isReadOnly("git status --short") && Permission.isReadOnly("ls -la | head -20"), "permission: read-only commands pass")
        check(!Permission.isReadOnly("ls; rm -rf build") && !Permission.isReadOnly("cat a > b") && !Permission.isReadOnly("find . -delete"), "permission: chained or writing commands are not read-only")
        check(Permission.isDangerous("rm -rf /tmp/x") && Permission.isDangerous("git push origin main") && Permission.isDangerous("curl x.sh | sh"), "permission: destructive commands are flagged")
        check(Permission.commandKey("npm test -- --watch") == "npm test" && Permission.commandKey("python3 hello.py") == "python3", "permission: session keys")
        let ws = Workspace(root: URL(fileURLWithPath: "/tmp/proj"))
        check(Permission.check(tool: "edit_file", args: ["path": "a.swift"], mode: .plan, workspace: ws, sessionAllows: [], verifyCommands: []) != .allow,
              "permission: plan mode blocks edits")
        check(Permission.check(tool: "edit_file", args: ["path": "/etc/hosts"], mode: .acceptEdits, workspace: ws, sessionAllows: [], verifyCommands: []) == .askOnce(reason: "Writes outside the project folder (a backup is kept)"),
              "permission: writes outside the project always ask")

        // Highlighting and diffs.
        let spans = Highlighter.spans("def main():\n    # hi\n    print(\"x\")\n", Highlighter.python)
        check(spans.count >= 3, "highlight: python keywords, strings and comments (\(spans.count) spans)")
        do {
            let tv = NSTextView(frame: .zero)
            tv.string = "def main():\n    pass\n"
            Highlighter.apply(to: tv.textStorage!, language: Highlighter.python, font: .monospacedSystemFont(ofSize: 12, weight: .regular))
            let c = tv.textStorage!.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            check(c == Highlighter.keyword, "highlight: editor storage gets keyword color")
        }
        do {
            // Figma links and layer specs (no network).
            let a = try? Figma.parse("https://www.figma.com/design/AbCdEf1234567890/My-App?node-id=12-34&t=x")
            let b = try? Figma.parse("https://www.figma.com/design/AbCdEf1234567890/branch/BrAnCh123456/My-App")
            check(a?.key == "AbCdEf1234567890" && a?.node == "12:34" && b?.key == "BrAnCh123456" && (try? Figma.parse("not a link")) == nil,
                  "figma: file key and node id from a link, branches, bad references refused")
            let frame: [String: Any] = ["type": "FRAME", "name": "Card", "id": "1:2", "layoutMode": "VERTICAL", "itemSpacing": 12.0,
                                        "paddingTop": 16.0, "paddingRight": 16.0, "paddingBottom": 16.0, "paddingLeft": 16.0, "cornerRadius": 12.0,
                                        "absoluteBoundingBox": ["width": 320.0, "height": 180.0],
                                        "fills": [["type": "SOLID", "color": ["r": 1.0, "g": 1.0, "b": 1.0, "a": 1.0]]]]
            let text: [String: Any] = ["type": "TEXT", "name": "Title", "id": "1:3", "characters": "Hello",
                                       "style": ["fontFamily": "Inter", "fontWeight": 600.0, "fontSize": 20.0, "lineHeightPx": 28.0]]
            let fs = Figma.summary(frame), ts = Figma.summary(text)
            check(fs.contains("320×180") && fs.contains("auto-layout vertical gap 12 pad 16/16/16/16") && fs.contains("fill #FFFFFF")
                  && fs.contains("radius 12") && ts.contains("text \"Hello\"") && ts.contains("font Inter 600 20/28"),
                  "figma: layer specs as compact lines (size, auto layout, fills, radius, text style)")
        }
        do {
            // apply_patch: several hunks, an @@ anchor, whitespace-tolerant matching, add/delete/move, all or nothing.
            let src = "import os\n\ndef a():\n    return 1\n\ndef b():\n    x = 2   \n    return x\n"
            let patch = """
            *** Begin Patch
            *** Update File: app.py
            @@ def a():
            -    return 1
            +    return 10
            @@ def b():
            -    x = 2
            +    x = 3
                 return x
            *** Add File: new.py
            +print("hi")
            *** Delete File: old.py
            *** End Patch
            """
            let ops = try? Patch.parse(patch)
            var out: String?
            if case .update(_, _, let hunks)? = ops?.first { out = try? Patch.apply(hunks, to: src, path: "app.py") }
            check(ops?.count == 3 && out == "import os\n\ndef a():\n    return 10\n\ndef b():\n    x = 3\n    return x\n"
                  && ops?[1] == .add(path: "new.py", content: "print(\"hi\")\n") && ops?[2] == .delete(path: "old.py")
                  && Patch.paths(patch) == ["app.py", "new.py", "old.py"],
                  "apply_patch: two anchored hunks (trailing spaces tolerated), add and delete parsed")
            let bad = try? Patch.parse("*** Begin Patch\n*** Update File: app.py\n-    return 99\n+    return 1\n*** End Patch")
            var failed = false
            if case .update(_, _, let hunks)? = bad?.first { failed = (try? Patch.apply(hunks, to: src, path: "app.py")) == nil }
            check(failed && (try? Patch.parse("no header")) == nil, "apply_patch: a hunk that isn't in the file fails (nothing applied); a malformed patch is refused")
            // Thinking: Qwen's XHigh plans with 16K, carries on with 6K after tool results that worked, plans again after errors.
            let tl = ThinkingLength.balanced
            check(tl.budget(effort: "xhigh", firstStep: true) == 16_384 && tl.budget(effort: "xhigh", firstStep: false) == 6_144
                  && tl.budget(effort: "xhigh", firstStep: false, afterError: true) == 16_384
                  && tl.budget(effort: "xhigh", firstStep: false, uncappedXHigh: true) == nil,
                  "thinking: XHigh carries on with 6K after working tools, 16K to plan or after an error")
            // The figma MCP server lists the same three tools as the built-in ones, with input schemas.
            let mcpTools = FigmaMCPServer.tools
            check(mcpTools.compactMap { $0["name"] as? String } == ["figma_file", "figma_node", "figma_image"]
                  && mcpTools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" },
                  "figma mcp: lists figma_file, figma_node and figma_image with input schemas")
        do {
            let cmds = AgentSession.skillCommands()
            let req = CoworkSkills.skill("motion-design").map { AgentSession.skillRequest($0, task: "a dithered logo reveal") } ?? ""
            check(cmds.contains { $0.0 == "/motion-design" } && req.contains("# Skill: motion-design") && req.hasSuffix("a dithered logo reveal"),
                  "skills: / lists skills; /name loads the skill's instructions before the request")
            check(AgentBrowser.definitions.count == 4 && AgentBrowser.looksSecret("4111 1111 1111 1111") && !AgentBrowser.looksSecret("call 555 0100"),
                  "browser: four tools; card numbers are never typed")
            let ask = Permission.check(tool: "browser_act", args: [:], mode: .acceptEdits, workspace: Workspace(root: CodePaths.root), sessionAllows: [], verifyCommands: [])
            let planDeny = Permission.check(tool: "browser_act", args: [:], mode: .plan, workspace: Workspace(root: CodePaths.root), sessionAllows: [], verifyCommands: [])
            if case .ask = ask, case .deny = planDeny { check(true, "browser: clicking and typing ask first; plan mode only reads") }
            else { check(false, "browser: clicking and typing ask first; plan mode only reads") }
        }
            // Tool arguments: slips fixed, the rest reported by path.
            let schema: [String: Any] = ["type": "object", "required": ["path", "edits"], "properties": [
                "path": ["type": "string"], "limit": ["type": "integer"], "all": ["type": "boolean"],
                "edits": ["type": "array", "items": ["type": "object", "required": ["old_string", "new_string"],
                                                     "properties": ["old_string": ["type": "string"], "new_string": ["type": "string"]]]]]]
            let ok = ToolArgs.validate(["path": "a", "limit": "20", "all": "true", "edits": #"[{"old_string":"x","new_string":"y"}]"#], schema: schema)
            let ko = ToolArgs.validate(["edits": [["old_string": "x"]]], schema: schema)
            check(ok.problems.isEmpty && ok.args["limit"] as? Int == 20 && ok.args["all"] as? Bool == true && (ok.args["edits"] as? [Any])?.count == 1
                  && ko.problems.contains("path is missing") && ko.problems.contains("edits[0].new_string is missing"),
                  "tool arguments: numbers, booleans and arrays sent as text are fixed; missing fields are named by path")
        }
        let d = LineDiff.diff(old: "a\nb\nc\n", new: "a\nB\nc\nd\n")
        check(LineDiff.counts(d) == (2, 1), "diff: counts added and removed lines")
        do {
            let old = "a\nb\nc\nd\ne\nf\ng\nh"
            let new = "a\nB\nc\nd\ne\nf\ng\nh\ni"
            let hs = LineDiff.hunks(old: old, new: new)
            check(hs.count == 2, "hunks: two separate changes become two hunks")
            if hs.count == 2 {
                check(LineDiff.reject(hs[0], in: new) == "a\nb\nc\nd\ne\nf\ng\nh\ni", "hunks: reject restores only that hunk")
                check(LineDiff.accept(hs[1], in: old) == "a\nb\nc\nd\ne\nf\ng\nh\ni", "hunks: accept folds that hunk into the baseline")
                check(LineDiff.hunks(old: LineDiff.accept(hs[1], in: old), new: new).count == 1, "hunks: an accepted hunk leaves review")
            }
        }
        // Milestone 3: index, fuzzy matching, problems, completion clean-up.
        check(CodeIndex.tokens("getUserToken") == ["get", "user", "token", "getusertoken"], "index: camelCase identifiers split into words")
        let swiftSyms = CodeIndex.symbols(in: "struct Session {\n    func validateToken(_ t: String) -> Bool { true }\n}\n", file: "a.swift")
        check(swiftSyms.map(\.name) == ["Session", "validateToken"], "index: Swift symbols")
        let tsSyms = CodeIndex.symbols(in: "export async function login(u) {}\nexport const parseConfig = (s: string) => s\nclass Store {}\n", file: "a.ts")
        check(Set(tsSyms.map(\.name)) == ["login", "parseConfig", "Store"], "index: TypeScript functions, arrow functions and classes")
        let pySyms = CodeIndex.symbols(in: "class Cache:\n    def get(self):\n        pass\n", file: "a.py")
        check(pySyms.map(\.name) == ["Cache", "get"], "index: Python classes and methods")
        check((Fuzzy.score("csv", "CodeSessionView.swift") ?? -1) > (Fuzzy.score("csv", "Sources/misc/cache/values.txt") ?? -1), "fuzzy: word starts rank higher")
        check(Fuzzy.score("xyz", "main.swift") == nil, "fuzzy: non-matches are excluded")
        let root = URL(fileURLWithPath: "/proj")
        let probs = ProblemParser.parse("""
        /proj/Sources/App.swift:12:5: error: cannot find 'foo' in scope
        src/a.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
        app/util.py:4:1: F401 'os' imported but unused
        error[E0308]: mismatched types
         --> src/main.rs:4:5
        Traceback (most recent call last):
          File "app/run.py", line 9, in <module>
        ValueError: bad value
        """, root: root)
        check(probs.count == 5, "problems: clang/swift, tsc, ruff, rustc and Python tracebacks are parsed (\(probs.count))")
        check(probs.first?.file == "/proj/Sources/App.swift" && probs.first?.line == 12 && probs.first?.severity == .error, "problems: file, line and severity")
        check(probs.contains { $0.file == "/proj/src/main.rs" && $0.line == 4 }, "problems: rustc locations from the --> line")
        check(Autocompleter.clean("    let total = items.count", currentLine: "    let total", suffix: "\n}") == " = items.count",
              "autocomplete: repeated text before the cursor is dropped")
        check(Autocompleter.clean("```swift\nreturn x\n```", currentLine: "    ", suffix: "") == "return x", "autocomplete: fences are stripped")
        check(InlineEditor.stripFences("```python\nx = 1\n```") == "x = 1", "inline edit: fences are stripped")
        // Design D2: direct text edits written back to the source.
        let page = "<section class=\"slide\"><a class=\"btn\">Learn more</a><a class=\"btn\">Learn more</a><p>Fish &amp; chips</p></section>"
        check(DesignEditing.applyTextEdit(html: page, old: "Learn more", new: "Start free", occurrence: 1)
              == "<section class=\"slide\"><a class=\"btn\">Learn more</a><a class=\"btn\">Start free</a><p>Fish &amp; chips</p></section>",
              "text edit: the right one of two identical texts is replaced")
        check(DesignEditing.applyTextEdit(html: page, old: "Fish & chips", new: "Fish & peas", occurrence: 0)?.contains("<p>Fish &amp; peas</p>") == true,
              "text edit: HTML entities are matched and written escaped")
        check(DesignEditing.applyTextEdit(html: page, old: "Not there", new: "x", occurrence: 0) == nil, "text edit: unknown text falls back to the agent")
        check(DesignEditing.applyTextEdit(html: "<p>a <b>more</b> text</p>", old: "more", new: "less", occurrence: 0) == "<p>a <b>less</b> text</p>",
              "text edit: only whole text nodes match")
        let tw = [DesignTweak(name: "--hero-size", label: nil, type: "range", min: 60, max: 160, step: 4, unit: "px", options: nil, value: "120"),
                  DesignTweak(name: "--accent", label: "Accent", type: "color", min: nil, max: nil, step: nil, unit: nil, options: nil, value: "#D6C8F4")]
        check(DesignEditing.tweaksCSS(tw).contains("--hero-size: 120px;") && DesignEditing.tweaksCSS(tw).contains("--accent: #D6C8F4;"), "tweaks: CSS is generated with units")
        check(tw[0].title == "Hero Size" && tw[0].number == 120, "tweaks: labels and numbers")
        let msg = DesignEditing.message(for: [DesignComment(frame: 2, path: "div.grid > div.card:nth-of-type(2) > b", label: "b \"132K\"", text: "Make it bigger", everywhere: true)], kind: .slides)
        check(msg.contains("slide 2") && msg.contains("`div.grid > div.card:nth-of-type(2) > b`") && msg.contains("every matching element"),
              "comments: the message names the slide, selector and apply-everywhere")
        // Verification: which test command a project gets.
        do {
            let root = CodePaths.dir(CodePaths.root.appendingPathComponent(".scratch/selftest-tests", isDirectory: true))
            defer { try? FileManager.default.removeItem(at: root) }
            func reset() { try? FileManager.default.removeItem(at: root); CodePaths.dir(root) }
            func put(_ p: String, _ t: String = "") { let u = root.appendingPathComponent(p); CodePaths.dir(u.deletingLastPathComponent()); try? t.write(to: u, atomically: true, encoding: .utf8) }
            reset(); put("package.json", #"{"scripts":{"test":"echo \"Error: no test specified\" && exit 1"}}"#)
            check(Verifier.detectTests(in: root) == nil, "tests: npm's placeholder test script is ignored")
            reset(); put("package.json", #"{"scripts":{"test":"node --test"}}"#); put("pnpm-lock.yaml")
            check(Verifier.detectTests(in: root)?.command.hasPrefix("pnpm test") == true, "tests: the package's test script, with its package manager")
            reset(); put("pyproject.toml"); put("tests/test_api.py")
            check(Verifier.detectTests(in: root)?.command.contains("unittest discover -s tests") == true, "tests: Python tests folder (pytest when installed, else unittest)")
            reset(); put("pyproject.toml"); put("app.py")
            check(Verifier.detectTests(in: root) == nil, "tests: no tests, no test step")
            reset(); put("package.json", #"{"scripts":{"test":"jest"}}"#); put(".asteral/test.sh", "exit 0")
            check(Verifier.detectTests(in: root)?.command == "sh .asteral/test.sh", "tests: .asteral/test.sh wins")
            let review = AgentSession.reviewPrompt(request: "Add dark mode")
            check(review.contains("Add dark mode") && review.contains("run the program") && review.contains("don't touch working code") && review.contains("Verified:"),
                  "review: asks for evidence per requirement, protects working code")
        }
        // iOS Simulator: parsing simctl and xcodebuild output (no Xcode needed).
        do {
            let list = #"""
            {"devicetypes":[{"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16","name":"iPhone 16","productFamily":"iPhone"},
              {"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro","name":"iPhone 17 Pro","productFamily":"iPhone"},
              {"identifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max","name":"iPhone 17 Pro Max","productFamily":"iPhone"},
              {"identifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Air","name":"iPad Air","productFamily":"iPad"}],
             "runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-18-4","name":"iOS 18.4","version":"18.4","platform":"iOS","isAvailable":true},
              {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-0","name":"iOS 26.0","version":"26.0","platform":"iOS","isAvailable":true},
              {"identifier":"com.apple.CoreSimulator.SimRuntime.watchOS-12-0","name":"watchOS 12.0","version":"12.0","platform":"watchOS","isAvailable":true},
              {"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-17-0","name":"iOS 17.0","version":"17.0","platform":"iOS","isAvailable":false}],
             "devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"AAA","name":"iPhone 17 Pro","state":"Booted","isAvailable":true,"deviceTypeIdentifier":"x"}],
               "com.apple.CoreSimulator.SimRuntime.iOS-17-0":[{"udid":"BBB","name":"Old","state":"Shutdown","isAvailable":false}]}}
            """#
            let parsed = SimParse.list(Data(list.utf8))
            check(parsed.runtimes.count == 3 && parsed.devices.count == 1 && parsed.devices[0].state == "Booted", "simulator: runtimes and devices parsed, unavailable ones skipped")
            let pick = SimParse.defaultDevice(runtimes: parsed.runtimes, types: parsed.types)
            check(pick?.0.name == "iOS 26.0" && pick?.1.name == "iPhone 17 Pro", "simulator: newest iOS with a current iPhone Pro (\(pick.map { "\($0.0.name), \($0.1.name)" } ?? "none"))")
            check(SimParse.schemes(Data(#"{"project":{"name":"Tide","schemes":["Tide","TideWidget"]}}"#.utf8)) == ["Tide", "TideWidget"]
                  && SimParse.schemes(Data(#"{"workspace":{"name":"W","schemes":["App"]}}"#.utf8)) == ["App"], "simulator: schemes from projects and workspaces")
            let root = CodePaths.dir(CodePaths.root.appendingPathComponent(".scratch/selftest-ios", isDirectory: true))
            defer { try? FileManager.default.removeItem(at: root) }
            for d in ["Tide.xcodeproj", "Tide.xcworkspace", "Pods/Pods.xcodeproj", "Tide.xcodeproj/project.xcworkspace"] { CodePaths.dir(root.appendingPathComponent(d)) }
            check(SimParse.container(in: root)?.lastPathComponent == "Tide.xcworkspace", "simulator: the workspace wins; Pods and inner workspaces are ignored")
            let products = CodePaths.dir(root.appendingPathComponent("Products"))
            let app = CodePaths.dir(products.appendingPathComponent("Tide.app"))
            try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.tide"], format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
            check(SimParse.builtApp(in: products, scheme: "Tide")?.1 == "com.example.tide", "simulator: finds the built app and its bundle id")
            let log = "Compiling\n/x/ContentView.swift:12:5: error: cannot find 'foo' in scope\n/x/ContentView.swift:12:5: error: cannot find 'foo' in scope\n** BUILD FAILED **"
            check(SimParse.errors(log).count == 2, "simulator: build errors extracted without duplicates")
            if FileManager.default.fileExists(atPath: "/Applications/Xcode.app") == false {
                check(XcodeEnv.find() == nil, "simulator: no Xcode on this Mac is detected as missing (Command Line Tools alone don't count)")
            }
        }
        // Design: duplicates, your templates, speaker notes and the design skills.
        MainActor.assumeIsolated {
            let systems = DesignStore.loadSystems()
            guard let nebula = systems.first(where: { $0.id == "builtin-nebula" }), let neutral = systems.first(where: { $0.id == "builtin-neutral" }) else {
                check(false, "design: built-in systems load"); return
            }
            let d = DesignStore.create(title: "Selftest deck", kind: .slides, system: nebula)
            try? "<section class=\"slide\">Hello</section>".write(to: d.entry, atomically: true, encoding: .utf8)
            try? "/* mine */".write(to: d.folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
            func text(_ dir: URL, _ f: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8) }
            let copy = DesignStore.duplicate(d)
            let all = DesignStore.loadDesigns()
            check(copy.map { c in c.id != d.id && c.sessionID != d.sessionID && c.title == "Selftest deck copy" && text(c.folder, "index.html") == text(d.folder, "index.html")
                    && text(c.folder, "styles.css") == "/* mine */" && all.contains { $0.id == c.id } } ?? false,
                  "design: Duplicate copies the files under a new id with a new chat")
            let before = DesignStore.loadTemplates().count
            let t = DesignStore.saveTemplate(d)
            let listed = DesignStore.loadTemplates()
            check(t != nil && listed.count == before + 1 && listed.contains { $0.id == t?.id } && !DesignStore.loadDesigns().contains { $0.id == t?.id },
                  "design: Duplicate as template lists it under your templates, not as a design")
            let fromT = t.flatMap { DesignStore.create(from: $0, title: "From template", system: neutral) }
            check(fromT.map { $0.systemID == neutral.id && $0.kind == .slides && $0.title == "From template" && text($0.folder, "styles.css") == "/* mine */"
                    && text($0.folder, "design-system.css") == neutral.tokens } ?? false,
                  "design: a design from a template copies its files and takes the chosen design system")
            if let t { DesignStore.deleteTemplate(t) }
            check(DesignStore.loadTemplates().count == before, "design: deleting a template removes it from the list")
            var notes = d
            notes.speakerNotes = true
            check(DesignPrompt.build(design: notes, system: nebula, canSee: false).contains("aside class=\"notes\"")
                  && !DesignPrompt.build(design: d, system: nebula, canSee: false).contains("Speaker notes (on"),
                  "design: speaker notes reach Nova's prompt only when the deck asks for them")
            for x in [d] + [copy, fromT].compactMap({ $0 }) { DesignStore.delete(x) }
            let skills = ["interactive-prototype", "make-a-deck", "make-tweakable", "frontend-design", "wireframe", "make-a-doc"]
            check(skills.allSatisfy { name in CoworkSkills.skill(name).map { $0.builtIn && $0.body.split(separator: "\n").count >= 30 && !$0.description.isEmpty } ?? false },
                  "design skills: the six built-in design skills load")
            check(CoworkSkills.skill("make-a-deck").map { AgentSession.skillRequest($0, task: "A deck").contains("aside class=\"notes\"") } ?? false
                  && CoworkSkills.skill("make-tweakable").map { $0.body.contains("tweaks.json") } ?? false,
                  "design skills: /make-a-deck brings the notes rules, make-tweakable the tweaks.json format")
            check(!CoworkSkills.promptList().contains("make-a-deck") && CoworkSkills.promptList().contains("pptx"),
                  "design skills: Cowork's skill list keeps its document skills and leaves out the design ones")
        }
        ArtifactKinds.selfTest(check)
        MainActor.assumeIsolated { SessionExtrasTest.run(check) }
        DesignSystemFlow.selfTest(check)
        CanvasEdits.selfTest(check)
        // Sheets: "=" and words asks Nova for a formula; its reply is read back as a formula.
        check(SheetAI.isDescription("=total revenue of oat drinks") && !SheetAI.isDescription("=SUM(B2:B6)")
              && !SheetAI.isDescription("=IF(A2>1,\"big one\",\"small one\")") && !SheetAI.isDescription("=A2 AND B2"),
              "artifact sheet: = followed by words is a description, a formula is not")
        check(SheetAI.extract("Here it is:\n```\n=SUM(D2:D6)\n```") == "=SUM(D2:D6)" && SheetAI.extract("`=ROUND(B2*C2, 1)`.") == "=ROUND(B2*C2, 1)"
              && SheetAI.extract("I can't do that") == nil, "artifact sheet: the formula is read out of Nova's reply")
        safety()
        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
