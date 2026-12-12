import AsteralBrand
import Foundation

/// The text models Asteral can serve. Only one runs at a time; every client still calls it `asteral`.
enum ModelChoice: String, CaseIterable, Codable, Identifiable {
    case inkling, qwen4, qwen4loop
    var id: String { rawValue }
    /// Settings saved before Qwen3.8-27B was removed (December 12, 2026) said "qwen"; they open on Qwen 4.
    static func saved(_ raw: String?) -> ModelChoice { raw.flatMap(ModelChoice.init(rawValue:)) ?? .qwen4 }
    var spec: ModelSpec {
        switch self {
        case .inkling: return Catalog.inkling
        case .qwen4: return Catalog.qwen4
        case .qwen4loop: return Catalog.qwen4Loop
        }
    }
}

/// Everything model-specific: files, architecture facts for the memory plan, and how llama.cpp runs it.
struct ModelSpec {
    let choice: ModelChoice
    let displayName: String
    let variant: String
    let repo: String
    let target: Catalog.RemoteFile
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
    /// More files llama.cpp needs next to the model (Qwen 4's n-gram table, the loop file), each verified by SHA-256.
    var llamaFiles: [Catalog.ExtraFile] = []
    /// A looped (recurrent-depth) adapter for llama.cpp's `--loop-file` and the passes it runs; nil = plain model.
    var llamaLoop: Catalog.RemoteFile? = nil
    var loopPasses: Int = 1
    /// Layers with MoE experts that can be streamed from the SSD when the model doesn't fit (llama.cpp `--n-cpu-moe`
    /// counts from layer 0); 0 = a dense model, no streaming.
    var moeLayers = 0

    /// The thinking ceiling for a level on this model (nil = no limit).
    func thinkingBudget(_ level: Effort) -> Int? { level == .xhigh ? xhighThinkingBudget : level.thinkingBudget }

    func templateEffort(_ level: String) -> String { effortMap[level] ?? level }
    /// The Asteral level for a template value (for the X-Asteral-Effort header).
    func asteralEffort(_ template: String) -> String { effortMap.first { $0.value == template }?.key ?? template }

    /// Bytes of KV cache per token for the full-attention layers at `bytesPerElement`.
    func kvBytesPerToken(bytesPerElement: Double) -> Double {
        Double(attentionLayers * 2 * kvHeads * headDim) * bytesPerElement
    }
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
        moeLayers: 24)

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
        moeLayers: 40)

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
        m.moeLayers = qwen4.moeLayers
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
    static var activeLlamaDraft: RemoteFile? { draftEnabled ? model.llamaDraft : nil }
}

/// The engine that serves the text model. Splash (DFlash2 kernels for Qwen3.8 only) went with that model on
/// December 12, 2026; llama.cpp, built from source for each model, is the one engine. Kept as an enum because the KV
/// folders, the gateway's link and the measurements are keyed by it.
enum EngineKind: String, CaseIterable, Codable, Identifiable {
    case llama
    var id: String { rawValue }
    var title: String { "llama.cpp" }
}
