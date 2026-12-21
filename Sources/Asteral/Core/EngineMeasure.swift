import Foundation

/// Exact memory for the locally built llama.cpp engine (Inkling), from `asteral-measure`: the engine's own code sets
/// the model, context, DSpark draft and vision projector up with the same arguments, in llama.cpp's no-allocation
/// mode (no weights read, no GPU memory reserved), and reports every buffer. Asteral plans with these numbers instead
/// of a formula; a formula missed a 13 GB compute buffer once, and the Mac froze.
enum EngineMeasure {
    struct Sizes: Decodable {
        var model: Double
        var context: Double
        var compute: Double
        /// Weights llama.cpp copies into RAM in its CPU kernels' layout (CPU_REPACK; dense layers on the CPU).
        var repack: Double?
        var total: Double { model + context + compute + (repack ?? 0) }
    }
    struct Part: Decodable {
        var device: Sizes
        var host: Sizes
    }
    struct Vision: Decodable {
        var device: Sizes
        var host: Sizes
        var image_max_tokens: Int?
        var non_causal: Bool?
    }
    struct Result: Decodable {
        var ok: Bool
        var error: String?
        var n_ctx: Int?
        var n_ubatch: Int?
        var target: Part?
        var draft: Part?
        var draft_layer_inputs: Double?
        var mmproj: Vision?
        var gpu_total: Double?
    }

    /// The measurer next to the locally built engine; nil until the engine is built.
    static func tool() -> URL? {
        guard Catalog.llama.buildScript != nil else { return nil }
        let url = EngineController.installDir(.llama).appendingPathComponent("asteral-measure")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Runs the measurer with llama-server's arguments (about 2 s; nothing is loaded). Throws with its reason.
    static func run(_ tool: URL, arguments: [String]) async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = tool
            p.arguments = arguments
            p.environment = ["HOME": Paths.engineHome.path, "TMPDIR": Paths.temp.path]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            try p.run()
            let deadline = Date().addingTimeInterval(90)
            while p.isRunning && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
            if p.isRunning { p.terminate(); throw failure("Measuring the engine's memory took too long.") }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let line = String(decoding: data, as: UTF8.self).split(separator: "\n").last(where: { $0.hasPrefix("{") })
            guard let line, let r = try? JSONDecoder().decode(Result.self, from: Data(line.utf8)) else {
                throw failure("The memory measurer gave no answer (exit \(p.terminationStatus)).")
            }
            guard r.ok, r.target != nil else { throw failure("Couldn't measure the engine's memory: \(r.error ?? "unknown error").") }
            return r
        }.value
    }

    /// The fewest of `layers` streamed layers (`--n-cpu-moe N`) for which `over` is ≤ 0, given `base` (nothing streamed)
    /// and `measure(N)`; the plan with every layer streamed when even that is over. Layers differ in size (mixed quant
    /// types), so it estimates from the average layer, measures, corrects upward, then steps back while it still fits:
    /// usually 2–4 measurements of about 2 s.
    static func fewestStreamed(base: MemoryPlan, layers: Int, measure: (Int) async throws -> MemoryPlan,
                               over: (MemoryPlan) -> Double) async throws -> MemoryPlan {
        let all = try await measure(layers)
        if over(all) > 0 { return all }
        let perLayer = max(1, (base.usedBytes - all.usedBytes) / Double(layers))
        func layersFor(_ bytes: Double) -> Int { max(1, Int((bytes / perLayer).rounded(.up))) }
        var n = min(layers, layersFor(over(base)))
        var found = all
        while n < layers {
            let p = try await measure(n)
            let o = over(p)
            if o <= 0 { found = p; break }
            n = min(layers, n + layersFor(o))
        }
        while found.streamedLayers > 1 {
            let fewer = try await measure(found.streamedLayers - 1)
            guard over(fewer) <= 0 else { break }
            found = fewer
        }
        return found
    }

    static func failure(_ text: String) -> NSError {
        NSError(domain: "Asteral", code: 7, userInfo: [NSLocalizedDescriptionKey: text])
    }

    /// The measurement as a memory plan. GPU slices: weights, compute, KV cache, the DSpark draft (its weights,
    /// cache, compute and the target's hidden states it reads) and vision. `hostBytes` is ordinary RAM on top: the
    /// buffers the engine allocates (compute, KV kept in RAM, the projector, which is read into memory). The weights
    /// llama.cpp keeps in system memory are memory-mapped from the model files (llama-server maps by default and
    /// Asteral never passes --no-mmap): file-backed pages macOS fills from the disk on demand and can drop, so they
    /// are `mappedBytes`, not RAM the engine must have. For Qwen 4 that is its 20 GB n-gram table, which would
    /// otherwise make it look like it needs a 48 GB Mac.
    /// For the largest context that fits, the KV cache and compute grow with the context (compute also with the
    /// batch size, so the smallest batch allowed is used for it).
    static func plan(_ r: Result, context: Int, budgetBytes: Double, ubatch: Int, smallestUbatch: Int) -> MemoryPlan {
        let t = r.target!
        let draftDevice = (r.draft?.device.total ?? 0) + (r.draft_layer_inputs ?? 0)
        var slices: [MemoryPlan.Slice] = [.init(id: "weights", label: "Weights", bytes: t.device.model)]
        if r.draft != nil { slices.append(.init(id: "draft", label: Catalog.model.draftLabel, bytes: draftDevice)) }
        if let v = r.mmproj, v.device.total > 0 { slices.append(.init(id: "vision", label: "Vision", bytes: v.device.total)) }
        slices.append(.init(id: "attn", label: "Compute", bytes: t.device.compute))
        slices.append(.init(id: "kv", label: "KV cache", bytes: t.device.context))
        let mapped = t.host.model + (r.draft?.host.model ?? 0)
        let host = t.host.context + t.host.compute + (t.host.repack ?? 0)
            + (r.draft.map { $0.host.context + $0.host.compute + ($0.host.repack ?? 0) } ?? 0)
            + (r.mmproj?.host.total ?? 0) + (r.draft_layer_inputs ?? 0)
        let ctx = Double(max(1, context))
        let perToken = t.device.context / ctx + t.device.compute / ctx * Double(smallestUbatch) / Double(max(1, ubatch))
        return MemoryPlan(engine: .llama, contextTokens: context, budgetBytes: budgetBytes, slices: slices, ubatch: ubatch,
                          minPerTokenBytes: perToken, hostBytes: host, mappedBytes: mapped, measured: true)
    }
}
