import AsteralBrand
import Foundation

/// User preferences, persisted as `data/settings.json` inside the Asteral folder (never in ~/Library).
final class AppSettings: ObservableObject {
    @Published var effort: Effort { didSet { save("effort", effort.rawValue) } }
    /// When on, Asteral's effort wins over whatever a harness asks for.
    @Published var enforceEffort: Bool { didSet { save("enforceEffort", enforceEffort) } }
    @Published var capThinking: Bool { didSet { save("capThinking", capThinking) } }
    /// Which text model to serve. Switching takes effect when the engine next starts.
    @Published var modelChoice: ModelChoice {
        didSet { Catalog.model = modelChoice.spec; save("modelChoice", modelChoice.rawValue) }
    }
    @Published var contextTokens: Int { didSet { save("contextTokens", contextTokens) } }
    /// Auto context: when `contextTokens` doesn't fit at start (the ceiling or the GPU limit), start with the
    /// largest context that does instead of refusing. `contextTokens` is then the most it uses.
    @Published var autoContext: Bool { didSet { save("autoContext", autoContext) } }
    /// Most memory the engine may use, in GiB (24 GB Mac → ~19 GiB leaves room for macOS).
    @Published var memoryCeilingGB: Double { didSet { save("memoryCeilingGB", memoryCeilingGB) } }
    @Published var gatewayPort: Int { didSet { save("gatewayPort", gatewayPort) } }
    @Published var enginePort: Int { didSet { save("enginePort", enginePort) } }
    @Published var lanAccess: Bool { didSet { save("lanAccess", lanAccess) } }
    @Published var apiKey: String { didSet { save("apiKey", apiKey) } }
    @Published var compactionEnabled: Bool { didSet { save("compactionEnabled", compactionEnabled) } }
    /// Compact when a prompt passes this share of the window.
    @Published var compactTrigger: Double { didSet { save("compactTrigger", compactTrigger) } }
    /// Share of the window kept verbatim (most recent turns) after compacting.
    @Published var compactKeep: Double { didSet { save("compactKeep", compactKeep) } }
    @Published var vision: Bool { didSet { save("vision", vision) } }
    @Published var keepWarm: Bool { didSet { save("keepWarm", keepWarm) } }
    @Published var startOnLaunch: Bool { didSet { save("startOnLaunch", startOnLaunch) } }
    @Published var harnessFolder: String { didSet { save("harnessFolder", harnessFolder) } }
    @Published var showNova: Bool { didSet { save("showNova", showNova) } }
    /// Clean tool output and prune stale output in long sessions (see LeanContext).
    @Published var leanContext: Bool { didSet { save("leanContext", leanContext) } }
    /// Ask models for economical answers.
    @Published var conciseAnswers: Bool { didSet { save("conciseAnswers", conciseAnswers) } }
    /// Serve /v1/images/generations when the image model is installed.
    @Published var imageGeneration: Bool { didSet { save("imageGeneration", imageGeneration) } }
    /// Adds Asteral's quality guidance to every request's system prompt.
    @Published var qualityPrompt: Bool { didSet { save("qualityPrompt", qualityPrompt) } }
    /// The user's own standing instructions, added to every request.
    @Published var customInstructions: String { didSet { save("customInstructions", customInstructions) } }
    /// Keep the KV cache on disk (data/kvcache) so long sessions resume quickly after restarts.
    @Published var kvDiskCache: Bool { didSet { save("kvDiskCache", kvDiskCache) } }
    /// Most disk the KV cache may use, in GB.
    @Published var kvCacheCapGB: Double { didSet { save("kvCacheCapGB", kvCacheCapGB) } }
    /// Learn from conversations: keep the user's messages (masked, in data/learning), dream over them when idle, and
    /// add the learned preferences to every request.
    @Published var learning: Bool { didSet { save("learning", learning) } }
    /// Speculative decoding with the model's draft on llama.cpp (Inkling's DSpark). Takes effect when the engine starts.
    /// Which engine serves the model: Auto (Splash when the model supports it and Splash is installed, else llama.cpp),
    /// Splash, or llama.cpp. Takes effect when the engine next starts.
    @Published var engineChoice: EngineChoice { didSet { save("engineChoice", engineChoice.rawValue) } }
    /// On an M3 or M4, let Splash load the model's copy laid out for those GPUs (`SplashModel.m4Copies`).
    @Published var m4Layout: Bool { didSet { Catalog.m4Layout = m4Layout && Self.isApple9GPU; save("m4Layout", m4Layout) } }
    static let isApple9GPU = Hardware.probe().isApple9GPU
    /// llama.cpp reads images on the CPU (`--no-mmproj-offload`).
    @Published var visionOnCPU: Bool { didSet { save("visionOnCPU", visionOnCPU) } }
    @Published var draftDecoding: Bool { didSet { Catalog.draftEnabled = draftDecoding; save("draftDecoding", draftDecoding) } }
    /// Stream MoE experts from the SSD when the model doesn't fit in memory otherwise (Inkling, Qwen 4).
    @Published var streamExperts: Bool { didSet { save("streamExperts", streamExperts) } }

    private var values: [String: Any]
    private static var file: URL { Paths.data.appendingPathComponent("settings.json") }

    init() {
        let d = (try? Data(contentsOf: Self.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        values = d
        // Auto became the default in milestone 5; existing settings move to it once.
        effort = d["effortAutoDefault"] == nil ? .auto : (Effort(rawValue: d["effort"] as? String ?? "") ?? .auto)
        enforceEffort = d["enforceEffort"] as? Bool ?? true
        capThinking = d["capThinking"] as? Bool ?? true
        let model = ModelChoice.saved(d["modelChoice"] as? String)
        modelChoice = model
        Catalog.model = model.spec
        contextTokens = d["contextTokens"] as? Int ?? 135_168 // 132K
        autoContext = d["autoContext"] as? Bool ?? true
        memoryCeilingGB = d["memoryCeilingGB"] as? Double ?? 19
        gatewayPort = Self.port(d["gatewayPort"], 7777)
        enginePort = Self.port(d["enginePort"], 7778)
        lanAccess = d["lanAccess"] as? Bool ?? false
        apiKey = d["apiKey"] as? String ?? ""
        compactionEnabled = d["compactionEnabled"] as? Bool ?? true
        compactTrigger = d["compactTrigger"] as? Double ?? 0.85
        compactKeep = d["compactKeep"] as? Double ?? 0.30
        vision = d["vision"] as? Bool ?? false
        keepWarm = d["keepWarm"] as? Bool ?? true
        startOnLaunch = d["startOnLaunch"] as? Bool ?? false
        harnessFolder = d["harnessFolder"] as? String ?? Paths.root.path
        showNova = d["showNova"] as? Bool ?? true
        leanContext = d["leanContext"] as? Bool ?? true
        conciseAnswers = d["conciseAnswers"] as? Bool ?? true
        imageGeneration = d["imageGeneration"] as? Bool ?? true
        qualityPrompt = d["qualityPrompt"] as? Bool ?? true
        customInstructions = d["customInstructions"] as? String ?? ""
        kvDiskCache = d["kvDiskCache"] as? Bool ?? true
        kvCacheCapGB = d["kvCacheCapGB"] as? Double ?? 16
        draftDecoding = d["draftDecoding"] as? Bool ?? true
        m4Layout = d["m4Layout"] as? Bool ?? true
        visionOnCPU = d["visionOnCPU"] as? Bool ?? false
        // Older settings had a Splash on/off switch.
        engineChoice = EngineChoice(rawValue: d["engineChoice"] as? String ?? "") ?? ((d["useSplash"] as? Bool ?? false) ? .splash : .auto)
        streamExperts = d["streamExperts"] as? Bool ?? true
        learning = d["learning"] as? Bool ?? true
        Catalog.draftEnabled = draftDecoding
        Catalog.m4Layout = m4Layout && Self.isApple9GPU
        if d["effortAutoDefault"] == nil { save("effortAutoDefault", true); save("effort", effort.rawValue) }
    }

    private static func port(_ value: Any?, _ usual: Int) -> Int {
        (value as? Int).flatMap { (1...65_535).contains($0) ? $0 : nil } ?? usual
    }

    var leanPolicy: LeanPolicy { LeanPolicy(enabled: leanContext, concise: conciseAnswers) }

    private func save(_ key: String, _ value: Any) {
        values[key] = value
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }

    var gatewayBase: String { "http://127.0.0.1:\(gatewayPort)" }
    var clientKey: String { apiKey.isEmpty ? "asteral" : apiKey }
}

/// Every file Asteral and its engine write lives under one folder:
/// the Asteral project folder the app was built from, or else the folder that contains Asteral.app.
///
///     <root>/models/   model, draft, projector
///     <root>/data/     settings, engines, logs, launch scripts, and the engine's private HOME
enum Paths {
    static let root: URL = {
        let appFolder = Bundle.main.bundleURL.deletingLastPathComponent()
        var dir = appFolder
        for _ in 0..<4 {
            if let text = try? String(contentsOf: dir.appendingPathComponent("Package.swift"), encoding: .utf8), text.contains("\"Asteral\"") {
                return dir
            }
            dir.deleteLastPathComponent()
        }
        return appFolder
    }()

    static let models = dir("models", in: root)
    static let data = dir("data", in: root)
    static let engines = dir("engines", in: data)
    static let launchers = dir("launchers", in: data)
    static let logs = dir("logs", in: data)
    /// HOME for the engine process, so nothing it writes (caches, crash logs) lands in ~/Library.
    static let engineHome = dir("engine-home", in: data)
    static let temp = dir("tmp", in: data)

    private static func dir(_ name: String, in parent: URL) -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var targetFile: URL { modelFile(Catalog.target) }
    static var projectorFile: URL { modelFile(Catalog.projector) }
    /// A model file under models/ (some live in a subfolder, such as models/Qwen 4/).
    static func modelFile(_ f: Catalog.RemoteFile) -> URL { models.appendingPathComponent(f.local) }

    /// Makes the names llama.cpp looks for (a split model's next file) as links to the files they stand for,
    /// e.g. Qwen 4's n-gram table as …-00002-of-00002.gguf. Idempotent; an existing file or correct link is kept.
    static func linkModelFiles(_ model: ModelSpec = Catalog.model) {
        let fm = FileManager.default
        for extra in model.llamaFiles {
            guard let name = extra.linkAs else { continue }
            let link = models.appendingPathComponent(name)
            let target = modelFile(extra.file)
            guard fm.fileExists(atPath: target.path) else { continue }
            if let dest = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                if dest == target.lastPathComponent || dest == target.path { continue }
                try? fm.removeItem(at: link)
            } else if fm.fileExists(atPath: link.path) {
                continue // a real file under that name (e.g. a copy)
            }
            // Relative, so the folder can move (or sit on another drive) without breaking the link.
            if link.deletingLastPathComponent().path == target.deletingLastPathComponent().path {
                try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: target.lastPathComponent)
            } else {
                try? fm.createSymbolicLink(at: link, withDestinationURL: target)
            }
        }
    }
    /// The llama.cpp draft (Inkling's DSpark), next to the model.
    static func llamaDraftFile(_ f: Catalog.RemoteFile) -> URL { modelFile(f) }
}
