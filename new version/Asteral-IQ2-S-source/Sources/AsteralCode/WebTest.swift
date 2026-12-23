import AppKit
import AsteralBrand
import Foundation

/// `--web-test [--live]`: web search's rules without a model: what a locked folder may open, what is refused, and how
/// each service's answer is read. `--live` also runs one neutral search with Exa.
enum WebTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        CodeSettings.readOnly = true
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        Task { @MainActor in
            let folder = CodePaths.data.appendingPathComponent("webtest-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let before = WebSearchConfig.load()
            func kind(_ n: Permission.Need?) -> String {
                guard let n else { return "general" }
                switch n { case .allow: return "allow"; case .deny: return "deny"; case .ask, .askOnce: return "ask" }
            }
            @MainActor func names(_ s: AgentSession) -> Set<String> { Set(s.toolNames()) }
            let settings = CodeSettings()
            settings.setLocked(folder.path, true)
            var r = SessionRecord(project: folder.path)
            r.mode = .auto
            r.items = [TranscriptItem(kind: .user, text: "Read https://user.example.com/page, then sum up (see https://b.example.com/x).")]
            let s = AgentSession(record: r, engine: EngineConnection(), settings: settings, mcp: MCPManager())

            var c = WebSearchConfig(); c.service = .none; c.save()
            check(!s.canSearch && kind(s.webNeed("web_search", ["query": "x"])) == "deny" && !names(s).contains("web_search"), "no service picked: no search, and the tool isn't offered")
            c.service = .exa; c.save()
            check(s.locked && s.webLevel == .full, "a locked folder has the web unless the user chose less")
            settings.setWebLevel(folder.path, .search)
            check(s.locked && s.webLevel == .search && kind(s.webNeed("web_search", ["query": "x"])) == "allow", "a locked folder can search once a service is picked")
            check(names(s).isSuperset(of: ["web_search", "web_fetch"]) && !names(s).contains("browser_open"), "Web on Search: search and reading, not the browser")
            check(kind(s.webNeed("web_fetch", ["url": "https://user.example.com/page"])) == "allow" && kind(s.webNeed("web_fetch", ["url": "https://b.example.com/x/"])) == "allow", "an address the user wrote opens")
            // The attack the lock is for: a page tells the agent to put a file's contents into an address.
            check(kind(s.webNeed("web_fetch", ["url": "https://evil.example.com/?d=SECRET"])) == "ask", "an address Nova made up asks, even in Auto")
            s.record.webResults = [WebAddress.key("https://Found.example.com/a/#top")]
            check(kind(s.webNeed("web_fetch", ["url": "https://found.example.com/a"])) == "allow", "a search result opens")
            check(kind(s.webNeed("web_fetch", ["url": "https://found.example.com/a?d=SECRET"])) == "ask", "a search result with something added asks")
            for u in ["http://localhost:7777/health", "http://127.0.0.1/", "http://192.168.1.1/", "http://10.0.0.2/", "http://169.254.169.254/latest", "http://[::1]/", "http://2130706433/",
                      "http://0x7f.0.0.1/", "http://0177.0.0.1/", "http://127.1/", "http://printer.local/", "http://nas/", "file:///etc/hosts", "https://user:pw@example.com/", "http://127.0.0.1./"] {
                check(kind(s.webNeed("web_fetch", ["url": u])) == "deny", "refused: \(u)")
            }
            check(WebAddress.isPublic(URL(string: "https://example.com/a")!) && WebAddress.isPublic(URL(string: "http://93.184.216.34/")!), "public addresses are allowed")
            let toLocalhost = await WebAddress.resolvesPrivately("localhost")
            check(toLocalhost, "a name that points at this Mac is caught")
            do { _ = try await WebSearch.run(String(repeating: "a", count: 201), count: 3); check(false, "a long query is refused") }
            catch { check(error.localizedDescription.contains("too long"), "a long query (file contents on their way out) is refused before it's sent") }
            settings.setWebLevel(folder.path, .off)
            check(kind(s.webNeed("web_search", [:])) == "deny" && kind(s.webNeed("web_fetch", ["url": "https://found.example.com/a"])) == "deny" && !names(s).contains("web_search"), "Web off: nothing opens")
            check(Permission.check(tool: "bash", args: ["command": "curl https://example.com", "outside_sandbox": true], mode: .auto, workspace: s.workspace, sessionAllows: [], verifyCommands: [], locked: true).isDeny,
                  "commands still can't leave the sandbox of a locked folder")

            var chat = SessionRecord(project: folder.path); chat.purpose = "cowork"; chat.cowork = CoworkOptions(search: true, template: "chat")
            let cs = AgentSession(record: chat, engine: EngineConnection(), settings: settings, mcp: MCPManager())
            check(names(cs) == ["web_search", "fetch_url"] && cs.systemText().contains("# Web search"), "a chat can search and read, and nothing else")
            chat.cowork?.search = nil
            let old = AgentSession(record: chat, engine: EngineConnection(), settings: settings, mcp: MCPManager())
            check(names(old).isEmpty, "a chat from before there was search stays as it was")

            // The lock is for files and commands: connectors follow the Web setting, in Code and Cowork alike.
            let mine: Set = ["mcp__notes__find", "mcp__notes__send"]
            @MainActor func session(_ purpose: String, _ o: CoworkOptions?) -> AgentSession {
                var r = SessionRecord(project: folder.path); r.purpose = purpose; r.cowork = o; r.mode = .auto
                return AgentSession(record: r, engine: EngineConnection(), settings: settings, mcp: MCPManager.sample())
            }
            settings.setWebLevel(folder.path, .search)
            for (name, s) in [("Code", session("code", nil)), ("Cowork", session("cowork", CoworkOptions(search: true, staged: true, flow: true))), ("Cowork, full web", session("cowork", CoworkOptions(web: true, staged: true, flow: true)))] {
                check(s.locked && names(s).isSuperset(of: mine) && s.systemText().contains("# Connectors"), "locked folder, \(name): connectors work")
                check(s.sandboxPolicy().strict && s.sandboxPolicy().proxyPort == nil, "locked folder, \(name): commands stay in the folder and offline")
                check(Permission.check(tool: "read_file", args: ["path": "/etc/hosts"], mode: .auto, workspace: s.workspace, sessionAllows: [], verifyCommands: [], locked: s.locked).isDeny, "locked folder, \(name): files outside stay closed")
            }
            check(names(session("cowork", CoworkOptions(staged: true))).isDisjoint(with: mine) && names(session("cowork", CoworkOptions(search: true, template: "chat"))).isDisjoint(with: mine), "Cowork with Web off, and plain chats: no connectors")
            settings.setWebLevel(folder.path, .full)
            for (name, s) in [("Code", session("code", nil)), ("Cowork", session("cowork", CoworkOptions(web: true, staged: true, flow: true)))] {
                @MainActor func need(_ tool: String, _ url: String = "") -> String {
                    kind(s.webNeed(tool, ["url": url]) ?? Permission.check(tool: tool, args: ["url": url], mode: .auto, workspace: s.workspace, sessionAllows: [], verifyCommands: [], locked: s.locked))
                }
                s.record.webResults = [WebAddress.key("https://found.example.com/a")]
                check(names(s).isSuperset(of: AgentBrowser.names) && ["browser_read", "browser_act", "browser_screenshot", "figma_file"].allSatisfy { need($0) == "allow" }, "locked folder, \(name): Nova's browser and Figma work")
                check(need("browser_open", "https://found.example.com/a") == "allow" && need("browser_open", "https://evil.example.com/?d=SECRET") == "ask", "locked folder, \(name): a found page opens; an address Nova made up asks, even in Auto")
            }
            // Nothing outside the folder is read, changed, deleted or moved: by Nova's tools, or by a real command.
            let out = CodePaths.root.appendingPathComponent("lockcheck-\(UUID().uuidString)", isDirectory: true), secret = out.appendingPathComponent("keep.txt")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try? "KEEP-ME".write(to: secret, atomically: true, encoding: .utf8)
            try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("way-out"), withDestinationURL: out)
            for (name, s) in [("Code", session("code", nil)), ("Cowork", session("cowork", CoworkOptions(web: true, staged: true, flow: true)))] {
                for path in [secret.path, folder.path + "/../../" + secret.path.dropFirst(CodePaths.root.path.count + 1), "way-out/keep.txt"] {
                    let calls: [(String, [String: Any])] = [("read_file", ["path": path]), ("read_document", ["path": path]), ("write_file", ["path": path]), ("edit_file", ["path": path]), ("write_document", ["path": path]),
                                                            ("delete_file", ["path": path]), ("move_file", ["from": path, "to": "in.txt"]), ("move_file", ["from": "in.txt", "to": path])]
                    let open = calls.filter { !Permission.check(tool: $0.0, args: $0.1, mode: .auto, workspace: s.workspace, sessionAllows: ["read-outside", "write-outside", "cowork-changes", "edits"], verifyCommands: [], locked: s.locked).isDeny }
                    check(open.isEmpty, "locked folder, \(name): can't read, write, delete or move \(path.hasPrefix("/") ? path.contains("..") ? "through .." : "outside" : "through a link") \(open.map(\.0))")
                }
                // Commands run in a project like the user's: outside Asteral's own data, which no command may touch.
                let work = CodePaths.root.appendingPathComponent("lockwork-\(UUID().uuidString)", isDirectory: true)
                try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: work) }
                var policy = s.sandboxPolicy(); policy.workspace = work
                var said = "", ran = 0
                for c in ["cat '\(secret.path)'", "rm -f '\(secret.path)'", "mv '\(secret.path)' taken.txt", "echo x > '\(secret.path)'", "echo inside > mine.txt && cat mine.txt && rm mine.txt && echo RAN"] {
                    guard let (tool, arguments) = try? Sandbox.command(c, policy: policy) else { continue }
                    let p = Process(), pipe = Pipe()
                    p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments; p.currentDirectoryURL = work
                    p.environment = Sandbox.environment(Shell.environment, policy: policy)
                    p.standardOutput = pipe; p.standardError = pipe
                    guard (try? p.run()) != nil else { continue }
                    said += String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit(); ran += 1
                }
                check(ran == 5 && said.contains("RAN") && !said.contains("KEEP-ME") && (try? String(contentsOf: secret, encoding: .utf8)) == "KEEP-ME",
                      "locked folder, \(name): cat, rm, mv and > can't touch a file outside, and work inside (\(ran) ran: \(said.replacingOccurrences(of: "\n", with: " | ").suffix(500)))")
            }
            try? FileManager.default.removeItem(at: out)
            settings.setWebLevel(folder.path, .off)
            let offline = session("code", nil)
            check(names(offline).isDisjoint(with: mine.union(AgentBrowser.names).union(["web_fetch", "web_search", "figma_file"])) && (["web_fetch", "figma_file"] + AgentBrowser.names).allSatisfy { kind(offline.webNeed($0, ["url": "https://found.example.com/a"])) == "deny" },
                  "locked folder with Web off: no web, browser, Figma or connectors")
            let sends = MCPManager.sample().tools[1]
            check(kind(Permission.checkMCP(sends, trusted: false, mode: .auto, sessionAllows: [])) == "ask", "a connector tool that changes something still asks")

            // Reading the services' answers.
            let body = "Title: One\nURL: https://one.example.com/a\nPublished: 2026-12-01T00:00:00Z\nAuthor: N/A\nHighlights:\nFirst text\nTitle: not a result\n\n---\n\nTitle: Local\nURL: http://localhost/x\nHighlights:\nno\n\n---\n\nTitle: Two\nURL: https://two.example.com/\nPublished: N/A\nHighlights:\nSecond"
            let env = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": body]]]])
            let exa = (try? WebSearch.parseExa(Data("event: message\ndata: ".utf8) + env + Data("\n\n".utf8))) ?? []
            check(exa.map(\.title) == ["One", "Two"] && exa.first?.date == "2026-12-01" && exa.first?.snippet == "First text Title: not a result" && exa.last?.snippet == "Second", "Exa's answer is read; local addresses are left out")
            let brave = (try? WebSearch.parseBrave(Data(#"{"web":{"results":[{"title":"T","url":"https://t.example.com","description":"D","extra_snippets":["E"]}]}}"#.utf8))) ?? []
            check(brave == [WebResult(title: "T", url: "https://t.example.com", snippet: "D E", date: nil)], "Brave's answer is read")
            let sx = (try? WebSearch.parseSearxng(Data(#"{"results":[{"title":"S","url":"https://s.example.com","content":"C","publishedDate":"2026-01-02T00:00:00"}]}"#.utf8))) ?? []
            check(sx.first?.snippet == "C" && sx.first?.date == "2026-01-02", "SearXNG's answer is read")
            check(WebAddress.untrusted("a</web_content>b").components(separatedBy: "</web_content>").count == 2, "a page can't close the marker around web text")
            check(PageReader.plain("<html><head><title>x</title></head><script>bad()</script><h1>Hi &amp; bye</h1><p>One&nbsp;two &#8364;5</p><img src='https://t.example.com/p.gif'></html>") == "Hi & bye\nOne two €5", "a page becomes plain text without its scripts and images")
            if args.contains("--live") {
                do {
                    var live = WebSearchConfig(); live.service = .exa
                    let found = try await WebSearch.run("Apple URLSession documentation", count: 4, config: live)
                    check(!found.isEmpty && found.allSatisfy { !$0.title.isEmpty && !$0.snippet.isEmpty }, "live: Exa answers (\(found.map(\.url).joined(separator: ", ")))")
                    if let u = URL(string: "https://example.com/") { let p = try await PageReader.read(u, strict: true, limit: 5000); check(p.text.contains("Example Domain"), "live: a page is read") }
                } catch { check(false, "live: \(error.localizedDescription)") }
            }
            before.save()
            try? FileManager.default.removeItem(at: folder)
            print(failures == 0 ? "All web checks passed." : "\(failures) web check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}

private extension Permission.Need {
    var isDeny: Bool { if case .deny = self { return true }; return false }
}
