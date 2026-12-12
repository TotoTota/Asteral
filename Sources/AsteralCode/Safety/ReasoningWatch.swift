import Foundation

/// Notices a model going in circles inside one step's reasoning (or answer): the same sentences or the same word
/// sequences again and again. It caps nothing: long thinking that keeps moving forward is untouched. It only
/// measures how much of the recent text is repetition.
struct ReasoningWatch {
    private(set) var text = ""
    private var checkedAt = 0
    private(set) var why: String?

    /// Recent text examined, and the least text before judging (short thinking can't be a loop).
    static let window = 6_000
    static let minimum = 3_000

    mutating func add(_ s: String) -> Bool {
        guard why == nil else { return true }
        text += s
        guard text.count - checkedAt >= 400, text.count >= Self.minimum else { return false }
        checkedAt = text.count
        why = Self.judge(String(text.suffix(Self.window)))
        return why != nil
    }

    /// The circling part, for a short summary (the last window).
    var recent: String { String(text.suffix(Self.window)) }

    static func judge(_ window: String) -> String? {
        let lower = window.lowercased()
        // 1. The same sentences over and over.
        let sentences = lower.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) }
            .filter { $0.count >= 25 }
        var counts: [String: Int] = [:]
        for s in sentences { counts[s, default: 0] += 1 }
        let repeatedChars = counts.filter { $0.value >= 3 }.reduce(0) { $0 + $1.key.count * $1.value }
        if Double(repeatedChars) / Double(max(1, lower.count)) >= 0.4, let top = counts.max(by: { $0.value < $1.value }) {
            return "It repeated \"\(top.key.prefix(80))\" \(top.value) times in its recent thinking."
        }
        // 2. The same word sequences (8 words) making up most of the recent text.
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard words.count >= 200 else { return nil }
        var seen = Set<String>(), dup = 0
        let n = 8
        for i in 0...(words.count - n) {
            let gram = words[i..<(i + n)].joined(separator: " ")
            if !seen.insert(gram).inserted { dup += 1 }
        }
        let ratio = Double(dup) / Double(words.count - n + 1)
        if ratio >= 0.5 { return "\(Int(ratio * 100))% of its recent thinking repeats word for word what it already thought." }
        return nil
    }
}

/// The reasoning and answer watches of one streamed step (a reference, so the streaming callback can update it).
@MainActor
final class WatchBox {
    private var thinking = ReasoningWatch()
    private var text = ReasoningWatch()
    private let on: Bool
    init(on: Bool) { self.on = on }

    /// Why the thinking looks like a loop, the first time it does.
    func reasoning(_ s: String) -> String? { on && thinking.why == nil && thinking.add(s) ? thinking.why : nil }
    func answer(_ s: String) -> String? { on && text.why == nil && text.add(s) ? text.why : nil }
    var recentThinking: String { thinking.recent }
    var recentAnswer: String { text.recent }
}
