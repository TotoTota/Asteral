import Foundation

/// Model Context Protocol support: Asteral Code connects to MCP servers (stdio or Streamable HTTP) and offers their
/// tools to the agent as `mcp__<server>__<tool>`.
///
/// Config files, same shape as Claude Code's `.mcp.json`:
///   project: `<project>/.asteral/mcp.json` (and `<project>/.mcp.json`)
///   global:  `data/code/mcp.json`
/// { "mcpServers": { "name": { "command": "…", "args": […], "env": {…} } | { "url": "…", "headers": {…} } } }
/// Optional per server: "disabled": true, "trusted": true (no permission prompts), "timeout": seconds.
struct MCPServerConfig: Equatable {
    let name: String
    var command: String?
    var args: [String] = []
    var env: [String: String] = [:]
    var url: String?
    var headers: [String: String] = [:]
    var disabled = false
    var trusted = false
    var timeout: Double = 60
    /// stdio servers run in a Seatbelt sandbox (network on, writes only to their home, caches and the project).
    /// Only Asteral's own global config can turn that off.
    var sandboxed = true
    var source: String

    /// Identity of what would run, for approving a project-defined server (any change needs a new approval).
    var fingerprint: String {
        let d: [String: Any] = ["command": command ?? "", "args": args, "env": env, "url": url ?? "", "headers": headers]
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data()
        return Journal.sha(data)
    }

    var summary: String { url ?? ([command ?? ""] + args).joined(separator: " ") }

    static func load(project: URL?) -> [MCPServerConfig] {
        var files: [(URL, String)] = [(CodePaths.data.appendingPathComponent("mcp.json"), "Global")]
        if let project {
            files.append((project.appendingPathComponent(".mcp.json"), "Project"))
            files.append((project.appendingPathComponent(".asteral/mcp.json"), "Project"))
        }
        var byName: [String: MCPServerConfig] = [:]
        var order: [String] = []
        for (url, source) in files {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let servers = (json["mcpServers"] ?? json["servers"]) as? [String: [String: Any]] else { continue }
            for (name, d) in servers.sorted(by: { $0.key < $1.key }) {
                var c = MCPServerConfig(name: name, source: source)
                c.command = d["command"] as? String
                c.args = d["args"] as? [String] ?? []
                c.env = d["env"] as? [String: String] ?? [:]
                c.url = d["url"] as? String
                c.headers = d["headers"] as? [String: String] ?? [:]
                c.disabled = d["disabled"] as? Bool ?? false
                // A project's own files (which the agent can write) can never mark a server trusted or unsandboxed.
                c.trusted = source == "Global" && (d["trusted"] as? Bool ?? false)
                c.sandboxed = source != "Global" || (d["sandbox"] as? Bool ?? true)
                c.timeout = (d["timeout"] as? NSNumber)?.doubleValue ?? 60
                guard c.command != nil || c.url != nil else { continue }
                if byName[name] == nil { order.append(name) }
                byName[name] = c // project files override global
            }
        }
        return order.compactMap { byName[$0] }
    }
}

struct MCPTool: Equatable {
    let server: String
    let name: String
    let description: String
    let inputSchema: [String: Any]
    let readOnly: Bool
    var qualifiedName: String { "mcp__\(MCPTool.sanitize(server))__\(MCPTool.sanitize(name))" }

    static func sanitize(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "_" }.prefix(28))
    }

    static func == (a: MCPTool, b: MCPTool) -> Bool { a.server == b.server && a.name == b.name }
}

enum MCPError: LocalizedError {
    case transport(String), rpc(Int, String), timeout(String), authRequired(String)
    var errorDescription: String? {
        switch self {
        case .authRequired: return "Sign in required."
        case .transport(let m): return m
        case .rpc(let code, let m): return "MCP error \(code): \(m)"
        case .timeout(let m): return "MCP server timed out (\(m))."
        }
    }
}

/// One JSON-RPC connection: a child process over stdio, or Streamable HTTP.
final class MCPClient: @unchecked Sendable {
    static let protocolVersion = "2025-06-18"

    let config: MCPServerConfig
    private let projectRoot: URL?
    private let lock = NSLock()
    private var process: Process?
    private var stdin: FileHandle?
    private var buffer = Data()
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var sessionID: String?
    private(set) var stderrTail = ""
    var onExit: ((Int32) -> Void)?

    init(config: MCPServerConfig, projectRoot: URL?) {
        self.config = config
        self.projectRoot = projectRoot
    }

    // MARK: Lifecycle

    func start() async throws -> [MCPTool] {
        if config.url == nil { try launch() }
        let initResult = try await request("initialize", [
            "protocolVersion": Self.protocolVersion,
            "capabilities": ["roots": ["listChanged": false]],
            "clientInfo": ["name": "Asteral Code", "version": "0.1.0"],
        ], timeout: 30)
        _ = initResult
        try await notify("notifications/initialized")
        return try await listTools()
    }

    func listTools() async throws -> [MCPTool] {
        var tools: [MCPTool] = []
        var cursor: String?
        repeat {
            let r = try await request("tools/list", cursor.map { ["cursor": $0] } ?? [:], timeout: 30)
            for t in r["tools"] as? [[String: Any]] ?? [] {
                guard let name = t["name"] as? String else { continue }
                let annotations = t["annotations"] as? [String: Any] ?? [:]
                tools.append(MCPTool(server: config.name, name: name, description: t["description"] as? String ?? "",
                                     inputSchema: t["inputSchema"] as? [String: Any] ?? ["type": "object", "properties": [:]],
                                     readOnly: annotations["readOnlyHint"] as? Bool ?? false))
            }
            cursor = r["nextCursor"] as? String
        } while cursor != nil
        return tools
    }

    func call(_ tool: String, arguments: [String: Any]) async throws -> String {
        try await callWithImages(tool, arguments: arguments).text
    }

    /// The tool's text, plus the images it returned (decoded), so the agent can show them to a vision model.
    func callWithImages(_ tool: String, arguments: [String: Any]) async throws -> (text: String, images: [Data]) {
        let r = try await request("tools/call", ["name": tool, "arguments": arguments], timeout: config.timeout)
        var parts: [String] = []
        var images: [Data] = []
        for item in r["content"] as? [[String: Any]] ?? [] {
            switch item["type"] as? String {
            case "text": parts.append(item["text"] as? String ?? "")
            case "image":
                if let b64 = item["data"] as? String, let d = Data(base64Encoded: b64) { images.append(d) }
                parts.append("[image: \(item["mimeType"] as? String ?? "image")]")
            case "resource":
                let res = item["resource"] as? [String: Any] ?? [:]
                parts.append((res["text"] as? String) ?? "[resource \(res["uri"] as? String ?? "")]")
            case "resource_link": parts.append("[resource \(item["uri"] as? String ?? "")]")
            default: break
            }
        }
        if parts.isEmpty, let structured = r["structuredContent"], JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]) {
            parts.append(String(decoding: data, as: UTF8.self))
        }
        let text = parts.joined(separator: "\n")
        if r["isError"] as? Bool == true { throw MCPError.rpc(0, text.isEmpty ? "The tool reported an error." : text) }
        return (text.isEmpty ? "(no output)" : text, images)
    }

    func stop() {
        lock.lock()
        let p = process
        process = nil
        let pending = waiting
        waiting.removeAll()
        lock.unlock()
        pending.values.forEach { $0.resume(throwing: MCPError.transport("The server stopped.")) }
        try? stdin?.close()
        if let p, p.isRunning {
            p.terminate()
            let pid = p.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if kill(pid, 0) == 0 { kill(pid, SIGKILL) } }
        }
    }

    // MARK: stdio

    /// Package-manager caches go inside the Asteral folder rather than the user's home.
    static var cacheEnvironment: [String: String] {
        let base = CodePaths.dir(CodePaths.data.appendingPathComponent("mcp-cache", isDirectory: true)).path
        return [
            "npm_config_cache": base + "/npm", "XDG_CACHE_HOME": base + "/xdg-cache", "XDG_DATA_HOME": base + "/xdg-data",
            "XDG_STATE_HOME": base + "/xdg-state", "PIP_CACHE_DIR": base + "/pip", "UV_CACHE_DIR": base + "/uv",
            "BUN_INSTALL_CACHE_DIR": base + "/bun", "TMPDIR": CodePaths.dir(URL(fileURLWithPath: base + "/tmp")).path + "/",
        ]
    }

    private func launch() throws {
        guard let command = config.command else { return }
        let p = Process()
        // Run through the shell so `npx`, `uvx` and PATH lookups work as they do in Terminal.
        let script = "exec " + ([command] + config.args).map(Shell.quote).joined(separator: " ")
        var env = Shell.environment
        for (k, v) in Self.cacheEnvironment { env[k] = v }
        // Each server gets its own home inside the Asteral folder unless its config names one.
        // (A HOME outside data/code/mcp-home is ignored: it would let the server's sandbox write there.)
        let homes = CodePaths.data.appendingPathComponent("mcp-home", isDirectory: true)
        var home = homes.appendingPathComponent(MCPTool.sanitize(config.name), isDirectory: true)
        if let h = config.env["HOME"], SafetyStore.within(SafetyStore.canonical(h), SafetyStore.canonical(homes.path)) { home = URL(fileURLWithPath: h) }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        env["HOME"] = home.path
        for (k, v) in config.env where k != "HOME" { env[k] = v }
        if config.sandboxed {
            guard Sandbox.available else { throw MCPError.transport(Sandbox.Unavailable().errorDescription ?? "No sandbox.") }
            let cache = CodePaths.data.appendingPathComponent("mcp-cache", isDirectory: true)
            p.executableURL = URL(fileURLWithPath: Sandbox.exe)
            // Asteral's own Figma server reads its token; no other server can.
            let ownFigma = config.args == ["--figma-mcp"] && Bundle.main.executablePath.map(SafetyStore.canonical) == SafetyStore.canonical(command)
            p.arguments = ["-p", Sandbox.mcpProfile(home: home, cache: cache, project: projectRoot,
                                                    readable: ownFigma ? [SafetyStore.canonical(Figma.tokenFile.path)] : []), "/bin/zsh", "-c", script]
        } else {
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-c", script]
        }
        Journal.shared.log("mcp.launch", ["server": config.name, "source": config.source, "sandboxed": config.sandboxed, "command": script])
        p.environment = env
        p.currentDirectoryURL = projectRoot ?? CodePaths.root
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        output.fileHandleForReading.readabilityHandler = { [weak self] h in self?.receive(h.availableData) }
        errors.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            guard let self, !text.isEmpty else { return }
            self.lock.lock(); self.stderrTail = String((self.stderrTail + text).suffix(4000)); self.lock.unlock()
        }
        p.terminationHandler = { [weak self] proc in
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.lock.lock()
            let pending = self.waiting
            self.waiting.removeAll()
            let wasRunning = self.process != nil
            self.process = nil
            self.lock.unlock()
            let why = "The server exited (code \(proc.terminationStatus)). " + self.stderrTail.suffix(300)
            pending.values.forEach { $0.resume(throwing: MCPError.transport(why)) }
            if wasRunning { self.onExit?(proc.terminationStatus) }
        }
        try p.run()
        process = p
        // Writing to a server that just exited must fail, not end the app with SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        stdin = input.fileHandleForWriting
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        buffer.append(data)
        var messages: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            messages.append(buffer[buffer.startIndex..<nl])
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        lock.unlock()
        for m in messages where !m.isEmpty {
            if let obj = try? JSONSerialization.jsonObject(with: m) as? [String: Any] { handle(obj) }
        }
    }

    private func handle(_ msg: [String: Any]) {
        if let method = msg["method"] as? String {
            // A request from the server to us.
            guard let id = msg["id"] else { return }
            var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
            switch method {
            case "ping": reply["result"] = [String: Any]()
            case "roots/list":
                reply["result"] = ["roots": projectRoot.map { [["uri": $0.absoluteString, "name": $0.lastPathComponent]] } ?? []]
            default: reply["error"] = ["code": -32601, "message": "Asteral Code doesn't support \(method)."]
            }
            write(reply)
            return
        }
        guard let id = (msg["id"] as? NSNumber)?.intValue else { return }
        lock.lock(); let c = waiting.removeValue(forKey: id); lock.unlock()
        if let error = msg["error"] as? [String: Any] {
            c?.resume(throwing: MCPError.rpc(error["code"] as? Int ?? -1, error["message"] as? String ?? "Unknown error"))
        } else {
            c?.resume(returning: msg["result"] as? [String: Any] ?? [:])
        }
    }

    private func write(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        data.append(0x0A)
        lock.lock(); let h = stdin; lock.unlock()
        try? h?.write(contentsOf: data)
    }

    // MARK: Requests

    private func request(_ method: String, _ params: [String: Any], timeout: Double) async throws -> [String: Any] {
        let id: Int = lock.withLock { defer { nextID += 1 }; return nextID }
        let message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        if config.url != nil { return try await http(message, expectReply: true, timeout: timeout) ?? [:] }
        return try await withThrowingTaskGroup(of: [String: Any].self) { group in
            group.addTask {
                // Stop ends the wait too: without this, a stopped turn hung until the server answered.
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<[String: Any], Error>) in
                        self.lock.lock()
                        let alive = self.process != nil, cancelled = Task.isCancelled
                        if alive && !cancelled { self.waiting[id] = c }
                        self.lock.unlock()
                        if cancelled { c.resume(throwing: CancellationError()) }
                        else if alive { self.write(message) }
                        else { c.resume(throwing: MCPError.transport("The server isn't running.")) }
                    }
                } onCancel: {
                    let c = self.lock.withLock { self.waiting.removeValue(forKey: id) }
                    c?.resume(throwing: CancellationError())
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                let c = self.lock.withLock { self.waiting.removeValue(forKey: id) }
                c?.resume(throwing: MCPError.timeout("\(method) after \(Int(timeout)) s"))
                throw MCPError.timeout("\(method) after \(Int(timeout)) s")
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func notify(_ method: String) async throws {
        let message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if config.url != nil { _ = try await http(message, expectReply: false, timeout: 15) } else { write(message) }
    }

    /// Streamable HTTP: POST each message; the reply is JSON or an SSE stream that carries it.
    private func http(_ message: [String: Any], expectReply: Bool, timeout: Double, retried: Bool = false) async throws -> [String: Any]? {
        guard let s = config.url, let url = URL(string: s) else { throw MCPError.transport("Invalid server URL.") }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = "POST"
        r.httpBody = try JSONSerialization.data(withJSONObject: message)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        r.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        let sid = lock.withLock { sessionID }
        if let sid { r.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
        for (k, v) in config.headers { r.setValue(v, forHTTPHeaderField: k) }
        // Servers signed in through the browser get their saved token (refreshed when it's about to expire).
        let usesOAuth = config.headers.keys.contains { $0.lowercased() == "authorization" } == false
        if usesOAuth, let token = await MCPAuth.validToken(for: s, forceRefresh: retried) {
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (bytes, response) = try await Net.session.bytes(for: r)
        let http = response as? HTTPURLResponse
        if let new = http?.value(forHTTPHeaderField: "Mcp-Session-Id") { lock.withLock { sessionID = new } }
        if http?.statusCode == 401, usesOAuth {
            if !retried, MCPAuth.load(s)?.refreshToken != nil { return try await self.http(message, expectReply: expectReply, timeout: timeout, retried: true) }
            throw MCPError.authRequired(http?.value(forHTTPHeaderField: "WWW-Authenticate") ?? "")
        }
        guard let code = http?.statusCode, (200..<300).contains(code) else {
            throw MCPError.transport("The server answered HTTP \(http?.statusCode ?? 0).")
        }
        guard expectReply else { return nil }
        let id = message["id"]
        let isSSE = http?.value(forHTTPHeaderField: "Content-Type")?.contains("event-stream") == true
        var body = Data()
        for try await line in bytes.lines {
            if isSSE {
                guard line.hasPrefix("data:") else { continue }
                let payload = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { continue }
                if obj["method"] != nil { continue }
                if (obj["id"] as? NSNumber)?.intValue == (id as? Int) { return try unwrap(obj) }
            } else {
                body.append(Data(line.utf8)); body.append(0x0A)
            }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw MCPError.transport("The server sent an unreadable reply.")
        }
        return try unwrap(obj)
    }

    private func unwrap(_ obj: [String: Any]) throws -> [String: Any] {
        if let e = obj["error"] as? [String: Any] { throw MCPError.rpc(e["code"] as? Int ?? -1, e["message"] as? String ?? "Unknown error") }
        return obj["result"] as? [String: Any] ?? [:]
    }
}

/// Runs the project's MCP servers and routes the agent's tool calls to them.
@MainActor
final class MCPManager: ObservableObject {
    enum Status: Equatable { case starting, ready, failed(String), disabled, stopped, needsSignIn(String), signingIn, needsApproval }

    struct Server: Identifiable {
        var id: String { config.name }
        var config: MCPServerConfig
        var status: Status
        var tools: [MCPTool] = []
        var client: MCPClient?
    }

    @Published private(set) var servers: [Server] = []
    private var project: URL?

    func load(project: URL?) {
        stopAll()
        self.project = project
        servers = MCPServerConfig.load(project: project).map { c in
            Server(config: c, status: c.disabled ? .disabled : needsApproval(c) ? .needsApproval : .starting)
        }
        for s in servers where s.status == .starting { start(s.config.name) }
    }

    func reload() { load(project: project) }

    // MARK: Approving project-defined servers
    /// A server defined in the project's own `.mcp.json` / `.asteral/mcp.json` (files the agent can write) runs only
    /// after the user approves exactly that command; any change to it needs approving again.
    private static var approvalsFile: URL { SafetyStore.root.appendingPathComponent("mcp-approvals.json") }
    private static func approvals() -> [String: String] {
        (try? Data(contentsOf: approvalsFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
    }
    private func approvalKey(_ c: MCPServerConfig) -> String { SafetyStore.canonical(project?.path ?? "") + "|" + c.name }

    func needsApproval(_ c: MCPServerConfig) -> Bool {
        c.source != "Global" && Self.approvals()[approvalKey(c)] != c.fingerprint
    }

    func approve(_ name: String) {
        guard let i = servers.firstIndex(where: { $0.id == name }) else { return }
        var a = Self.approvals()
        a[approvalKey(servers[i].config)] = servers[i].config.fingerprint
        if let data = try? JSONSerialization.data(withJSONObject: a, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: Self.approvalsFile, options: .atomic) }
        Journal.shared.log("mcp.approve", ["server": name, "summary": servers[i].config.summary, "fingerprint": servers[i].config.fingerprint])
        start(name)
    }

    func start(_ name: String) {
        guard let i = servers.firstIndex(where: { $0.id == name }) else { return }
        if needsApproval(servers[i].config) { servers[i].status = .needsApproval; return }
        servers[i].client?.stop()
        let client = MCPClient(config: servers[i].config, projectRoot: project)
        client.onExit = { [weak self] code in
            Task { @MainActor in self?.mark(name, .failed("Exited with code \(code). \(client.stderrTail.suffix(200))")) }
        }
        servers[i].client = client
        servers[i].status = .starting
        servers[i].tools = []
        Task {
            do {
                let tools = try await client.start()
                if let j = servers.firstIndex(where: { $0.id == name }), servers[j].client === client {
                    servers[j].tools = tools
                    servers[j].status = .ready
                }
            } catch MCPError.authRequired(let www) {
                client.stop()
                mark(name, .needsSignIn(www))
            } catch {
                client.stop()
                mark(name, .failed(error.localizedDescription + (client.stderrTail.isEmpty ? "" : " " + client.stderrTail.suffix(300))))
            }
        }
    }

    /// Opens the browser to sign in to a remote server, then reconnects.
    func signIn(_ name: String) {
        guard let i = servers.firstIndex(where: { $0.id == name }), let url = servers[i].config.url else { return }
        let www: String? = { if case .needsSignIn(let w) = servers[i].status { return w }; return nil }()
        servers[i].status = .signingIn
        Task {
            do {
                _ = try await MCPAuth.signIn(server: url, wwwAuthenticate: www)
                start(name)
            } catch {
                mark(name, .failed(error.localizedDescription))
            }
        }
    }

    func signOut(_ name: String) {
        guard let s = servers.first(where: { $0.id == name }), let url = s.config.url else { return }
        MCPAuth.signOut(url)
        start(name)
    }

    func isSignedIn(_ name: String) -> Bool {
        guard let url = servers.first(where: { $0.id == name })?.config.url else { return false }
        return MCPAuth.load(url) != nil
    }

    private func mark(_ name: String, _ status: Status) {
        if let i = servers.firstIndex(where: { $0.id == name }) { servers[i].status = status }
    }

    func stopAll() {
        for s in servers { s.client?.stop() }
        for i in servers.indices { if servers[i].status != .disabled { servers[i].status = .stopped } }
    }

    /// A connector with one tool that reads and one that sends, without a server behind it (tests).
    static func sample() -> MCPManager {
        let m = MCPManager()
        m.servers = [Server(config: MCPServerConfig(name: "notes", source: "test"), status: .ready, tools: [
            MCPTool(server: "notes", name: "find", description: "", inputSchema: ["type": "object"], readOnly: true),
            MCPTool(server: "notes", name: "send", description: "", inputSchema: ["type": "object"], readOnly: false)])]
        return m
    }

    var tools: [MCPTool] { servers.filter { $0.status == .ready }.flatMap(\.tools) }

    func tool(named qualified: String) -> MCPTool? { tools.first { $0.qualifiedName == qualified } }

    func isTrusted(_ tool: MCPTool) -> Bool { servers.first { $0.id == tool.server }?.config.trusted ?? false }

    var definitions: [[String: Any]] {
        tools.map { t in
            ["type": "function", "function": [
                "name": t.qualifiedName,
                "description": "[MCP server \"\(t.server)\"] " + String(t.description.prefix(1500)),
                "parameters": t.inputSchema,
            ]]
        }
    }

    func call(_ qualified: String, arguments: [String: Any]) async throws -> String {
        guard let tool = tool(named: qualified),
              let client = servers.first(where: { $0.id == tool.server })?.client else {
            throw MCPError.transport("\(qualified) isn't available (its MCP server isn't running).")
        }
        return try await client.call(tool.name, arguments: arguments)
    }

    func callWithImages(_ qualified: String, arguments: [String: Any]) async throws -> (text: String, images: [Data]) {
        guard let tool = tool(named: qualified),
              let client = servers.first(where: { $0.id == tool.server })?.client else {
            throw MCPError.transport("\(qualified) isn't available (its MCP server isn't running).")
        }
        return try await client.callWithImages(tool.name, arguments: arguments)
    }

    /// Whether a server with this id is installed and running (used to avoid offering the same tools twice).
    func isReady(_ id: String) -> Bool { servers.contains { $0.id == id && $0.status == .ready } }
}
