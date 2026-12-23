import Foundation
import Network

/// The only way out to the internet for sandboxed commands: an HTTP/HTTPS proxy on 127.0.0.1 with a host allowlist.
///
/// The Seatbelt profile allows network connections to loopback only, so a command can't reach the internet directly
/// (it can't even resolve names). Package managers, git, curl and Node use the proxy through HTTP(S)_PROXY. The proxy:
/// - requires the session's random token (Proxy-Authorization), so other local processes can't borrow it;
/// - allows CONNECT only to ports 443 (and 80) of allowlisted hosts, and plain HTTP only to allowlisted hosts;
/// - refuses everything else with a 403 that tells the model to ask the user;
/// - journals every decision and remembers refused hosts so the UI can offer "Allow for this session".
/// One NetGate per session; locked workspaces get none.
final class NetGate: @unchecked Sendable {
    /// Package registries and source hosts: what installs and builds need.
    static let defaultAllow = [
        "registry.npmjs.org", "registry.yarnpkg.com", "repo.yarnpkg.com", "registry.npmmirror.com", "nodejs.org",
        "pypi.org", "files.pythonhosted.org", "pythonhosted.org",
        "crates.io", "static.crates.io", "index.crates.io", "static.rust-lang.org",
        "proxy.golang.org", "sum.golang.org",
        "rubygems.org", "index.rubygems.org",
        "repo.maven.apache.org", "repo1.maven.org", "plugins.gradle.org", "services.gradle.org",
        "github.com", "codeload.github.com", "objects.githubusercontent.com", "raw.githubusercontent.com",
        "release-assets.githubusercontent.com", "jsr.io", "deno.land", "download.swift.org",
    ]

    let token = (0..<4).map { _ in String(format: "%08x", UInt32.random(in: .min ... .max)) }.joined()
    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "asteral.netgate")
    private let lock = NSLock()
    /// Built-in hosts match exactly (github.com doesn't open api.github.com or gist uploads); hosts the user adds
    /// also cover their subdomains.
    private let exact: Set<String>
    private var allow: Set<String>
    private var sessionAllow: Set<String> = []
    private var refused: [(Date, String)] = []
    private let session: UUID

    init(session: UUID, extra: [String]) {
        self.session = session
        exact = Set(Self.defaultAllow.map { $0.lowercased() })
        allow = Set(extra.map { $0.lowercased() })
    }

    func start() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { state in
            switch state { case .ready, .failed, .cancelled: ready.signal(); default: break }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        _ = ready.wait(timeout: .now() + 3)
        guard let p = l.port?.rawValue, p > 0 else { l.cancel(); throw NSError(domain: "netgate", code: 1, userInfo: [NSLocalizedDescriptionKey: "The network proxy didn't start."]) }
        listener = l
        port = p
    }

    func stop() { listener?.cancel(); listener = nil }

    func allowForSession(_ host: String) {
        lock.lock(); sessionAllow.insert(host.lowercased()); lock.unlock()
        Journal.shared.log("net.allow_session", session: session, ["host": host])
    }

    func updateExtra(_ extra: [String]) {
        lock.lock(); allow = Set(extra.map { $0.lowercased() }); lock.unlock()
    }

    /// Hosts refused since `date`, oldest first, without repeats.
    func refused(since date: Date) -> [String] {
        lock.lock(); defer { lock.unlock() }
        var seen = Set<String>()
        return refused.filter { $0.0 >= date }.map(\.1).filter { seen.insert($0).inserted }
    }

    func isAllowed(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("[") { host = String(host.dropFirst().dropLast()) }
        lock.lock(); let all = allow.union(sessionAllow); lock.unlock()
        if exact.contains(host) { return true }
        return all.contains { e in host == e || host.hasSuffix("." + e) }
    }

    // MARK: Connections

    private func accept(_ client: NWConnection) {
        client.start(queue: queue)
        readHeader(client, buffer: Data())
    }

    private func readHeader(_ client: NWConnection, buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            guard let self else { client.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(client, header: buf[..<r.upperBound], rest: buf[r.upperBound...])
            } else if done || error != nil || buf.count > 32_768 {
                client.cancel()
            } else {
                self.readHeader(client, buffer: buf)
            }
        }
    }

    private func reply(_ client: NWConnection, _ status: String, _ body: String = "", extra: String = "") {
        let text = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\(extra)\r\n\(body)"
        client.send(content: Data(text.utf8), completion: .contentProcessed { _ in client.cancel() })
    }

    private func handle(_ client: NWConnection, header: Data, rest: Data) {
        let text = String(decoding: header, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 3 else { reply(client, "400 Bad Request"); return }
        let method = first[0], target = first[1]
        // The session's token, sent by clients from the user:password in HTTP(S)_PROXY.
        let expected = "Basic " + Data("asteral:\(token)".utf8).base64EncodedString()
        let auth = lines.first { $0.lowercased().hasPrefix("proxy-authorization:") }
            .map { String($0.dropFirst("proxy-authorization:".count)).trimmingCharacters(in: .whitespaces) }
        guard auth == expected else {
            reply(client, "407 Proxy Authentication Required", "Asteral's proxy needs its session token.\n", extra: "Proxy-Authenticate: Basic realm=\"asteral\"\r\n")
            return
        }
        var host = "", port: UInt16 = 80
        if method == "CONNECT" {
            let hp = target.split(separator: ":")
            host = hp.dropLast().joined(separator: ":")
            port = UInt16(hp.last ?? "") ?? 0
            if host.isEmpty { host = target; port = 443 }
        } else if let url = URL(string: target), let h = url.host, url.scheme == "http" {
            host = h
            port = UInt16(url.port ?? 80)
        } else {
            reply(client, "400 Bad Request", "Only proxy requests are accepted.\n"); return
        }
        guard port == 443 || port == 80, isAllowed(host) else {
            lock.lock(); refused.append((Date(), host)); lock.unlock()
            Journal.shared.log("net.refused", session: session, ["host": host, "port": Int(port), "method": method])
            reply(client, "403 Forbidden", "Asteral blocked network access to \(host):\(port): it isn't on the allowlist (or the port isn't 80/443). Ask the user to allow it; don't try to work around the proxy.\n")
            return
        }
        Journal.shared.log("net.allowed", session: session, ["host": host, "port": Int(port), "method": method])
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { reply(client, "400 Bad Request"); return }
        let upstream = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if method == "CONNECT" {
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), completion: .contentProcessed { _ in
                        if !rest.isEmpty { upstream.send(content: rest, completion: .idempotent) }
                        self.pipe(client, upstream); self.pipe(upstream, client)
                    })
                } else {
                    // Origin-form request line, no proxy headers, and no keep-alive (a reused connection could aim
                    // its next request at another host).
                    let path = URL(string: target).map { u in (u.path.isEmpty ? "/" : u.path) + (u.query.map { "?" + $0 } ?? "") } ?? "/"
                    lines[0] = "\(method) \(path) \(first[2])"
                    lines = lines.filter { l in
                        let k = l.lowercased()
                        return !(k.hasPrefix("proxy-") || k.hasPrefix("connection:") || k.hasPrefix("keep-alive:"))
                    }
                    if let i = lines.firstIndex(of: "") { lines.insert("Connection: close", at: i) }
                    let out = Data(lines.joined(separator: "\r\n").utf8) + rest
                    upstream.send(content: out, completion: .idempotent)
                    self.pipe(client, upstream); self.pipe(upstream, client)
                }
            case .failed, .cancelled:
                client.cancel()
            case .waiting:
                self.reply(client, "502 Bad Gateway", "Couldn't reach \(host).\n"); upstream.cancel()
            default: break
            }
        }
        upstream.start(queue: queue)
    }

    private func pipe(_ from: NWConnection, _ to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            if let data, !data.isEmpty {
                to.send(content: data, completion: .contentProcessed { _ in
                    if done || error != nil { to.cancel(); from.cancel() } else { self?.pipe(from, to) }
                })
            } else if done || error != nil {
                to.cancel(); from.cancel()
            } else {
                self?.pipe(from, to)
            }
        }
    }
}
