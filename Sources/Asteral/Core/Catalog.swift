import AsteralBrand
import Foundation

/// The text models Asteral can serve. Only one runs at a time; every client still calls it `asteral`.
enum ModelChoice: String, CaseIterable, Codable, Identifiable {
    case inkling, qwen4, qwen4loop, glimmer, glimmerIQ2
    var id: String { rawValue }
    /// Settings saved before Qwen3.8-27B was removed (December 12, 2026) said "qwen"; they open on Qwen 4.
    static func saved(_ raw: String?) -> ModelChoice { raw.flatMap(ModelChoice.init(rawValue:)) ?? .qwen4 }
    var spec: ModelSpec {
        switch self {
        case .inkling: return Catalog.inkling
        case .qwen4: return Catalog.qwen4
        case .qwen4loop: return Catalog.qwen4Loop
        case .glimmer: return Catalog.glimmer
        case .glimmerIQ2: return Catalog.glimmerIQ2
        }
    }
}

/// Everything model-specific: files, architecture facts for the memory plan, and how llama.cpp runs it.
struct ModelSpec {
    var choice: ModelChoice
    let displayName: String
    var variant: String
    let repo: String
    var target: Catalog.RemoteFile
    let projector: Catalog.RemoteFile
    let nativeContext: Int
    /// Full-attention layers (cache slots) that keep a KV entry for every token, and their shape.
    let attentionLayers: Int
    let kvHeads: Int
    let headDim: Int
    /// Fixed-size per-sequence state in bytes (recurrent state, sliding-window KV…), independent of context.
    let fixedStateBytes: Double
    /// Compute buffers llama.cpp needs at this model's vocab, independent of context.
    let llamaScratchBytes: Double
    /// The llama.cpp build this model is tested with (each is built from source for its architecture).
    let llamaBuild: Catalog.EngineBuild
    /// llama.cpp sampling defaults from the model card.
    let llamaSampling: [String]
    /// Key the chat template reads the reasoning level from (`chat_template_kwargs`).
    let effortKwarg: String
    /// Copies of the fixed state counted in GPU memory on llama.cpp (live state + context checkpoints).
    var llamaStateCopies: Double = 5
    /// Compute buffer that grows with context × batch size (Inkling's relative-position bias), in bytes per
    /// context token per batch token; 0 = none.
    var llamaScratchPerTokenPerUbatch: Double = 0
    /// Batch sizes to try, largest first, until the model and its context fit; empty = llama.cpp's default.
    var llamaUbatchOptions: [Int] = []
    /// Average bytes per KV element on llama.cpp (K and V may differ) and the matching flags.
    var llamaKVBytesPerElement: Double = 34.0 / 32.0
    var llamaKVArgs: [String] = ["-ctk", "q8_0", "-ctv", "q8_0"]
    /// Part of the KV-cache folder name, so a different KV format never reuses another's slots.
    var llamaKVTag: String = "q8_0"
    var llamaFlashAttention: String = "on"
    /// Model-specific llama.cpp flags.
    var llamaExtraArgs: [String] = []
    /// What to send as `reasoning_effort` when a client turns thinking off, for templates that ignore
    /// `enable_thinking` (nil = `enable_thinking: false` is enough).
    var thinkingOffEffort: String? = nil
    /// Sampling for requests with thinking off, where the model card recommends a different set (Qwen 4's
    /// non-thinking mode). Values a client sends itself are kept. Empty = the engine's defaults.
    var thinkingOffSampling: [String: Double] = [:]
    /// Asteral's level → the value this model's template gets, where its scale differs from Qwen's.
    var effortMap: [String: String] = [:]
    /// Whether Auto effort applies. Off for Inkling 2 Mini: it runs every task at XHigh (0.9) unless a level is picked.
    var supportsAuto = true
    /// Thinking ceiling at XHigh with Cap thinking on: 16K tokens (Qwen 4); Inkling none (it thinks as long as it needs).
    var xhighThinkingBudget: Int? = 16_384
    /// Weights llama.cpp keeps in system memory, never on the GPU (the token embedding is a CPU lookup).
    var llamaHostWeightBytes: Double = 0
    /// A speculative-decoding draft for llama.cpp (Inkling's DSpark), its fixed GPU memory (file + compute) and the KV
    /// it adds per context token. nil = no draft.
    var llamaDraft: Catalog.RemoteFile? = nil
    var llamaDraftFixedBytes: Double = 0
    var llamaDraftKVBytesPerToken: Double = 0
    /// Flags for how the draft proposes tokens (draft length…), passed only when the draft is in use.
    var llamaDraftArgs: [String] = []
    /// More files llama.cpp needs next to the model (Qwen 4's n-gram table, the loop file), each verified by SHA-256.
    var llamaFiles: [Catalog.ExtraFile] = []
    /// A looped (recurrent-depth) adapter for llama.cpp's `--loop-file` and the passes it runs; nil = plain model.
    var llamaLoop: Catalog.RemoteFile? = nil
    var loopPasses: Int = 1
    /// Layers whose weights can move off the GPU when the model doesn't fit, counted from layer 0; 0 = no streaming.
    /// MoE models stream their experts (`--n-cpu-moe`): each token reads a few, so they may page in from the SSD.
    /// Dense models (`streamsDenseFFN`) keep their feed-forward weights on the CPU (`--n-cpu-ffn`): every token reads
    /// all of them, so those must stay in RAM, and the plan counts them as RAM.
    var streamLayers = 0
    var streamsDenseFFN = false
    /// How Splash serves this model (Settings → Engine); nil = llama.cpp only.
    var splash: SplashModel? = nil
    /// Splash is built for macOS 26.4; on an older one only llama.cpp runs.
    var splashSupported: Bool {
        splash != nil && ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0))
    }
    var streamFlag: String { streamsDenseFFN ? "--n-cpu-ffn" : "--n-cpu-moe" }

    /// The thinking ceiling for a level on this model (nil = no limit).
    func thinkingBudget(_ level: Effort) -> Int? { level == .xhigh ? xhighThinkingBudget : level.thinkingBudget }

    /// What the plan calls the draft: Inkling's is a DSpark draft, Glimmer's Meta's DFlash-2 drafter.
    var draftLabel: String { [.glimmer, .glimmerIQ2].contains(choice) ? "DFlash-2 draft" : "DSpark draft" }
    func templateEffort(_ level: String) -> String { effortMap[level] ?? level }
    /// The Asteral level for a template value (for the X-Asteral-Effort header).
    func asteralEffort(_ template: String) -> String { effortMap.first { $0.value == template }?.key ?? template }

    /// Bytes of KV cache per token for the full-attention layers at `bytesPerElement`.
    func kvBytesPerToken(bytesPerElement: Double) -> Double {
        Double(attentionLayers * 2 * kvHeads * headDim) * bytesPerElement
    }
}

/// What Splash needs to serve a model, and its memory (Splash prints its exact plan at start).
struct SplashModel {
    /// `--kv-format` and what a context token takes in it.
    let kvFormat: String
    let kvBytesPerToken: Double
    /// A smaller KV format, used when a start doesn't fit with `kvFormat`.
    var smallKV: (format: String, bytesPerToken: Double)? = nil
    /// Weights that always stay in GPU memory.
    var residentFloorBytes: Double
    /// State, arenas and runtime reserves.
    let stateBytes: Double
    /// The DFlash2 draft. Splash always drafts: without `--draft-model` it looks for the family's default one.
    let draftFiles: [Catalog.RemoteFile]
    /// Its folder under models/.
    let draftFolder: String
    let draftBytes: Double
    /// Whether what doesn't fit streams from the SSD (MoE experts, the n-gram table); a dense model must fit whole.
    var streams = true
    var visionScratchBytes = 0.25 * 1_073_741_824
    /// A copy of the target made for Splash on this Mac (`gguf-embedding-q8.py`), loaded instead of the download.
    var converted: Catalog.RemoteFile? = nil
    /// Copies laid out for M3 and M4 GPUs (`gguf-embedding-q8.py --m4`), the fastest and biggest first. The memory plan
    /// takes the first that fits, else `converted`.
    var m4Copies: [M4Copy] = []
    struct M4Copy {
        let file: Catalog.RemoteFile
        /// What the converter may fill with tensors.
        let tensorBytes: Int
        /// The weights in GPU memory, from Splash's own plan.
        let residentBytes: Double
    }
    var draftURL: URL { Paths.models.appendingPathComponent(draftFolder) }
}

/// Everything Asteral knows about the models it serves and the engines that run them.
enum Catalog {
    /// The model chosen in Settings. Set by `AppSettings`; read everywhere the old single-model constants were.
    nonisolated(unsafe) static var model: ModelSpec = qwen4

    static var displayName: String { model.displayName }
    static var variant: String { model.variant }
    static var repo: String { model.repo }
    static var target: RemoteFile { model.target }
    static var projector: RemoteFile { model.projector }
    static var nativeContext: Int { model.nativeContext }

    /// The single name every client uses. The gateway maps it to whatever the engine calls the model.
    static let servedName = "asteral"

    static func kvBytesPerToken(bytesPerElement: Double) -> Double {
        model.kvBytesPerToken(bytesPerElement: bytesPerElement)
    }

    // MARK: Inkling 2 Mini

    // Thinking Machines' looped MoE (Apache-2.0), GGUF arch `inkling2_loop`: 24 layers, layers 6–17 run 3× per
    // token; 128 experts, 8 per token; global attention only on layers 5, 11, 17, 23 (8 cache slots with the
    // loop), the rest a 1024-token sliding window. IST Austria DASLab's own GSQ-RCO quant (the makers of the
    // method, as for Qwen 4): IQ3_S build, 3.50 bpw, 99.2% of the base model's AIME25/GPQA-D/LCB v6 average at xhigh
    // (model card); experts IQ1_S–IQ3_S / IQ4_NL / Q2_0, attention Q4_K–Q6_K, token embedding BF16 (CPU-side).
    // Runs in GPU memory (its experts stream from the SSD only when it doesn't fit), on a local llama.cpp build with flash attention for its
    // relative-position bias (see llamaInkling), with DASLab's DSpark draft for speculative decoding.
    static let inklingRepo = "ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF"
    static let inklingDraftRepo = "incoai/Inkling-2-Mini-DFlash2"
    static let inklingDraftRevision = "4f9088ea66c21f2b99ed657d1941c306b03e84d2"
    static let inklingDraftFolder = "Inkling-2-Mini-DFlash2"

    static let inkling = ModelSpec(
        choice: .inkling,
        displayName: "Inkling 2 Mini",
        variant: "GSQ-RCO · IQ3_S",
        repo: inklingRepo,
        target: RemoteFile(
            repo: inklingRepo, path: "Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf", size: 11_425_259_648,
            sha256: "8a3515374c3cd9b65a1677b17e805bb1e32df8e98756e5f0d2fe1837d62aa4cb"),
        projector: RemoteFile(
            repo: inklingRepo, path: "mmproj-Inkling-2-Mini-BF16.gguf", size: 641_806_176,
            sha256: "4f8608d079a581c585b502b456630d935066e2382c53aa4b2aef0a231505b4ba"),
        nativeContext: 1_048_576,
        attentionLayers: 8,
        kvHeads: 8,
        headDim: 128,
        // Measured on the flash-attention build: sliding-window KV 128 MiB (q8_0) + short-conv state 4 MiB.
        fixedStateBytes: 137_500_000,
        // Measured compute buffer: 1,077 MiB at 132K with a 512-token batch; of that the attention mask grows with
        // the context (2 bytes per token per batch token), the rest is fixed.
        llamaScratchBytes: 0.96 * 1_073_741_824,
        llamaBuild: llamaInkling,
        // Temperature 1.0 is the only official value; no top-k/top-p truncation (model card).
        llamaSampling: ["--temp", "1.0", "--top-p", "1.0", "--top-k", "0", "--min-p", "0"],
        effortKwarg: "reasoning_effort",
        // llama.cpp keeps context checkpoints in host RAM, so only the live state counts against the GPU.
        llamaStateCopies: 1,
        // With flash attention the relative-position bias is gathered inside the kernel (llama.cpp #32808); only the
        // f16 attention mask grows with context × batch.
        llamaScratchPerTokenPerUbatch: 2,
        llamaUbatchOptions: [512],
        // Flash attention allows a q8_0 V cache too.
        llamaKVArgs: ["-ctk", "q8_0", "-ctv", "q8_0"],
        llamaFlashAttention: "on",
        // --cache-ram 0: llama.cpp's in-RAM prompt cache (8 GB by default) would compete with the model for a
        // 24 GB Mac's RAM; Asteral keeps the KV cache on disk instead.
        llamaExtraArgs: ["-b", "2048", "--cache-ram", "0"],
        // The template ignores enable_thinking and defaults to "high"; "none" is its lowest level.
        thinkingOffEffort: "none",
        // Inkling's template scale (tokenizer.chat_template in the GGUF): none 0.0, minimal 0.1, low 0.2, medium 0.7,
        // high 0.9 (its default), xhigh/max 0.99. Asteral's levels: Low → low (0.2), Medium (also Auto's base) →
        // medium (0.7), XHigh → high (0.9). The model's 0.99 maximum is not used.
        effortMap: ["low": "low", "medium": "medium", "xhigh": "high"],
        // No Auto for Inkling (the user's choice): Auto runs it at XHigh (0.9) for every task.
        supportsAuto: false,
        // No thinking ceiling at XHigh for Inkling (the user's choice); Qwen 4 keeps 16K.
        xhighThinkingBudget: nil,
        // BF16 token embedding, 201,024 × 2,304: llama.cpp keeps it memory-mapped in system memory, not on the GPU.
        llamaHostWeightBytes: 926_318_592,
        // DASLab's DSpark draft (the base model's mtp.safetensors at Q8_0): GGUF arch dflash, 3 layers, of which only
        // the middle one keeps KV for the whole context (the other two a 1,025-token window); 8 KV heads × 128, q8_0
        // like the target (-ctkd/-ctvd), so 2 × 8 × 128 × 34/32 bytes per token. Compute buffers are an estimate.
        llamaDraft: RemoteFile(
            repo: inklingRepo, path: "dspark-Inkling-2-Mini-Q8_0.gguf", size: 404_128_576,
            sha256: "7cca0010feae71c25c8530b202e05fd9d1eae09f635ae4f5f31b9f20470e8c48"),
        llamaDraftFixedBytes: 404_128_576 + 0.25 * 1_073_741_824,
        llamaDraftKVBytesPerToken: 2 * 8 * 128 * 34.0 / 32.0,
        streamLayers: 24,
        // Splash loads the same download. Measured on an M5 Pro at 64K with images: 114 tok/s, against 34 on llama.cpp.
        // Sizes from its own plan (17.8 GB limit): the floor holds a third of the experts, and the budget left over takes
        // the rest. At 132K with images all 9,285 MiB of them stay in memory there.
        splash: SplashModel(
            kvFormat: "int8", kvBytesPerToken: 16_896,
            residentFloorBytes: 5_296_551_440,
            stateBytes: 2_078_836_736,
            draftFiles: [
                RemoteFile(repo: inklingDraftRepo, path: "model.safetensors", size: 989_975_616,
                           sha256: "217980ab00d116693fa5946df7bbfd967caf5fac1f529afd541fbd470ddb54ee",
                           localPath: "\(inklingDraftFolder)/model.safetensors", revision: inklingDraftRevision),
                RemoteFile(repo: inklingDraftRepo, path: "config.json", size: 1_311, sha256: nil,
                           localPath: "\(inklingDraftFolder)/config.json", revision: inklingDraftRevision),
            ],
            draftFolder: inklingDraftFolder,
            draftBytes: 428_015_616,
            visionScratchBytes: 0))

    // MARK: Qwen4-35B-A3B

    // Qwen's 35B MoE (Apache-2.0), GGUF arch `qwen4exp`: 40 layers in a 3:1 pattern of Gated DeltaNet and Qwen Sparse
    // Attention (10 layers with a KV cache: 2 KV heads × 256, plus a 128-dim indexer key per token), 256 experts, 8 per
    // token, 4 hyper-connection streams. IST Austria DASLab's GSQ-RCO IQ3_XXS build (3.25 bpw, 100.2% of the base
    // model's five-benchmark average at xhigh, model card). Two files: the model (00001-of-00002, 15.54 GB, of which
    // 14.03 GB goes to the GPU; the BF16 token embedding stays in system memory and the 0.49 GB MTP layer is loaded only
    // for MTP drafting) and the 20.5B-parameter n-gram table (00002-of-00002, published as ngram/…-ngram-Q8_0.gguf),
    // which llama.cpp memory-maps from the disk and reads a few rows per token: it never takes GPU memory or RAM.
    // Runs on a local llama.cpp build (see llamaQwen4) with flash attention and q8_0 KV.
    static let qwen4Repo = "ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF"
    static let qwen4Folder = "Qwen 4"

    static let qwen4 = ModelSpec(
        choice: .qwen4,
        displayName: "Qwen4-35B-A3B",
        variant: "GSQ-RCO · IQ3_XXS",
        repo: qwen4Repo,
        target: RemoteFile(
            repo: qwen4Repo, path: "Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf", size: 15_537_914_144,
            sha256: "6c9edd5ee7913f23bb57160408b0f9c7acf9d92354b84dcaba7bdbc0a0e5b033",
            localPath: "\(qwen4Folder)/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf"),
        // DASLab's own projector is 96 bytes smaller; this is unsloth's BF16 build for the same base model (the one in
        // models/Qwen 4/), checked against its published hash.
        projector: RemoteFile(
            repo: "unsloth/Qwen4-35B-A3B-GGUF", path: "mmproj-BF16.gguf", size: 902_822_144,
            sha256: "db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e",
            localPath: "\(qwen4Folder)/mmproj-BF16.gguf"),
        nativeContext: 1_048_576,
        attentionLayers: 10,
        kvHeads: 2,
        headDim: 256,
        // Gated DeltaNet state of the 30 linear-attention layers (measured: about 72 MB with the conv state).
        fixedStateBytes: 72_000_000,
        // Measured compute buffer: 0.09 GiB fixed, plus about 8.6 bytes per context token per batch token.
        llamaScratchBytes: 0.1 * 1_073_741_824,
        llamaBuild: llamaQwen4,
        // Model card, thinking mode: temperature 1.0, top-p 0.95, top-k 20, min-p 0 (presence penalty 0 and repetition
        // penalty 1.0 are llama.cpp's defaults). Thinking-off requests get the card's other set (thinkingOffSampling).
        llamaSampling: ["--temp", "1.0", "--top-p", "0.95", "--top-k", "20", "--min-p", "0"],
        effortKwarg: "reasoning_effort",
        llamaStateCopies: 1,
        llamaScratchPerTokenPerUbatch: 8.6,
        llamaUbatchOptions: [512],
        // q8_0 K and V (34/32 bytes per element) plus the indexer's f16 key (128 × 2 bytes per token per layer):
        // 10 × (2 × 2 × 256 × 34/32 + 256) = 13,440 bytes per token, i.e. 1.3125 bytes per K/V element on average.
        // Measured: 13.6 KB per token.
        llamaKVBytesPerElement: 1.3125,
        llamaKVArgs: ["-ctk", "q8_0", "-ctv", "q8_0"],
        llamaKVTag: "q8_0",
        llamaFlashAttention: "on",
        // No in-RAM prompt cache: on a 24 GB Mac it would compete with the model (the KV cache is kept on disk).
        llamaExtraArgs: ["--cache-ram", "0"],
        // The template's levels are off, low, high (its default) and xhigh.
        thinkingOffEffort: "off",
        // Model card, non-thinking mode: temperature 0.7, top-p 0.80, top-k 20, min-p 0, presence penalty 1.5
        // (repetition penalty 1.0 is llama.cpp's default).
        thinkingOffSampling: ["temperature": 0.7, "top_p": 0.8, "top_k": 20, "min_p": 0, "presence_penalty": 1.5],
        effortMap: ["low": "low", "medium": "high", "xhigh": "xhigh"],
        // Token embedding (BF16, 1.02 GB) in system memory, memory-mapped; MTP layer (0.49 GB) not loaded.
        llamaHostWeightBytes: 1_017_118_720 + 486_792_192,
        llamaFiles: [ExtraFile(
            label: "N-gram table",
            file: RemoteFile(
                repo: qwen4Repo, path: "ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf", size: 21_760_487_616,
                sha256: "537fac733dd303202d4d13e517fd27eb0726b4e6452a45ae6540fa5db067ba0e",
                localPath: "\(qwen4Folder)/Qwen4-35B-A3B-ngram-Q8_0.gguf"),
            linkAs: "\(qwen4Folder)/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf")],
        streamLayers: 40,
        splash: SplashModel(
            // nvfp4, the KV format Qwen4-35B-A3B was trained with (Splash's docs: 6,400 bytes per token; int8 is 11,040).
            kvFormat: "nvfp4", kvBytesPerToken: 6_400,
            // Attention, shared experts, embeddings and runtime reserves (an estimate; the routed experts and the
            // n-gram table stream through whatever the budget leaves).
            residentFloorBytes: 4.0 * 1_073_741_824,
            // One request's live state (Splash's docs: 161 MiB) plus arenas.
            stateBytes: 0.66 * 1_073_741_824,
            // The DFlash2 draft Splash uses for it (default since 1.8.0), checked against its published hash.
            draftFiles: [
                RemoteFile(repo: "incoai/Qwen4-35B-A3B-DFlash2", path: "model.safetensors", size: 790_326_328,
                           sha256: "9b707b7f542bedc150929ccaa303f1d9a86214d9ea8dabdb24f09189373881a1",
                           localPath: "\(qwen4Folder)/Qwen4-35B-A3B-DFlash2/model.safetensors"),
                RemoteFile(repo: "incoai/Qwen4-35B-A3B-DFlash2", path: "config.json", size: 2_072, sha256: nil,
                           localPath: "\(qwen4Folder)/Qwen4-35B-A3B-DFlash2/config.json"),
            ],
            draftFolder: "\(qwen4Folder)/Qwen4-35B-A3B-DFlash2",
            draftBytes: 0.95 * 1_073_741_824))

    // MARK: Looped Qwen 4

    // The same model and files with Jason Titus's looped (recurrent-depth) adapter v2.2 (MIT), packaged for llama.cpp by
    // netprojects/Looped-Qwen4: the core layers 12–27 run 3 times from the same weights, with small mixing layers
    // between passes (94 MB, F32). Each extra pass gets its own KV cache and recurrent state (4 sparse-attention and
    // 12 linear-attention layers per pass), so the KV cache is about 1.8× the plain model's. MTP drafting is off while
    // looping. The adapter's author re-tested it as tied with plain Qwen4 overall (82.6% vs 82.0%), with about half
    // the thinking tokens on planning and bug fixing, and about 1.8× the time on open-ended math and competition code.
    // Image input with the loop is untested upstream.
    static let qwen4LoopRepo = "netprojects/Looped-Qwen4"

    static let qwen4Loop: ModelSpec = {
        var m = qwen4
        m = ModelSpec(
            choice: .qwen4loop, displayName: "Looped Qwen4-35B-A3B", variant: "GSQ-RCO · IQ3_XXS · 3 passes",
            repo: qwen4LoopRepo, target: m.target, projector: m.projector, nativeContext: m.nativeContext,
            // 10 attention layers + 2 extra passes × 4 sparse-attention layers in the core.
            attentionLayers: 18, kvHeads: m.kvHeads, headDim: m.headDim,
            // 30 linear-attention layers + 2 × 12 in the core (measured: about 0.12 GiB).
            fixedStateBytes: 130_000_000,
            llamaScratchBytes: m.llamaScratchBytes, llamaBuild: m.llamaBuild,
            llamaSampling: m.llamaSampling, effortKwarg: m.effortKwarg, llamaStateCopies: 1,
            llamaScratchPerTokenPerUbatch: 9.0, llamaUbatchOptions: m.llamaUbatchOptions,
            llamaKVBytesPerElement: m.llamaKVBytesPerElement, llamaKVArgs: m.llamaKVArgs,
            // Its cache slots differ from the plain model's, so it never reuses the plain model's saved KV cache.
            llamaKVTag: "q8_0-loop3", llamaFlashAttention: m.llamaFlashAttention, llamaExtraArgs: m.llamaExtraArgs,
            thinkingOffEffort: m.thinkingOffEffort, thinkingOffSampling: m.thinkingOffSampling, effortMap: m.effortMap,
            llamaHostWeightBytes: m.llamaHostWeightBytes, llamaFiles: m.llamaFiles)
        m.llamaLoop = RemoteFile(
            repo: qwen4LoopRepo, path: "Qwen4-35B-A3B/looped-qwen4-loop.gguf", size: 93_654_944,
            sha256: "a9388bb7be806a0546b0605c7af93645a4a04b32b22c8593b1c96d9e37136dd0",
            localPath: "\(qwen4Folder)/looped-qwen4-loop.gguf",
            revision: "483c30d9528fcb218ba2027ce3a63021be6beae8")
        // The adapter's default and its author's suggestion for agent, tool and bug-fix work.
        m.loopPasses = 3
        m.streamLayers = qwen4.streamLayers
        return m
    }()

    // MARK: Muse Glimmer 1.5

    // Meta's 30B dense model (Apache-2.0, released 2026-12-18), GGUF arch `muse-glimmer`: 52 layers in a [local, local,
    // local, global] pattern, so only the 13 global layers keep a KV entry for every token (2 KV heads × 128, no RoPE);
    // the other 39 attend over a 2,048-token sliding window. Gated attention, SwiGLU FFN (6,656 → 19,968), 202,048-token
    // vocabulary with untied input and output embeddings. DASLab's GSQ-RCO IQ3_XXS (3.00 bits per weight, 99.7% of the
    // BF16 model's average on their card). Being dense, every token reads all the weights, so memory bandwidth sets the
    // speed: 9.9 GB on the GPU instead of the 14.9 GB of the UD-Q4_K_XL used before (until 2026-12-22), and on a 24 GB
    // Mac it fits with the drafter and vision at 132K with nothing on the CPU. When it doesn't fit, the FFN weights of
    // its first layers run on the CPU from RAM (`--n-cpu-ffn`), which is much slower.
    // Runs on its own llama.cpp build (b4db4eb: Glimmer 1.5 vision and video, #35153), with Meta's DFlash-2 drafter.
    static let glimmerRepo = "ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF"
    static let glimmerRevision = "d332e319c585a31e6fc90b5631b93f625c5537e7"
    /// The vision projector already on disk (Q8_0, the same size in both repos).
    static let glimmerProjectorRepo = "unsloth/Muse-Glimmer-1.5-30B-GGUF"
    static let glimmerFolder = "Muse Glimmer 1.5"
    static let glimmerDraftRepo = "meta-models/Muse-Glimmer-1.5-30B-INT4-assistant"
    static let glimmerDraftRevision = "1966a87abdb368b106ae19d1382667ecf6d0b928"
    static let glimmerDraftFolder = "\(glimmerFolder)/Muse-Glimmer-1.5-30B-INT4-assistant"

    static let glimmer = ModelSpec(
        choice: .glimmer,
        displayName: "Muse Glimmer 1.5",
        variant: "30B · GSQ-RCO IQ3_XXS",
        repo: glimmerRepo,
        target: RemoteFile(
            repo: glimmerRepo, path: "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf", size: 12_627_774_976,
            sha256: "744d7b43e7b256047920671588dc3e6ad6fb23b99f5cc68e512cfc856c620762",
            localPath: "\(glimmerFolder)/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf",
            revision: glimmerRevision),
        // Glimmer 1.5's perception encoder (ViT-G/14, 1.8B) from Unsloth at Q4 (Q4_1 and Q8_0 inside): 0.39 GB less than
        // Q8_0, which is what lets images, 132K and the 8-bit KV fit a 24 GB Mac's default GPU limit on Splash.
        projector: RemoteFile(
            repo: glimmerProjectorRepo, path: "mmproj-Muse-Glimmer-1.5-30B-Q4_K_M.gguf", size: 1_664_293_824,
            sha256: "117d56155de6e58119cc05d29ec1a7a9870c27430ec519648c3323bd3179a629",
            localPath: "\(glimmerFolder)/mmproj-Muse-Glimmer-1.5-30B-Q4_K_M.gguf",
            revision: "3fd47b689ebdc2e160b537717cae869a85e1811a"),
        nativeContext: 1_048_576,
        attentionLayers: 13,
        kvHeads: 2,
        headDim: 128,
        // The 39 sliding-window layers' KV (2,560 cells: the 2,048 window plus a batch), q8_0. Measured: 58.6 MB.
        fixedStateBytes: 58_600_000,
        // Measured compute buffer: 0.09 GB fixed, plus 4.0 bytes per context token per batch token.
        llamaScratchBytes: 91_000_000,
        llamaBuild: llamaGlimmer,
        // Model card and generation_config.json: temperature 1.0, top-p 0.95, top-k 64.
        llamaSampling: ["--temp", "1.0", "--top-p", "0.95", "--top-k", "64", "--min-p", "0"],
        effortKwarg: "reasoning_effort",
        llamaStateCopies: 1,
        llamaScratchPerTokenPerUbatch: 4.0,
        llamaUbatchOptions: [512],
        // q8_0 K and V on the 13 global layers: 13 × 2 × 2 × 128 × 34/32 = 7,072 bytes per token (measured the same):
        // 0.96 GB at 132K, 7.4 GB at the full 1M.
        llamaKVBytesPerElement: 34.0 / 32.0,
        llamaKVArgs: ["-ctk", "q8_0", "-ctv", "q8_0"],
        llamaKVTag: "q8_0",
        llamaFlashAttention: "on",
        llamaExtraArgs: ["--cache-ram", "0"],
        // The template's levels are low, medium, high and xhigh ("Reasoning strength" 8, 32, 256, 512 in the system
        // prompt; xhigh is its default). It has no off switch, so thinking-off requests get low. Medium maps to high:
        // the template's medium (strength 32) is closer to low, and Meta advises high or xhigh for coding and agents.
        thinkingOffEffort: "low",
        effortMap: ["low": "low", "medium": "high", "xhigh": "xhigh"],
        // The level is part of the system prompt, so Auto's per-turn note doesn't apply: Auto runs at XHigh, the
        // model's default and Meta's advice for coding and agentic work.
        supportsAuto: false,
        // Token embedding (BF16, 2.69 GB) in system memory, memory-mapped; it is a lookup, so it costs no speed.
        llamaHostWeightBytes: 2_689_662_976,
        // Meta's DFlash-2 drafter as quantized by Coeloyannisairesearch (Super-YC M5-Prime). llama.cpp only:
        // Splash keeps Meta's INT4 assistant below, because it can't load dflash-*.gguf.
        llamaDraft: RemoteFile(
            repo: "Coeloyannisairesearch/Muse-Glimmer-1.5-30B-Super-YC-GGUF", path: "dflash-Super-YC-M5-Prime.gguf",
            size: 1_511_980_128,
            sha256: "003c0b0c8d6519b0eaaec3f7c8d4a34b175fcff789d59cc8db5a0b1fce43c4bc",
            localPath: "\(glimmerFolder)/dflash-Super-YC-M5-Prime.gguf",
            revision: "ebe23503e1a6345fbc46fa753f09d3a1b24e1b2c"),
        // Measured with Meta's Q4_K drafter, not remeasured for Super-YC (a smaller file): weights 1.63 GB, compute 0.44 GB, the target hidden states it reads 0.27 GB and its own small KV
        // (it attends over the drafted block, so nothing grows with the context).
        llamaDraftFixedBytes: 2_376_000_000,
        llamaDraftKVBytesPerToken: 0,
        // Four drafted tokens (the user's choice), sampled like the target's (rejection sampling keeps the output
        // distribution). Measured with the M4's Metal kernels: 33.5 tok/s, against 34.3 at 7. More than 7 is much
        // slower on Metal (checking more than 8 tokens at once).
        llamaDraftArgs: ["--spec-draft-n-max", "4", "--spec-draft-sampling", "probabilistic"],
        streamLayers: 52,
        streamsDenseFFN: true,
        // Splash 1.9.1: about 1.7x llama.cpp's speed on the same Mac. Sizes from its own plan (132K needs 14.7 GB).
        splash: SplashModel(
            // 8-bit KV: with a 13K-token prompt the draft's tokens are accepted more often than with this model's 4-bit
            // KV (4.3 against 3.6 per step over 9 seeds, the same time per step). 132K still fits a 24 GB Mac;
            // Splash allows 159,633 tokens in 15 GB. The size per token is fitted to that and its own minimum.
            // Where that doesn't fit (images on a 24 GB Mac, very long contexts), the 4-bit KV it was trained with.
            kvFormat: "int8", kvBytesPerToken: 6_556, smallKV: ("q4_gs32_zpf16", 4_160),
            residentFloorBytes: 11_818_713_088,
            stateBytes: 1_534_400_000,
            // Meta's INT4 assistant (1.75 GB), not Splash's default BF16 one (5.5 GB); it can't load dflash-*.gguf.
            draftFiles: [
                RemoteFile(repo: glimmerDraftRepo, path: "model.safetensors", size: 1_750_416_504,
                           sha256: "65247c973f2469b9766c89d3792a57f58977aef0231b0509dab86810ba5d962e",
                           localPath: "\(glimmerDraftFolder)/model.safetensors", revision: glimmerDraftRevision),
                RemoteFile(repo: glimmerDraftRepo, path: "config.json", size: 1_356, sha256: nil,
                           localPath: "\(glimmerDraftFolder)/config.json", revision: glimmerDraftRevision),
                RemoteFile(repo: glimmerDraftRepo, path: "model.safetensors.index.json", size: 10_047, sha256: nil,
                           localPath: "\(glimmerDraftFolder)/model.safetensors.index.json", revision: glimmerDraftRevision),
                RemoteFile(repo: glimmerDraftRepo, path: "packed_quant_config.json", size: 1_503, sha256: nil,
                           localPath: "\(glimmerDraftFolder)/packed_quant_config.json", revision: glimmerDraftRevision),
            ],
            draftFolder: glimmerDraftFolder,
            draftBytes: 1_709_703_168,
            streams: false,
            visionScratchBytes: 0,
            // Splash keeps the token embedding on the GPU: as BF16 (2.69 GB) it misses a 24 GB Mac's default limit
            // by 0.2 GB. This copy has it at Q8_0 (1.43 GB); every other tensor is the download's, byte for byte.
            converted: RemoteFile(
                repo: glimmerRepo, path: "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-embd-Q8_0.gguf", size: 11_366_995_456,
                sha256: nil, localPath: "\(glimmerFolder)/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-embd-Q8_0.gguf"),
            // The same weights with the formats that are slow on M3 and M4 GPUs re-stored as Q4_K. Sized for a 24 GB
            // M4 Pro's default limit (17.8 GB) at 132K with the 8-bit KV: without images, and with them.
            m4Copies: [
                .init(file: RemoteFile(repo: glimmerRepo, path: "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-M4-text.gguf", size: 14_411_716_096,
                                       sha256: nil, localPath: "\(glimmerFolder)/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-M4-text.gguf"),
                      tensorBytes: 14_400_000_000, residentBytes: 14_410_448_896),
                .init(file: RemoteFile(repo: glimmerRepo, path: "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-M4-vision.gguf", size: 12_669_894_144,
                                       sha256: nil, localPath: "\(glimmerFolder)/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-M4-vision.gguf"),
                      tensorBytes: 12_660_000_000, residentBytes: 13_104_971_776),
            ]))

    /// Muse Glimmer 1.5 in DASLab's smaller IQ2_S (2.75 bits per weight): 0.8 GB less, 98.1% of the BF16 model's
    /// average on their card against IQ3_XXS's 99.7%. Everything else, drafters and projector included, is shared.
    /// It isn't faster on an M4: the GPU's math sets the time there, not the size. The copies' sizes were computed from
    /// DASLab's list of each tensor's format, and their memory is from Splash's plan for files laid out the same way.
    static let glimmerIQ2: ModelSpec = {
        func file(_ name: String, _ size: Int64, sha256: String? = nil) -> RemoteFile {
            let path = "Muse-Glimmer-1.5-30B-GSQ-RCO-IQ2_S\(name).gguf"
            return RemoteFile(repo: glimmerRepo, path: path, size: size, sha256: sha256, localPath: "\(glimmerFolder)/\(path)", revision: glimmerRevision)
        }
        var m = glimmer
        m.choice = .glimmerIQ2
        m.variant = "30B · GSQ-RCO IQ2_S"
        m.target = file("", 11_805_729_024, sha256: "fe871ecf9420538c62023caaa024f77c023e8df0509a75ae6e57b7282d2281d0")
        m.splash?.residentFloorBytes = 10_765_271_040
        m.splash?.converted = file("-embd-Q8_0", 10_544_949_504)
        m.splash?.m4Copies = [
            .init(file: file("-M4-text", 14_175_521_280), tensorBytes: 14_400_000_000, residentBytes: 14_174_470_144),
            .init(file: file("-M4-vision", 13_051_163_136), tensorBytes: 13_040_000_000, residentBytes: 13_050_429_440),
        ]
        return m
    }()

    struct RemoteFile: Hashable {
        let repo: String
        let path: String
        let size: Int64
        let sha256: String?
        /// Where it lives under models/ when that differs from its path in the repo (Qwen 4's files sit in models/Qwen 4/).
        var localPath: String? = nil
        /// A pinned repo revision (commit), else main.
        var revision = "main"
        var local: String { localPath ?? path }
        var url: URL {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            return URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(encoded)")!
        }
    }

    /// A file a model needs besides its weights. `linkAs`: the name llama.cpp looks for (a split model's next file),
    /// made as a symbolic link to the file, which keeps its published name.
    struct ExtraFile: Hashable {
        let label: String
        let file: RemoteFile
        var linkAs: String? = nil
    }


    // Pinned engine builds. Hashes come from each project's release metadata.
    struct EngineBuild {
        let version: String
        let url: URL
        let sha256: String
        let folder: String
        /// Set for engines built locally (not a release download); the script, relative to the Asteral folder.
        var buildScript: String? = nil
        /// What a local build is, for Settings.
        var about: String = ""
    }

    /// The llama.cpp build for the chosen model.
    static var llama: EngineBuild { model.llamaBuild }

    /// llama.cpp b12720 (Inkling's DSpark draft, #32218) with the open pull request #32808 merged in (flash attention
    /// with Inkling's relative-position bias on Metal; it includes #32740), as merge commit 69acba1. Not in a release
    /// yet, so `scripts/build-llama-inkling.sh` builds it inside the Asteral folder. Used for Inkling only; switch to a
    /// release download once llama.cpp ships #32808.
    static let llamaInkling = EngineBuild(
        version: "b12720-pr32808",
        url: URL(string: "https://github.com/ggml-org/llama.cpp/pull/32808")!,
        sha256: "",
        folder: "llama-b12720-pr32808",
        buildScript: "scripts/build-llama-inkling.sh",
        about: "b12720 with pull request #32808: flash attention for Inkling, and its DSpark draft")

    /// llama.cpp commit 4066b9d (2026-12-05, after Qwen4 support #33626) with internet-projects/looped-qwen4's
    /// qwen4exp-loop.patch (MIT, pinned by SHA-256 in the script) for `--loop-file`. Built from source by
    /// `scripts/build-llama-qwen4.sh`; used for Qwen 4 and Looped Qwen 4 (without `--loop-file` it is plain llama.cpp).
    /// llama.cpp commit b4db4eb (2026-12-18), the merge of #35153 (Muse Glimmer 1.5 vision and video). Plain llama.cpp,
    /// built from source by `scripts/build-llama-glimmer.sh`; used for Muse Glimmer 1.5.
    static let llamaGlimmer = EngineBuild(
        version: "b4db4eb",
        url: URL(string: "https://github.com/ggml-org/llama.cpp/pull/35153")!,
        sha256: "",
        folder: "llama-b4db4eb",
        buildScript: "scripts/build-llama-glimmer.sh",
        about: "llama.cpp b4db4eb with Muse Glimmer 1.5 vision and video (#35153)")

    static let llamaQwen4 = EngineBuild(
        version: "4066b9d-loop5",
        url: URL(string: "https://github.com/internet-projects/looped-qwen4")!,
        sha256: "",
        folder: "llama-4066b9d-loop",
        buildScript: "scripts/build-llama-qwen4.sh",
        about: "llama.cpp 4066b9d with Qwen 4 support and the looped-qwen4 patch")

    /// Speculative decoding with the model's draft on llama.cpp (Settings → Engine; on by default).
    nonisolated(unsafe) static var draftEnabled = true
    /// The draft in use, if the model has one and it's turned on.
    /// Use a model's `m4Copies`: on when the GPU is an M3's or M4's and Settings allows it.
    nonisolated(unsafe) static var m4Layout = false
    static var activeLlamaDraft: RemoteFile? { draftEnabled ? model.llamaDraft : nil }
}

/// The engine that serves the text model: llama.cpp, built from source for each model, or Splash (incoai/splash,
/// Apache-2.0) for Muse Glimmer 1.5 and Qwen4-35B-A3B (whose experts and n-gram table it streams from the SSD).
enum EngineKind: String, CaseIterable, Codable, Identifiable {
    case llama, splash
    var id: String { rawValue }
    var title: String { self == .splash ? "Splash" : "llama.cpp" }
}

/// The engine the user picks (Settings → Engine, or the menu on the Overview card).
enum EngineChoice: String, CaseIterable, Codable, Identifiable {
    case auto, splash, llama
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .splash: return "Splash"
        case .llama: return "llama.cpp"
        }
    }
    /// The engine this choice runs for a model. Auto picks Splash only when it is already installed, so it never
    /// starts a from-source build on its own; choosing Splash explicitly builds it if needed.
    func resolve(for model: ModelSpec, splashInstalled: Bool = SplashEngine.binary() != nil) -> EngineKind {
        guard model.splashSupported else { return .llama }
        switch self {
        case .splash: return .splash
        case .llama: return .llama
        case .auto: return splashInstalled ? .splash : .llama
        }
    }
}

/// Splash (Settings → Engine): 1.9.1 with Asteral's kernel for M3 and M4 GPUs, built by `scripts/build-splash.sh` into
/// data/engines/splash-1.9.1-asteral from the official release, whose Python and Metal kernels it keeps. A Splash from
/// Homebrew isn't used: it can be another version, and it doesn't have the Python that prepares Muse Glimmer.
enum SplashEngine {
    static let version = "1.9.1"
    static let folder = "splash-\(version)-asteral"
    static let buildScript = "scripts/build-splash.sh"

    /// Writes a model's Splash copy (`SplashModel.converted`) from its verified download, with Splash's own Python.
    static func convert(_ model: ModelSpec, m4: SplashModel.M4Copy? = nil) async throws {
        guard let c = m4?.file ?? model.splash?.converted else { return }
        let out = Paths.modelFile(c)
        if (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int64) == c.size { return }
        func fail(_ why: String) -> NSError {
            NSError(domain: "Asteral", code: 8, userInfo: [NSLocalizedDescriptionKey: "Couldn't prepare \(model.displayName) for Splash: \(why)"])
        }
        let python = Paths.engines.appendingPathComponent(folder).appendingPathComponent("python/bin/python3")
        guard FileManager.default.isExecutableFile(atPath: python.path) else { throw fail("Splash \(version) isn't in data/engines.") }
        let local = Paths.root.appendingPathComponent("scripts/engine-tools/gguf-embedding-q8.py")
        guard let script = FileManager.default.fileExists(atPath: local.path) ? local
                : Bundle.main.url(forResource: "gguf-embedding-q8", withExtension: "py") else { throw fail("its converter is missing.") }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-I", script.path] + (m4.map { ["--m4", "\($0.tensorBytes)"] } ?? []) + [Paths.modelFile(model.target).path, out.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        do { while p.isRunning { try await Task.sleep(nanoseconds: 200_000_000) } } catch { p.terminate(); throw error }
        let size = try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int64
        guard p.terminationStatus == 0, size == c.size else { throw fail("the converter stopped (exit \(p.terminationStatus)); is there 15 GB free on the drive?") }
    }

    /// The splash executable, when Asteral's own copy is complete (nil: it still has to be installed).
    static func binary(in engines: URL = Paths.engines) -> URL? {
        let dir = engines.appendingPathComponent(folder)
        let parts = ["splash", "engine/splash", "python/bin/python3"].map { dir.appendingPathComponent($0) }
        return parts.allSatisfy { FileManager.default.isExecutableFile(atPath: $0.path) } ? parts[0] : nil
    }
}
