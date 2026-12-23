import AsteralBrand
import Foundation
import Network

struct HTTPRequest {
    let method: String
    let target: String
    let headers: [String: String] // lower-cased names
    let body: Data
    /// The other end of the connection is this Mac, not another device.
    var fromThisMac = false

    /// Also asked for under this Mac's own name: a web page that points its own domain at 127.0.0.1 still sends that domain.
    var isLocal: Bool {
        guard fromThisMac, let host = header("host")?.lowercased() else { return false }
        return ["127.0.0.1", "localhost", "[::1]"].contains { host == $0 || host.hasPrefix($0 + ":") }
    }

    var path: String { String(target.split(separator: "?", maxSplits: 1).first ?? "") }
    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// Writes one response on a connection, either whole or as a chunked stream.
final class HTTPResponder {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let keepAlive: Bool
    private let onFinish: (Bool) -> Void
    private var streaming = false
    private(set) var finished = false
    /// The client left before its response was complete.
    private(set) var aborted = false
    var onClientGone: (() -> Void)?

    init(connection: NWConnection, queue: DispatchQueue, keepAlive: Bool, onFinish: @escaping (Bool) -> Void) {
        self.connection = connection
        self.queue = queue
        self.keepAlive = keepAlive
        self.onFinish = onFinish
    }

    private static let reasons: [Int: String] = [
        200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
        404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large", 500: "Internal Server Error",
        502: "Bad Gateway", 503: "Service Unavailable", 504: "Gateway Timeout",
    ]

    private func head(_ status: Int, _ headers: [(String, String)]) -> Data {
        var text = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "Status")\r\n"
        for (k, v) in headers { text += "\(k): \(v)\r\n" }
        text += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        return Data(text.utf8)
    }

    func send(status: Int, headers: [(String, String)] = [], body: Data) {
        queue.async { [self] in
            guard !finished else { return }
            finished = true
            var h = headers.filter { !["content-length", "transfer-encoding", "connection"].contains($0.0.lowercased()) }
            h.append(("Content-Length", "\(body.count)"))
            var data = head(status, h)
            data.append(body)
            connection.send(content: data, completion: .contentProcessed { [self] _ in onFinish(keepAlive) })
        }
    }

    func sendJSON(status: Int = 200, _ object: Any) {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        send(status: status, headers: [("Content-Type", "application/json")], body: body)
    }

    func begin(status: Int, headers: [(String, String)]) {
        queue.async { [self] in
            guard !finished, !streaming else { return }
            streaming = true
            var h = headers.filter { !["content-length", "transfer-encoding", "connection", "content-encoding"].contains($0.0.lowercased()) }
            h.append(("Transfer-Encoding", "chunked"))
            connection.send(content: head(status, h), completion: .idempotent)
        }
    }

    func write(_ data: Data) {
        guard !data.isEmpty else { return }
        queue.async { [self] in
            guard streaming, !finished else { return }
            var chunk = Data(String(data.count, radix: 16).utf8)
            chunk.append(contentsOf: [13, 10])
            chunk.append(data)
            chunk.append(contentsOf: [13, 10])
            connection.send(content: chunk, completion: .idempotent)
        }
    }

    func end() {
        queue.async { [self] in
            guard streaming, !finished else { return }
            finished = true
            connection.send(content: Data("0\r\n\r\n".utf8), completion: .contentProcessed { [self] _ in onFinish(keepAlive) })
        }
    }

    func clientGone() {
        queue.async { [self] in
            if !finished { finished = true; aborted = true; onClientGone?() }
        }
    }
}

/// A small HTTP/1.1 server on Network.framework: keep-alive, Content-Length or chunked request bodies.
final class HTTPServer {
    typealias Handler = (HTTPRequest, HTTPResponder) -> Void

    enum Failure: LocalizedError {
        case badPort(Int)
        var errorDescription: String? {
            switch self { case .badPort(let p): return "\(p) isn't a port number (1 to 65535)." }
        }
    }

    private var listener: NWListener?
    /// The port couldn't be opened, or was lost later (Network.framework reports this after `start` returns).
    var onFailure: ((Error) -> Void)?
    private let handler: Handler
    fileprivate static let maxBody = 256 * 1024 * 1024

    init(handler: @escaping Handler) { self.handler = handler }

    func start(port: Int, lan: Bool) throws {
        guard (1...65_535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { throw Failure.badPort(port) }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if !lan {
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        }
        let listener = lan ? try NWListener(using: params, on: nwPort)
                           : try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state { self?.onFailure?(error) }
        }
        listener.start(queue: DispatchQueue(label: "asteral.listener"))
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        let queue = DispatchQueue(label: "asteral.conn")
        let session = ConnectionSession(connection: connection, queue: queue, handler: handler)
        session.start()
    }
}

final class ConnectionSession {
    let connection: NWConnection
    let queue: DispatchQueue
    let handler: HTTPServer.Handler
    var buffer = Data()
    var current: HTTPResponder?
    var busy = false
    /// The client closed its side: no other request comes on this connection.
    var peerClosed = false

    static func isThisMac(_ e: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = e else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || a.asIPv4?.isLoopback == true
        default: return false
        }
    }

    init(connection: NWConnection, queue: DispatchQueue, handler: @escaping HTTPServer.Handler) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled:
                current?.clientGone()
                connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, complete, error in
            if let data, !data.isEmpty { buffer.append(data); process() }
            if complete || error != nil {
                peerClosed = true
                current?.clientGone()
                // After `clientGone`: a response cut short never finishes, so nothing else would close the connection.
                queue.async { [self] in if !busy || current?.aborted == true { connection.cancel() } }
                return
            }
            receive()
        }
    }

    private func process() {
        guard !busy else { return }
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 64 * 1024 { fail(431) }
            return
        }
        guard let headText = String(data: buffer[buffer.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return fail(400) }
        let lines = headText.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ")
        guard parts.count >= 2 else { return fail(400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let bodyStart = headerEnd.upperBound
        var body = Data()
        var consumed = 0
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            let result: (Data, Int)?
            do { result = try Self.dechunk(buffer[bodyStart...]) } catch { return fail(400) }
            guard let (decoded, used) = result else { // need more bytes
                if buffer.count > HTTPServer.maxBody { fail(413) }
                return
            }
            body = decoded
            consumed = bodyStart - buffer.startIndex + used
        } else {
            guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return fail(400) }
            if length > HTTPServer.maxBody { return fail(413) }
            guard buffer.count - (bodyStart - buffer.startIndex) >= length else { return }
            body = buffer[bodyStart..<(bodyStart + length)]
            consumed = bodyStart - buffer.startIndex + length
        }
        buffer.removeFirst(consumed)
        buffer = Data(buffer)

        let keepAlive = headers["connection"]?.lowercased() != "close"
        let request = HTTPRequest(method: String(parts[0]), target: String(parts[1]), headers: headers, body: Data(body), fromThisMac: Self.isThisMac(connection.endpoint))
        busy = true
        let responder = HTTPResponder(connection: connection, queue: queue, keepAlive: keepAlive) { [weak self] reuse in
            guard let self else { return }
            self.busy = false
            self.current = nil
            if reuse, !self.peerClosed { self.process() } else { self.connection.cancel() }
        }
        current = responder
        handler(request, responder)
    }

    private func fail(_ status: Int) {
        busy = true // nothing after a bad request is read
        let text = "HTTP/1.1 \(status) Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(text.utf8), completion: .contentProcessed { [self] _ in connection.cancel() })
    }

    struct BadChunk: Error {}

    /// Decodes a complete chunked body; nil while more bytes are needed. Throws when a chunk's size isn't valid.
    static func dechunk(_ data: Data) throws -> (Data, Int)? {
        var out = Data()
        var index = data.startIndex
        while true {
            guard let lineEnd = data[index...].range(of: Data("\r\n".utf8)) else { return nil }
            let sizeText = String(data: data[index..<lineEnd.lowerBound], encoding: .ascii)?
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16),
                  (0...HTTPServer.maxBody).contains(size) else { throw BadChunk() }
            let chunkStart = lineEnd.upperBound
            if size == 0 {
                guard let trailerEnd = data[chunkStart...].range(of: Data("\r\n".utf8)) else { return nil }
                return (out, trailerEnd.upperBound - data.startIndex)
            }
            guard data.endIndex - chunkStart >= size + 2 else { return nil }
            out.append(data[chunkStart..<(chunkStart + size)])
            index = chunkStart + size + 2
        }
    }
}
