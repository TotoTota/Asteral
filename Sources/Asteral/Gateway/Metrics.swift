import AsteralBrand
import Foundation

/// Collects the gateway's live numbers and keeps a per-minute history in data/metrics (numbers only).
final class GatewayMetrics {
    private let lock = NSLock()
    private var s = MetricsSnapshot()
    private var lastFlush = Date()
    private var sinceFlush = (requests: 0, prompt: 0, cached: 0, output: 0, repaired: 0, failed: 0)
    /// Filled in by the app: engine kind and state, memory use and its cap, disk cache size.
    var engineInfo: () -> (kind: String, state: String, memory: Int64?, cap: Int64, kvDisk: Int64) = { ("", "stopped", nil, 0, 0) }
    /// History folder (nil: don't write, for tests).
    var historyFolder: URL?

    func snapshot(inFlight: Int, waitingForImage: Bool) -> MetricsSnapshot {
        let info = engineInfo()
        return lock.withLock {
            var out = s
            out.time = Date().timeIntervalSince1970
            out.engine = info.kind; out.engineState = info.state
            out.memoryBytes = info.memory; out.memoryCapBytes = info.cap; out.kvDiskBytes = info.kvDisk
            out.inFlight = inFlight; out.waitingForImage = waitingForImage
            let recent = s.samples.suffix(20)
            let prompt = recent.compactMap(\.promptTokens).reduce(0, +)
            let cached = recent.compactMap(\.cachedTokens).reduce(0, +)
            out.cacheHitRate = prompt > 0 ? min(1, Double(cached) / Double(prompt)) : nil
            return out
        }
    }

    /// Which harness sent a request, from its headers and User-Agent.
    static func harness(_ req: HTTPRequest) -> String {
        if req.header("x-asteral-effort") != nil { return "Asteral Code" }
        let ua = (req.header("user-agent") ?? "").lowercased()
        let table: [(String, String)] = [("claude-cli", "Claude Code"), ("claude-code", "Claude Code"), ("codex", "Codex"), ("opencode", "OpenCode"),
                                         ("aider", "Aider"), ("litellm", "Aider"), ("cline", "Cline"), ("hermes", "Hermes"), ("openclaw", "OpenClaw"),
                                         ("asteral", "Asteral chat"), ("python", "Scripts"), ("curl", "Scripts")]
        return table.first { ua.contains($0.0) }?.1 ?? "Other"
    }

    func request(harness: String) { lock.withLock { s.requests += 1; s.requestsPerHarness[harness, default: 0] += 1; sinceFlush.requests += 1 } }
    func effort(_ level: String) { lock.withLock { s.effortChosen[level, default: 0] += 1 } }
    func lean(saved: Int, pruned: Int) { lock.withLock { s.tokensSaved += saved; s.outputsPruned += pruned } }
    func compaction(before: Int, after: Int) {
        lock.withLock {
            s.compactions.append(.init(time: Date().timeIntervalSince1970, before: before, after: after))
            if s.compactions.count > 20 { s.compactions.removeFirst() }
        }
    }
    func toolCalls(_ o: ToolGuard.Outcome) {
        lock.withLock {
            switch o {
            case .valid: s.toolCallsValid += 1
            case .repaired: s.toolCallsRepaired += 1; sinceFlush.repaired += 1
            case .failed: s.toolCallsFailed += 1; sinceFlush.failed += 1
            case .none: break
            }
        }
    }
    func kv(_ kind: String) { lock.withLock { if kind == "restore" { s.kvRestores += 1 } else if kind == "save" { s.kvSaves += 1 } } }
    func imagePause(seconds: Double) { lock.withLock { s.imagePauses += 1; s.imagePauseSeconds += seconds } }

    func response(_ m: RequestMetrics) {
        lock.withLock {
            s.samples.append(.init(time: Date().timeIntervalSince1970, decodeTPS: m.decodeRate, prefillTPS: m.prefillRate, ttftMs: m.ttftMs,
                                   promptTokens: m.promptTokens, cachedTokens: m.cachedTokens))
            if s.samples.count > 60 { s.samples.removeFirst(s.samples.count - 60) }
            sinceFlush.prompt += m.promptTokens ?? 0; sinceFlush.cached += m.cachedTokens ?? 0; sinceFlush.output += m.outputTokens ?? 0
        }
        flushIfDue()
    }

    /// Appends the last minute's totals to data/metrics/gateway-<day>.jsonl (numbers only).
    func flushIfDue(force: Bool = false) {
        guard let folder = historyFolder else { return }
        let line: String? = lock.withLock {
            guard force || Date().timeIntervalSince(lastFlush) > 60, sinceFlush.requests > 0 else { return nil }
            let row: [String: Any] = ["time": Int(Date().timeIntervalSince1970), "requests": sinceFlush.requests, "promptTokens": sinceFlush.prompt,
                                      "cachedTokens": sinceFlush.cached, "outputTokens": sinceFlush.output, "toolRepairs": sinceFlush.repaired,
                                      "toolFailures": sinceFlush.failed, "decodeTPS": s.samples.last?.decodeTPS ?? 0, "ttftMs": s.samples.last?.ttftMs ?? 0]
            sinceFlush = (0, 0, 0, 0, 0, 0)
            lastFlush = Date()
            return (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        }
        guard let line else { return }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("gateway-\(df.string(from: Date())).jsonl")
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data((line + "\n").utf8)); try? h.close() }
        else { try? (line + "\n").write(to: file, atomically: true, encoding: .utf8) }
    }
}
