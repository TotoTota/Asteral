import AsteralBrand
import CryptoKit
import Foundation

/// Resumable downloads with progress and SHA-256 verification.
final class Downloader: NSObject, URLSessionDataDelegate {
    struct Progress {
        var received: Int64
        var total: Int64
        var rate: Double // bytes per second
    }

    enum Failure: LocalizedError {
        case http(Int), checksum(String), cancelled, noSpace(needed: Int64, free: Int64)
        var errorDescription: String? {
            switch self {
            case .http(let s): return "Download failed (HTTP \(s))."
            case .checksum(let f): return "\(f) did not match its published checksum and was removed."
            case .cancelled: return "Download cancelled."
            case .noSpace(let needed, let free):
                func gb(_ b: Int64) -> String { String(format: "%.1f GB", Double(b) / 1e9) }
                return "Not enough space on the drive: this download needs \(gb(needed)) more and \(gb(free)) is free."
            }
        }
    }

    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var total: Int64 = 0
    private var lastTick = Date()
    private var lastBytes: Int64 = 0
    private var rate: Double = 0
    private var onProgress: ((Progress) -> Void)?
    private var continuation: CheckedContinuation<Void, Error>?
    private var status = 0
    /// Writing to the drive failed (it's full, or was unplugged).
    private var writeError: Error?

    override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral // no on-disk URL cache outside the Asteral folder
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 48 * 3600
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func cancel() { task?.cancel() }

    /// Downloads `url` to `destination`, resuming a `.part` file if one exists.
    func fetch(_ url: URL, to destination: URL, expectedSize: Int64?, sha256: String?,
               progress: @escaping (Progress) -> Void) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = destination.appendingPathExtension("part")
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }
        let existing = (try? fm.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0

        if let expectedSize, let free = Self.freeBytes(at: part), expectedSize - existing > free {
            throw Failure.noSpace(needed: expectedSize - existing, free: free)
        }

        var request = URLRequest(url: url)
        if existing > 0 { request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
        handle = try FileHandle(forWritingTo: part)
        received = existing
        total = expectedSize ?? 0
        lastBytes = existing
        lastTick = Date()
        onProgress = progress
        status = 0
        rate = 0
        writeError = nil

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            task = session.dataTask(with: request)
            task?.resume()
        }
        try handle?.close()
        handle = nil

        if let sha256 {
            let actual = try await Self.sha256(of: part)
            guard actual == sha256 else {
                try? fm.removeItem(at: part)
                throw Failure.checksum(destination.lastPathComponent)
            }
        }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: part, to: destination)
    }

    /// Free space on the drive holding `url`; nil when macOS doesn't say.
    static func freeBytes(at url: URL) -> Int64? {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        // The second counts space macOS can clear, and is 0 on some external drives.
        let free = max(Int64(v?.volumeAvailableCapacity ?? 0), v?.volumeAvailableCapacityForImportantUsage ?? 0)
        return free > 0 ? free : nil
    }

    static func sha256(of url: URL, progress: ((Double) -> Void)? = nil) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
            var hasher = SHA256()
            var done: Int64 = 0
            while true {
                let chunk = try autoreleasepool { try handle.read(upToCount: 16 << 20) ?? Data() }
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                done += Int64(chunk.count)
                if size > 0 { progress?(Double(done) / Double(size)) }
            }
            return hasher.finalize().hex
        }.value
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        status = http?.statusCode ?? 0
        if status == 200 {
            // The server ignored our Range header: start over.
            try? handle?.truncate(atOffset: 0)
            received = 0
            lastBytes = 0
            if response.expectedContentLength > 0 { total = response.expectedContentLength }
        } else if status == 206 {
            if let range = http?.value(forHTTPHeaderField: "Content-Range"),
               let totalText = range.split(separator: "/").last, let t = Int64(totalText) { total = t }
        } else if status == 416 {
            // Already complete.
            completionHandler(.cancel)
            return
        }
        completionHandler(status == 200 || status == 206 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard writeError == nil else { return }
        do {
            _ = try handle?.seekToEnd()
            try handle?.write(contentsOf: data)
        } catch {
            // Stop here and keep the part: going on would end in a checksum failure and throw away the whole file.
            writeError = error
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        if dt >= 0.5 {
            let instant = Double(received - lastBytes) / dt
            rate = rate == 0 ? instant : rate * 0.7 + instant * 0.3
            lastTick = now
            lastBytes = received
            onProgress?(Progress(received: received, total: total, rate: rate))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation
        continuation = nil
        if let writeError { c?.resume(throwing: writeError); return }
        if status == 416 { c?.resume(); return }
        if status != 0 && status != 200 && status != 206 {
            c?.resume(throwing: Failure.http(status))
        } else if let error {
            c?.resume(throwing: (error as NSError).code == NSURLErrorCancelled ? Failure.cancelled : error)
        } else {
            onProgress?(Progress(received: received, total: total, rate: rate))
            c?.resume()
        }
    }
}
