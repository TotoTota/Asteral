import AsteralBrand
import Foundation

/// How long the model may think in one step. Qwen at XHigh with no limit can think for 15–20k tokens per step
/// (20+ minutes at this machine's speed) and still run out of room before it writes anything, so every step gets
/// a ceiling. llama.cpp enforces it: when the budget is spent it closes the thinking block and the model answers.
enum ThinkingLength: String, CaseIterable, Identifiable {
    case short, balanced, long, unlimited
    var id: String { rawValue }
    var title: String {
        switch self {
        case .short: return "Short"
        case .balanced: return "Balanced"
        case .long: return "Long"
        case .unlimited: return "No limit"
        }
    }
    private var scale: Double {
        switch self {
        case .short: return 0.5
        case .balanced: return 1
        case .long: return 2
        case .unlimited: return 0
        }
    }

    /// Tokens for one step. The first step after a user message plans the work and gets the full amount; steps
    /// that follow tool results mostly carry on with the plan and get half.
    /// `uncappedXHigh`: the model thinks without a ceiling at XHigh (Inkling 2 Mini). Qwen's XHigh steps are capped at
    /// 16K tokens (Balanced; Short halves it, Long doubles it) when they plan: the first step after a message, or a step
    /// after a tool error or a failed check (`afterError`). Steps that carry on after tool results that worked get 6K:
    /// that is where Qwen spent most of its thinking, re-deriving a plan it already had.
    func budget(effort: String, firstStep: Bool, uncappedXHigh: Bool = false, afterError: Bool = false) -> Int? {
        guard self != .unlimited else { return nil }
        let level = Effort(rawValue: effort) ?? .medium
        // Auto may pick XHigh (Qwen); the gateway lowers it for Low and Medium. Inkling's Auto is XHigh.
        if level == .xhigh || level == .auto {
            if uncappedXHigh { return nil }
            return max(512, Int((firstStep || afterError ? 16_384 : 6_144) * scale))
        }
        let base: Double = level == .low ? 1024 : 3072
        return max(512, Int(base * scale * (firstStep ? 1 : 0.5)))
    }

    /// Placed before the end of thinking when the budget runs out, so the answer starts cleanly.
    static let budgetMessage = "\n\nThat is enough thinking; I'll act on the plan now.\n"
}

/// Collects streamed text and hands it to the transcript about eight times a second. Appending every token to the
/// published session record redrew the whole conversation for each one, which made the app stutter while it worked.
@MainActor
final class StreamBuffer {
    private var thinking = ""
    private var text = ""
    private var scheduled = false
    private let apply: (String, String) -> Void

    init(apply: @escaping (String, String) -> Void) { self.apply = apply }

    func add(thinking t: String = "", text c: String = "") {
        thinking += t
        text += c
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            self?.flush()
        }
    }

    func flush() {
        scheduled = false
        guard !thinking.isEmpty || !text.isEmpty else { return }
        let (t, c) = (thinking, text)
        thinking = ""; text = ""
        apply(t, c)
    }
}

/// How long finished turns took, per kind of work and effort, for the estimate shown while the agent works.
@MainActor
enum TurnTimes {
    private static var file: URL { CodePaths.data.appendingPathComponent("turn-times.json") }
    private static var cache: [String: [Double]]?

    private static var all: [String: [Double]] {
        get {
            if let cache { return cache }
            let d = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [Double]] } ?? [:]
            cache = d
            return d
        }
        set {
            cache = newValue
            if let data = try? JSONSerialization.data(withJSONObject: newValue, options: [.sortedKeys]) { try? data.write(to: file, options: .atomic) }
        }
    }

    static func record(_ key: String, seconds: Double) {
        guard seconds > 5 else { return }
        var d = all
        d[key] = Array(((d[key] ?? []) + [seconds]).suffix(12))
        all = d
    }

    /// The median of the recent turns of this kind, once there are at least two.
    static func typical(_ key: String) -> (seconds: Double, count: Int)? {
        guard let list = all[key], list.count >= 2 else { return nil }
        let sorted = list.sorted()
        return (sorted[sorted.count / 2], list.count)
    }
}

extension AgentSession {
    /// What kind of work this session does, for the turn-time book: code, design, motion, cowork…
    var workKind: String {
        if let design { return design.design.kind == .motion ? "motion" : "design" }
        return record.purpose
    }

    /// The level this turn runs at (Auto's choice once the gateway has made it).
    var turnLevel: Effort {
        let chosen = Effort(rawValue: record.effort) ?? .medium
        return chosen.isAuto ? (effortOverride ?? turnEffort ?? .medium) : chosen
    }

    var timeKey: String { "\(workKind)|\(turnLevel.rawValue)" }

    /// A line for the working row: time left, and how far the current step's thinking has got.
    func estimate(elapsed: TimeInterval) -> (text: String, help: String) {
        let rate = max(4, decodeRate ?? 11)
        var parts: [String] = []
        var help: String
        let typical: Double
        if let t = TurnTimes.typical(timeKey) {
            typical = t.seconds
            help = "Based on your last \(t.count) \(turnLevel.title) \(workKind) turns (median \(Elapsed.text(t.seconds)))."
        } else {
            // No history yet: steps × (thinking + writing) at the measured speed, plus tool and check time.
            let steps: Double = workKind == "motion" ? 9 : workKind == "design" ? 6 : 5
            let length = settings.thinkingLength
            let first = Double(length.budget(effort: turnLevel.rawValue, firstStep: true) ?? 12_000)
            let later = Double(length.budget(effort: turnLevel.rawValue, firstStep: false) ?? 8_000)
            let tokens = (first + later * (steps - 1)) * 0.75 + steps * 1100
            typical = tokens / rate + steps * 8 + (workKind == "motion" ? 150 : 30)
            help = "A rough guess from the thinking limit and the model's speed (\(Int(rate)) tok/s). It gets better after a few turns."
        }
        let left = typical - elapsed
        if left > 90 { parts.append("about \(Int((left / 60).rounded())) min left") }
        else if left > 20 { parts.append("under 2 min left") }
        else if left > -60 { parts.append("almost done") }
        else { parts.append("longer than usual") }
        // The current step: thinking so far against its limit (about 3.6 characters per token for Qwen).
        if activity == .thinking, let budget = stepBudget, let last = record.items.last, last.kind == .assistant, last.text.isEmpty {
            let used = Double(last.thinking.utf8.count) / 3.6
            parts.append(String(format: "thinking %.1fk of %.0fk", used / 1000, Double(budget) / 1000))
        }
        help += " Thinking per step is limited by Settings → Agent → Thinking length."
        return (parts.joined(separator: " · "), help)
    }
}
