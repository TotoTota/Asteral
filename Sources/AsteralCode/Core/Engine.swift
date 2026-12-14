import AppKit
import Foundation

/// The connection to Asteral's local endpoint, or to your own server when an inference link is set.
/// Asteral Code never runs a model itself.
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
    /// Asteral itself is open (its endpoint answers), even if the engine is stopped.
    @Published private(set) var asteralRunning = false
    /// Auto effort applies to the model Asteral serves (not to Inkling 2 Mini, which runs at XHigh instead).
    @Published private(set) var autoEffort = true
    /// The model Asteral serves, as chosen in its Settings ("Inkling 2 Mini", "Qwen4-35B-A3B" or "Looped Qwen4-35B-A3B").
    @Published private(set) var modelName = "Qwen4-35B-A3B"
    /// Asteral's id for it (its `modelChoice`): inkling, qwen4 or qwen4loop. Settings from before Qwen3.8-27B was
    /// removed may still say "qwen"; Asteral serves Qwen 4 then, and so does this.
    @Published private(set) var modelID = "qwen4"
    var modelShortName: String {
        switch modelID {
        case "external": return String(modelName.split(separator: "/").last ?? "Server")
        case "inkling": return "Inkling"
        case "qwen4loop": return "Looped Qwen 4"
        default: return "Qwen 4"
        }
    }
    static let modelNames = ["inkling": "Inkling 2 Mini", "qwen4": "Qwen4-35B-A3B", "qwen4loop": "Looped Qwen4-35B-A3B"]

    /// An inference link is set: there is no Asteral engine to start, switch or ask for metrics.
    @Published private(set) var external = false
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
        if InferenceEndpoint.current() != nil { return }
        let file = CodePaths.root.appendingPathComponent("data/settings.json")
        let d = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var id = d["modelChoice"] as? String ?? "qwen4"
        if Self.modelNames[id] == nil { id = "qwen4" }
        if id != modelID { modelID = id }
        let auto = id != "inkling"
        if auto != autoEffort { autoEffort = auto }
        let name = Self.modelNames[id] ?? "Qwen4-35B-A3B"
        if name != modelName { modelName = name }
    }

    /// Whether Inkling 2 Mini's model file is in the Asteral folder (otherwise Asteral downloads it, 11.4 GB).
    var inklingOnDisk: Bool {
        let models = CodePaths.root.appendingPathComponent("models")
        return ((try? FileManager.default.contentsOfDirectory(atPath: models.path)) ?? [])
            .contains { $0.hasPrefix("Inkling-2-Mini") && $0.hasSuffix(".gguf") && !$0.lowercased().hasPrefix("mmproj") }
    }

    /// Switches the model Asteral serves ("inkling", "qwen4" or "qwen4loop"). With Asteral open it restarts its engine on it;
    /// otherwise the choice goes into Asteral's settings for its next start.
    func switchModel(to model: String) async {
        if external { return }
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
        if let server = InferenceEndpoint.current() { return (server.base, server.apiKey) }
        var base = URL(string: "http://127.0.0.1:7777")!, key = "asteral"
        let file = CodePaths.root.appendingPathComponent("data/settings.json")
        guard let data = try? Data(contentsOf: file),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return (base, key) }
        if let port = d["gatewayPort"] as? Int { base = URL(string: "http://127.0.0.1:\(port)")! }
        if let k = d["apiKey"] as? String, !k.isEmpty { key = k }
        return (base, key)
    }

    func poll() async {
        if let server = InferenceEndpoint.current() { await poll(server); return }
        if external {
            // Back to Asteral: forget what the other server reported.
            external = false
            state = .offline
            context = 135_168
            supportsImages = false
        }
        readAsteralSettings()
        var request = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 2)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await Net.session.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            state = .offline
            asteralRunning = false
            return
        }
        let ready = (json["status"] as? String) == "ok"
        state = ready ? .ready : ((json["engine"] as? String) == "stopped" && !launching ? .offline : .starting)
        asteralRunning = true
        if ready { launching = false }
        if ready, let (mdata, _) = try? await Net.session.data(for: authorized(base.appendingPathComponent("v1/models"))),
           let m = try? JSONSerialization.jsonObject(with: mdata) as? [String: Any],
           let first = (m["data"] as? [[String: Any]])?.first,
           let ctx = first["context_length"] as? Int ?? first["max_model_len"] as? Int {
            context = ctx
            supportsImages = (first["input_modalities"] as? [String])?.contains("image") ?? false
            canGenerateImages = first["image_generation"] != nil
        }
    }

    private func poll(_ server: InferenceEndpoint) async {
        let models = await server.listedModels()
        // The setting may have changed while waiting.
        guard InferenceEndpoint.current()?.base == server.base else { return }
        (base, apiKey) = (server.base, server.apiKey)
        external = true
        asteralRunning = false
        launching = false
        autoEffort = false // Auto is chosen by Asteral's gateway.
        canGenerateImages = false
        let entry = models.flatMap { server.entry(in: $0) }
        let name = server.model.isEmpty ? (entry?["id"] as? String ?? "Your server") : server.model
        if name != modelName { modelName = name }
        if modelID != "external" { modelID = "external" }
        state = models == nil ? .offline : .ready
        guard models != nil else { return }
        context = server.contextWindow(entry)
        supportsImages = (entry?["input_modalities"] as? [String])?.contains("image") ?? false
    }

    func authorized(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// Starts the engine: through Asteral's endpoint when Asteral is open, else by opening Asteral with `--ignite`.
    func startAsteral() {
        if external { Task { await poll() }; return }
        launching = true
        if asteralRunning {
            var r = authorized(base.appendingPathComponent("asteral/ignite"))
            r.httpMethod = "POST"
            Task { _ = try? await Net.session.data(for: r); await poll() }
            return
        }
        guard let app = CodePaths.asteralApp else { launching = false; return }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--ignite"]
        config.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, _ in }
    }
}
