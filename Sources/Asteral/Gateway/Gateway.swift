import AsteralBrand
import Foundation

struct GatewayConfig {
    var effort: Effort
    var enforceEffort: Bool
    var capThinking: Bool
    var compaction: CompactionPolicy
    var apiKey: String?
    var lean = LeanPolicy()
    var qualityPrompt = true
    var customInstructions = ""
    /// Learning (see Learning.swift): record the user's messages, and the learned preferences every request gets.
    var learn = false
    var learnedNote: String? = nil
}

/// A request for /v1/images/generations.
struct ImageRequest {
    var prompt: String
    var width: Int
    var height: Int
    var seed: Int
    /// Image to start from (PNG or JPEG): redraws it guided by the prompt (img2img). With `mask`, only the white
    /// part of the mask is redrawn (inpainting). `strength` is how much changes, 0–1.
    var initImage: Data? = nil
    var mask: Data? = nil
    var strength: Double? = nil
}

struct ImageResult {
    var png: Data
    var width: Int
    var height: Int
    var seed: Int
    /// Drawing time, and the time the text model was paused in total.
    var seconds: Double
    var pausedSeconds: Double
}

/// What the model is producing right now; drives Nova's expression.
enum StreamKind: Equatable { case idle, compacting, thinking, answering }

struct RequestMetrics {
    var path: String
    var promptTokens: Int?
    var cachedTokens: Int?
    var outputTokens: Int?
    var decodeRate: Double?
    var prefillRate: Double?
    /// Time to the first thinking or answer token.
    var ttftMs: Double?
}

/// The local endpoint clients talk to. It speaks OpenAI Chat/Responses/Completions and Anthropic
/// Messages, applies the effort level and auto-compaction, and streams to the engine.
final class Gateway {
    private var server: HTTPServer?
    private let compactor = Compactor()
    private let lock = NSLock()
    private var _link: EngineLink?
    private var _config: GatewayConfig

    var onCompaction: ((CompactionEvent) -> Void)?
    var onMetrics: ((RequestMetrics) -> Void)?
    var onActivity: ((Int) -> Void)? // in-flight request count
    var onStreamKind: ((StreamKind) -> Void)?
    var onIgnite: (() -> Void)?
    /// Where the user's messages are kept for learning (set by the app).
    var learning: LearningStore?
    /// Asteral Code asks to serve another model ("inkling", "qwen4", "qwen4loop", "glimmer" or "glimmerIQ2"); the engine restarts if it's running.
    var onModel: ((String) -> Void)?
    /// Auto effort's choice for a new user turn (Activity, Nova, metrics).
    var onEffort: ((AutoEffort.Decision) -> Void)?
    /// Each response with tool calls: valid, repaired by a retry, or still invalid (with the reason).
    var onToolCalls: ((ToolGuard.Outcome, String?) -> Void)?
    /// Live numbers for /asteral/metrics.
    let metrics = GatewayMetrics()

    /// llama.cpp's slot on disk (nil when the KV cache on disk is off).
    var kv: SlotCache? {
        get { lock.withLock { _kv } }
        set { lock.withLock { _kv = newValue }; newValue?.busy = { [weak self] in (self?.requestsInFlight ?? 0) > 0 } }
    }
    private var _kv: SlotCache?
    /// Each Auto turn's level, by message hash, so notes stay byte-identical across requests and restarts.
    let effortMemory: EffortMemory
    /// A one-turn override from the UI ("use XHigh for the next turn"); consumed by the next new turn.
    var nextTurnOverride: Effort? {
        get { lock.withLock { _override } }
        set { lock.withLock { _override = newValue } }
    }
    private var _override: Effort?
    /// Characters saved by LeanContext on a request, and how many old outputs it pruned.
    var onLean: ((Int, Int) -> Void)?
    /// Makes an image, pausing the text model (set by the app when the image model is installed).
    var imageGenerator: ((ImageRequest) async throws -> ImageResult)?
    var imagesAvailable: () -> Bool = { false }
    let imageGate = ImageGate()
    /// "stopped", "starting" or "ready", for /health.
    var engineStatus: String {
        get { lock.lock(); defer { lock.unlock() }; return _engineStatus }
        set { lock.lock(); _engineStatus = newValue; lock.unlock() }
    }
    private var _engineStatus = "stopped"
    /// Why the engine wasn't started, and what's being downloaded or measured, for Asteral Code (in /health).
    var engineNote: String? {
        get { lock.lock(); defer { lock.unlock() }; return _engineNote }
        set { lock.lock(); _engineNote = newValue; lock.unlock() }
    }
    private var _engineNote: String?
    var progress: (label: String, done: Int64, total: Int64)? {
        get { lock.lock(); defer { lock.unlock() }; return _progress }
        set { lock.lock(); _progress = newValue; lock.unlock() }
    }
    private var _progress: (label: String, done: Int64, total: Int64)?
    private var inFlight = 0
    private var _imageBusy = false
    var requestsInFlight: Int { lock.withLock { inFlight } }
    /// True while the text model is paused for an image (an llama.cpp engine is even stopped then).
    var imageBusy: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _imageBusy }
        set { lock.lock(); _imageBusy = newValue; lock.unlock() }
    }

    init(config: GatewayConfig, effortFile: URL? = Paths.data.appendingPathComponent("effort-turns.json")) {
        _config = config
        effortMemory = EffortMemory(file: effortFile)
    }

    var link: EngineLink? {
        get { lock.lock(); defer { lock.unlock() }; return _link }
        set { lock.lock(); _link = newValue; lock.unlock() }
    }

    var config: GatewayConfig {
        get { lock.lock(); defer { lock.unlock() }; return _config }
        set { lock.lock(); _config = newValue; lock.unlock() }
    }

    func start(port: Int, lan: Bool, onFailure: ((Error) -> Void)? = nil) throws {
        stop()
        let server = HTTPServer { [weak self] req, res in self?.handle(req, res) }
        server.onFailure = onFailure
        try server.start(port: port, lan: lan)
        self.server = server
    }

    func stop() {
        server?.stop()
        server = nil
    }

    /// Asteral Code's Memory settings: the learned preferences, to read, change, add and forget. Only for
    /// programs on this Mac: not for other devices, and not for web pages (their Origin or Host gives them away).
    private func learningRoute(_ req: HTTPRequest, _ res: HTTPResponder) {
        guard req.isLocal, req.header("origin") == nil, let learning else {
            return res.sendJSON(status: 403, ["error": ["message": "Not available here.", "type": "forbidden"]])
        }
        if req.method == "POST" {
            let d = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
            let id = (d["id"] as? String).flatMap(UUID.init(uuidString:))
            let text = (d["text"] as? String).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }
            switch d["action"] as? String {
            case "add":
                guard let text, !text.isEmpty else { return res.sendJSON(status: 400, ["error": ["message": "text is missing"]]) }
                learning.update(LearnedPreference(text: text, evidence: "Added by you"))
            case "save":
                guard var p = learning.preferences.first(where: { $0.id == id }) else { return res.sendJSON(status: 404, ["error": ["message": "No such preference"]]) }
                if let text, !text.isEmpty { p.text = text }
                if let on = d["enabled"] as? Bool { p.enabled = on }
                learning.update(p)
            case "remove":
                guard let id else { return res.sendJSON(status: 400, ["error": ["message": "id is missing"]]) }
                learning.remove(id)
            default: return res.sendJSON(status: 400, ["error": ["message": "action must be add, save or remove"]])
            }
        } else if req.method != "GET" { return res.sendJSON(status: 405, ["error": ["message": "GET or POST"]]) }
        res.sendJSON(["on": config.learn, "preferences": learning.preferences.map {
            ["id": $0.id.uuidString, "text": $0.text, "evidence": $0.evidence, "enabled": $0.enabled] as [String: Any]
        }] as [String: Any])
    }

    /// Without an API key, a web page may only use the gateway when it's served from this Mac. Browsers send the page's
    /// address in Origin; without this check any website could run the model, switch it, or put messages into what
    /// Asteral learns. Apps (no Origin, or one like vscode-webview://) aren't affected, and an API key lifts it.
    static func allowsOrigin(_ origin: String?, apiKey: String?) -> Bool {
        guard let origin = origin?.lowercased(), !origin.isEmpty, apiKey?.isEmpty ?? true else { return true }
        guard origin != "null" else { return false }
        guard origin.hasPrefix("http://") || origin.hasPrefix("https://") else { return true }
        guard let host = URLComponents(string: origin)?.host else { return false }
        return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) || host.hasSuffix(".localhost")
    }

    // MARK: Routing

    private func handle(_ req: HTTPRequest, _ res: HTTPResponder) {
        let path = req.path
        if req.method == "OPTIONS" {
            return res.send(status: 204, headers: corsHeaders, body: Data())
        }
        guard Self.allowsOrigin(req.header("origin"), apiKey: config.apiKey) else {
            return res.sendJSON(status: 403, ["error": ["message": "Web pages from other sites can't use Asteral unless an API key is set in its settings.",
                                                        "type": "forbidden"]])
        }
        if path == "/" || path == "/health" {
            var health: [String: Any] = ["status": link == nil ? "starting" : "ok", "name": "Asteral",
                                         "model": Catalog.servedName, "engine": engineStatus,
                                         "images": imagesAvailable() ? "ready" : "not installed"]
            if let n = engineNote { health["note"] = n }
            if let p = progress { health["progress"] = ["label": p.label, "done": p.done, "total": p.total] as [String: Any] }
            return res.sendJSON(health)
        }
        // Local companion apps (Asteral Code) can ask Asteral to start its engine.
        if req.method == "POST", path == "/asteral/ignite", !(config.apiKey.map { !$0.isEmpty && req.header("authorization") != "Bearer \($0)" } ?? false) {
            engineNote = nil // the reason for the last refusal; a new one comes if it still stands
            onIgnite?()
            return res.sendJSON(status: 200, ["status": "starting"])
        }
        // Local companion apps can switch the model (Cowork offers Inkling 2 Mini). Same key rule as ignite.
        if req.method == "POST", path == "/asteral/model", !(config.apiKey.map { !$0.isEmpty && req.header("authorization") != "Bearer \($0)" } ?? false) {
            let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let names = ModelChoice.allCases.map(\.rawValue)
            guard let model = body?["model"] as? String, names.contains(model) else {
                return res.sendJSON(status: 400, ["error": ["message": "model must be one of: \(names.joined(separator: ", "))"]])
            }
            onModel?(model)
            return res.sendJSON(status: 200, ["status": "switching", "model": model])
        }
        if let key = config.apiKey, !key.isEmpty {
            let bearer = req.header("authorization")?.replacingOccurrences(of: "Bearer ", with: "")
            if bearer != key && req.header("x-api-key") != key {
                return res.sendJSON(status: 401, ["error": ["message": "Invalid API key", "type": "authentication_error"]])
            }
        }
        if path == "/asteral/learning" { return learningRoute(req, res) }
        if req.method == "GET", path == "/asteral/metrics" {
            return res.sendJSON(encodeSnapshot())
        }
        if req.method == "GET", path == "/asteral/metrics/stream" {
            // Server-sent events, twice a second, while the client stays connected.
            res.begin(status: 200, headers: [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache")] + corsHeaders)
            let timer = DispatchSource.makeTimerSource(queue: .global())
            timer.schedule(deadline: .now(), repeating: 0.5)
            timer.setEventHandler { [weak self] in
                guard let self, !res.finished else { timer.cancel(); return }
                let data = (try? JSONSerialization.data(withJSONObject: self.encodeSnapshot())) ?? Data("{}".utf8)
                res.write(Data("data: ".utf8) + data + Data("\n\n".utf8))
            }
            res.onClientGone = { timer.cancel() }
            timer.resume()
            return
        }
        guard let link else {
            if imageBusy {
                // llama.cpp is restarted around an image; hold the request until the text model is back.
                return Task {
                    await imageGate.waitUntilFree()
                    if self.link != nil { self.handle(req, res) }
                    else { res.sendJSON(status: 503, ["error": ["message": "Asteral's engine is not running.", "type": "engine_not_ready"]]) }
                }.ignore()
            }
            return res.sendJSON(status: 503, ["error": ["message": "Asteral's engine is not running yet. Ignite it in the app.",
                                                        "type": "engine_not_ready"]])
        }
        if path == "/asteral/kv/warm", req.method == "POST" {
            // A session was opened: put its KV back ahead of its first message.
            let json = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
            let fp = KVStore.fingerprint(system: json["system"] as? String ?? "", firstUser: json["first_user"] as? String ?? "",
                                         tools: json["tools"] as? [String] ?? [])
            guard link.kind == .llama, let kv else { return res.sendJSON(["engine": link.kind.rawValue, "restored": false, "note": "the engine restores on demand"]) }
            return Task {
                let t0 = Date()
                let restored = await kv.warm(fp, link: link)
                res.sendJSON(["engine": "llama", "restored": restored, "milliseconds": Int(Date().timeIntervalSince(t0) * 1000)])
            }.ignore()
        }
        if req.method == "GET", path == "/v1/models" {
            return res.sendJSON(modelList(link))
        }
        if req.method == "GET", path.hasPrefix("/v1/models/") {
            return res.sendJSON(modelEntry(link))
        }
        if req.method == "POST", path == "/v1/images/generations" || path == "/images/generations" {
            return generateImage(req, res)
        }

        let proto: WireProtocol?
        switch path {
        case "/v1/chat/completions", "/chat/completions": proto = .chat
        case "/v1/messages", "/messages": proto = .messages
        case "/v1/responses", "/responses": proto = .responses
        default: proto = nil
        }

        guard req.method == "POST", var json = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
            return forward(req, body: req.body, link: link, res: res)
        }
        if json["model"] != nil { json["model"] = link.modelID }
        guard let proto else {
            return forward(req, body: encode(json) ?? req.body, link: link, res: res)
        }

        metrics.request(harness: GatewayMetrics.harness(req))
        let fingerprint = link.kind == .llama && kv != nil ? KVStore.fingerprint(proto, json) : nil
        var config = self.config
        // Asteral Code picks effort per session and per job; let it through even when effort is enforced.
        if req.header("x-asteral-effort")?.lowercased() == "client" { config.enforceEffort = false }
        let autoPlan = applyEffort(proto, &json, link: link, config: config)
        let override = Effort(rawValue: req.header("x-asteral-effort-override")?.lowercased() ?? "").flatMap { $0.isAuto ? nil : $0 }
        // Learning: keep the user's newest message (before Asteral's own notes go in), unless the client opts out.
        if config.learn, req.header("x-asteral-learn")?.lowercased() != "off" {
            learning?.record(json, protocolName: proto.rawValue, harness: GatewayMetrics.harness(req))
        }
        LeanContext.applyInstructions(&json, proto, quality: config.qualityPrompt, custom: config.customInstructions,
                                      learned: config.learnedNote)
        Task {
            var extra: [(String, String)] = []
            if let autoPlan {
                let d = await decide(autoPlan, body: json, link: link, override: override)
                finishAuto(proto, &json, decision: d, link: link, config: config)
                extra = [("X-Asteral-Effort", d.level.rawValue + "; auto"), ("X-Asteral-Effort-Reason", d.reason)]
            } else if let e = Self.chosenEffort(proto, json, link: link) {
                extra = [("X-Asteral-Effort", e)]
            }
            let lean = LeanContext.apply(proto, body: json, context: link.context, policy: config.lean)
            let json = lean.body
            if lean.savedChars > 0 || lean.pruned > 0 {
                onLean?(lean.savedChars, lean.pruned)
                metrics.lean(saved: Int(Double(lean.savedChars) / Compactor.charsPerToken), pruned: lean.pruned)
            }
            // While the text model is paused for an image, text requests wait their turn.
            await imageGate.waitUntilFree()
            let link = self.link ?? link
            let (body, event) = await compactor.compactIfNeeded(proto, body: json, link: link, policy: config.compaction,
                                                                 onSummarizing: { [weak self] in self?.onStreamKind?(.compacting) })
            if let event { onCompaction?(event); metrics.compaction(before: event.beforeTokens, after: event.afterTokens) }
            // The gateway checks every tool call against its schema.
            let catalog = ToolSchema.catalog(proto, body)
            let guardian = catalog.isEmpty || proto == .responses && (body["stream"] as? Bool ?? false) ? nil
                : ToolGuard(proto: proto, catalog: catalog, streaming: body["stream"] as? Bool ?? false)
            // llama.cpp: bring this conversation's KV back from disk if another one is in the slot.
            if let fingerprint, let kv = self.kv { await kv.before(fingerprint, link: link) }
            forward(req, body: encode(body) ?? req.body, link: link, res: res,
                    extra: extra + (event.map { [("X-Asteral-Compacted", "\($0.beforeTokens)->\($0.afterTokens)")] } ?? []),
                    guardian: guardian, fingerprint: fingerprint)
        }
    }

    func liveSnapshot() -> MetricsSnapshot { metrics.snapshot(inFlight: requestsInFlight, waitingForImage: imageBusy) }

    func encodeSnapshot() -> Any {
        let snap = liveSnapshot()
        return (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(snap))) ?? [:]
    }

    private var corsHeaders: [(String, String)] {
        [("Access-Control-Allow-Origin", "*"), ("Access-Control-Allow-Headers", "*"),
         ("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")]
    }

    private func modelEntry(_ link: EngineLink) -> [String: Any] {
        var entry = baseEntry(link)
        if imagesAvailable() {
            entry["image_generation"] = ["model": ImageCatalog.displayName, "endpoint": "/v1/images/generations",
                                         "license": "qwen-research (non-commercial)"]
        }
        return entry
    }

    private func baseEntry(_ link: EngineLink) -> [String: Any] {
        [
            "id": Catalog.servedName, "object": "model", "owned_by": "asteral",
            "created": 1_762_000_000,
            "context_length": link.context, "max_model_len": link.context,
            "display_name": "\(link.model.spec.displayName) \(link.model.spec.variant)",
            "input_modalities": link.vision ? ["text", "image"] : ["text"],
            "type": "model",
        ]
    }

    private func modelList(_ link: EngineLink) -> [String: Any] {
        ["object": "list", "data": [modelEntry(link)], "has_more": false]
    }

    private func encode(_ json: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: json) }

    // MARK: Images

    /// OpenAI-style image generation. The text model is paused (its weights freed) while the image is drawn,
    /// then comes back on the next text request.
    private func generateImage(_ req: HTTPRequest, _ res: HTTPResponder) {
        guard let generator = imageGenerator, imagesAvailable() else {
            return res.sendJSON(status: 503, ["error": ["message": "Image generation isn't set up. Download \(ImageCatalog.displayName) in Asteral's settings.",
                                                        "type": "images_not_installed"]])
        }
        let json = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
        let prompt = (json["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return res.sendJSON(status: 400, ["error": ["message": "prompt is required", "type": "invalid_request_error"]])
        }
        var width = json["width"] as? Int ?? 1024, height = json["height"] as? Int ?? 1024
        if let size = json["size"] as? String {
            let parts = size.lowercased().split(separator: "x").compactMap { Int($0) }
            if parts.count == 2 { width = parts[0]; height = parts[1] }
        }
        let (w, h) = ImageEngine.clamp(width: width, height: height)
        let seed = json["seed"] as? Int ?? Int.random(in: 1...2_000_000_000)
        // Asteral's own extension for edits: a starting image and an optional mask, as base64 (data URLs work too).
        func decode(_ key: String) -> Data? {
            guard var b64 = json[key] as? String, !b64.isEmpty else { return nil }
            if let comma = b64.firstIndex(of: ","), b64.hasPrefix("data:") { b64 = String(b64[b64.index(after: comma)...]) }
            return Data(base64Encoded: b64, options: .ignoreUnknownCharacters)
        }
        let initImage = decode("image"), mask = decode("mask")
        if json["image"] != nil && initImage == nil || json["mask"] != nil && mask == nil {
            return res.sendJSON(status: 400, ["error": ["message": "image and mask must be base64 PNG or JPEG", "type": "invalid_request_error"]])
        }
        if mask != nil && initImage == nil {
            return res.sendJSON(status: 400, ["error": ["message": "mask needs an image to edit", "type": "invalid_request_error"]])
        }
        let strength = (json["strength"] as? Double).map { min(1, max(0.05, $0)) }
        Task {
            await imageGate.acquire()
            imageBusy = true
            // Let text requests that are already streaming finish first (up to two minutes).
            let deadline = Date().addingTimeInterval(120)
            while Date() < deadline {
                if requestsInFlight == 0 { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            do {
                let r = try await generator(ImageRequest(prompt: prompt, width: w, height: h, seed: seed,
                                                           initImage: initImage, mask: mask, strength: strength))
                imageBusy = false
                await imageGate.release()
                res.sendJSON(["created": Int(Date().timeIntervalSince1970),
                              "data": [["b64_json": r.png.base64EncodedString(), "revised_prompt": prompt]],
                              "asteral": ["model": ImageCatalog.displayName, "width": r.width, "height": r.height, "seed": r.seed,
                                          "seconds": (r.seconds * 10).rounded() / 10, "paused_seconds": (r.pausedSeconds * 10).rounded() / 10]])
            } catch {
                imageBusy = false
                await imageGate.release()
                res.sendJSON(status: 500, ["error": ["message": error.localizedDescription, "type": "image_generation_failed"]])
            }
        }
    }

    // MARK: Effort

    /// The chat template understands exactly low, medium and xhigh.
    private static func normalized(_ value: Any?) -> String? {
        guard let s = (value as? String)?.lowercased() else { return nil }
        switch s {
        case "none", "off": return "none"
        case "minimal", "low": return "low"
        case "medium": return "medium"
        case "high", "xhigh", "max": return "xhigh"
        case "auto": return "auto"
        default: return nil
        }
    }

    /// What Auto needs to decide once the request is under way: the user turns and the latest one's key.
    struct AutoPlan {
        var turns: [AutoEffort.Turn]
        var tools: Bool
    }

    /// The model card's non-thinking sampling (Qwen 4), for values the client didn't set. On Messages, llama.cpp reads
    /// temperature, top_p and top_k directly and its own parameters (min_p, presence_penalty) from `extra_params`.
    static func applyThinkingOffSampling(_ proto: WireProtocol, _ json: inout [String: Any], _ sampling: [String: Double]) {
        guard !sampling.isEmpty else { return }
        var extra = json["extra_params"] as? [String: Any] ?? [:]
        let anthropicKeys: Set<String> = ["temperature", "top_p", "top_k"]
        for (key, value) in sampling {
            let number: Any = key == "top_k" ? Int(value) : value
            if proto == .messages && !anthropicKeys.contains(key) {
                if extra[key] == nil && json[key] == nil { extra[key] = number }
            } else if json[key] == nil {
                json[key] = number
            }
        }
        if !extra.isEmpty { json["extra_params"] = extra }
    }

    @discardableResult
    func applyEffort(_ proto: WireProtocol, _ json: inout [String: Any], link: EngineLink, config: GatewayConfig) -> AutoPlan? {
        var kwargs = json["chat_template_kwargs"] as? [String: Any] ?? [:]
        let thinkingOff = (kwargs["enable_thinking"] as? Bool) == false

        // What did the client ask for?
        var asked: String?
        switch proto {
        case .chat: asked = Self.normalized(json["reasoning_effort"])
        case .responses: asked = Self.normalized((json["reasoning"] as? [String: Any])?["effort"])
        case .messages:
            let thinking = json["thinking"] as? [String: Any]
            if (thinking?["type"] as? String) == "disabled" { asked = "none" }
            else { asked = Self.normalized((json["output_config"] as? [String: Any])?["effort"]) }
        }

        // Clients that turn thinking off for housekeeping calls (titles, summaries) keep it off.
        if thinkingOff || asked == "none" {
            kwargs["enable_thinking"] = false
            // Templates that ignore enable_thinking (Inkling) get their lowest level instead.
            if let off = link.model.spec.thinkingOffEffort { kwargs["reasoning_effort"] = off }
            json["chat_template_kwargs"] = kwargs
            Self.applyThinkingOffSampling(proto, &json, link.model.spec.thinkingOffSampling)
            if proto == .chat { json["reasoning_effort"] = nil }
            if proto == .responses { json["reasoning"] = nil }
            return nil
        }

        var effort = config.enforceEffort ? config.effort.rawValue : (asked ?? config.effort.rawValue)
        // Models without Auto (Inkling 2 Mini) run Auto requests at XHigh, from any harness.
        if effort == "auto", !link.model.spec.supportsAuto { effort = Effort.xhigh.rawValue }
        // Auto: the template renders Medium (nothing added to the prefix); the turn's level is applied as a note.
        let auto = effort == "auto"
        if auto { effort = Effort.medium.rawValue }
        let budget = config.capThinking && !auto ? Effort(rawValue: effort).flatMap { link.model.spec.thinkingBudget($0) } : nil
        // Auto sets the level's budget later; a limit the client sent itself stays (finishAuto keeps the lower one).
        let clientBudget = json["thinking_budget_tokens"]
        defer { if auto { json["thinking_budget_tokens"] = clientBudget } }

        do {
            let level = link.model.spec.templateEffort(effort)
            kwargs["reasoning_effort"] = level
            kwargs["enable_thinking"] = true
            json["chat_template_kwargs"] = kwargs
            // llama.cpp hands top-level fields to the template too; keep them consistent.
            if proto == .chat { json["reasoning_effort"] = level }
            if proto == .responses {
                var reasoning = json["reasoning"] as? [String: Any] ?? [:]
                reasoning["effort"] = level
                json["reasoning"] = reasoning
            }
            if proto == .messages, (json["thinking"] as? [String: Any])?["type"] as? String == "adaptive" {
                json["thinking"] = ["type": "enabled", "budget_tokens": 4096]
            }
            // A client that set its own, lower limit keeps it.
            if let budget { json["thinking_budget_tokens"] = min(budget, json["thinking_budget_tokens"] as? Int ?? budget) }
        }
        guard auto else { return nil }
        let tools = !((json["tools"] as? [Any])?.isEmpty ?? true)
        return AutoPlan(turns: AutoEffort.userTurns(proto, json), tools: tools)
    }

    /// The level a non-Auto request ends up with, for the X-Asteral-Effort header.
    static func chosenEffort(_ proto: WireProtocol, _ json: [String: Any], link: EngineLink) -> String? {
        let raw = json["reasoning_effort"] as? String
            ?? (json["reasoning"] as? [String: Any])?["effort"] as? String
            ?? (json["output_config"] as? [String: Any])?["effort"] as? String
            ?? (json["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String
        // Report Asteral's level, not the model's own scale (Inkling's "high", 0.9, is Asteral's XHigh).
        return raw.map { link.model.spec.asteralEffort($0) }
    }

    /// Applies Auto's notes (every remembered turn, in place) and the chosen level's thinking budget.
    func finishAuto(_ proto: WireProtocol, _ json: inout [String: Any], decision: AutoEffort.Decision, link: EngineLink, config: GatewayConfig) {
        // Positions are found again: the quality note may have added a system message in front.
        let turns = AutoEffort.userTurns(proto, json)
        AutoEffort.applyNotes(proto, &json, turns: turns, levels: effortMemory.all(turns.map(\.key)))
        if config.capThinking, let budget = link.model.spec.thinkingBudget(decision.level) { Self.setBudget(proto, &json, link: link, budget) }
    }

    static func setBudget(_ proto: WireProtocol, _ json: inout [String: Any], link: EngineLink, _ budget: Int) {
        json["thinking_budget_tokens"] = min(budget, json["thinking_budget_tokens"] as? Int ?? budget)
    }

    /// Picks the level for the latest user turn (or reuses the one already picked for it).
    func decide(_ plan: AutoPlan, body: [String: Any], link: EngineLink, override: Effort?) async -> AutoEffort.Decision {
        let start = Date()
        guard let latest = plan.turns.last else {
            return AutoEffort.Decision(level: .medium, reason: "no user message", source: .heuristic, milliseconds: 0)
        }
        if let known = effortMemory.level(latest.key) {
            return AutoEffort.Decision(level: known, reason: "chosen for this turn", source: .remembered, milliseconds: 0)
        }
        var decision: AutoEffort.Decision
        let proto: WireProtocol = body["input"] != nil ? .responses : .chat
        let failures = AutoEffort.failures(proto, body, turns: plan.turns)
        if let o = override ?? nextTurnOverride {
            nextTurnOverride = nil
            decision = .init(level: o, reason: "your choice for this turn", source: .override, milliseconds: 0)
        } else if failures.verifyRounds >= 2 {
            decision = .init(level: .xhigh, reason: "\(failures.verifyRounds) failed check rounds in a row", source: .escalation, milliseconds: 0)
        } else {
            let s = AutoEffort.score(latest.text, attachments: latest.attachments, tools: plan.tools, failingLastTurn: failures.lastTurn)
            // Ambiguous turns aren't sent to the model: llama.cpp has one slot, and a side request would evict
            // the session's cache.
            decision = .init(level: AutoEffort.level(for: s.value), reason: s.reasons.isEmpty ? "everyday request" : s.reasons.joined(separator: "; "),
                             source: .heuristic, milliseconds: 0)
        }
        decision.milliseconds = Date().timeIntervalSince(start) * 1000
        effortMemory.remember(latest.key, decision.level)
        metrics.effort(decision.level.rawValue)
        onEffort?(decision)
        return decision
    }

    // MARK: Proxy

    private func forward(_ req: HTTPRequest, body: Data, link: EngineLink, res: HTTPResponder,
                         extra: [(String, String)] = [], guardian: ToolGuard? = nil, fingerprint: String? = nil) {
        if res.aborted { return } // the client left while its request was being prepared
        var url = link.base
        let target = req.target.hasPrefix("/") ? req.target : "/" + req.target
        url = URL(string: link.base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + target) ?? url
        var request = URLRequest(url: url)
        request.httpMethod = req.method
        if req.method != "GET" && req.method != "HEAD" { request.httpBody = body }
        for (k, v) in req.headers where !["host", "content-length", "connection", "authorization", "x-api-key",
                                          "accept-encoding", "transfer-encoding"].contains(k) {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let key = link.apiKey { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }

        bump(+1)
        let meter = StreamMeter(path: req.path)
        meter.onKind = { [weak self] kind in self?.onStreamKind?(kind) }
        let task = Upstream.shared.stream(request, handlers: .init(
            response: { status, headers in
                res.begin(status: status, headers: headers.filter { $0.0.lowercased() != "access-control-allow-origin" }
                          + self.corsHeaders + extra)
            },
            data: { data in
                meter.consume(data)
                res.write(guardian.map { $0.feed(data) } ?? data)
            },
            complete: { [weak self] error in
                if let error, !res.finished {
                    let message = (error as NSError).code == NSURLErrorCancelled ? "cancelled" : error.localizedDescription
                    res.begin(status: 502, headers: [("Content-Type", "application/json")])
                    res.write((try? JSONSerialization.data(withJSONObject: ["error": ["message": message, "type": "engine_unreachable"]])) ?? Data())
                }
                let finish = {
                    res.end()
                    self?.bump(-1)
                    if let m = meter.metrics { self?.onMetrics?(m); self?.metrics.response(m) }
                    if error == nil, let fingerprint, let kv = self?.kv { kv.after(fingerprint, link: link) }
                }
                guard error == nil, let guardian else { return finish() }
                guard let problem = guardian.validate() else {
                    res.write(guardian.flush())
                    if guardian.outcome == .valid { self?.onToolCalls?(.valid, nil); self?.metrics.toolCalls(.valid) }
                    return finish()
                }
                // An invalid call: ask once more, without streaming, and send that call instead if it's valid.
                Task {
                    var retry = request
                    if var json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
                        json["stream"] = false
                        json["stream_options"] = nil
                        retry.httpBody = try? JSONSerialization.data(withJSONObject: json)
                    }
                    retry.setValue("application/json", forHTTPHeaderField: "Accept")
                    let data = try? await Upstream.shared.fetch(retry).1
                    if let data, let fixed = guardian.replacement(from: data) {
                        res.write(fixed)
                        self?.onToolCalls?(.repaired, problem); self?.metrics.toolCalls(.repaired)
                    } else {
                        res.write(guardian.flush())
                        self?.onToolCalls?(.failed, problem); self?.metrics.toolCalls(.failed)
                    }
                    finish()
                }
            }))
        res.onClientGone = { task.cancel() }
        if res.aborted { task.cancel() } // it left just before the line above
    }

    private func bump(_ delta: Int) {
        lock.lock(); inFlight += delta; let n = inFlight; lock.unlock()
        onActivity?(n)
        if n == 0 { onStreamKind?(.idle) }
    }
}

/// Picks throughput and usage out of the response stream (OpenAI `timings`, usage blocks).
final class StreamMeter {
    private let path: String
    private var tail = ""
    private(set) var metrics: RequestMetrics?
    private var kind: StreamKind = .idle
    var onKind: ((StreamKind) -> Void)?

    init(path: String) { self.path = path }

    /// Reasoning and answer deltas across Chat, Messages and Responses streams.
    static func kind(of chunk: String) -> StreamKind? {
        if chunk.range(of: #""content":"[^"]"#, options: .regularExpression) != nil || chunk.contains("\"text_delta\"")
            || chunk.contains("output_text.delta") || chunk.contains("\"tool_calls\":[{") || chunk.contains("input_json_delta")
            || chunk.contains("function_call_arguments.delta") { return .answering }
        if chunk.range(of: #""reasoning_content":"[^"]"#, options: .regularExpression) != nil || chunk.contains("\"thinking_delta\"")
            || chunk.contains("reasoning_text.delta") || chunk.contains("reasoning_summary_text.delta") { return .thinking }
        return nil
    }

    private let started = Date()

    func consume(_ data: Data) {
        let chunk = String(decoding: data, as: UTF8.self)
        if let k = Self.kind(of: chunk) {
            if kind == .idle, metrics?.ttftMs == nil {
                var m = metrics ?? RequestMetrics(path: path)
                m.ttftMs = Date().timeIntervalSince(started) * 1000
                metrics = m
            }
            if k != kind { kind = k; onKind?(k) }
        }
        let text = tail + chunk
        tail = String(text.suffix(4096))
        guard text.contains("per_second") || text.contains("usage") else { return }
        var m = metrics ?? RequestMetrics(path: path)
        if let v = Self.number("predicted_per_second", in: text) { m.decodeRate = v }
        if let v = Self.number("prompt_per_second", in: text) { m.prefillRate = v }
        if let v = Self.number("prompt_tokens", in: text) ?? Self.number("input_tokens", in: text) { m.promptTokens = Int(v) }
        if let v = Self.number("cached_tokens", in: text) ?? Self.number("cache_read_input_tokens", in: text) { m.cachedTokens = Int(v) }
        // llama.cpp's timings: prompt_n evaluated now, cache_n reused from the cache.
        if let n = Self.number("prompt_n", in: text), let c = Self.number("cache_n", in: text) {
            m.cachedTokens = Int(c); m.promptTokens = max(m.promptTokens ?? 0, Int(n + c))
        }
        if let v = Self.number("completion_tokens", in: text) ?? Self.number("output_tokens", in: text) { m.outputTokens = Int(v) }
        metrics = m
    }

    static func number(_ key: String, in text: String) -> Double? {
        guard let r = text.range(of: "\"\(key)\":", options: .backwards) else { return nil }
        let rest = text[r.upperBound...].drop { $0 == " " }
        let digits = rest.prefix { "0123456789.eE+-".contains($0) }
        return Double(digits)
    }
}

extension Task {
    /// Fire-and-forget from a function that returns Void.
    func ignore() {}
}
