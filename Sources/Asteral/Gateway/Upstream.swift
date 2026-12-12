import AsteralBrand
import Foundation

/// Streams responses from the engine chunk by chunk, so SSE tokens reach clients as they are produced.
final class Upstream: NSObject, URLSessionDataDelegate {
    struct Handlers {
        var response: (Int, [(String, String)]) -> Void
        var data: (Data) -> Void
        var complete: (Error?) -> Void
    }

    static let shared = Upstream()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 3600 // long prefills send no bytes for a while
        config.timeoutIntervalForResource = 6 * 3600
        config.connectionProxyDictionary = [:]
        config.httpMaximumConnectionsPerHost = 16
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Memory-only session for the built-in chat (no disk cache in ~/Library).
    lazy var bytesSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = 3600
        return URLSession(configuration: c)
    }()

    private let lock = NSLock()
    private var handlers: [Int: Handlers] = [:]

    @discardableResult
    func stream(_ request: URLRequest, handlers: Handlers) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        lock.lock(); self.handlers[task.taskIdentifier] = handlers; lock.unlock()
        task.resume()
        return task
    }

    /// Plain request/response for small control calls (count tokens, summaries, status).
    func fetch(_ request: URLRequest) async throws -> (Int, Data) {
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func handler(_ task: URLSessionTask) -> Handlers? {
        lock.lock(); defer { lock.unlock() }
        return handlers[task.taskIdentifier]
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse {
            let headers = http.allHeaderFields.compactMap { k, v -> (String, String)? in
                guard let k = k as? String else { return nil }
                return (k, "\(v)")
            }
            handler(dataTask)?.response(http.statusCode, headers)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handler(dataTask)?.data(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let h = handlers.removeValue(forKey: task.taskIdentifier); lock.unlock()
        h?.complete(error)
    }
}

extension URLRequest {
    static func json(_ url: URL, method: String = "POST", body: Any?, headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        if let body {
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }
}
