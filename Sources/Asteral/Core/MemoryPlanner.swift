import AsteralBrand
import Foundation

/// Estimates how much context fits beside the weights. Each engine prints its own exact plan at
/// startup; Asteral shows the engine's real limit once it is running.
struct MemoryPlan {
    struct Slice: Identifiable {
        let id: String
        let label: String
        let bytes: Double
    }

    let engine: EngineKind
    let contextTokens: Int
    let budgetBytes: Double
    let slices: [Slice]
    /// llama.cpp batch size chosen to fit (nil = llama.cpp's default; Qwen).
    var ubatch: Int? = nil
    /// Context-growing bytes per token at the smallest batch size the model allows (for the largest context).
    var minPerTokenBytes: Double? = nil
    /// Ordinary RAM the engine uses besides its GPU memory (measured plans only): buffers it allocates itself.
    var hostBytes: Double = 0
    /// Weights llama.cpp memory-maps from the model files and keeps off the GPU (token embeddings, Qwen 4's n-gram
    /// table). They are file-backed: macOS reads the rows a token needs from the disk and can drop them again at any
    /// time, so they take no RAM the engine needs to start (measured plans only; shown, not counted).
    var mappedBytes: Double = 0
    /// From the engine's own no-allocation measurement (`asteral-measure`), not the formula.
    var measured = false
    /// Expert streaming (MoE models that don't fit otherwise): the first `streamedLayers` layers keep their experts in
    /// the memory-mapped model file instead of GPU memory (llama.cpp `--n-cpu-moe`), and the CPU runs them. macOS
    /// keeps the pages it can in RAM and reads the rest from the SSD as tokens need them. `streamedBytes` of experts
    /// (part of `mappedBytes`) moved off the GPU.
    var streamedLayers = 0
    var streamedBytes: Double = 0
    /// The draft was left out so the model fits (it runs without speculative decoding).
    var draftDropped = false
    /// Splash's `--kv-format` for this plan, and what a context token takes in it (nil = the model's usual one).
    var kvFormat: String? = nil
    var kvTokenBytes: Double? = nil
    /// The copy for M3 and M4 GPUs this plan loads on Splash (nil = the model's usual file).
    var m4Copy: SplashModel.M4Copy? = nil
    /// The model weights on the GPU (the "weights" slice).
    var weightsBytes: Double { slices.first { $0.id == "weights" }?.bytes ?? 0 }

    /// The same plan against another budget (its `maxContext` follows).
    func withBudget(_ bytes: Double) -> MemoryPlan {
        MemoryPlan(engine: engine, contextTokens: contextTokens, budgetBytes: bytes, slices: slices, ubatch: ubatch,
                   minPerTokenBytes: minPerTokenBytes, hostBytes: hostBytes, mappedBytes: mappedBytes, measured: measured,
                   streamedLayers: streamedLayers, streamedBytes: streamedBytes, draftDropped: draftDropped, kvFormat: kvFormat, kvTokenBytes: kvTokenBytes, m4Copy: m4Copy)
    }

    var usedBytes: Double { slices.reduce(0) { $0 + $1.bytes } }
    /// All the memory the engine takes from the Mac when it starts: GPU memory plus the RAM it allocates.
    var engineBytes: Double { usedBytes + hostBytes }
    var fits: Bool { usedBytes <= budgetBytes }
    /// What doesn't grow with the context.
    var fixedBytes: Double { slices.filter { $0.id != "kv" && $0.id != "attn" }.reduce(0) { $0 + $1.bytes } }
    var kvBytesPerToken: Double { kvTokenBytes ?? MemoryPlanner.kvBytesPerToken(engine) }

    /// Largest context (multiple of 1K tokens) that fits in the budget.
    var maxContext: Int {
        let free = budgetBytes - fixedBytes
        guard free > 0 else { return 0 }
        let tokens = Int(free / (minPerTokenBytes ?? kvBytesPerToken))
        return min(Catalog.nativeContext, tokens / 1024 * 1024)
    }
}

enum MemoryPlanner {
    static let gib = 1_073_741_824.0

    /// What macOS itself needs of the Mac's RAM (kernel, window server, system services): the engine may take at most
    /// the total minus this (on a 24 GB Mac 20 GB; the 19 GB default ceiling leaves 5). Counted once, against the
    /// total. It is *not* added on top of "available": available memory already leaves out everything macOS and the
    /// apps in active use hold right now, so adding the reserve there counted macOS twice and refused engines that
    /// fit (17 GB needed, 18.6 GB available → "doesn't fit").
    static let systemReserveBytes = 4 * gib

    /// Kept free beyond the engine in what's available now, so nothing in active use is pushed out while the engine
    /// loads and the load watchdog (`watchdogFloorBytes`) has room. GPU memory can't be compressed or swapped, so an
    /// engine bigger than what's available can freeze the screen until macOS restarts.
    static let startHeadroomBytes = 1 * gib

    /// RAM Splash takes beyond its GPU plan: its Python server (0.7 GB at its peak) and the engine's own buffers.
    /// Measured with Muse Glimmer at 132K: 15.07 GB at the peaks against a 14.58 GB plan with a 31K-token prompt, and
    /// the KV cache still grows by up to 0.4 GB as the context fills.
    static let splashHostBytes = 1 * gib

    /// While the engine loads, it is stopped at once if available memory falls below this or pressure turns critical.
    static let watchdogFloorBytes = 0.5 * gib

    /// Whether the Mac is running out of memory: macOS says so, or almost nothing is available.
    static func struggling(pressure: Int, availableBytes: Double) -> Bool {
        pressure >= 4 || availableBytes < watchdogFloorBytes
    }

    /// While the engine runs, it is stopped once the Mac has struggled this many half-second readings in a row, so a
    /// short dip doesn't end an answer.
    static let runningStrikes = 4

    static var totalRAMBytes: Double { Double(ProcessInfo.processInfo.physicalMemory) }

    /// The memory plans count on: the whole Mac, as if every other app were closed (the user's choice, December 2026).
    /// The ceiling, macOS's 4 GB and its GPU limit still bound a plan; what other apps hold right now doesn't. macOS
    /// makes room by compressing or swapping them, and the load watchdog stops the engine if that isn't enough.
    static var plannedAvailableBytes: Double { totalRAMBytes }

    /// Why `plan` can't start with the memory macOS reports now, or nil when it can.
    enum FreeMemoryShortfall: Equatable {
        /// It would leave macOS less than `systemReserveBytes` of the Mac's RAM, whatever is closed.
        case exceedsMac
        /// It needs more than is available now (plus the headroom): closing apps helps.
        case notAvailableNow
    }

    static func freeMemoryShortfall(_ plan: MemoryPlan, availableBytes: Double,
                                    totalBytes: Double = totalRAMBytes) -> FreeMemoryShortfall? {
        if plan.engineBytes + systemReserveBytes > totalBytes { return .exceedsMac }
        if plan.engineBytes + startHeadroomBytes > availableBytes { return .notAvailableNow }
        return nil
    }

    /// Whether `plan` fits in the memory that's available now (with the headroom) and leaves macOS its share.
    static func fitsFreeMemory(_ plan: MemoryPlan, availableBytes: Double, totalBytes: Double = totalRAMBytes) -> Bool {
        freeMemoryShortfall(plan, availableBytes: availableBytes, totalBytes: totalBytes) == nil
    }

    /// The most the engine could take right now (GPU memory and its own RAM together).
    static func roomNow(availableBytes: Double, totalBytes: Double = totalRAMBytes) -> Double {
        max(0, min(availableBytes - startHeadroomBytes, totalBytes - systemReserveBytes))
    }

    /// The same plan measured against what's free now (its `maxContext` is the largest context that fits now).
    static func freeMemoryPlan(_ plan: MemoryPlan, availableBytes: Double, vision: Bool,
                               totalBytes: Double = totalRAMBytes) -> MemoryPlan {
        let room = max(0, min(plan.budgetBytes, roomNow(availableBytes: availableBytes, totalBytes: totalBytes) - plan.hostBytes))
        if plan.measured { return plan.withBudget(room) }
        return MemoryPlanner.plan(engine: plan.engine, context: plan.contextTokens, budgetBytes: room, vision: vision)
    }

    static func kvBytesPerToken(_ engine: EngineKind, model: ModelSpec = Catalog.model) -> Double {
        if engine == .splash { return model.splash?.kvBytesPerToken ?? 0 }
        return model.kvBytesPerToken(bytesPerElement: model.llamaKVBytesPerElement) // q8_0 blocks
    }

    /// How Splash starts within a budget: as set; with a shorter context (Auto context); then the same without image
    /// input, which alone can keep a model from fitting (Muse Glimmer on a 24 GB Mac). Nil when not even that fits.
    static func splashStart(context: Int, budgetBytes: Double, vision: Bool, autoContext: Bool,
                            model: ModelSpec = Catalog.model) -> (plan: MemoryPlan, vision: Bool)? {
        for v in vision ? [true, false] : [false] {
            let p = splashPlan(context: context, budgetBytes: budgetBytes, vision: v, model: model)
            if p.fits { return (p, v) }
            if autoContext, p.maxContext >= 16_384 {
                let smaller = splashPlan(context: p.maxContext / 4096 * 4096, budgetBytes: budgetBytes, vision: v, model: model)
                if smaller.fits { return (smaller, v) }
            }
        }
        return nil
    }

    /// Splash plans its own memory: its floors (resident weights, state, KV, draft, vision) must fit the budget, and
    /// a MoE model's routed experts and n-gram table stream from the SSD through whatever the budget leaves.
    /// The model's usual KV format is used where it fits, else its smaller one. On an M3 or M4, its fastest copy that
    /// fits with the usual KV comes first: the smaller KV would cost more accepted draft tokens than the copy gains.
    static func splashPlan(context: Int, budgetBytes: Double, vision: Bool, model: ModelSpec = Catalog.model) -> MemoryPlan {
        for copy in Catalog.m4Layout ? model.splash?.m4Copies ?? [] : [] {
            let p = splashPlan(context: context, budgetBytes: budgetBytes, vision: vision, model: model, smallKV: false, m4: copy)
            if p.fits { return p }
        }
        let usual = splashPlan(context: context, budgetBytes: budgetBytes, vision: vision, model: model, smallKV: false)
        guard !usual.fits, model.splash?.smallKV != nil else { return usual }
        return splashPlan(context: context, budgetBytes: budgetBytes, vision: vision, model: model, smallKV: true)
    }

    private static func splashPlan(context: Int, budgetBytes: Double, vision: Bool, model: ModelSpec, smallKV: Bool,
                                   m4: SplashModel.M4Copy? = nil) -> MemoryPlan {
        guard let splash = model.splash else {
            return MemoryPlan(engine: .splash, contextTokens: context, budgetBytes: 0, slices: [])
        }
        let kv = smallKV ? splash.smallKV ?? (splash.kvFormat, splash.kvBytesPerToken) : (splash.kvFormat, splash.kvBytesPerToken)
        var slices: [MemoryPlan.Slice] = [
            .init(id: "weights", label: splash.streams ? "Weights in memory (the rest streams from the SSD)" : "Weights", bytes: m4?.residentBytes ?? splash.residentFloorBytes),
            .init(id: "state", label: "State + arenas", bytes: splash.stateBytes),
            .init(id: "draft", label: "DFlash2 draft", bytes: splash.draftBytes),
        ]
        if vision { slices.append(.init(id: "vision", label: "Vision", bytes: Double(model.projector.size) + splash.visionScratchBytes)) }
        slices.append(.init(id: "kv", label: kv.0 == "int8" ? "KV cache (8-bit)" : "KV cache (4-bit)", bytes: Double(context) * kv.1))
        var p = MemoryPlan(engine: .splash, contextTokens: context, budgetBytes: budgetBytes, slices: slices, hostBytes: splashHostBytes)
        p.kvFormat = kv.0
        p.kvTokenBytes = kv.1
        p.m4Copy = m4
        guard splash.streams else { return p }
        let total = Double(model.target.size) + model.llamaFiles.reduce(0) { $0 + Double($1.file.size) }
        p.streamedBytes = max(0, total - max(splash.residentFloorBytes, budgetBytes - p.usedBytes + splash.residentFloorBytes))
        return p
    }

    /// For models whose compute buffer grows with context × batch (Inkling), the largest batch size whose plan
    /// fits is used; if none fits, the smallest (the context then has to shrink). Everything stays in memory.
    static func plan(engine: EngineKind, context: Int, budgetBytes: Double, vision: Bool,
                     model: ModelSpec = Catalog.model) -> MemoryPlan {
        if engine == .splash { return splashPlan(context: context, budgetBytes: budgetBytes, vision: vision, model: model) }
        guard !model.llamaUbatchOptions.isEmpty else {
            return plan(engine: engine, context: context, budgetBytes: budgetBytes, vision: vision, model: model, ubatch: nil)
        }
        var last: MemoryPlan?
        for ub in model.llamaUbatchOptions {
            let p = plan(engine: engine, context: context, budgetBytes: budgetBytes, vision: vision, model: model, ubatch: ub)
            if p.fits { return p }
            last = p
        }
        return last!
    }

    static func plan(engine: EngineKind, context: Int, budgetBytes: Double, vision: Bool,
                     model: ModelSpec, ubatch: Int?) -> MemoryPlan {
        var slices: [MemoryPlan.Slice] = []
        slices.append(.init(id: "weights", label: "Weights", bytes: Double(model.target.size) - model.llamaHostWeightBytes))
        // The DSpark draft: its file and compute, plus the KV of its one full-context layer.
        if Catalog.draftEnabled, model.llamaDraft != nil {
            slices.append(.init(id: "draft", label: model.draftLabel,
                                bytes: model.llamaDraftFixedBytes + Double(context) * model.llamaDraftKVBytesPerToken))
        }
        // Live state (+ context checkpoints where they sit in GPU memory); compute buffers.
        slices.append(.init(id: "state", label: "State + scratch",
                            bytes: model.fixedStateBytes * model.llamaStateCopies + model.llamaScratchBytes))
        if vision {
            slices.append(.init(id: "vision", label: "Vision", bytes: Double(model.projector.size) + 0.25 * gib))
        }
        let perUb = model.llamaScratchPerTokenPerUbatch
        if let ub = ubatch, perUb > 0 {
            slices.append(.init(id: "attn", label: "Attention scratch", bytes: Double(context) * perUb * Double(ub)))
        }
        slices.append(.init(id: "kv", label: "KV cache", bytes: Double(context) * kvBytesPerToken(engine, model: model)))
        let smallest = model.llamaUbatchOptions.min().map { Double($0) * perUb } ?? 0
        return MemoryPlan(engine: engine, contextTokens: context, budgetBytes: budgetBytes, slices: slices, ubatch: ubatch,
                          minPerTokenBytes: perUb > 0 ? kvBytesPerToken(engine, model: model) + smallest : nil)
    }

    /// The wired limit (MB) that would make `plan` fit with a small margin.
    static func wiredLimitNeeded(_ plan: MemoryPlan) -> Int {
        Int(((plan.usedBytes + 0.4 * gib) / 1_048_576 / 256).rounded(.up)) * 256
    }

    /// Where memory use stays comfortable: 1 GB (the margin Splash itself keeps) under the limit that applies, macOS's
    /// GPU limit or the memory ceiling. Only a mark on the memory bar: plans and starts use the whole limit.
    static func comfortableBytes(limit: Double) -> Double { max(0, limit - gib) }

    static func formatTokens(_ tokens: Int) -> String {
        if tokens >= 1024 { return "\(tokens / 1024)K" }
        return "\(tokens)"
    }

    static func formatGiB(_ bytes: Double) -> String {
        String(format: "%.1f GB", bytes / gib)
    }
}
