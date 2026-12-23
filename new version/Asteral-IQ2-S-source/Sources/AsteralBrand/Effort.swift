import Foundation

/// Reasoning effort: Asteral's levels, which each model's template receives on its own scale (`ModelSpec.effortMap`);
/// `auto` lets Asteral's gateway pick one of those per user turn.
public enum Effort: String, CaseIterable, Codable, Identifiable {
    case auto, low, medium, xhigh
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .low: return "Low"
        case .medium: return "Medium"
        case .xhigh: return "XHigh"
        }
    }
    public var blurb: String {
        switch self {
        case .auto: return "Picks Low, Medium or XHigh for each request"
        case .low: return "Brief thinking, fastest answers"
        case .medium: return "Balanced reasoning for everyday work"
        case .xhigh: return "Deep, careful reasoning for hard problems"
        }
    }
    /// The three levels the model itself knows.
    public static let levels: [Effort] = [.low, .medium, .xhigh]
    public var isAuto: Bool { self == .auto }
    /// What to hand the chat template: Auto renders as Medium, which adds nothing to the system prompt, so the
    /// prompt prefix stays the same whatever Auto picks.
    public var templateLevel: Effort { self == .auto ? .medium : self }
    /// Star magnitude shown in the UI.
    public var stars: Int {
        switch self {
        case .low: return 1
        case .medium, .auto: return 2
        case .xhigh: return 3
        }
    }
    /// Optional ceiling on thinking tokens so a level stays true to its speed promise.
    public var thinkingBudget: Int? {
        switch self {
        case .low: return 2_048
        case .medium: return 12_288
        case .xhigh, .auto: return nil
        }
    }
    /// The template's own instruction for this level (medium has none), used by Auto as a per-turn note.
    public var instruction: String? {
        switch self {
        case .xhigh: return "Reasoning effort is set to xhigh. Please think carefully through the task, validate key assumptions, consider plausible alternatives, and prioritize correctness, consistency, and clarity in the final answer."
        case .low: return "Reasoning effort is set to low. Keep your thinking brief and focused, moving directly to the conclusion without unnecessary elaboration."
        default: return nil
        }
    }
}
