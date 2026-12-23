import AsteralBrand
import AppKit
import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    enum Activity: Equatable {
        case idle
        case transfer(label: String, received: Int64, total: Int64, rate: Double)
        case verifying(label: String, fraction: Double)
        case unpacking(label: String)
    }

    let settings = AppSettings()
    @Published private(set) var hardware = Hardware.probe()
    let gateway: Gateway
    let engine = EngineController()

    @Published var activity: Activity = .idle {
        didSet {
            switch activity {
            case .idle: gateway.progress = nil
            case .transfer(let label, let received, let total, _): gateway.progress = (label, received, total)
            case .verifying(let label, _), .unpacking(let label): gateway.progress = (label, 0, 0)
            }
        }
    }
    @Published var phase: EngineController.Phase = .stopped {
        didSet {
            switch phase {
            case .ready: gateway.engineStatus = "ready"
            case .starting: gateway.engineStatus = "starting"
            case .stopped, .failed: gateway.engineStatus = "stopped"
            }
            if case .failed(let why) = phase { gateway.engineNote = why } else if case .ready = phase { gateway.engineNote = nil }
        }
    }
    @Published var servedContext: Int?
    @Published var runningEngine: EngineKind?
    @Published var runningSignature: String?
    @Published var decodeRate: Double?
    @Published var prefillRate: Double?
    @Published var lastPromptTokens: Int?
    @Published var lastCachedTokens: Int?
    @Published var inFlight = 0
    /// Learning (Learning.swift): the store, a counter the Settings list refreshes on, and the dream's state.
    let learning = LearningStore(folder: Paths.data.appendingPathComponent("learning", isDirectory: true))
    @Published var learningVersion = 0
    @Published var dreaming = false
    @Published var learningStatus = ""
    /// When the gateway last had a request in flight (the dream waits for 10 quiet minutes).
    var lastActivity = Date()
    private var dreamTimer: Timer?
    private var memoryGuard: Task<Void, Never>?

    /// The engine's measured memory for the current settings (Inkling's local build), and the measuring state.
    @Published var measuredPlan: MemoryPlan?
    /// Locked (wired) memory just before the engine started: the engine's real GPU use is the growth since.
    @Published var wiredBeforeStart: Double?
    @Published var measuring = false
    /// The running engine's plan when it streams experts from the SSD (nil = everything in memory).
    @Published var streamingNow: MemoryPlan?
    /// The plan the running engine was started with (what the memory card reports while it runs; the settings'
    /// plan can differ until the next start).
    @Published var runningPlan: MemoryPlan?

    /// Memory available for planning: nil while the engine runs, since what it already holds would count against
    /// itself (a re-measure then saw no room and moved every layer off the GPU on paper). The GPU limit still applies.
    var planningAvailable: Double? { engine.isRunning ? nil : MemoryPlanner.plannedAvailableBytes }
    @Published var measureError: String?
    private var measuredSignature = ""
    private var measureTask: Task<MemoryPlan?, Never>?
    private var measureTaskSignature = ""
    private var measureDebounce: DispatchWorkItem?
    /// The measured plan with every expert on the GPU (`measuredPlan` may stream some from the SSD), and the
    /// measurements with N streamed layers for the current settings.
    private var measuredBase: MemoryPlan?
    private var streamMeasures: [Int: MemoryPlan] = [:]
    private var streamSignature = ""
    @Published var streamKind: StreamKind = .idle
    @Published var compactions: [CompactionEvent] = []
    @Published var logTail: [String] = []
    @Published var notice: String? { didSet { gateway.engineNote = notice } }
    @Published var gatewayError: String?
    @Published var harnessPaths: [String: String] = [:]
    @Published var harnessesScanned = false
    // Images and token savings
    @Published var imageInstalled = ImageEngine.isInstalled
    @Published var imageWork: String?
    @Published var lastImage: ImageResult?
    @Published var tokensSaved = 0
    /// KV cache on disk: its size and recent saves and restores.
    @Published var kvSize: Int64 = KVStore.size()
    @Published var kvEvents: [SlotCache.Event] = []
    /// Auto effort: recent choices (newest first) and the one in use now.
    @Published var effortDecisions: [EffortEvent] = []
    @Published var autoEffort: Effort?
    /// One-turn override for the next new user turn (Auto only).
    @Published var nextTurnOverride: Effort? { didSet { gateway.nextTurnOverride = nextTurnOverride } }
    /// What Nova shows: Auto's latest choice, or the fixed level.
    var displayEffort: Effort {
        guard settings.effort.isAuto else { return settings.effort }
        return Catalog.model.supportsAuto ? (autoEffort ?? .medium) : .xhigh
    }
    @Published var outputsPruned = 0

    private var bag: Set<AnyCancellable> = []
    private var downloader: Downloader?
    private var igniteTask: Task<Void, Never>?

    init() {
        let s = settings
        gateway = Gateway(config: GatewayConfig(
            effort: s.effort, enforceEffort: s.enforceEffort, capThinking: s.capThinking,
            compaction: CompactionPolicy(enabled: s.compactionEnabled, trigger: s.compactTrigger, keep: s.compactKeep),
            apiKey: s.apiKey.isEmpty ? nil : s.apiKey, lean: s.leanPolicy,
            qualityPrompt: s.qualityPrompt, customInstructions: s.customInstructions))

        gateway.imagesAvailable = { [settings] in settings.imageGeneration && ImageEngine.isInstalled }
        gateway.imageGenerator = { [weak self] r in
            guard let self else { throw CancellationError() }
            return try await self.makeImage(r)
        }
        gateway.onLean = { [weak self] chars, pruned in
            Task { @MainActor in
                self?.tokensSaved += Int(Double(chars) / Compactor.charsPerToken)
                self?.outputsPruned += pruned
            }
        }

        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.syncGatewayConfig(); self?.scheduleMeasure() } }
            .store(in: &bag)
        scheduleMeasure()

        gateway.onCompaction = { [weak self] e in
            Task { @MainActor in
                self?.compactions.insert(e, at: 0)
                if (self?.compactions.count ?? 0) > 30 { self?.compactions.removeLast() }
            }
        }
        gateway.onMetrics = { [weak self] m in
            Task { @MainActor in
                guard let self else { return }
                if let r = m.decodeRate, r > 0 { self.decodeRate = r }
                if let r = m.prefillRate, r > 0 { self.prefillRate = r }
                if let p = m.promptTokens { self.lastPromptTokens = p }
                if let c = m.cachedTokens { self.lastCachedTokens = c }
            }
        }
        gateway.onActivity = { [weak self] n in Task { @MainActor in self?.inFlight = n; self?.lastActivity = Date() } }
        gateway.learning = learning
        learning.onChange = { [weak self] in Task { @MainActor in self?.learningVersion += 1; self?.syncGatewayConfig() } }
        dreamTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.dreamIfIdle() }
        }
        gateway.metrics.historyFolder = Paths.data.appendingPathComponent("metrics", isDirectory: true)
        gateway.metrics.engineInfo = { [weak self, engine] in
            let kind = self?.gateway.link?.kind.rawValue ?? ""
            let state = self?.gateway.engineStatus ?? "stopped"
            let cap = Int64((self?.settings.memoryCeilingGB ?? 19) * MemoryPlanner.gib)
            return (kind, state, engine.memoryFootprint, cap, KVStore.size())
        }
        gateway.onEffort = { [weak self] d in
            Task { @MainActor in
                guard let self else { return }
                self.autoEffort = d.level
                if d.source == .override { self.nextTurnOverride = nil }
                guard d.source != .remembered else { return }
                self.effortDecisions.insert(EffortEvent(decision: d), at: 0)
                if self.effortDecisions.count > 30 { self.effortDecisions.removeLast() }
            }
        }
        gateway.onIgnite = { [weak self] in Task { @MainActor in self?.ignite() } }
        gateway.onModel = { [weak self] m in Task { @MainActor in self?.switchModel(m) } }
        gateway.onStreamKind = { [weak self] k in Task { @MainActor in if self?.streamKind != k { self?.streamKind = k } } }
        engine.onPhase = { [weak self] p in Task { @MainActor in self?.enginePhaseChanged(p) } }
        engine.onLog = { [weak self] in Task { @MainActor in self?.logTail = Array(self?.engine.recentLog.suffix(14) ?? []) } }

        startGateway()
        // `--ignite` is how Asteral Code asks for the engine when it is not running.
        if settings.startOnLaunch || CommandLine.arguments.contains("--ignite") { ignite() }
    }

    // MARK: Derived

    var engineKind: EngineKind { engineKind(for: settings.engineChoice) }

    /// The engine a choice runs with the current settings. Auto leaves Splash for the slower llama.cpp only when a model
    /// that has to fit whole (Muse Glimmer 1.5) can't start on Splash at all; when only image input doesn't fit, it
    /// stays on Splash without it.
    func engineKind(for choice: EngineChoice) -> EngineKind {
        let kind = choice.resolve(for: Catalog.model)
        guard choice == .auto, kind == .splash, Catalog.model.splash?.streams == false else { return kind }
        return MemoryPlanner.splashStart(context: settings.contextTokens, budgetBytes: budgetBytes, vision: settings.vision,
                                         autoContext: settings.autoContext) == nil ? .llama : .splash
    }

    var budgetBytes: Double { min(settings.memoryCeilingGB * MemoryPlanner.gib, Double(hardware.gpuBudgetBytes)) }

    /// Image input as the engine will run it: Splash starts without it when the model only fits without it under the
    /// GPU limit macOS sets. The setting itself isn't changed.
    var visionOn: Bool {
        guard settings.vision, engineKind == .splash else { return settings.vision }
        return MemoryPlanner.splashStart(context: settings.contextTokens, budgetBytes: budgetBytes, vision: true, autoContext: settings.autoContext)?.vision ?? true
    }

    /// Why images are off although they're on in Settings (nil when they aren't).
    var visionNote: String? {
        guard settings.vision, !visionOn else { return nil }
        let need = MemoryPlanner.splashPlan(context: settings.contextTokens, budgetBytes: budgetBytes, vision: true).usedBytes
        return "Image input is off on Splash here: with it \(Catalog.displayName) needs \(MemoryPlanner.formatGiB(need)) of GPU memory, and macOS leaves Splash \(MemoryPlanner.formatGiB(budgetBytes)). To read images, set the engine to llama.cpp (slower) or raise the GPU limit."
    }

    var plan: MemoryPlan {
        if let m = measuredPlan, measuredSignature == measureSignature { return m }
        return MemoryPlanner.plan(engine: engineKind, context: settings.contextTokens, budgetBytes: budgetBytes, vision: visionOn)
    }

    // MARK: Measured memory (the locally built llama.cpp engine)

    /// Whether this engine's memory is measured (Inkling's local build) rather than estimated by formula.
    var measuresMemory: Bool { engineKind == .llama && Catalog.llama.buildScript != nil }

    /// What a measurement depends on.
    private var measureSignature: String {
        "\(settings.modelChoice.rawValue)|\(engineKind.rawValue)|\(settings.contextTokens)|\(budgetBytes)|\(settings.vision)|\(settings.draftDecoding)|\(settings.kvDiskCache)|\(settings.streamExperts)|\(settings.visionOnCPU)"
    }

    /// The launch options for a context and batch size (shared by the start and the measurer).
    func launchOptions(kind: EngineKind, context: Int, ubatch: Int?, streamedLayers: Int = 0,
                       draft: Bool = true) -> EngineController.LaunchOptions {
        EngineController.LaunchOptions(
            kind: kind, port: settings.enginePort, context: context,
            memoryCeilingGB: min(settings.memoryCeilingGB, Double(hardware.gpuBudgetBytes) / MemoryPlanner.gib),
            effort: settings.effort, vision: visionOn, keepWarm: settings.keepWarm,
            kvFolder: settings.kvDiskCache ? KVStore.folder(kind) : nil, kvCapGB: settings.kvCacheCapGB,
            ubatch: ubatch, streamedLayers: streamedLayers, draft: draft, visionOnCPU: settings.visionOnCPU)
    }

    /// How Splash starts now (`MemoryPlanner.splashStart`) and the budget: the ceiling, macOS's GPU limit or what the Mac
    /// has beyond macOS's share and Splash's own RAM, whichever is lowest.
    private func splashStartNow() -> (start: (plan: MemoryPlan, vision: Bool)?, budget: Double) {
        let budget = max(0, min(budgetBytes, MemoryPlanner.roomNow(availableBytes: MemoryPlanner.plannedAvailableBytes) - MemoryPlanner.splashHostBytes))
        return (MemoryPlanner.splashStart(context: settings.contextTokens, budgetBytes: budget, vision: visionOn, autoContext: settings.autoContext), budget)
    }

    /// Batch sizes the measurer tries, largest first: the compute buffer grows with the batch, so a smaller one can
    /// make a context fit (prompts then process in smaller pieces).
    static let measuredUbatches = [512, 256, 128]

    /// Measures the engine's memory for the current settings with the engine's own code (nothing is loaded), picking
    /// the largest batch size that fits. Returns nil and sets `measureError` when it can't.
    @discardableResult
    func measureNow() async -> MemoryPlan? {
        let sig = measureSignature
        if let m = measuredPlan, measuredSignature == sig { return m }
        if let task = measureTask, measureTaskSignature == sig { return await task.value }
        let task = Task { @MainActor () -> MemoryPlan? in
            guard measuresMemory, let tool = EngineMeasure.tool() else {
                measureError = measuresMemory ? "The engine's memory measurer is missing; starting the engine rebuilds it." : nil
                return nil
            }
            guard missingFiles(for: .llama).isEmpty else { return nil } // measured once the files are downloaded
            Paths.linkModelFiles() // a split model's next file, under the name llama.cpp looks for
            measuring = true
            defer { measuring = false }
            var chosen: MemoryPlan?
            var largest: MemoryPlan?
            for ub in Self.measuredUbatches {
                let args = EngineController.llamaArguments(launchOptions(kind: .llama, context: settings.contextTokens, ubatch: ub))
                do {
                    let r = try await EngineMeasure.run(tool, arguments: args)
                    // An image must fit in one batch when the vision encoder attends both ways.
                    if r.mmproj?.non_causal == true, let n = r.mmproj?.image_max_tokens, n > ub { continue }
                    let p = EngineMeasure.plan(r, context: settings.contextTokens, budgetBytes: budgetBytes,
                                               ubatch: ub, smallestUbatch: Self.measuredUbatches.last!)
                    chosen = p
                    if largest == nil { largest = p }
                    if p.fits { break }
                } catch {
                    measureError = error.localizedDescription
                    return nil
                }
            }
            guard sig == measureSignature, var chosen else { return nil }
            measuredBase = chosen
            // Too big even at the smallest batch, or for the memory available now: stream experts from the SSD (at the
            // largest batch, since streaming already frees far more than a smaller batch would).
            if let base = largest, Self.overBytes(chosen, available: planningAvailable) > 0,
               let streamed = await fitStreaming(base: base, available: planningAvailable) {
                guard sig == measureSignature else { return nil }
                if streamed.fits || !chosen.fits { chosen = streamed }
            }
            measuredPlan = chosen
            measuredSignature = sig
            measureError = nil
            return chosen
        }
        measureTask = task
        measureTaskSignature = sig
        let result = await task.value
        if measureTaskSignature == sig { measureTask = nil }
        return result
    }

    // MARK: Expert streaming (MoE models: Inkling, Qwen 4)

    /// Whether the model's experts may be streamed from the SSD when it doesn't fit (Settings → Engine).
    var streamingAllowed: Bool { settings.streamExperts && settings.modelChoice.spec.streamLayers > 0 }

    /// How far a plan is over: the GPU limit and, given the memory available now, the free-memory checks
    /// (`MemoryPlanner.freeMemoryShortfall`). ≤ 0 = it can start.
    static func overBytes(_ p: MemoryPlan, available: Double?) -> Double {
        var over = p.usedBytes - p.budgetBytes
        if let a = available {
            over = max(over, p.engineBytes + MemoryPlanner.startHeadroomBytes - a,
                       p.engineBytes + MemoryPlanner.systemReserveBytes - MemoryPlanner.totalRAMBytes)
        }
        return over
    }

    /// The fewest streamed layers whose measured plan fits the GPU limit and the memory available now, measured with
    /// llama.cpp's own code (`--n-cpu-moe N`). Streamed experts stay in the memory-mapped model file: macOS keeps what
    /// it can in RAM and reads the rest from the SSD, and the CPU runs them (on Apple Silicon a GPU cache of hot
    /// experts only duplicated them and was slower). Returns the plan with every layer streamed when even that is
    /// too big, and nil when streaming doesn't apply or `base` already fits.
    func fitStreaming(base: MemoryPlan, available: Double?, draft: Bool = true, context: Int? = nil) async -> MemoryPlan? {
        let context = context ?? settings.contextTokens
        let layers = settings.modelChoice.spec.streamLayers
        // A dense model's layers on the CPU move from GPU memory to RAM (CPU_REPACK): only the GPU limit improves, so
        // only it is aimed at (the free-memory check comes after; aiming at it moved every layer and still failed).
        let dense = settings.modelChoice.spec.streamsDenseFFN
        func over(_ p: MemoryPlan) -> Double { dense ? p.usedBytes - p.budgetBytes : Self.overBytes(p, available: available) }
        guard streamingAllowed, base.streamedLayers == 0, over(base) > 0,
              let tool = EngineMeasure.tool(), let ub = base.ubatch else { return nil }
        let sig = measureSignature
        if streamSignature != sig { streamMeasures = [:]; streamSignature = sig }
        let key = draft ? 0 : 10_000 // measurements without the draft are cached apart
        let cached = context == settings.contextTokens // other contexts (Auto context) aren't cached
        func measure(_ n: Int) async throws -> MemoryPlan {
            if cached, let p = streamMeasures[key + n] { return p }
            let args = EngineController.llamaArguments(launchOptions(kind: .llama, context: context, ubatch: ub,
                                                                     streamedLayers: n, draft: draft))
            let r = try await EngineMeasure.run(tool, arguments: args)
            var p = EngineMeasure.plan(r, context: context, budgetBytes: budgetBytes, ubatch: ub,
                                       smallestUbatch: Self.measuredUbatches.last!)
            p.streamedLayers = n
            p.draftDropped = !draft
            p.streamedBytes = max(0, p.mappedBytes - base.mappedBytes)
            // A dense model's FFN weights on the CPU are copied into RAM (CPU_REPACK, already in hostBytes): what moved
            // is what left the GPU.
            if Catalog.model.streamsDenseFFN { p.streamedBytes = max(0, base.weightsBytes - p.weightsBytes) }
            if cached, streamSignature == sig { streamMeasures[key + n] = p }
            return p
        }
        do {
            return try await EngineMeasure.fewestStreamed(base: base, layers: layers, measure: measure) { over($0) }
        } catch {
            measureError = error.localizedDescription
            return nil
        }
    }

    /// The measured plan without the model's draft (moving layers to the CPU if it still doesn't fit), when that one
    /// can start now; nil when there's no draft to leave out or it doesn't help.
    func planWithoutDraft(ubatch: Int?) async -> MemoryPlan? {
        guard Catalog.activeLlamaDraft != nil, let tool = EngineMeasure.tool() else { return nil }
        let ub = ubatch ?? Self.measuredUbatches[0]
        let args = EngineController.llamaArguments(launchOptions(kind: .llama, context: settings.contextTokens, ubatch: ub, draft: false))
        guard let r = try? await EngineMeasure.run(tool, arguments: args) else { return nil }
        var p = EngineMeasure.plan(r, context: settings.contextTokens, budgetBytes: budgetBytes, ubatch: ub,
                                   smallestUbatch: Self.measuredUbatches.last!)
        p.draftDropped = true
        let available = MemoryPlanner.plannedAvailableBytes
        if Self.overBytes(p, available: available) > 0,
           let s = await fitStreaming(base: p, available: available, draft: false) { p = s }
        return p.fits && freeMemoryBlocker(for: p) == nil ? p : nil
    }

    /// The measured plan for a context (moving layers off the GPU when it's over the limit and streaming is on).
    func measurePlan(context: Int, ubatch: Int?, draft: Bool) async -> MemoryPlan? {
        guard let tool = EngineMeasure.tool() else { return nil }
        let ub = ubatch ?? Self.measuredUbatches[0]
        let args = EngineController.llamaArguments(launchOptions(kind: .llama, context: context, ubatch: ub, draft: draft))
        guard let r = try? await EngineMeasure.run(tool, arguments: args) else { return nil }
        var p = EngineMeasure.plan(r, context: context, budgetBytes: budgetBytes, ubatch: ub,
                                   smallestUbatch: Self.measuredUbatches.last!)
        p.draftDropped = !draft && Catalog.activeLlamaDraft != nil
        let available = MemoryPlanner.plannedAvailableBytes
        if Self.overBytes(p, available: available) > 0,
           let s = await fitStreaming(base: p, available: available, draft: draft, context: context), s.fits || !p.fits { p = s }
        return p
    }

    /// Auto context: the largest context up to `target` (in 4K steps, at least 16K) whose measured plan fits the GPU
    /// limit and the ceiling, without the draft (the context comes first). Starts from the measurement's own
    /// estimate and confirms it with the engine's measurer, stepping down until one fits. nil when even 16K doesn't.
    func fitContext(upTo target: Int, ubatch: Int?) async -> MemoryPlan? {
        let draft = false
        guard let full = await measurePlan(context: target, ubatch: ubatch, draft: draft) else { return nil }
        if full.fits && freeMemoryBlocker(for: full) == nil { return full }
        var estimate = full.maxContext
        estimate = min(estimate, MemoryPlanner.freeMemoryPlan(full, availableBytes: MemoryPlanner.plannedAvailableBytes, vision: visionOn).maxContext)
        var context = min(target, estimate) / 4096 * 4096
        for _ in 0..<8 {
            guard context >= 16_384 else { return nil }
            guard let p = await measurePlan(context: context, ubatch: ubatch, draft: draft) else { return nil }
            if p.fits && freeMemoryBlocker(for: p) == nil { return p }
            context = Int(Double(context) * 0.9) / 4096 * 4096
        }
        return nil
    }

    /// Re-measures shortly after the settings stop changing (the slider sends many changes).
    func scheduleMeasure() {
        guard measuresMemory else { return }
        measureDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in await self?.measureNow() } }
        measureDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    /// The plan against the user's own ceiling, ignoring the macOS GPU limit.
    var ceilingPlan: MemoryPlan {
        let ceiling = settings.memoryCeilingGB * MemoryPlanner.gib
        if let m = measuredBase ?? measuredPlan, measuredSignature == measureSignature { return m.withBudget(ceiling) }
        return MemoryPlanner.plan(engine: engineKind, context: settings.contextTokens, budgetBytes: ceiling, vision: settings.vision)
    }

    /// macOS gives the GPU less than the memory ceiling: the limit can be raised to the ceiling.
    var gpuBelowCeiling: Bool { Double(hardware.gpuBudgetBytes) < (settings.memoryCeilingGB - 0.05) * MemoryPlanner.gib }

    /// The limit Raise GPU limit sets: the memory ceiling, never less than what macOS gives now.
    var raisedLimitMB: Int { max(Int(settings.memoryCeilingGB * 1024), Int(hardware.gpuBudgetBytes / 1_048_576)) }

    /// True when only macOS's default GPU limit stands between the user and their chosen context.
    /// With expert streaming, also true when a higher limit would run the model without streaming.
    var needsGPULimitRaise: Bool {
        let base = measuredSignature == measureSignature ? (measuredBase ?? plan) : plan
        return (!base.fits || visionNote != nil) && ceilingPlan.fits && Double(hardware.gpuBudgetBytes) < settings.memoryCeilingGB * MemoryPlanner.gib
    }

    var isReady: Bool { phase == .ready }

    /// The plan the engine would start with (the context is never shrunk on its own).
    var startPlan: MemoryPlan { plan }

    /// Why the engine is too big for this Mac, counting on every other app being closed, or nil when it can start.
    /// macOS keeps 4 GB of the Mac's total RAM; the GPU limit and the ceiling are checked by the plan itself.
    func freeMemoryBlocker(for plan: MemoryPlan? = nil) -> String? {
        let available = MemoryPlanner.plannedAvailableBytes
        let p = plan ?? startPlan
        guard let shortfall = MemoryPlanner.freeMemoryShortfall(p, availableBytes: available) else { return nil }
        let need = MemoryPlanner.formatGiB(p.engineBytes) + (p.measured ? " (measured)" : "")
        let name = "\(MemoryPlanner.formatTokens(p.contextTokens)) with \(Catalog.displayName)"
        let now = MemoryPlanner.freeMemoryPlan(p, availableBytes: available, vision: visionOn)
        let lower = now.maxContext >= 16_384 ? "lower the context to \(MemoryPlanner.formatTokens(now.maxContext)) or less" : "lower the context"
        switch shortfall {
        case .exceedsMac:
            return "\(name) needs \(need), which would leave macOS less than \(MemoryPlanner.formatGiB(MemoryPlanner.systemReserveBytes)) of this Mac's \(MemoryPlanner.formatGiB(MemoryPlanner.totalRAMBytes)). \(lower.prefix(1).uppercased() + lower.dropFirst())\(settings.vision ? " or turn off Vision input" : ""), and start again."
        case .notAvailableNow:
            let short = p.engineBytes + MemoryPlanner.startHeadroomBytes - available
            return "Not enough memory free right now. \(name) needs \(need) plus \(MemoryPlanner.formatGiB(MemoryPlanner.startHeadroomBytes)) of headroom, and \(MemoryPlanner.formatGiB(available)) is available (macOS and the apps you're using hold the rest). Close apps to free \(MemoryPlanner.formatGiB(max(0.1 * MemoryPlanner.gib, short))) more, or \(lower), and start again."
        }
    }
    /// A file is on its way, so it can be paused and resumed (building, copying and measuring only stop).
    var isDownloading: Bool {
        if case .transfer(_, _, let total, _) = activity { return total > 0 }
        return false
    }
    var isBusy: Bool {
        if case .starting = phase { return true }
        return activity != .idle
    }

    var harnessContext: HarnessContext {
        HarnessContext(base: settings.gatewayBase, key: settings.clientKey, context: servedContext ?? settings.contextTokens)
    }

    private var launchSignature: String {
        "\(settings.modelChoice.rawValue)|\(engineKind.rawValue)|\(settings.contextTokens)|\(settings.memoryCeilingGB)|\(settings.vision)|\(settings.keepWarm)|\(settings.draftDecoding)|\(settings.streamExperts)|\(settings.autoContext)|\(settings.m4Layout)|\(settings.visionOnCPU)"
    }

    var needsRestart: Bool { isReady && runningSignature != nil && runningSignature != launchSignature }

    var novaMood: NovaMood {
        if case .failed = phase { return .error }
        switch activity {
        case .transfer(_, let r, let t, _): return .fetching(t > 0 ? Double(r) / Double(t) : nil)
        case .verifying(_, let f): return .fetching(f)
        case .unpacking: return .fetching(nil)
        case .idle: break
        }
        if imageWork != nil { return .thinking }
        switch phase {
        case .stopped: return .napping
        case .starting: return .waking
        case .failed: return .error
        case .ready:
            switch streamKind {
            case .idle: return .ready
            case .compacting: return .tidying
            case .thinking: return .thinking
            case .answering: return .answering(decodeRate ?? 0)
            }
        }
    }

    /// Nova's status line; download and verify steps name what is happening.
    var statusLine: String {
        switch activity {
        case .transfer(let label, let r, let t, _):
            return t > 0 ? "Fetching \(label) · \(Int(Double(r) / Double(t) * 100))%" : "Fetching \(label)"
        case .verifying(let label, let f): return "\(label) · \(Int(f * 100))%"
        case .unpacking(let label): return "Unpacking \(label)"
        case .idle: return imageWork ?? Nova.status(for: novaMood)
        }
    }

    var engineRunning: Bool { engine.isRunning || phase == .ready }

    // MARK: Gateway

    func startGateway() { startGateway(retry: true) }

    private func startGateway(retry: Bool) {
        let port = settings.gatewayPort
        do {
            guard port != settings.enginePort else { throw CocoaError(.coderInvalidValue, userInfo: [NSLocalizedDescriptionKey: "the engine uses it too. Choose two different ports."]) }
            try gateway.start(port: port, lan: settings.lanAccess) { [weak self] error in
                Task { @MainActor in
                    guard let self, self.settings.gatewayPort == port else { return }
                    // The port may only just have been let go (Apply network changes, or a relaunch): try once more.
                    if retry { try? await Task.sleep(nanoseconds: 1_000_000_000); self.startGateway(retry: false); return }
                    self.gatewayError = "Asteral can't be reached: port \(port) is busy (\(error.localizedDescription)). Choose another one in Settings, or close the app that uses it."
                }
            }
            gatewayError = nil
        } catch {
            gatewayError = "Asteral can't use port \(port): \(error.localizedDescription)"
        }
    }

    private func syncGatewayConfig() {
        let s = settings
        gateway.config = GatewayConfig(
            effort: s.effort, enforceEffort: s.enforceEffort, capThinking: s.capThinking,
            compaction: CompactionPolicy(enabled: s.compactionEnabled, trigger: s.compactTrigger, keep: s.compactKeep),
            apiKey: s.apiKey.isEmpty ? nil : s.apiKey, lean: s.leanPolicy,
            qualityPrompt: s.qualityPrompt, customInstructions: s.customInstructions,
            learn: s.learning, learnedNote: s.learning ? learning.note : nil)
        objectWillChange.send()
    }

    // MARK: Assets

    struct Need: Identifiable {
        let id: String
        let label: String
        let file: Catalog.RemoteFile
        let destination: URL
    }

    func missingFiles(for kind: EngineKind) -> [Need] {
        var needs: [Need] = []
        func add(_ label: String, _ f: Catalog.RemoteFile, _ dest: URL) {
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int64) ?? -1
            if size != f.size { needs.append(Need(id: f.path, label: label, file: f, destination: dest)) }
        }
        add("\(Catalog.displayName) \(Catalog.variant)", Catalog.target, Paths.targetFile)
        if kind == .splash ? visionOn : settings.vision { add("Vision projector", Catalog.projector, Paths.projectorFile) }
        if kind == .llama, let draft = Catalog.activeLlamaDraft { add("DSpark draft", draft, Paths.llamaDraftFile(draft)) }
        if kind == .splash {
            for f in Catalog.model.splash?.draftFiles ?? [] { add("DFlash2 draft", f, Paths.modelFile(f)) }
            for extra in Catalog.model.llamaFiles { add(extra.label, extra.file, Paths.modelFile(extra.file)) }
        }
        if kind == .llama {
            for extra in Catalog.model.llamaFiles { add(extra.label, extra.file, Paths.modelFile(extra.file)) }
            if let loop = Catalog.model.llamaLoop { add("Loop file", loop, Paths.modelFile(loop)) }
        }
        return needs
    }

    var modelOnDisk: Bool { missingFiles(for: engineKind).isEmpty }

    var downloadSizeRemaining: Int64 {
        missingFiles(for: engineKind).reduce(0) { $0 + $1.file.size }
    }

    /// Files fetched by other means (or before a crash) are hashed once and remembered.
    private func verifyIfNeeded(_ url: URL, sha: String?, label: String) async throws {
        guard let sha else { return }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let stamp = "\(attrs[.size] ?? 0)-\((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(sha)"
        let marker = url.appendingPathExtension("verified")
        if (try? String(contentsOf: marker, encoding: .utf8)) == stamp { return }
        activity = .verifying(label: label, fraction: 0)
        let actual = try await Downloader.sha256(of: url) { f in
            Task { @MainActor in self.activity = .verifying(label: label, fraction: f) }
        }
        guard actual == sha else {
            try? FileManager.default.removeItem(at: url)
            throw Downloader.Failure.checksum(url.lastPathComponent)
        }
        try stamp.write(to: marker, atomically: true, encoding: .utf8)
    }

    private func prepare(_ kind: EngineKind) async throws {
        for need in missingFiles(for: kind) {
            let d = Downloader()
            downloader = d
            activity = .transfer(label: need.label, received: 0, total: need.file.size, rate: 0)
            try await d.fetch(need.file.url, to: need.destination, expectedSize: need.file.size, sha256: nil) { p in
                Task { @MainActor in
                    self.activity = .transfer(label: need.label, received: p.received, total: max(p.total, need.file.size), rate: p.rate)
                }
            }
        }
        try await verifyIfNeeded(Paths.targetFile, sha: Catalog.target.sha256, label: "Verifying model")
        if kind == .splash {
            for extra in Catalog.model.llamaFiles {
                try await verifyIfNeeded(Paths.modelFile(extra.file), sha: extra.file.sha256, label: "Verifying \(extra.label.lowercased())")
            }
            if let draft = Catalog.model.splash?.draftFiles.first {
                try await verifyIfNeeded(Paths.modelFile(draft), sha: draft.sha256, label: "Verifying DFlash2 draft")
            }
            Paths.linkModelFiles() // the n-gram table as the GGUF's last part, as Splash loads it
        }
        if kind == .llama {
            for extra in Catalog.model.llamaFiles {
                try await verifyIfNeeded(Paths.modelFile(extra.file), sha: extra.file.sha256, label: "Verifying \(extra.label.lowercased())")
            }
            if let draft = Catalog.activeLlamaDraft {
                try await verifyIfNeeded(Paths.llamaDraftFile(draft), sha: draft.sha256, label: "Verifying \(Catalog.model.draftLabel)")
            }
            if let loop = Catalog.model.llamaLoop {
                try await verifyIfNeeded(Paths.modelFile(loop), sha: loop.sha256, label: "Verifying loop file")
            }
            Paths.linkModelFiles()
        }
        if kind == .splash ? visionOn : settings.vision, let sha = Catalog.projector.sha256 {
            try await verifyIfNeeded(Paths.projectorFile, sha: sha, label: "Verifying vision projector")
        }
        if !EngineController.isInstalled(kind) {
            activity = .transfer(label: "\(kind.title) engine", received: 0, total: 0, rate: 0)
            try await EngineController.install(kind) { p in
                Task { @MainActor in
                    self.activity = .transfer(label: "\(kind.title) engine", received: p.received, total: p.total, rate: p.rate)
                }
            }
        }
        if kind == .splash, Catalog.model.splash?.converted != nil {
            let copy = splashStartNow().start?.plan.m4Copy
            activity = .transfer(label: copy == nil ? "Preparing the model for Splash" : "Preparing the model for this Mac's GPU (once, a few minutes)", received: 0, total: 0, rate: 0)
            try await SplashEngine.convert(Catalog.model, m4: copy)
        }
        downloader = nil
        activity = .idle
    }

    // MARK: Engine lifecycle

    func ignite() {
        guard igniteTask == nil, !engine.isRunning else { return }
        notice = nil
        hardware = Hardware.probe() // picks up a raised GPU limit
        let kind = engineKind
        let measured = measuresMemory
        // The context is never shrunk on its own: the user lowers the slider until it fits in memory.
        // (A measured engine is checked after the downloads, with its exact numbers.)
        if !measured, kind != .splash, !plan.fits {
            notice = "\(MemoryPlanner.formatTokens(settings.contextTokens)) of context doesn't fit in memory with \(Catalog.displayName) under this Mac's GPU limit. Lower the context to \(MemoryPlanner.formatTokens(plan.maxContext)) or less\(settings.vision ? " (or turn off Vision input)" : "") and start again."
            return
        }
        // Never start an engine bigger than this Mac can hold beside macOS: its GPU memory can't be compressed or
        // swapped, and taking it from other apps can freeze the screen until macOS restarts. The context isn't shrunk.
        if !measured, kind != .splash, let blocker = freeMemoryBlocker() {
            notice = blocker
            return
        }
        igniteTask = Task {
            defer { igniteTask = nil }
            do {
                try await prepare(kind)
            } catch {
                activity = .idle
                if case Downloader.Failure.cancelled = error { notice = "Download paused. Start the engine again to resume." }
                else if error is CancellationError { notice = "Stopped. Start the engine again to continue." }
                else { phase = .failed(error.localizedDescription) }
                return
            }
            let context: Int
            let launchPlan: MemoryPlan
            var launchVision = visionOn
            if measured {
                // The engine's own measurement of these exact arguments decides; nothing is started on a guess.
                activity = .transfer(label: "Measuring memory", received: 0, total: 0, rate: 0)
                let measuredNow = await measureNow()
                activity = .idle
                guard var m = measuredNow else {
                    notice = measureError ?? "Couldn't measure the engine's memory, so it wasn't started."
                    return
                }
                // The memory available now decides how many experts stream from the SSD (none if everything fits).
                if let base = measuredBase, streamingAllowed {
                    let available = MemoryPlanner.plannedAvailableBytes
                    if Self.overBytes(base, available: available) <= 0 {
                        m = base
                    } else if let s = await fitStreaming(base: base, available: available), s.fits || !m.fits {
                        m = s
                    }
                }
                // The draft only speeds answers up: when it alone keeps the model from starting, start without it.
                if !m.fits || freeMemoryBlocker(for: m) != nil, let lean = await planWithoutDraft(ubatch: m.ubatch) {
                    m = lean
                }
                // Auto context: still too big, so start with the largest context that fits now.
                if settings.autoContext, !m.fits || freeMemoryBlocker(for: m) != nil {
                    activity = .transfer(label: "Finding the largest context that fits", received: 0, total: 0, rate: 0)
                    let smaller = await fitContext(upTo: settings.contextTokens, ubatch: m.ubatch)
                    activity = .idle
                    if let smaller { m = smaller }
                }
                guard m.fits else {
                    let lower = m.maxContext >= 16_384 ? " Lower the context to \(MemoryPlanner.formatTokens(m.maxContext)) or less\(settings.vision ? " (or turn off Vision input)" : "") and start again." : " Turn off Vision input or the \(Catalog.model.draftLabel), or lower the context, and start again."
                    let raise = needsGPULimitRaise ? " Or press Raise GPU limit on the Overview page: it fits your \(Int(settings.memoryCeilingGB)) GB ceiling." : ""
                    let streamed = m.streamedLayers > 0 ? " even with every expert streamed from the SSD" : ""
                    notice = "\(MemoryPlanner.formatTokens(settings.contextTokens)) with \(Catalog.displayName) needs \(MemoryPlanner.formatGiB(m.usedBytes)) of GPU memory (measured)\(streamed), more than this Mac's \(MemoryPlanner.formatGiB(m.budgetBytes)) limit." + lower + raise
                    return
                }
                if let blocker = freeMemoryBlocker(for: m) {
                    notice = blocker
                    return
                }
                context = m.contextTokens
                launchPlan = m
            } else if kind == .splash {
                // Splash sizes its own memory within --max-memory, streaming the experts and the n-gram table
                // through what its floors leave.
                let (planned, budget) = splashStartNow()
                guard let start = planned else {
                    let p = MemoryPlanner.splashPlan(context: settings.autoContext ? 16_384 : settings.contextTokens, budgetBytes: budget, vision: false)
                    let need = "\(Catalog.displayName) needs \(MemoryPlanner.formatGiB(p.usedBytes)) on Splash with \(MemoryPlanner.formatTokens(p.contextTokens)) of context"
                    notice = need + ", and it can use \(MemoryPlanner.formatGiB(budget)) on this Mac. Lower the context, or set the engine to llama.cpp, which needs less."
                    return
                }
                context = start.plan.contextTokens
                launchPlan = start.plan
                launchVision = start.vision
                // The plan can name another copy than the one just prepared (Vision or the context changed meanwhile).
                do { try await SplashEngine.convert(Catalog.model, m4: start.plan.m4Copy) } catch {
                    if Task.isCancelled { notice = "Stopped. Start the engine again to continue." } else { phase = .failed(error.localizedDescription) }
                    return
                }
            } else {
                // Without the measurer (it is built with the engine): the formula's plan, checked above.
                context = settings.contextTokens
                launchPlan = MemoryPlanner.plan(engine: kind, context: context, budgetBytes: budgetBytes, vision: settings.vision)
            }
            guard !Task.isCancelled else { notice = "Stopped. Start the engine again to continue."; return }
            var options = launchOptions(kind: kind, context: context, ubatch: launchPlan.ubatch,
                                        streamedLayers: launchPlan.streamedLayers, draft: !launchPlan.draftDropped)
            if kind == .splash {
                options.memoryCeilingGB = launchPlan.budgetBytes / MemoryPlanner.gib
                options.kvFormat = launchPlan.kvFormat
                options.m4Copy = launchPlan.m4Copy
            }
            options.vision = launchVision
            if context < settings.contextTokens {
                notice = "Auto context: started with \(MemoryPlanner.formatTokens(context)) of context, the most that fits under your memory ceiling and this Mac's GPU limit (\(MemoryPlanner.formatTokens(settings.contextTokens)) is set)\(launchPlan.draftDropped ? ", without the draft model" : "").\(launchVision ? " Turn off Vision input for more." : "")"
            } else if launchPlan.draftDropped {
                notice = "\(Catalog.displayName) started without its draft model: with it, \(MemoryPlanner.formatTokens(context)) of context doesn't fit under your memory ceiling and this Mac's GPU limit. Answers come without speculative decoding (slower); lower the context to get it back."
            }
            if settings.vision, !launchVision {
                let why = visionNote ?? "Started without image input: this Mac doesn't have enough memory for it with this model."
                notice = [notice, why].compactMap { $0 }.joined(separator: " ")
            }
            streamingNow = launchPlan.streamedLayers > 0 ? launchPlan : nil
            runningPlan = launchPlan
            runningEngine = kind
            runningSignature = launchSignature
            wiredBeforeStart = RAMStats.read()?.wired
            engine.start(options)
            guard engine.isRunning else { return }
            // Safety stop while the engine loads: if memory pressure turns critical or under 0.5 GB stays
            // available, the engine is killed at once, before macOS can freeze the screen (that took 2 minutes).
            // The start check keeps 1 GB of headroom above the plan, so a normal load never comes near this.
            let watchdog = Task.detached { [engine] () -> String? in
                while !Task.isCancelled, engine.isRunning {
                    if let r = RAMStats.read(), MemoryPlanner.struggling(pressure: r.pressure, availableBytes: r.available) {
                        engine.killNow()
                        return "The engine was stopped while loading: memory ran low (\(MemoryPlanner.formatGiB(r.available)) available, pressure \(r.pressure >= 4 ? "critical" : "high")). Close some apps or lower the context, and start again."
                    }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                return nil
            }
            defer { watchdog.cancel() }
            let port = settings.enginePort
            let ready = await EngineController.waitUntilReady(kind: kind, port: port, requestedContext: context) { [engine] in
                engine.isRunning
            }
            watchdog.cancel()
            if let reason = await watchdog.value { notice = reason; return }
            guard let ready else { return }
            servedContext = ready.context
            gateway.link = EngineLink(kind: kind, base: URL(string: "http://127.0.0.1:\(port)")!, modelID: ready.modelID,
                                      context: ready.context, apiKey: nil, vision: launchVision,
                                      model: settings.modelChoice)
            if kind == .llama, settings.kvDiskCache {
                let kv = SlotCache(folder: KVStore.folder(.llama), cap: Int64(settings.kvCacheCapGB * 1_000_000_000))
                kv.onEvent = { [weak self] e in Task { @MainActor in self?.kvEvent(e) } }
                gateway.kv = kv
            } else {
                gateway.kv = nil
            }
            kvSize = KVStore.size()
            phase = .ready
            guardMemory()
        }
    }

    /// The safety stop while the engine runs: when the Mac runs out of memory for about two seconds, the engine is
    /// killed at once, before macOS can freeze the screen. Splash's conversations are already on the SSD.
    private func guardMemory() {
        memoryGuard?.cancel()
        memoryGuard = Task.detached { [engine, weak self] in
            var strikes = 0
            while !Task.isCancelled, engine.isRunning {
                if let r = RAMStats.read() {
                    strikes = MemoryPlanner.struggling(pressure: r.pressure, availableBytes: r.available) ? strikes + 1 : 0
                    if strikes >= MemoryPlanner.runningStrikes {
                        engine.killNow()
                        let left = MemoryPlanner.formatGiB(r.available)
                        await MainActor.run { [weak self] in
                            self?.notice = "Asteral stopped the engine to protect your Mac: memory ran out (\(left) available). Close some apps or lower the context, then start again."
                        }
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// Stops a download, an engine build, a model copy or a measurement, whichever is under way.
    func cancelPreparation() {
        if igniteTask == nil { cancelImageInstall() }
        downloader?.cancel()
        igniteTask?.cancel()
    }

    func rest() {
        let link = gateway.link, kv = gateway.kv
        gateway.link = nil
        decodeRate = nil
        prefillRate = nil
        // Save llama.cpp's slot first, so the session resumes from disk next time.
        Task {
            if let link, let kv { await kv.saveNow(link: link) }
            engine.stop()
        }
    }

    /// Serves another model (from Asteral Code's Cowork offer): saved like the Settings choice; a running engine
    /// restarts on it, a stopped one starts with it next time.
    func switchModel(_ raw: String) {
        guard let choice = ModelChoice(rawValue: raw), choice != settings.modelChoice else { return }
        settings.modelChoice = choice
        if engine.isRunning || phase == .ready || igniteTask != nil { restart() }
    }

    func restart() {
        let link = gateway.link, kv = gateway.kv
        gateway.link = nil
        Task {
            if let link, let kv { await kv.saveNow(link: link) }
            engine.stopNow()
            // A start still under way (loading, downloading, building) was for the old settings: end it first, or the
            // new start would be ignored.
            downloader?.cancel()
            igniteTask?.cancel()
            await igniteTask?.value
            engine.stopNow()
            phase = .stopped
            ignite()
        }
    }

    /// KV cache events for Activity and the dashboard.
    func kvEvent(_ e: SlotCache.Event) {
        gateway.metrics.kv(e.kind)
        kvEvents.insert(e, at: 0)
        if kvEvents.count > 20 { kvEvents.removeLast() }
        kvSize = KVStore.size()
    }

    func clearKVCache() {
        KVStore.clear()
        gateway.kv?.engineStarted()
        kvSize = KVStore.size()
    }

    func toggle() {
        if engine.isRunning || phase == .ready { rest() } else { ignite() }
    }

    private func enginePhaseChanged(_ p: EngineController.Phase) {
        switch p {
        case .starting:
            if phase != .ready { phase = p }
        case .ready:
            phase = .ready
        case .stopped, .failed:
            phase = p
            gateway.link = nil
            servedContext = nil
            runningSignature = nil
            streamingNow = nil
            runningPlan = nil
        }
        logTail = Array(engine.recentLog.suffix(14))
    }

    func shutdown() {
        // Quitting: save llama.cpp's slot (up to 20 s) so the session resumes after a relaunch or reboot.
        if let link = gateway.link, let kv = gateway.kv {
            let done = DispatchSemaphore(value: 0)
            Task.detached { await kv.saveNow(link: link); done.signal() }
            _ = done.wait(timeout: .now() + 20)
        }
        gateway.link = nil
        engine.stopNow()
        gateway.stop()
    }

    // MARK: Images

    /// Pauses the text model, draws the image with Qwen-Image-2.1-Turbo, and brings the text model back.
    /// The engine is stopped (llama.cpp's conversation saved to disk first; Splash keeps its own there) and restarted:
    /// the two models together don't fit in memory.
    func makeImage(_ r: ImageRequest) async throws -> ImageResult {
        let started = Date()
        let paused = engine.isRunning
        imageWork = "Pausing \(Catalog.displayName)…"
        defer { imageWork = nil }
        if paused {
            // Save the conversation's KV first; it's restored from disk when text generation resumes.
            if let link = gateway.link, let kv = gateway.kv { await kv.saveNow(link: link) }
            gateway.link = nil
            engine.stopNow()
        }
        imageWork = "Drawing an image with \(ImageCatalog.displayName)…"
        let output: ImageEngine.Output
        do {
            output = try await ImageEngine.generate(ImageEngine.Job(prompt: r.prompt, width: r.width, height: r.height, seed: r.seed,
                                                                        initImage: r.initImage, mask: r.mask, strength: r.strength))
        } catch {
            if paused { await resumeText() }
            throw error
        }
        if paused {
            imageWork = "Reloading \(Catalog.displayName)…"
            await resumeText()
        }
        let result = ImageResult(png: output.png, width: output.width, height: output.height, seed: output.seed,
                                 seconds: output.seconds, pausedSeconds: Date().timeIntervalSince(started))
        gateway.metrics.imagePause(seconds: Date().timeIntervalSince(started))
        lastImage = result
        return result
    }

    private func resumeText() async {
        phase = .stopped
        ignite()
        let deadline = Date().addingTimeInterval(300)
        // It ends early when the engine can't start (the notice says why).
        while phase != .ready, igniteTask != nil, Date() < deadline {
            if case .failed = phase { return }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    private var imageDownloader: Downloader?

    func installImageModel() {
        guard imageDownloader == nil else { return }
        let d = Downloader()
        imageDownloader = d
        Task {
            defer { imageDownloader = nil; activity = .idle; imageInstalled = ImageEngine.isInstalled }
            do {
                try await ImageEngine.install(d) { label, p in
                    Task { @MainActor in self.activity = .transfer(label: label, received: p.received, total: p.total, rate: p.rate) }
                }
            } catch {
                if case Downloader.Failure.cancelled = error { notice = "Image model download paused. Press Download again to resume." }
                else { notice = error.localizedDescription }
            }
        }
    }

    func cancelImageInstall() { imageDownloader?.cancel() }

    var imageBytesRemaining: Int64 {
        ImageEngine.missingFiles.reduce(0) { $0 + $1.size } + (ImageEngine.engineInstalled ? 0 : 38_103_600)
    }

    // MARK: Harnesses

    func scanHarnesses() {
        let bins = Harnesses.all.compactMap(\.binary)
        Task.detached {
            var found: [String: String] = [:]
            for b in bins { if let p = Harnesses.locate(b) { found[b] = p } }
            let result = found
            await MainActor.run {
                self.harnessPaths = result
                self.harnessesScanned = true
            }
        }
    }

    func launch(_ h: Harness) {
        do {
            try Harnesses.launch(h, ctx: harnessContext, folder: settings.harnessFolder, path: h.binary.flatMap { harnessPaths[$0] })
        } catch {
            notice = "Could not open Terminal: \(error.localizedDescription)"
        }
    }

    /// Opens Terminal with the command that lifts macOS's GPU memory limit (asks for the user's password; resets at reboot).
    func openGPULimitHelper() {
        let mb = raisedLimitMB
        let text = """
        #!/bin/zsh
        clear
        echo
        echo "  ✦ Asteral · raise the GPU memory limit to \(mb) MB"
        echo "  macOS keeps part of unified memory away from the GPU by default."
        echo "  This is your memory ceiling in Asteral. Close big apps first. It resets when you restart the Mac."
        echo
        sudo sysctl iogpu.wired_limit_mb=\(mb) && echo && echo "  Done. Return to Asteral and press Ignite."
        """
        let url = Paths.launchers.appendingPathComponent("gpu-limit.command")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-a", "Terminal", url.path]
            try open.run()
        } catch {
            notice = error.localizedDescription
        }
    }
}

/// One Auto effort choice, for Activity.
struct EffortEvent: Identifiable {
    let id = UUID()
    let date = Date()
    let decision: AutoEffort.Decision
}


// MARK: Learning

extension AppState {
    /// Dreams when learning is on, the engine is ready and has been idle for 10 minutes, at least 3 new messages are
    /// waiting, and the last dream was over 30 minutes ago.
    func dreamIfIdle() async {
        guard settings.learning, !dreaming, phase == .ready, inFlight == 0,
              Date().timeIntervalSince(lastActivity) >= 600,
              learning.newMoments.count >= 3,
              Date().timeIntervalSince(learning.lastDream ?? .distantPast) >= 1800 else { return }
        await dream()
    }

    /// One dream: the new messages and what's already learned go to the model (low effort, straight to the engine, so
    /// it's neither recorded nor given the learned note), and its answer updates the list.
    func dream() async {
        guard !dreaming, let link = gateway.link else { return }
        let moments = Array(learning.newMoments.suffix(60))
        guard !moments.isEmpty else { learningStatus = "Nothing new to learn from yet."; return }
        dreaming = true
        learningStatus = "Dreaming over \(moments.count) message\(moments.count == 1 ? "" : "s")…"
        defer { dreaming = false }
        let through = moments.last?.date
        let (system, user) = LearningText.dreamPrompt(moments: moments, learned: learning.promptList)
        let model = settings.modelChoice.spec
        let body: [String: Any] = [
            "model": link.modelID, "stream": false, "max_tokens": 4096,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "chat_template_kwargs": [model.effortKwarg: model.templateEffort("low")],
        ]
        var req = URLRequest(url: link.base.appendingPathComponent("v1/chat/completions"), timeoutInterval: 900)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // The dream takes llama.cpp's slot: save the conversation in it, so the next message brings it back from disk.
        if let kv = gateway.kv { await kv.saveNow(link: link); kv.engineStarted() }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let content = (((obj?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String) ?? ""
            guard let result = LearningText.parseDream(content), let through else {
                learning.noteDream(through: through, summary: "The last dream's answer couldn't be read; it'll try again with new messages.")
                learningStatus = learning.lastResult ?? ""
                return
            }
            let before = learning.preferences.count
            learning.apply(result, through: through,
                           summary: result.add.isEmpty && result.drop.isEmpty ? "Nothing new in the last \(moments.count) messages."
                               : "Learned \(result.add.count), dropped \(result.drop.count), from \(moments.count) messages.")
            learningStatus = learning.lastResult ?? ""
            LearningLog.learned(before: before, after: learning.preferences.count)
        } catch {
            learningStatus = "The dream stopped: \(error.localizedDescription)"
        }
    }
}

/// Learning events for the engine log (counts only, never the messages).
enum LearningLog {
    static func learned(before: Int, after: Int) {
        let line = "[learning] dream: \(before) → \(after) preferences\n"
        let url = Paths.logs.appendingPathComponent("engine.log")
        if let h = try? FileHandle(forWritingTo: url) { _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close() }
    }
}
