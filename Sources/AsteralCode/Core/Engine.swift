import AppKit
import AsteralBrand
import Foundation

/// The connection to Asteral's local endpoint. Asteral Code never runs a model itself.
@MainActor
final class EngineConnection: ObservableObject {
    enum State: Equatable { case offline, starting, ready }

    @Published private(set) var state: State = .offline
    @Published private(set) var context: Int = 135_168
    /// Asteral's engine runs with the vision projector, so images can be attached.
    @Published private(set) var supportsImages = false
    /// Asteral can switch to its image model (Qwen-Image-2.1-Turbo) for /v1/images/generations.
    @Published private(set) var canGenerateImages = false
    @Published private(set) var launching = false
    /// Why Asteral didn't start the engine (its own words), and what it's downloading or measuring.
    @Published private(set) var note: String?
    @Published private(set) var progress: Progress?
    /// A message was sent, but the chosen model isn't on this Mac yet.
    @Published var wantsWelcome = false
    private var launchedAt = Date.distantPast
    struct Progress: Equatable {
        var label: String, done: Double, total: Double
        var fraction: Double { total > 0 ? min(1, done / total) : 0 }
        var text: String { total > 0 ? "\(label) · \(String(format: "%.1f of %.1f GB", done / 1e9, total / 1e9))" : label }
    }
    /// Test and snapshot runs never open the user's Asteral.
    static let mayStart = !CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") }

    /// Asteral itself is open (its endpoint answers), even if the engine is stopped.
    @Published private(set) var asteralRunning = false
    /// Auto effort applies to the model Asteral serves (not to Inkling 2 Mini or Muse Glimmer 1.5, which run at XHigh instead).
    @Published private(set) var autoEffort = true
    /// The model Asteral serves, as chosen in its Settings ("Inkling 2 Mini", "Qwen4-35B-A3B", "Looped Qwen4-35B-A3B" or "Muse Glimmer 1.5").
    @Published private(set) var modelName = "Qwen4-35B-A3B"
    /// Asteral's id for it (its `modelChoice`): inkling, qwen4 or qwen4loop. Settings from before Qwen3.8-27B was
    /// removed may still say "qwen"; Asteral serves Qwen 4 then, and so does this.
    @Published private(set) var modelID = "qwen4"
    var modelShortName: String { brand.title }
    /// Asteral's name for it ("Novel 1.5").
    var brand: ModelBrand { ModelBrand.of(modelID) }
    /// The model a switch is loading now, and one that waits for running work to finish.
    @Published private(set) var switchingTo: String?
    @Published private(set) var pendingModel: String?
    /// Whether anything is working right now (set by the app), so a switch doesn't cut it off.
    var busy: () -> Bool = { false }

    /// Switches now, or as soon as the running work is done. Asking for the loaded model cancels a waiting switch.
    func requestModel(_ id: String) {
        pendingModel = nil
        guard id != modelID else { return }
        if busy() { pendingModel = id } else { Task { await switchModel(to: id) } }
    }

    /// Whether the model's file is in the Asteral folder (otherwise Asteral downloads it).
    func onDisk(_ brand: ModelBrand) -> Bool {
        FileManager.default.fileExists(atPath: CodePaths.root.appendingPathComponent("models/\(brand.file)").path)
    }

    private(set) var base = URL(string: "http://127.0.0.1:7777")!
    private(set) var apiKey = "asteral"
    private var timer: Timer?

    init() {
        readAsteralSettings()
        Task { await poll() }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
    }

    /// Port and key come from Asteral's own settings in the shared folder.
    private func readAsteralSettings() {
        (base, apiKey) = Self.endpoint()
        let file = CodePaths.root.appendingPathComponent("data/settings.json")
        let d = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var id = d["modelChoice"] as? String ?? "qwen4"
        id = ModelBrand.of(id).id
        if id != modelID { modelID = id }
        let auto = ModelBrand.of(id).autoEffort
        if auto != autoEffort { autoEffort = auto }
        let name = ModelBrand.of(id).model
        if name != modelName { modelName = name }
    }

    /// Switches the model Asteral serves ("inkling", "qwen4", "qwen4loop", "glimmer" or "glimmerIQ2"). With Asteral open it restarts its engine on it;
    /// otherwise the choice goes into Asteral's settings for its next start.
    func switchModel(to model: String) async {
        switchingTo = model
        defer { switchingTo = nil }
        if asteralRunning {
            var r = authorized(base.appendingPathComponent("asteral/model"))
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": model])
            _ = try? await Net.session.data(for: r)
        } else {
            let file = CodePaths.root.appendingPathComponent("data/settings.json")
            var d = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            d["modelChoice"] = model
            if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: file, options: .atomic) }
        }
        await poll()
    }

    nonisolated static func endpoint() -> (URL, String) {
        var base = URL(string: "http://127.0.0.1:7777")!, key = "asteral"
        let file = CodePaths.root.appendingPathComponent("data/settings.json")
        guard let data = try? Data(contentsOf: file),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (base, key) }
        if let port = d["gatewayPort"] as? Int { base = URL(string: "http://127.0.0.1:\(port)")! }
        if let k = d["apiKey"] as? String, !k.isEmpty { key = k }
        return (base, key)
    }

    func poll() async {
        readAsteralSettings()
        var request = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 2)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await Net.session.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Opening Asteral takes a moment; after a minute without an answer it isn't coming.
            if launching, Date().timeIntervalSince(launchedAt) > 60 { launching = false; note = "Asteral didn't open. Open it yourself to see why." }
            state = launching ? .starting : .offline
            asteralRunning = false
            return
        }
        let ready = (json["status"] as? String) == "ok"
        let why = json["note"] as? String
        if note != why { note = why }
        let p = (json["progress"] as? [String: Any]).flatMap { d in (d["label"] as? String).map { Progress(label: $0, done: d["done"] as? Double ?? 0, total: d["total"] as? Double ?? 0) } }
        if progress != p { progress = p }
        if launching {
            if (json["engine"] as? String) != "stopped" || p != nil { launchedAt = Date() } // still at work
            // Asteral decided not to start (not enough memory, a paused download), or someone stopped it.
            else if Self.gaveUp(hasReason: why != nil, quiet: Date().timeIntervalSince(launchedAt)) { launching = false }
        }
        state = ready ? .ready : ((json["engine"] as? String) == "stopped" && !launching ? .offline : .starting)
        asteralRunning = true
        if ready { launching = false }
        if let next = pendingModel, !busy() { pendingModel = nil; Task { await switchModel(to: next) } }
        if ready, let (mdata, _) = try? await Net.session.data(for: authorized(base.appendingPathComponent("v1/models"))),
           let m = try? JSONSerialization.jsonObject(with: mdata) as? [String: Any],
           let first = (m["data"] as? [[String: Any]])?.first,
           let ctx = first["context_length"] as? Int ?? first["max_model_len"] as? Int {
            context = ctx
            supportsImages = (first["input_modalities"] as? [String])?.contains("image") ?? false
            canGenerateImages = first["image_generation"] != nil
        }
    }

    func authorized(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// An engine that's off, `quiet` seconds after the last sign of work: with a reason that's an answer, without one it needs a moment.
    nonisolated static func gaveUp(hasReason: Bool, quiet: TimeInterval) -> Bool { quiet > (hasReason ? 2 : 20) }

    /// Starts the engine: through Asteral's endpoint when Asteral is open, else by opening Asteral with `--ignite`.
    func startAsteral() {
        launching = true
        launchedAt = Date()
        note = nil
        if asteralRunning {
            var r = authorized(base.appendingPathComponent("asteral/ignite"))
            r.httpMethod = "POST"
            Task { _ = try? await Net.session.data(for: r); await poll() }
            return
        }
        guard let app = CodePaths.asteralApp else { launching = false; note = "Asteral isn't in the same folder as Asteral Code."; return }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--ignite"]
        config.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, _ in }
    }
}
