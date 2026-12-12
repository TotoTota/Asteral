import Foundation

/// A preference Asteral learned from how you work (or one you added), used in every request while it's on.
struct LearnedPreference: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    /// The user's own words it came from.
    var evidence: String
    var created = Date()
    var enabled = true
}

/// What Asteral learns as you use it, inspired by Songe's Quick Dream: the messages you write are kept (masked,
/// inside `data/learning/`), and when the engine is idle a "dream" asks the model for lasting preferences, which then
/// go into every request. Nothing leaves this Mac. Thread-safe: the gateway records from its own threads.
final class LearningStore: @unchecked Sendable {
    private struct State: Codable {
        var moments: [LearningText.Moment] = []
        var preferences: [LearnedPreference] = []
        var lastDream: Date?
        /// Moments up to this date have been dreamed over.
        var dreamedThrough: Date?
        var lastResult: String?
    }

    static let maxMoments = 400
    private let lock = NSLock()
    private var state = State()
    private let file: URL
    /// Called (on any thread) when the preferences or the counts change.
    var onChange: (() -> Void)?

    init(folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("learning.json")
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let s = try? dec.decode(State.self, from: data) { state = s }
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(state) { try? data.write(to: file, options: .atomic) }
    }

    // MARK: Recording

    /// Keeps the user's newest message from a request (masked), unless it's a repeat or marked not to learn.
    func record(_ json: [String: Any], protocolName: String, harness: String?) {
        guard let (user, before) = LearningText.extract(json, protocolName: protocolName) else { return }
        let masked = LearningText.redact(user)
        lock.lock()
        // A retry or a resend of the same message isn't a new moment.
        if state.moments.suffix(20).contains(where: { $0.user == masked }) { lock.unlock(); return }
        state.moments.append(LearningText.Moment(date: Date(), user: masked, before: before.map(LearningText.redact), harness: harness))
        if state.moments.count > Self.maxMoments { state.moments.removeFirst(state.moments.count - Self.maxMoments) }
        save()
        lock.unlock()
        onChange?()
    }

    var momentCount: Int { lock.withLock { state.moments.count } }
    var newMoments: [LearningText.Moment] {
        lock.withLock { state.moments.filter { $0.date > (state.dreamedThrough ?? .distantPast) } }
    }
    var lastDream: Date? { lock.withLock { state.lastDream } }
    var lastResult: String? { lock.withLock { state.lastResult } }

    // MARK: Preferences

    var preferences: [LearnedPreference] { lock.withLock { state.preferences } }

    /// The note for every request (nil when nothing is on).
    var note: String? { LearningText.note(preferences.filter(\.enabled).map(\.text)) }

    func update(_ p: LearnedPreference) {
        lock.withLock {
            if let i = state.preferences.firstIndex(where: { $0.id == p.id }) { state.preferences[i] = p } else { state.preferences.append(p) }
            save()
        }
        onChange?()
    }

    func remove(_ id: UUID) {
        lock.withLock { state.preferences.removeAll { $0.id == id }; save() }
        onChange?()
    }

    /// Deletes the recorded messages (the preferences stay).
    func forgetMoments() {
        lock.withLock { state.moments.removeAll(); state.dreamedThrough = Date(); save() }
        onChange?()
    }

    /// The dream's result: new preferences (unless already there), dropped ones, and what was dreamed over.
    func apply(_ dream: LearningText.Dream, through: Date, summary: String) {
        lock.withLock {
            let ids = Dictionary(uniqueKeysWithValues: state.preferences.enumerated().map { ("p\($0.offset + 1)", $0.element.id) })
            let dropped = Set(dream.drop.compactMap { ids[$0] })
            state.preferences.removeAll { dropped.contains($0.id) }
            for a in dream.add where !state.preferences.contains(where: { LearningText.similar($0.text, a.text) }) {
                state.preferences.append(LearnedPreference(text: a.text, evidence: a.evidence))
            }
            if state.preferences.count > 40 { state.preferences.removeFirst(state.preferences.count - 40) }
            state.lastDream = Date()
            state.dreamedThrough = through
            state.lastResult = summary
            save()
        }
        onChange?()
    }

    /// A dream that found nothing (or failed) still moves on, so the same messages aren't dreamed over again.
    func noteDream(through: Date?, summary: String) {
        lock.withLock {
            state.lastDream = Date()
            if let through { state.dreamedThrough = through }
            state.lastResult = summary
            save()
        }
        onChange?()
    }

    /// The learned list as the dream sees it: "p1: …".
    var promptList: [(id: String, text: String)] {
        preferences.enumerated().map { ("p\($0.offset + 1)", $0.element.text) }
    }
}
