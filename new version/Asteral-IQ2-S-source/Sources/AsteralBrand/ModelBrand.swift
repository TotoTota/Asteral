import Foundation

/// What each model is called in Asteral, in one place for both apps: kinds of writing, in
/// short words that are easy to say after "Asteral" (verse, novel, tale). The real model stays visible in the details, Settings and logs, and
/// the ids (`qwen4`, `glimmer`…) never change, so saved settings and other tools keep working.
public struct ModelBrand: Identifiable, Equatable, Sendable {
    public let id: String
    /// "Novel".
    public let name: String
    /// The real model's version, so an upgrade shows.
    public let version: String
    /// What it's for, in a few words.
    public let tagline: String
    /// The model behind the name.
    public let model: String
    /// Its main file inside Asteral's `models` folder.
    public let file: String
    /// Its files, rounded up, in GB.
    public let gigabytes: Int
    /// Listed under "More models" instead of the main list.
    public let more: Bool
    /// Auto effort works for it (the others run at XHigh instead).
    public let autoEffort: Bool

    /// "Novel 1.5", inside the apps.
    public var title: String { version.isEmpty ? name : "\(name) \(version)" }
    /// "Asteral Novel 1.5", where the name stands alone.
    public var fullTitle: String { "Asteral \(title)" }

    public static let all: [ModelBrand] = [
        ModelBrand(id: "glimmer", name: "Novel", version: "1.5", tagline: "Most capable for demanding work", model: "Muse Glimmer 1.5",
                   file: "Muse Glimmer 1.5/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf", gigabytes: 17, more: false, autoEffort: false),
        ModelBrand(id: "glimmerIQ2", name: "Novel", version: "1.5 IQ2", tagline: "Glimmer with smaller weights", model: "Muse Glimmer 1.5",
                   file: "Muse Glimmer 1.5/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ2_S.gguf", gigabytes: 16, more: true, autoEffort: false),
        ModelBrand(id: "glimmerMagnitude", name: "Novel", version: "1.5 Magnitude", tagline: "Glimmer with Magnitude’s weights", model: "Muse Glimmer 1.5",
                   file: "Muse Glimmer 1.5/Muse-Glimmer-1.5-30B-Magnitude-IQ3_XXS.gguf", gigabytes: 16, more: true, autoEffort: false),
        ModelBrand(id: "qwen4", name: "Tale", version: "4", tagline: "For your hardest problems", model: "Qwen4-35B-A3B",
                   file: "Qwen 4/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf", gigabytes: 39, more: false, autoEffort: true),
        ModelBrand(id: "inkling", name: "Verse", version: "2", tagline: "Everyday tasks", model: "Inkling 2 Mini",
                   file: "Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf", gigabytes: 13, more: false, autoEffort: false),
        ModelBrand(id: "qwen4loop", name: "Tale", version: "4 Deep", tagline: "Tale with three passes: slower, deeper", model: "Looped Qwen4-35B-A3B",
                   file: "Qwen 4/looped-qwen4-loop.gguf", gigabytes: 39, more: true, autoEffort: true),
    ]

    /// The brand for one of Asteral's model ids; an unknown id (an old setting) is Qwen 4, as in Asteral.
    public static func of(_ id: String) -> ModelBrand { all.first { $0.id == id } ?? all.first { $0.id == "qwen4" }! }
}
