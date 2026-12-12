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

    static func run() -> Never {
        // Containment: every folder macOS frameworks write to points inside the Asteral folder.
        do {
            let root = CodePaths.root.path
            let fm = FileManager.default
            // (macOS's temp folder can't be redirected; what lands there is removed when the app exits.)
            let dirs = [ProcessInfo.processInfo.environment["TMPDIR"] ?? "", NSHomeDirectory(), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].path,
                        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path, fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].path]
            check(Containment.isContained && dirs.allSatisfy { $0.hasPrefix(root) },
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
        check(Permission.check(tool: "edit_file", args: ["path": "/etc/hosts"], mode: .acceptEdits, workspace: ws, sessionAllows: [], verifyCommands: []) == .ask(reason: "Writes outside the project"),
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
        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
