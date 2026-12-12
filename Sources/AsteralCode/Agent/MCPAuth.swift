import AppKit
import CryptoKit
import Foundation
import Network

/// Browser sign-in for remote MCP servers (the MCP authorization flow): discover the server's authorization
/// server, register Asteral Code as a client, sign in with PKCE through a loopback redirect, and keep the token
/// (refreshing it when it expires). Tokens live in data/code/mcp-auth, never in ~/Library or the keychain.
enum MCPAuth {
    struct Token: Codable {
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date?
        var tokenEndpoint: String
        var clientID: String
        var clientSecret: String?
        var resource: String
    }

    enum Failure: LocalizedError {
        case discovery(String), noRegistration, denied(String), timeout, token(String)
        var errorDescription: String? {
            switch self {
            case .discovery(let m): return "Couldn't find how to sign in to this server: \(m)"
            case .noRegistration: return "This server only accepts apps it has approved in advance, so Asteral Code can't sign in to it."
            case .denied(let m): return "Sign-in was cancelled or refused (\(m))."
            case .timeout: return "Sign-in timed out. Try again and finish it in your browser within five minutes."
            case .token(let m): return "The server didn't issue a token: \(m)"
            }
        }
    }

    /// Tests replace the browser with a direct request.
    nonisolated(unsafe) static var openBrowser: (URL) -> Void = { url in DispatchQueue.main.async { NSWorkspace.shared.open(url) } }

    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("mcp-auth", isDirectory: true)) }

    private static func file(_ server: String) -> URL {
        let h = SHA256.hash(data: Data(server.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20)
        return folder.appendingPathComponent("\(h).json")
    }

    static func load(_ server: String) -> Token? {
        guard let data = try? Data(contentsOf: file(server)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(Token.self, from: data)
    }

    static func save(_ t: Token, for server: String) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        let url = file(server)
        try? enc.encode(t).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func signOut(_ server: String) { try? FileManager.default.removeItem(at: file(server)) }

    /// A usable access token, refreshed first when it's about to expire.
    static func validToken(for server: String, forceRefresh: Bool = false) async -> String? {
        guard var t = load(server) else { return nil }
        let expiring = t.expiresAt.map { $0.timeIntervalSinceNow < 60 } ?? false
        if (expiring || forceRefresh), t.refreshToken != nil {
            if let fresh = try? await refresh(t) { t = fresh; save(t, for: server) } else if expiring { return nil }
        }
        return t.accessToken
    }

    static func refresh(_ t: Token) async throws -> Token {
        guard let rt = t.refreshToken, let url = URL(string: t.tokenEndpoint) else { throw Failure.token("no refresh token") }
        var form = ["grant_type": "refresh_token", "refresh_token": rt, "client_id": t.clientID, "resource": t.resource]
        if let s = t.clientSecret { form["client_secret"] = s }
        let json = try await post(url, form: form)
        return try token(from: json, endpoint: t.tokenEndpoint, clientID: t.clientID, secret: t.clientSecret, resource: t.resource, previousRefresh: rt)
    }

    // MARK: Sign-in

    static func signIn(server: String, wwwAuthenticate: String?) async throws -> Token {
        guard let serverURL = URL(string: server), let host = serverURL.host else { throw Failure.discovery("invalid URL") }
        let origin = "\(serverURL.scheme ?? "https")://\(host)\(serverURL.port.map { ":\($0)" } ?? "")"
        let path = serverURL.path == "/" ? "" : serverURL.path

        // 1. Protected resource metadata: which authorization server, which scopes.
        var resourceCandidates: [String] = []
        if let www = wwwAuthenticate, let r = www.range(of: #"resource_metadata="([^"]+)""#, options: .regularExpression) {
            resourceCandidates.append(String(www[r]).replacingOccurrences(of: "resource_metadata=", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        }
        resourceCandidates += ["\(origin)/.well-known/oauth-protected-resource\(path)", "\(origin)/.well-known/oauth-protected-resource"]
        var issuer = origin
        var scopes: [String] = []
        for c in resourceCandidates {
            if let url = URL(string: c), let m = try? await getJSON(url), let servers = m["authorization_servers"] as? [String], let first = servers.first {
                issuer = first
                scopes = m["scopes_supported"] as? [String] ?? []
                break
            }
        }

        // 2. Authorization server metadata.
        guard let issuerURL = URL(string: issuer), let ihost = issuerURL.host else { throw Failure.discovery("invalid issuer \(issuer)") }
        let iorigin = "\(issuerURL.scheme ?? "https")://\(ihost)\(issuerURL.port.map { ":\($0)" } ?? "")"
        let ipath = issuerURL.path == "/" ? "" : issuerURL.path
        var meta: [String: Any]?
        for c in ["\(iorigin)/.well-known/oauth-authorization-server\(ipath)", "\(iorigin)/.well-known/openid-configuration\(ipath)",
                  "\(issuer.hasSuffix("/") ? String(issuer.dropLast()) : issuer)/.well-known/openid-configuration"] {
            if let url = URL(string: c), let m = try? await getJSON(url), m["authorization_endpoint"] != nil { meta = m; break }
        }
        guard let meta, let authEndpoint = meta["authorization_endpoint"] as? String, let tokenEndpoint = meta["token_endpoint"] as? String else {
            throw Failure.discovery("no OAuth metadata at \(issuer)")
        }
        guard let registration = (meta["registration_endpoint"] as? String).flatMap(URL.init(string:)) else { throw Failure.noRegistration }

        // 3. Loopback redirect and client registration.
        let receiver = try await LoopbackReceiver.start()
        defer { receiver.stop() }
        let redirect = "http://127.0.0.1:\(receiver.port)/callback"
        var reg: [String: Any] = ["client_name": "Asteral Code", "redirect_uris": [redirect], "grant_types": ["authorization_code", "refresh_token"],
                                  "response_types": ["code"], "token_endpoint_auth_method": "none"]
        if !scopes.isEmpty { reg["scope"] = scopes.joined(separator: " ") }
        let client = try await postJSON(registration, reg)
        guard let clientID = client["client_id"] as? String else { throw Failure.noRegistration }
        let secret = client["client_secret"] as? String

        // 4. PKCE and the browser.
        let verifier = randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = randomString(24)
        var comps = URLComponents(string: authEndpoint)
        var items = comps?.queryItems ?? []
        items += [URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "client_id", value: clientID),
                  URLQueryItem(name: "redirect_uri", value: redirect), URLQueryItem(name: "code_challenge", value: challenge),
                  URLQueryItem(name: "code_challenge_method", value: "S256"), URLQueryItem(name: "state", value: state),
                  URLQueryItem(name: "resource", value: server)]
        if !scopes.isEmpty { items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " "))) }
        comps?.queryItems = items
        guard let authURL = comps?.url else { throw Failure.discovery("bad authorization endpoint") }
        openBrowser(authURL)
        let params = try await receiver.waitForCallback(timeout: 300)
        if let e = params["error"] { throw Failure.denied(params["error_description"] ?? e) }
        guard params["state"] == state, let code = params["code"] else { throw Failure.denied("state mismatch") }

        // 5. Code for token.
        var form = ["grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": clientID,
                    "code_verifier": verifier, "resource": server]
        if let secret { form["client_secret"] = secret }
        guard let tokenURL = URL(string: tokenEndpoint) else { throw Failure.discovery("bad token endpoint") }
        let json = try await post(tokenURL, form: form)
        let t = try token(from: json, endpoint: tokenEndpoint, clientID: clientID, secret: secret, resource: server, previousRefresh: nil)
        save(t, for: server)
        return t
    }

    // MARK: HTTP

    private static func token(from j: [String: Any], endpoint: String, clientID: String, secret: String?, resource: String, previousRefresh: String?) throws -> Token {
        guard let access = j["access_token"] as? String else { throw Failure.token((j["error_description"] ?? j["error"]).map { "\($0)" } ?? "no access_token") }
        let expires = (j["expires_in"] as? NSNumber).map { Date().addingTimeInterval($0.doubleValue) }
        return Token(accessToken: access, refreshToken: j["refresh_token"] as? String ?? previousRefresh, expiresAt: expires,
                     tokenEndpoint: endpoint, clientID: clientID, clientSecret: secret, resource: resource)
    }

    private static func getJSON(_ url: URL) async throws -> [String: Any] {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await Net.session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.discovery(url.absoluteString)
        }
        return j
    }

    private static func postJSON(_ url: URL, _ body: [String: Any]) async throws -> [String: Any] {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await Net.session.data(for: r)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private static func post(_ url: URL, form: [String: String]) async throws -> [String: Any] {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        r.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
        let (data, _) = try await Net.session.data(for: r)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var g = SystemRandomNumberGenerator()
        return String((0..<n).map { _ in chars[Int(g.next() % UInt64(chars.count))] })
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// A one-shot HTTP listener on 127.0.0.1 that catches the OAuth redirect.
final class LoopbackReceiver: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "asteral.oauth.loopback")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var result: [String: String]?
    private(set) var port: UInt16 = 0

    private init(_ l: NWListener) { listener = l }

    static func start() async throws -> LoopbackReceiver {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let r = LoopbackReceiver(try NWListener(using: params))
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let once = Once()
            r.listener.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready: once.done = true; r.port = r.listener.port?.rawValue ?? 0; c.resume()
                case .failed(let e): once.done = true; c.resume(throwing: e)
                default: break
                }
            }
            r.listener.newConnectionHandler = { conn in r.handle(conn) }
            r.listener.start(queue: r.queue)
        }
        return r
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let text = String(decoding: data ?? Data(), as: UTF8.self)
            let target = text.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let comps = URLComponents(string: "http://127.0.0.1\(target)")
            let isCallback = comps?.path == "/callback"
            var params: [String: String] = [:]
            for item in comps?.queryItems ?? [] { params[item.name] = item.value ?? "" }
            let ok = params["code"] != nil
            let body = """
            <!doctype html><meta charset="utf-8"><title>Asteral Code</title>
            <body style="font:15px -apple-system,system-ui;background:#FBFAF7;color:#3A2F5E;display:grid;place-items:center;height:90vh">
            <div style="text-align:center"><div style="font-size:40px">✦</div><h2>\(ok ? "Signed in" : "Sign-in didn't finish")</h2>
            <p>\(ok ? "You can close this tab and go back to Asteral Code." : "Go back to Asteral Code and try again.")</p></div></body>
            """
            let response = "HTTP/1.1 \(isCallback ? 200 : 404) OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in conn.cancel() })
            guard isCallback else { return }
            self.lock.lock()
            let c = self.continuation
            self.continuation = nil
            if c == nil { self.result = params }
            self.lock.unlock()
            c?.resume(returning: params)
        }
    }

    func waitForCallback(timeout: TimeInterval) async throws -> [String: String] {
        try await withCheckedThrowingContinuation { c in
            lock.lock()
            if let r = result { lock.unlock(); c.resume(returning: r); return }
            continuation = c
            lock.unlock()
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.lock(); let pending = self.continuation; self.continuation = nil; self.lock.unlock()
                pending?.resume(throwing: MCPAuth.Failure.timeout)
            }
        }
    }

    func stop() { listener.cancel() }
}

/// A flag shared with a callback that runs on one serial queue.
private final class Once: @unchecked Sendable { var done = false }
