import Foundation

/// The live numbers the gateway publishes at /asteral/metrics (and streams at /asteral/metrics/stream).
/// Numbers only: no prompts, no outputs.
public struct MetricsSnapshot: Codable, Equatable, Sendable {
    public struct Sample: Codable, Equatable, Sendable, Identifiable {
        public var id: Double { time }
        public var time: Double
        public var decodeTPS: Double?
        public var prefillTPS: Double?
        public var ttftMs: Double?
        public var promptTokens: Int?
        public var cachedTokens: Int?
        public init(time: Double, decodeTPS: Double? = nil, prefillTPS: Double? = nil, ttftMs: Double? = nil, promptTokens: Int? = nil, cachedTokens: Int? = nil) {
            self.time = time; self.decodeTPS = decodeTPS; self.prefillTPS = prefillTPS; self.ttftMs = ttftMs
            self.promptTokens = promptTokens; self.cachedTokens = cachedTokens
        }
    }
    public struct Compaction: Codable, Equatable, Sendable {
        public var time: Double; public var before: Int; public var after: Int
        public init(time: Double, before: Int, after: Int) { self.time = time; self.before = before; self.after = after }
    }

    public var time: Double = 0
    public var engine = ""
    public var engineState = "stopped"
    /// Recent requests, oldest first (up to 60).
    public var samples: [Sample] = []
    /// Share of prompt tokens served from the prefix cache over the recent requests (0…1).
    public var cacheHitRate: Double?
    public var kvDiskBytes: Int64 = 0
    public var kvRestores = 0
    public var kvSaves = 0
    public var memoryBytes: Int64?
    public var memoryCapBytes: Int64 = 0
    public var inFlight = 0
    public var waitingForImage = false
    public var imagePauses = 0
    public var imagePauseSeconds: Double = 0
    public var requests = 0
    public var requestsPerHarness: [String: Int] = [:]
    public var effortChosen: [String: Int] = [:]
    public var compactions: [Compaction] = []
    public var tokensSaved = 0
    public var outputsPruned = 0
    public var toolCallsValid = 0
    public var toolCallsRepaired = 0
    public var toolCallsFailed = 0

    public init() {}

    public var latest: Sample? { samples.last }
}
