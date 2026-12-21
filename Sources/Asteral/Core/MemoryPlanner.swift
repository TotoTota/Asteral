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
    /// The model weights on the GPU (the "weights" slice).
    var weightsBytes: Double { slices.first { $0.id == "weights" }?.bytes ?? 0 }

    /// The same plan against another budget (its `maxContext` follows).
    func withBudget(_ bytes: Double) -> MemoryPlan {
        MemoryPlan(engine: engine, contextTokens: contextTokens, budgetBytes: bytes, slices: slices, ubatch: ubatch,
                   minPerTokenBytes: minPerTokenBytes, hostBytes: hostBytes, mappedBytes: mappedBytes, measured: measured,
                   streamedLayers: streamedLayers, streamedBytes: streamedBytes, draftDropped: draftDropped)
    }

    var usedBytes: Double { slices.reduce(0) { $0 + $1.bytes } }
    /// All the memory the engine takes from the Mac when it starts: GPU memory plus the RAM it allocates.
    var engineBytes: Double { usedBytes + hostBytes }
    var fits: Bool { usedBytes <= budgetBytes }
    /// What doesn't grow with the context.
    var fixedBytes: Double { slices.filter { $0.id != "kv" && $0.id != "attn" }.reduce(0) { $0 + $1.bytes } }
    var kvBytesPerToken: Double { MemoryPlanner.kvBytesPerToken(engine) }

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

    /// While the engine loads, it is stopped at once if available memory falls below this or pressure turns critical.
    static let watchdogFloorBytes = 0.5 * gib

    static var totalRAMBytes: Double { Double(ProcessInfo.processInfo.physicalMemory) }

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
        if engine == .splash { return SplashEngine.kvBytesPerToken }
        return model.kvBytesPerToken(bytesPerElement: model.llamaKVBytesPerElement) // q8_0 blocks
    }

    /// Splash plans its own memory: its floors (resident weights, state, KV, draft, vision) must fit the budget, and
    /// the routed experts and n-gram table stream from the SSD through whatever the budget leaves.
    static func splashPlan(context: Int, budgetBytes: Double, vision: Bool, model: ModelSpec = Catalog.model) -> MemoryPlan {
        var slices: [MemoryPlan.Slice] = [
            .init(id: "weights", label: "Weights in memory (the rest streams from the SSD)", bytes: SplashEngine.residentFloorBytes),
            .init(id: "state", label: "State + arenas", bytes: SplashEngine.stateBytes),
        ]
        if Catalog.draftEnabled { slices.append(.init(id: "draft", label: "DFlash2 draft", bytes: SplashEngine.draftBytes)) }
        if vision { slices.append(.init(id: "vision", label: "Vision", bytes: Double(model.projector.size) + 0.25 * gib)) }
        slices.append(.init(id: "kv", label: "KV cache (nvfp4)", bytes: Double(context) * SplashEngine.kvBytesPerToken))
        var p = MemoryPlan(engine: .splash, contextTokens: context, budgetBytes: budgetBytes, slices: slices)
        let total = Double(model.target.size) + model.llamaFiles.reduce(0) { $0 + Double($1.file.size) }
        p.streamedBytes = max(0, total - max(SplashEngine.residentFloorBytes, budgetBytes - p.usedBytes + SplashEngine.residentFloorBytes))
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

    static func formatTokens(_ tokens: Int) -> String {
        if tokens >= 1024 { return "\(tokens / 1024)K" }
        return "\(tokens)"
    }

    static func formatGiB(_ bytes: Double) -> String {
        String(format: "%.1f GB", bytes / gib)
    }
}
