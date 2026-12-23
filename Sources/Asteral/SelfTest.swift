import AsteralBrand
import Foundation

/// `Asteral --self-test` checks the gateway's pure logic without a UI or an engine
/// (the Command Line Tools ship no XCTest).
enum SelfTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ what: String, line: Int = #line) {
        print(ok ? "  ✓ \(what)" : "  ✗ \(what) (line \(line))")
        if !ok { failures += 1 }
    }

    /// Runs async gateway code from the synchronous test.
    static func blocking<T>(_ work: @escaping @Sendable () async -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached { box.value = await work(); done.signal() }
        done.wait()
        return box.value!
    }
    final class Box<T>: @unchecked Sendable { var value: T? }

    static func run() -> Int32 {
        let previousM4Layout = Catalog.m4Layout
        Catalog.m4Layout = false
        defer { Catalog.m4Layout = previousM4Layout }
        print("Asteral self-test")
        do {
            // Containment: every folder macOS frameworks write to points inside the Asteral folder.
            let root = Paths.root.resolvingSymlinksInPath().path
            let fm = FileManager.default
            // (macOS's temp folder can't be redirected; what lands there is removed when the app exits.)
            let dirs = [ProcessInfo.processInfo.environment["TMPDIR"] ?? "", NSHomeDirectory(), fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].path,
                        fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].path]
            check(Containment.isContained && dirs.allSatisfy { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.hasPrefix(root) },
                  "containment: temp, home, caches and preferences resolve inside the Asteral folder")
        }
        do {
            // The gateway: requests that used to crash it, and web pages that may not use it.
            func bad(_ s: String) -> Bool { do { _ = try ConnectionSession.dechunk(Data(s.utf8)); return false } catch { return true } }
            let ok = (try? ConnectionSession.dechunk(Data("3\r\nabc\r\n0\r\n\r\n".utf8))) ?? nil
            check(ok.map { String(decoding: $0.0, as: UTF8.self) } == "abc" && bad("-5\r\nabc\r\n") && bad("7fffffffffffffff\r\nabc\r\n") && bad("xyz\r\nabc\r\n"),
                  "gateway: a wrong chunk size is an error, not a crash")
            check(Gateway.allowsOrigin(nil, apiKey: nil) && Gateway.allowsOrigin("http://localhost:3000", apiKey: nil) && Gateway.allowsOrigin("http://127.0.0.1:5173", apiKey: nil)
                  && !Gateway.allowsOrigin("https://example.com", apiKey: nil) && !Gateway.allowsOrigin("null", apiKey: nil)
                  && !Gateway.allowsOrigin("http://localhost.example.com", apiKey: nil) && Gateway.allowsOrigin("https://example.com", apiKey: "key"),
                  "gateway: without an API key, only local pages can use the model")
            check(!EngineController.isEngine(getpid()) && !EngineController.isEngine(-1), "engine: only a process from Asteral's engines folder is ever stopped as a leftover")
        }
        do {
            // A letter cut in half by the network arrives whole, in text and in tool arguments.
            let g = ToolGuard(proto: .chat, catalog: [:], streaming: true)
            let event = Data("data: {\"choices\":[{\"delta\":{\"content\":\"päivää 🙂\"}}]}\n\n".utf8)
            var out = Data()
            for b in event { out += g.feed(Data([b])) }
            check(out + g.flush() == event, "gateway: streamed text keeps letters that arrive in pieces")
        }
        do {
            // Lean context: cleaning keeps file content exact and is stable.
            let log = "\u{1B}[32mPASS\u{1B}[0m test\nDownloading 10%\rDownloading 55%\rDownloading 100%\n" + String(repeating: "retrying...\n", count: 9) + "done"
            let fewRepeats = "same\nsame\nsame\nsame\nsame\nsame\nsame"
            check(LeanContext.clean(fewRepeats) == fewRepeats, "lean: fewer than 8 identical lines stay as they are")
            let cleaned = LeanContext.clean(log)
            check(!cleaned.contains("\u{1B}") && cleaned.contains("PASS test"), "lean: colour codes removed")
            check(cleaned.contains("Downloading 100%") && !cleaned.contains("Downloading 55%"), "lean: progress redraws keep the last state")
            check(cleaned.components(separatedBy: "retrying...").count == 2 && cleaned.contains("repeats 8 more times"), "lean: repeated log lines collapse")
            let code = "func a() {   \n\n\n\n    return 1  \n}\n" + String(repeating: "\n", count: 8)
            check(LeanContext.clean(code) == code, "lean: code with trailing spaces and blank lines is untouched (edits stay exact)")
            check(LeanContext.clean(cleaned) == cleaned, "lean: cleaning is idempotent")
            check(LeanContext.clean(String(repeating: "x", count: 5000)).count < 1700, "lean: minified mega-lines are shortened")

            // Pruning: old tool outputs and images go in blocks; the newest stay; the prefix is stable between blocks.
            func convo(_ tools: Int) -> [String: Any] {
                var m: [[String: Any]] = [["role": "system", "content": "sys"],
                                           ["role": "user", "content": [["type": "text", "text": "look"], ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAAA"]]]]]
                for i in 0..<tools {
                    m.append(["role": "assistant", "content": "", "tool_calls": [["id": "\(i)", "type": "function", "function": ["name": "read_file", "arguments": "{}"]]]])
                    m.append(["role": "tool", "tool_call_id": "\(i)", "content": "file \(i)\n" + (0..<120).map { "let x\($0) = \(i)" }.joined(separator: "\n")])
                }
                return ["messages": m]
            }
            let policy = LeanPolicy()
            let small = LeanContext.apply(.chat, body: convo(30), context: 1_000_000, policy: policy)
            check(small.pruned == 0, "lean: nothing is pruned below half the window")
            let r30 = LeanContext.apply(.chat, body: convo(30), context: 20_000, policy: policy)
            let tools30 = (r30.body["messages"] as! [[String: Any]]).filter { $0["role"] as? String == "tool" }.map { $0["content"] as! String }
            check(r30.pruned == 16 && tools30.prefix(16).allSatisfy { $0.hasPrefix("[Earlier tool output removed") } && !tools30[16].hasPrefix("[Earlier"),
                  "lean: 30 outputs → oldest 16 pruned in blocks of 8, newest 14 kept (\(r30.pruned))")
            let first = (r30.body["messages"] as! [[String: Any]])[1]["content"] as! [[String: Any]]
            check(first.contains { ($0["text"] as? String)?.contains("earlier image removed") == true } && !first.contains { $0["type"] as? String == "image_url" },
                  "lean: old screenshots are replaced by a note")
            let r33 = LeanContext.apply(.chat, body: convo(31), context: 20_000, policy: policy)
            let m30 = r30.body["messages"] as! [[String: Any]], m33 = r33.body["messages"] as! [[String: Any]]
            check(NSDictionary(dictionary: ["m": Array(m30.prefix(m30.count))]).isEqual(to: ["m": Array(m33.prefix(m30.count))]),
                  "lean: another tool call within the block leaves the earlier prompt byte-identical (prefix cache keeps hitting)")
            check(LeanContext.apply(.chat, body: convo(38), context: 20_000, policy: policy).pruned == 24, "lean: the next block is pruned only after 8 more outputs")
            check(r30.savedChars > 20_000, "lean: pruning saves most of the old output (\(r30.savedChars) chars)")
            let sys = (r30.body["messages"] as! [[String: Any]])[0]["content"] as! String
            check(sys.hasPrefix("sys") && sys.contains("Token economy:"), "lean: economy note appended to the system prompt")
            let twice = LeanContext.apply(.chat, body: r30.body, context: 20_000, policy: policy)
            check(((twice.body["messages"] as! [[String: Any]])[0]["content"] as! String).components(separatedBy: "Token economy:").count == 2, "lean: the note is added once")
            let anth: [String: Any] = ["system": "be good", "messages": [["role": "user", "content": [["type": "tool_result", "tool_use_id": "t", "content": "\u{1B}[1mbold\u{1B}[0m"]]]]]
            let ar = LeanContext.apply(.messages, body: anth, context: 100_000, policy: policy)
            let block = ((ar.body["messages"] as! [[String: Any]])[0]["content"] as! [[String: Any]])[0]
            check(block["content"] as? String == "bold" && (ar.body["system"] as? String)?.contains("Token economy:") == true, "lean: Anthropic tool results and system prompt")
            let resp: [String: Any] = ["input": [["type": "function_call_output", "call_id": "c", "output": "a\rb"]]]
            let rr = LeanContext.apply(.responses, body: resp, context: 100_000, policy: policy)
            check(((rr.body["input"] as! [[String: Any]])[0]["output"] as? String) == "b" && (rr.body["instructions"] as? String)?.contains("Token economy:") == true,
                  "lean: Responses tool outputs and instructions")
            let off = LeanContext.apply(.chat, body: convo(30), context: 20_000, policy: LeanPolicy(enabled: false, concise: false))
            check(off.pruned == 0 && off.savedChars == 0, "lean: off means untouched")

            // System prompt: quality guidance and the user's instructions, once each, in every protocol.
            var chatBody: [String: Any] = ["messages": [["role": "system", "content": "You are a helper."], ["role": "user", "content": "hi"]]]
            LeanContext.applyInstructions(&chatBody, .chat, quality: true, custom: "Answer in French.")
            LeanContext.applyInstructions(&chatBody, .chat, quality: true, custom: "Answer in French.")
            let sysText = ((chatBody["messages"] as! [[String: Any]])[0]["content"] as! String)
            check(sysText.hasPrefix("You are a helper.") && sysText.components(separatedBy: "Quality bar:").count == 2
                  && sysText.components(separatedBy: "Answer in French.").count == 2, "prompt: quality note and user instructions added once, after the harness's prompt")
            var bare: [String: Any] = ["messages": [["role": "user", "content": "hi"]]]
            LeanContext.applyInstructions(&bare, .chat, quality: false, custom: "")
            check((bare["messages"] as! [[String: Any]]).count == 1, "prompt: off means untouched")
            var anthBody: [String: Any] = ["messages": [["role": "user", "content": "hi"]]]
            LeanContext.applyInstructions(&anthBody, .messages, quality: true, custom: "")
            check((anthBody["system"] as? String)?.hasPrefix("Quality bar:") == true, "prompt: Anthropic requests get a system prompt")

            // Image engine.
            check(ImageEngine.clamp(width: 1664, height: 928) == (1664, 928), "images: 16:9 size kept")
            check(ImageEngine.clamp(width: 1000, height: 1000) == (992, 992), "images: sizes round to multiples of 32")
            let big = ImageEngine.clamp(width: 2752, height: 2752)
            check(big.0 * big.1 <= 2_400_000 && big.0 % 32 == 0, "images: very large requests are capped (\(big.0)×\(big.1))")
            let args = ImageEngine.arguments(ImageEngine.Job(prompt: "a boat", width: 1664, height: 928, seed: 7), output: URL(fileURLWithPath: "/x.png"))
            check(args.contains("--sigmas") && args.contains(ImageCatalog.sigmas) && args.contains("--llm") && args.contains("8") && !args.contains("--vae-tiling"),
                  "images: Turbo's 8-step schedule and Qwen3-VL encoder")
            check(ImageEngine.arguments(ImageEngine.Job(prompt: "p", width: 1536, height: 1536, seed: 1), output: URL(fileURLWithPath: "/x.png")).contains("--vae-tiling"),
                  "images: big images decode in tiles")
            check(ImageCatalog.totalBytes > 9_900_000_000 && ImageCatalog.totalBytes < 10_200_000_000, "images: about 10 GB to download")
        }
        do {
            let body: [String: Any] = ["messages": [
                ["role": "system", "content": "sys"],
                ["role": "user", "content": "a"],
                ["role": "assistant", "content": "", "tool_calls": [["id": "1", "function": ["name": "ls", "arguments": "{}"]]]],
                ["role": "tool", "tool_call_id": "1", "content": "out"],
                ["role": "assistant", "content": "done"],
                ["role": "user", "content": "b"],
            ]]
            let c = Conversation(.chat, body: body)!
            check(c.head.count == 1 && c.items.count == 5, "chat: system prompt kept as head")
            check(c.safeCut(near: 2, lowerBound: 1) == 3, "chat: cut never starts at a tool result")
            let msgs = c.rebuilt(summary: "S", from: 3)["messages"] as! [[String: Any]]
            check(msgs.count == 4 && msgs[0]["role"] as? String == "system", "chat: rebuilt keeps system first")
            check((msgs[1]["content"] as? String)?.contains("S") == true && msgs[2]["content"] as? String == "done",
                  "chat: summary inserted before kept turns")
        }
        do {
            let body: [String: Any] = ["messages": [
                ["role": "user", "content": "first"],
                ["role": "assistant", "content": [["type": "text", "text": "ok"]]],
                ["role": "user", "content": [["type": "tool_result", "tool_use_id": "x", "content": "r"]]],
                ["role": "assistant", "content": "ok2"],
                ["role": "user", "content": "next"],
            ]]
            let c = Conversation(.messages, body: body)!
            check(!c.isSafeStart(c.items[2]), "messages: tool_result turn is not a safe start")
            let msgs = c.rebuilt(summary: "SUM", from: 4)["messages"] as! [[String: Any]]
            let blocks = msgs.first?["content"] as? [[String: Any]] ?? []
            check(msgs.count == 1 && blocks.count == 2 && blocks[1]["text"] as? String == "next",
                  "messages: summary merged into the next user turn (roles keep alternating)")
            let tailAssistant = c.rebuilt(summary: "SUM", from: 3)["messages"] as! [[String: Any]]
            check(tailAssistant.first?["role"] as? String == "user" && tailAssistant.count == 3,
                  "messages: summary becomes a user turn before an assistant turn")
        }
        do {
            let a: [String: Any] = ["messages": [["role": "user", "content": [["type": "text", "text": "hi"]]]]]
            let b: [String: Any] = ["messages": [["role": "user", "content": [["type": "text", "text": "hi",
                                                                               "cache_control": ["type": "ephemeral"]]]]]]
            check(Compactor.chain(Conversation(.messages, body: a)!) == Compactor.chain(Conversation(.messages, body: b)!),
                  "fingerprints ignore cache_control markers")
        }
        do {
            let body: [String: Any] = ["input": [
                ["type": "message", "role": "developer", "content": "rules"],
                ["type": "message", "role": "user", "content": [["type": "input_text", "text": "go"]]],
                ["type": "function_call", "name": "shell", "arguments": "{}", "call_id": "c1"],
                ["type": "function_call_output", "call_id": "c1", "output": "ok"],
            ]]
            let c = Conversation(.responses, body: body)!
            check(c.head.count == 1 && !c.isSafeStart(c.items[2]), "responses: developer head, outputs not safe starts")
            check(Conversation(.responses, body: ["input": [], "previous_response_id": "r"]) == nil,
                  "responses: server-side state is never compacted")
        }
        do {
            let big = String(repeating: "A", count: 300_000)
            let body: [String: Any] = ["messages": [["role": "user", "content": [["type": "text", "text": "hi"],
                ["type": "image_url", "image_url": ["url": "data:image/png;base64," + big]]]]]]
            let n = Compactor.estimate(body)
            check(n > 1_400 && n < 2_000, "compaction: an inline image counts as ~1.5K tokens, not its base64 length (\(n))")
        }
        do {
            let m = StreamMeter(path: "/v1/chat/completions")
            m.consume(Data(#"data: {"timings":{"prompt_n":10,"predicted_per_second":61.5,"prompt_per_second":400.2}}"#.utf8))
            check(m.metrics?.decodeRate == 61.5 && m.metrics?.prefillRate == 400.2, "stream meter reads timings")
        }
        do {
            let gib = MemoryPlanner.gib
            Catalog.model = Catalog.qwen4
            let p = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            check(p.fits, String(format: "qwen4: 132K fits a 19 GB ceiling (%.2f GB)", p.usedBytes / gib))
            print(String(format: "    KV per token: %.1f KiB · 132K KV: %.2f GB · max at 19 GB: %@",
                         MemoryPlanner.kvBytesPerToken(.llama) / 1024,
                         MemoryPlanner.kvBytesPerToken(.llama) * 135_168 / gib, MemoryPlanner.formatTokens(p.maxContext)))
            check(ModelChoice.saved("qwen") == .qwen4 && ModelChoice.saved(nil) == .qwen4 && ModelChoice.saved("inkling") == .inkling
                  && !ModelChoice.allCases.map(\.rawValue).contains("qwen"),
                  "models: Qwen3.8 is gone; settings that still name it open on Qwen 4")
        }
        do {
            // Free memory: the engine doesn't start when it would take memory other apps hold (the Mac froze once).
            let gib = MemoryPlanner.gib
            let p = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            let mac24 = 24 * gib
            // The report that started this: 17 GB needed, 18.6 GB available on a 24 GB Mac → it must start.
            let seventeen = MemoryPlan(engine: .llama, contextTokens: 135_168, budgetBytes: 19 * gib,
                                   slices: [.init(id: "weights", label: "Weights", bytes: 17 * gib)])
            check(MemoryPlanner.fitsFreeMemory(seventeen, availableBytes: 18.6 * gib, totalBytes: mac24),
                  "free memory: 17 GB fits in 18.6 GB available on a 24 GB Mac (macOS's 4 GB is counted once, not on top of available)")
            check(MemoryPlanner.freeMemoryShortfall(seventeen, availableBytes: 17.5 * gib, totalBytes: mac24) == .notAvailableNow,
                  "free memory: refuses when less than the engine plus 1 GB of headroom is available")
            let huge = MemoryPlan(engine: .llama, contextTokens: 135_168, budgetBytes: 30 * gib,
                                  slices: [.init(id: "weights", label: "Weights", bytes: 20.5 * gib)])
            check(MemoryPlanner.freeMemoryShortfall(huge, availableBytes: 23 * gib, totalBytes: mac24) == .exceedsMac,
                  "free memory: refuses an engine that would leave macOS under 4 GB of the Mac, however much is free")
            check(MemoryPlanner.fitsFreeMemory(p, availableBytes: p.usedBytes + 1.1 * gib, totalBytes: mac24 * 2),
                  "free memory: the engine plus 1 GB of headroom is enough")
            let now = MemoryPlanner.freeMemoryPlan(p, availableBytes: p.usedBytes + 0.5 * gib, vision: false, totalBytes: mac24 * 2)
            check(now.maxContext > 0 && now.maxContext < 135_168, "free memory: names a smaller context that fits now (\(MemoryPlanner.formatTokens(now.maxContext)))")
            // Memory-mapped weights (Qwen 4's 20 GB n-gram table) are file-backed: shown, never counted as RAM.
            let mapped = EngineMeasure.plan(
                EngineMeasure.Result(ok: true, n_ctx: 65_536, n_ubatch: 512,
                                     target: .init(device: .init(model: 14.0e9, context: 0.9e9, compute: 0.36e9),
                                                   host: .init(model: 22.8e9, context: 0, compute: 0.08e9))),
                context: 65_536, budgetBytes: 19 * gib, ubatch: 512, smallestUbatch: 128)
            check(abs(mapped.hostBytes - 0.08e9) < 1 && abs(mapped.mappedBytes - 22.8e9) < 1
                  && MemoryPlanner.fitsFreeMemory(mapped, availableBytes: 18.6 * gib, totalBytes: mac24),
                  "free memory: mapped host weights don't count (Qwen 4 at 64K fits 18.6 GB available)")
            // Planning counts on every other app being closed: only the ceiling, macOS's 4 GB and the GPU limit bound it.
            check(MemoryPlanner.plannedAvailableBytes == MemoryPlanner.totalRAMBytes
                  && MemoryPlanner.fitsFreeMemory(seventeen, availableBytes: mac24, totalBytes: mac24)
                  && MemoryPlanner.roomNow(availableBytes: mac24, totalBytes: mac24) == 20 * gib,
                  "memory plan: the whole Mac counts, not what's free now; a 24 GB Mac has 20 GB beside macOS")
            check((Hardware.availableMemoryBytes() ?? 0) > 0, "free memory: macOS reports available memory")
        }
        do {
            // Inkling 2 Mini (ISTA-DASLab GSQ-RCO IQ3_S): a second model, fully in memory; Qwen's plan and flags stay as they were.
            let gib = MemoryPlanner.gib
            let saved = Catalog.model
            defer { Catalog.model = saved }
            Catalog.model = Catalog.inkling
            let i19 = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            check(i19.fits && i19.ubatch == 512 && !i19.slices.contains { $0.id == "experts" },
                  String(format: "inkling: 132K fits 19 GB fully in memory with flash attention and a 512-token batch (%.2f GB)", i19.usedBytes / gib))
            for budget in [16.0, 17.3, 18.0, 18.7, 19.0] {
                for vision in [false, true] {
                    let p = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: budget * gib, vision: vision)
                    print(String(format: "    inkling @%.1f GB%@: %.2f GB · batch %d · fits %@ · max %@", budget, vision ? " +vision" : "",
                                 p.usedBytes / gib, p.ubatch ?? 0, p.fits ? "yes" : "no", MemoryPlanner.formatTokens(p.maxContext)))
                }
            }
            let small = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 14 * gib, vision: true)
            check(!small.fits && small.ubatch == 512 && small.maxContext > 0 && small.maxContext < 135_168,
                  "inkling: when 132K can't fit even at the smallest batch, the plan says so and names the largest context (\(MemoryPlanner.formatTokens(small.maxContext))) for the user to pick")
            let opts = EngineController.LaunchOptions(kind: .llama, port: 1, context: 135_168, memoryCeilingGB: 19,
                                                      effort: .medium, vision: false, keepWarm: true, ubatch: i19.ubatch)
            let line = EngineController.llamaArguments(opts).joined(separator: " ")
            check(line.contains("-fa on -ctk q8_0 -ctv q8_0") && line.contains("-ub 512") && line.contains("--cache-ram 0")
                  && line.contains("--top-k 0") && line.contains("-c 135168") && line.contains(#""reasoning_effort":"medium""#)
                  && !line.contains("override-tensor") && !line.contains("moe-cache") && !line.contains("cpu-moe") && !line.contains("mlock"),
                  "inkling: everything on the GPU (no streaming flags), flash attention, q8_0 KV, 512 batch, no RAM prompt cache, 132K")
            // DSpark draft (on by default): its file, on the GPU, with q8_0 KV; counted in the plan; gone when turned off.
            check(line.contains("-md ") && line.contains("dspark-Inkling-2-Mini-Q8_0.gguf -ngld 99 -ctkd q8_0 -ctvd q8_0")
                  && i19.slices.contains { $0.id == "draft" && abs($0.bytes / gib - 0.92) < 0.05 } && Catalog.llama.folder == "llama-b12720-pr32808",
                  "inkling: the DSpark draft runs beside the model (b12720 + #32808) and its 0.9 GB is in the plan")
            Catalog.draftEnabled = false
            let noDraft = EngineController.llamaArguments(opts).joined(separator: " ")
            let planNoDraft = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            Catalog.draftEnabled = true
            check(!noDraft.contains("-md ") && !planNoDraft.slices.contains { $0.id == "draft" }, "inkling: with the draft turned off, no -md and no draft in the plan")
            // Expert streaming: --n-cpu-moe only when the plan streams layers; never for a dense model.
            var streamed = EngineController.LaunchOptions(
                kind: .llama, port: 1, context: 135_168, memoryCeilingGB: 19, effort: .medium, vision: false, keepWarm: true, ubatch: 512)
            let unstreamed = EngineController.llamaArguments(streamed).joined(separator: " ")
            streamed.streamedLayers = 6
            check(!unstreamed.contains("--n-cpu-moe") && EngineController.llamaArguments(streamed).joined(separator: " ").hasSuffix("-ub 512 --n-cpu-moe 6")
                  && Catalog.inkling.streamLayers == 24 && Catalog.qwen4.streamLayers == 40 && Catalog.qwen4Loop.streamLayers == 40,
                  "streaming: --n-cpu-moe N only when layers stream (Inkling 24 MoE layers, Qwen 4 40)")
            // Qwen4-35B-A3B and Looped Qwen 4: their own llama.cpp build, the n-gram table as the split's second file,
            // the loop file and passes only for the looped one, and formula plans that match the measurer.
            Catalog.model = Catalog.qwen4
            let q4 = EngineController.llamaArguments(EngineController.LaunchOptions(
                kind: .llama, port: 1, context: 65_536, memoryCeilingGB: 19, effort: .medium, vision: false, keepWarm: true, ubatch: 512)).joined(separator: " ")
            check(q4.contains("Qwen 4/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf") && !q4.contains("--loop")
                  && q4.contains(#""reasoning_effort":"high""#) && q4.contains("--top-k 20") && Catalog.llama.folder == "llama-4066b9d-loop"
                  && Catalog.model.llamaFiles.first?.linkAs == "Qwen 4/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf",
                  "qwen4: its own build, model in models/Qwen 4, n-gram table linked as file 2 of 2, Medium → high")
            let q4p = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            check(abs(q4p.usedBytes / gib - 15.48) < 0.15, String(format: "qwen4: 132K plan %.2f GB matches the measured 15.48 GB", q4p.usedBytes / gib))
            // Splash for Qwen 4: the same first GGUF part, the budget, nvfp4 KV and the context in K; its plan streams.
            let sp = EngineController.splashArguments(EngineController.LaunchOptions(
                kind: .splash, port: 7, context: 135_168, memoryCeilingGB: 17.5, effort: .medium, vision: true, keepWarm: true)).joined(separator: " ")
            check(sp.hasPrefix("serve --model asteral/") && sp.contains("--model-dir ") && sp.contains("Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf")
                  && sp.contains("--max-memory 17920M") && sp.contains("--max-context 132K") && sp.contains("--kv-format nvfp4")
                  && sp.contains("--default-reasoning-effort high") && sp.contains("--mmproj ") && sp.contains("--port 7") && sp.contains("--idle-release off"),
                  "splash: local GGUF part 1, 17.5 GB budget, 132K, nvfp4 KV, Medium → high, vision projector")
            // A new Mac: Splash counts as installed only with Asteral's own complete copy, or its download is skipped.
            let newMac = Paths.temp.appendingPathComponent("engines-\(UUID().uuidString)", isDirectory: true)
            func put(_ part: String) {
                let u = newMac.appendingPathComponent(SplashEngine.folder).appendingPathComponent(part)
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: u.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
            }
            let nothing = SplashEngine.binary(in: newMac) == nil
            put("splash"); put("engine/splash")
            let noPython = SplashEngine.binary(in: newMac) == nil
            put("python/bin/python3")
            check(nothing && noPython && SplashEngine.binary(in: newMac) != nil, "splash: a new Mac installs Asteral's own copy; Homebrew's or a partial one doesn't count")
            try? FileManager.default.removeItem(at: newMac)
            check(EngineChoice.auto.resolve(for: Catalog.qwen4, splashInstalled: false) == .llama
                  && EngineChoice.auto.resolve(for: Catalog.qwen4, splashInstalled: true) == .splash
                  && EngineChoice.splash.resolve(for: Catalog.qwen4, splashInstalled: false) == .splash
                  && EngineChoice.llama.resolve(for: Catalog.qwen4, splashInstalled: true) == .llama
                  && EngineChoice.auto.resolve(for: Catalog.glimmer, splashInstalled: true) == .splash
                  && EngineChoice.splash.resolve(for: Catalog.inkling, splashInstalled: true) == .splash
                  && EngineChoice.splash.resolve(for: Catalog.qwen4Loop, splashInstalled: true) == .llama,
                  "engine picker: Auto uses Splash only when installed; Splash/llama.cpp pin; other models stay on llama.cpp")
            let spp = MemoryPlanner.plan(engine: .splash, context: 135_168, budgetBytes: 17.5 * gib, vision: true)
            check(spp.fits && spp.streamedBytes > 10 * gib && Catalog.qwen4.splashSupported && Catalog.glimmer.splashSupported
                  && Catalog.inkling.splashSupported && !Catalog.qwen4Loop.splashSupported && KVStore.key(.splash).hasPrefix("splash-1.9.1-"),
                  String(format: "splash: 132K + vision fits 17.5 GB (floors %.2f GB, %.1f GB streams from the SSD); every model but the looped Qwen 4", spp.usedBytes / gib, spp.streamedBytes / gib))
            check(abs(MemoryPlanner.comfortableBytes(limit: 17.8 * gib) - 16.8 * gib) < 1e6 && MemoryPlanner.comfortableBytes(limit: 0) == 0,
                  "memory bar: the comfortable mark is 1 GB under the limit; the limit itself stays whole")
            // Inkling on Splash: its download as it is, its own DFlash2 draft; whole in memory at 132K with images on a 24 GB Mac.
            Catalog.model = Catalog.inkling
            let inkSplash = MemoryPlanner.plan(engine: .splash, context: 135_168, budgetBytes: 17.75 * gib, vision: true)
            let inkArgs = EngineController.splashArguments(EngineController.LaunchOptions(
                kind: .splash, port: 7, context: 65_536, memoryCeilingGB: 17.75, effort: .xhigh, vision: true, keepWarm: true)).joined(separator: " ")
            check(inkSplash.fits && inkSplash.streamedBytes == 0 && inkArgs.contains("Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf") && inkArgs.contains("--kv-format int8")
                  && inkArgs.contains("--default-reasoning-effort high") && inkArgs.contains("--draft-model ") && inkArgs.contains("Inkling-2-Mini-DFlash2")
                  && inkArgs.contains("--max-context 64K") && inkArgs.contains("mmproj-Inkling-2-Mini-BF16.gguf"),
                  "inkling on Splash: its own file and DFlash2 draft, 8-bit KV, all in memory at 132K with images in 17.8 GB")
            Catalog.model = Catalog.qwen4Loop
            let ql = EngineController.llamaArguments(EngineController.LaunchOptions(
                kind: .llama, port: 1, context: 65_536, memoryCeilingGB: 19, effort: .xhigh, vision: false, keepWarm: true, ubatch: 512)).joined(separator: " ")
            let qlp = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            check(ql.contains("--loop-file ") && ql.contains("looped-qwen4-loop.gguf --loop 3") && ql.contains(#""reasoning_effort":"xhigh""#)
                  && Catalog.model.llamaKVTag != Catalog.qwen4.llamaKVTag && abs(qlp.usedBytes / gib - 16.98) < 0.2,
                  String(format: "qwen4 loop: --loop-file, 3 passes, own KV cache folder, 132K plan %.2f GB vs measured 16.98 GB", qlp.usedBytes / gib))
            Catalog.model = Catalog.qwen4
            let g = Gateway(config: GatewayConfig(effort: .low, enforceEffort: true, capThinking: true,
                                                  compaction: .init(enabled: true, trigger: 0.85, keep: 0.3), apiKey: nil))
            var ink = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:1")!, modelID: "m", context: 1000, apiKey: nil)
            ink.model = .inkling
            var off: [String: Any] = ["chat_template_kwargs": ["enable_thinking": false]]
            g.applyEffort(.chat, &off, link: ink, config: g.config)
            check((off["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == "none" && off["reasoning_effort"] == nil,
                  "inkling: thinking-off requests get the template's lowest level (it ignores enable_thinking)")
            for (asteral, sent) in [(Effort.low, "low"), (.medium, "medium"), (.xhigh, "high")] {
                let cfg = GatewayConfig(effort: asteral, enforceEffort: true, capThinking: false,
                                        compaction: .init(enabled: true, trigger: 0.85, keep: 0.3), apiKey: nil)
                var body: [String: Any] = ["messages": [["role": "user", "content": "hi"]]]
                g.applyEffort(.chat, &body, link: ink, config: cfg)
                check((body["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == sent
                      && body["reasoning_effort"] as? String == sent && Gateway.chosenEffort(.chat, body, link: ink) == asteral.rawValue,
                      "inkling: Asteral \(asteral.title) reaches the template as \(sent), reported as \(asteral.rawValue)")
            }
            let qwenLink = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:1")!, modelID: "m", context: 1000, apiKey: nil)
            var qm: [String: Any] = ["messages": [["role": "user", "content": "hi"]]]
            g.applyEffort(.chat, &qm, link: qwenLink, config: GatewayConfig(effort: .medium, enforceEffort: true, capThinking: false,
                                                  compaction: .init(enabled: true, trigger: 0.85, keep: 0.3), apiKey: nil))
            var qo: [String: Any] = ["chat_template_kwargs": ["enable_thinking": false]]
            g.applyEffort(.chat, &qo, link: qwenLink, config: g.config)
            check(qm["reasoning_effort"] as? String == "high" && (qo["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == "off",
                  "qwen4: Medium reaches the template as high; thinking off as off")
            // Qwen 4's non-thinking sampling (model card) on thinking-off requests, without overriding the client's own.
            check(qo["temperature"] as? Double == 0.7 && qo["top_p"] as? Double == 0.8 && qo["top_k"] as? Int == 20
                  && qo["min_p"] as? Double == 0 && qo["presence_penalty"] as? Double == 1.5 && qm["temperature"] == nil,
                  "qwen4: thinking-off requests get temperature 0.7, top-p 0.8, top-k 20, min-p 0, presence penalty 1.5; thinking requests keep the server's 1.0/0.95/20")
            var qoMine: [String: Any] = ["temperature": 0.2, "chat_template_kwargs": ["enable_thinking": false]]
            g.applyEffort(.chat, &qoMine, link: qwenLink, config: g.config)
            var qoMsg: [String: Any] = ["thinking": ["type": "disabled"], "max_tokens": 100]
            g.applyEffort(.messages, &qoMsg, link: qwenLink, config: g.config)
            check(qoMine["temperature"] as? Double == 0.2 && qoMsg["temperature"] as? Double == 0.7 && qoMsg["top_k"] as? Int == 20
                  && (qoMsg["extra_params"] as? [String: Any])?["presence_penalty"] as? Double == 1.5 && qoMsg["presence_penalty"] == nil,
                  "qwen4: a client's own temperature stays; on Messages min-p and presence penalty go in extra_params")
            var inkOff: [String: Any] = ["chat_template_kwargs": ["enable_thinking": false]]
            g.applyEffort(.chat, &inkOff, link: ink, config: g.config)
            check(inkOff["temperature"] == nil, "inkling: no extra sampling on thinking-off requests")
            // Muse Glimmer 1.5: its own build, the card's sampling, the DFlash-2 drafter, dense FFN layers to the CPU
            // with --n-cpu-ffn (never --n-cpu-moe), a 132K plan that matches the measurer, and its effort levels.
            Catalog.model = Catalog.glimmer
            var go = EngineController.LaunchOptions(
                kind: .llama, port: 1, context: 135_168, memoryCeilingGB: 19, effort: .medium, vision: false, keepWarm: true, ubatch: 512)
            let gl = EngineController.llamaArguments(go).joined(separator: " ")
            go.streamedLayers = 8
            let gls = EngineController.llamaArguments(go).joined(separator: " ")
            go.streamedLayers = 0
            go.draft = false
            let gln = EngineController.llamaArguments(go).joined(separator: " ")
            let gp = MemoryPlanner.plan(engine: .llama, context: 135_168, budgetBytes: 19 * gib, vision: false)
            check(Catalog.llama.folder == "llama-b4db4eb" && gl.contains("Muse Glimmer 1.5/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS.gguf")
                  && gl.contains("--temp 1.0 --top-p 0.95 --top-k 64") && gl.contains("-fa on -ctk q8_0 -ctv q8_0")
                  && gl.contains("dflash-Muse-Glimmer-1.5-30B-Q4_K.gguf -ngld 99")
                  && gl.contains("--spec-draft-n-max 4 --spec-draft-sampling probabilistic") && !gln.contains("--spec-draft") && gl.contains(#""reasoning_effort":"high""#)
                  && !gl.contains("--n-cpu") && gls.hasSuffix("-ub 512 --n-cpu-ffn 8") && !gln.contains("-md ")
                  && Catalog.glimmer.streamLayers == 52 && Catalog.glimmer.streamsDenseFFN && !Catalog.glimmer.supportsAuto,
                  "glimmer: b4db4eb build, card sampling, DFlash-2 draft (off on request), --n-cpu-ffn N for its 52 dense layers, Medium → high")
            check(abs(gp.usedBytes / gib - 12.74) < 0.15 && abs(MemoryPlanner.kvBytesPerToken(.llama) - 7072) < 1,
                  String(format: "glimmer: 132K plan %.2f GB matches the measured 12.74 GB (KV 7,072 bytes per token)", gp.usedBytes / gib))
            // Splash for Glimmer: the copy with the Q8_0 embedding, 8-bit KV and Meta's INT4 draft, whatever the draft
            // switch says; text fits 15 GB and vision needs more.
            Catalog.draftEnabled = false
            let gs = EngineController.splashArguments(EngineController.LaunchOptions(
                kind: .splash, port: 7, context: 135_168, memoryCeilingGB: 15, effort: .xhigh, vision: false, keepWarm: true)).joined(separator: " ")
            Catalog.draftEnabled = true
            let g15 = 15 * gib
            let gst = MemoryPlanner.plan(engine: .splash, context: 135_168, budgetBytes: g15, vision: false)
            let gsv = MemoryPlanner.plan(engine: .splash, context: 135_168, budgetBytes: g15, vision: true)
            check(gs.contains("IQ3_XXS-embd-Q8_0.gguf") && gs.contains("--kv-format int8") && gs.contains("--max-memory 15360M")
                  && gs.contains("--draft-model ") && gs.contains("Muse-Glimmer-1.5-30B-INT4-assistant") && !gs.contains("--mmproj"),
                  "glimmer on Splash: Q8_0-embedding copy, 8-bit KV, 15 GB budget, always the INT4 draft")
            check(gst.fits && !gsv.fits && gsv.withBudget(18 * gib).fits && gst.streamedBytes == 0
                  && abs(Double(gst.maxContext) - 159_633) < 4_096,
                  String(format: "glimmer on Splash: 132K is %.2f GB and fits 15 GB (up to %@; Splash's own plan says 159,633 tokens); vision (%.2f GB) needs a raised limit",
                         gst.usedBytes / gib, MemoryPlanner.formatTokens(gst.maxContext), gsv.usedBytes / gib))
            // Images on, on a 24 GB Mac: Splash starts without them at the full context instead of refusing.
            let gStart = MemoryPlanner.splashStart(context: 135_168, budgetBytes: g15, vision: true, autoContext: true)
            let gRoomy = MemoryPlanner.splashStart(context: 135_168, budgetBytes: 18 * gib, vision: true, autoContext: true)
            check(gStart?.vision == false && gStart?.plan.contextTokens == 135_168 && gRoomy?.vision == true
                  && MemoryPlanner.splashStart(context: 135_168, budgetBytes: 12 * gib, vision: true, autoContext: true) == nil,
                  "glimmer on Splash, 24 GB Mac: with Vision input on it starts without images, at 132K; with room it keeps them")
            // The user's M4 Pro: macOS gives its GPU 17.8 GB, all of it Splash's. With the Q4 projector images fit
            // beside the 8-bit KV at 132K (Splash's own plan allows 184K there).
            let m4 = 17.75 * gib
            let gM4 = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: true, autoContext: true)
            let gText = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: false, autoContext: true)
            var gOpt = EngineController.LaunchOptions(kind: .splash, port: 7, context: 135_168, memoryCeilingGB: 17.75, effort: .xhigh, vision: true, keepWarm: true)
            gOpt.kvFormat = gM4?.plan.kvFormat
            let gArgs = EngineController.splashArguments(gOpt).joined(separator: " ")
            check(gM4?.vision == true && gM4?.plan.contextTokens == 135_168 && gM4?.plan.kvFormat == "int8" && gM4?.plan.m4Copy == nil
                  && gText?.plan.kvFormat == "int8" && gArgs.contains("--kv-format int8") && gArgs.contains("mmproj-Muse-Glimmer-1.5-30B-Q4_K_M.gguf"),
                  "glimmer on Splash, 17.8 GB GPU limit: images (Q4 projector) at 132K with the 8-bit KV")
            // On an M3 or M4: the copy for its GPU, the bigger one without images; the original where neither fits.
            Catalog.m4Layout = true
            let m4Images = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: true, autoContext: true)
            let m4Text = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: false, autoContext: true)
            let m4Small = MemoryPlanner.splashStart(context: 135_168, budgetBytes: g15, vision: false, autoContext: true)
            Catalog.m4Layout = false
            gOpt.m4Copy = m4Images?.plan.m4Copy
            let m4Args = EngineController.splashArguments(gOpt).joined(separator: " ")
            check(m4Images?.vision == true && m4Images?.plan.contextTokens == 135_168 && m4Images?.plan.kvFormat == "int8"
                  && m4Args.contains("IQ3_XXS-M4-vision.gguf") && !m4Args.contains("embd-Q8_0")
                  && m4Text?.plan.m4Copy?.file.path.hasSuffix("M4-text.gguf") == true && m4Text?.plan.kvFormat == "int8" && m4Text?.plan.contextTokens == 135_168
                  && m4Small?.plan.m4Copy == nil && m4Small?.plan.contextTokens == 135_168,
                  String(format: "glimmer on an M4, 17.8 GB GPU limit: its GPU's copy at 132K with the 8-bit KV, with images (%.2f GB) and without (%.2f GB); the original in 15 GB",
                         (m4Images?.plan.usedBytes ?? 0) / gib, (m4Text?.plan.usedBytes ?? 0) / gib))
            // The IQ2_S choice: DASLab's own file, the same drafter and projector, and its copies in the same limit.
            let light = Catalog.glimmerIQ2
            Catalog.model = light
            Catalog.m4Layout = true
            let lImages = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: true, autoContext: false)
            let lText = MemoryPlanner.splashStart(context: 135_168, budgetBytes: m4, vision: false, autoContext: false)
            Catalog.m4Layout = false
            let lPlain = MemoryPlanner.splashPlan(context: 135_168, budgetBytes: 14 * gib, vision: false)
            let lArgs = EngineController.splashArguments(EngineController.LaunchOptions(
                kind: .splash, port: 7, context: 135_168, memoryCeilingGB: 15, effort: .xhigh, vision: false, keepWarm: true)).joined(separator: " ")
            let lLlama = EngineController.llamaArguments(go).joined(separator: " ")
            Catalog.model = Catalog.glimmer
            check(light.target.path.hasSuffix("IQ2_S.gguf") && light.target.size == 11_805_729_024 && light.target.sha256?.hasPrefix("fe871ecf") == true
                  && light.projector == Catalog.glimmer.projector && light.splash?.draftFiles == Catalog.glimmer.splash?.draftFiles
                  && ModelChoice.saved("glimmerIQ2") == .glimmerIQ2 && ModelBrand.of("glimmerIQ2").file == light.target.local
                  && lArgs.contains("IQ2_S-embd-Q8_0.gguf") && lLlama.contains("IQ2_S.gguf") && lPlain.fits
                  && lImages?.vision == true && lImages?.plan.m4Copy?.file.path.hasSuffix("IQ2_S-M4-vision.gguf") == true
                  && lText?.plan.m4Copy?.file.path.hasSuffix("IQ2_S-M4-text.gguf") == true,
                  String(format: "glimmer IQ2_S: its own files, the shared drafter and projector; 132K is %.2f GB, or %.2f GB with images in the M4 copy",
                         lPlain.usedBytes / gib, (lImages?.plan.usedBytes ?? 0) / gib))
            var gCPU = go
            gCPU.vision = true
            let gpuImages = EngineController.llamaArguments(gCPU).joined(separator: " ")
            gCPU.visionOnCPU = true
            check(!gpuImages.contains("--no-mmproj-offload") && EngineController.llamaArguments(gCPU).joined(separator: " ").contains("Q4_K_M.gguf --no-mmproj-offload"),
                  "glimmer on llama.cpp: images on the CPU on request (--no-mmproj-offload)")
            check(!MemoryPlanner.struggling(pressure: 1, availableBytes: 2 * gib) && !MemoryPlanner.struggling(pressure: 2, availableBytes: 2 * gib)
                  && MemoryPlanner.struggling(pressure: 4, availableBytes: 2 * gib) && MemoryPlanner.struggling(pressure: 1, availableBytes: 0.4 * gib)
                  && MemoryPlanner.runningStrikes > 1,
                  "memory guard: stops the engine at critical pressure or under 0.5 GB, not at a warning or one short dip")
            // A 24 GB Mac: the start check counts Splash's own RAM too, and shortens the context before it refuses.
            let gNeed = gst.usedBytes + MemoryPlanner.splashHostBytes + MemoryPlanner.startHeadroomBytes
            let gTight = MemoryPlanner.freeMemoryPlan(gst, availableBytes: gNeed - 0.6 * gib, vision: false, totalBytes: 24 * gib)
            check(gst.hostBytes == MemoryPlanner.splashHostBytes
                  && MemoryPlanner.fitsFreeMemory(gst, availableBytes: gNeed + 1, totalBytes: 24 * gib)
                  && MemoryPlanner.freeMemoryShortfall(gst, availableBytes: gNeed - 0.3 * gib, totalBytes: 24 * gib) == .notAvailableNow
                  && gTight.maxContext >= 16_384 && gTight.maxContext < 135_168,
                  String(format: "glimmer on Splash, 24 GB Mac: starts at 132K with %.2f GB available; 0.6 GB less gives %@", gNeed / gib, MemoryPlanner.formatTokens(gTight.maxContext)))
            var glink = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:1")!, modelID: "m", context: 1000, apiKey: nil)
            glink.model = .glimmer
            var gOff: [String: Any] = ["chat_template_kwargs": ["enable_thinking": false]]
            g.applyEffort(.chat, &gOff, link: glink, config: g.config)
            var gAuto: [String: Any] = ["messages": [["role": "user", "content": "hi"]], "reasoning_effort": "auto"]
            g.applyEffort(.chat, &gAuto, link: glink, config: GatewayConfig(effort: .auto, enforceEffort: false, capThinking: false,
                                                  compaction: .init(enabled: true, trigger: 0.85, keep: 0.3), apiKey: nil))
            check((gOff["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == "low"
                  && (gAuto["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == "xhigh",
                  "glimmer: thinking off → low (its template has no off); Auto → xhigh")
            Catalog.model = Catalog.qwen4
        }
        do {
            let g = Gateway(config: GatewayConfig(effort: .low, enforceEffort: true, capThinking: true,
                                                  compaction: .init(enabled: true, trigger: 0.85, keep: 0.3), apiKey: nil))
            let llama = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:1")!, modelID: "m", context: 1000, apiKey: nil)
            var chat: [String: Any] = ["reasoning_effort": "high"]
            g.applyEffort(.chat, &chat, link: llama, config: g.config)
            check(chat["reasoning_effort"] as? String == "low" && chat["thinking_budget_tokens"] as? Int == 2048,
                  "effort: enforced low on chat with thinking cap")
            var off: [String: Any] = ["reasoning_effort": "none"]
            g.applyEffort(.chat, &off, link: llama, config: g.config)
            check(off["reasoning_effort"] == nil && (off["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false,
                  "effort: thinking-off requests stay off")
            // Auto effort: 30 labelled prompts, the heuristic's speed, and a prefix that never changes.
            let labelled: [(String, Bool, Effort)] = [
                ("fix the typo in README", true, .low), ("rename getUser to fetchUser everywhere", true, .low),
                ("thanks!", false, .low), ("what's the default port for postgres?", false, .low), ("run the tests", true, .low),
                ("continue", true, .low), ("format main.py with black", true, .low),
                ("translate this sentence to French: good morning", false, .low),
                ("add a comment above the parse function explaining what it returns", true, .low),
                ("show me the contents of package.json", true, .low),
                ("Add a --name flag to the CLI that defaults to world, and update the help text.", true, .medium),
                ("Write a function that validates email addresses and add unit tests for it.", true, .medium),
                ("Explain how the session store saves records to disk.", true, .medium),
                ("Create a settings page with a dark mode toggle that persists to localStorage.", true, .medium),
                ("Add pagination to the /users endpoint, 20 items per page.", true, .medium),
                ("Summarize the changes in the last three commits.", true, .medium),
                ("Convert the callback-based loader in src/load.js to async/await and keep the public API the same.", true, .medium),
                ("Write a short blog post intro about running language models locally on a laptop.", false, .medium),
                ("Update the dependencies in package.json to their latest minor versions and make sure the build passes.", true, .medium),
                ("Add input validation to the signup form: email format, password at least 12 characters, matching confirmation.", true, .medium),
                ("Debug why the websocket connection drops after exactly 60 seconds in production but not locally.", true, .xhigh),
                ("Refactor the payment module to separate the provider adapters from the billing logic, keeping behaviour identical.", true, .xhigh),
                ("Design the architecture for an offline-first sync engine with conflict resolution.", true, .xhigh),
                ("There's a race condition in the job queue: two workers sometimes pick up the same job. Find the root cause and fix it.", true, .xhigh),
                ("The app crashes with EXC_BAD_ACCESS when scrolling quickly through the photo grid. Investigate.", true, .xhigh),
                ("Plan the migration from REST to GraphQL for all 40 endpoints, with a rollout strategy.", true, .xhigh),
                ("Why does this recursive function blow the stack for n > 10000, and how can I make it iterative without changing results?", true, .xhigh),
                ("Build the reporting feature: " + String(repeating: "Each report has a title, a date range, filters by region and product, totals, a chart and CSV export; ", count: 16), true, .xhigh),
                ("Optimize the image pipeline; it takes 9 seconds per photo and needs to be under 1 second.", true, .xhigh),
                ("Our tests are flaky on CI but pass locally. Figure out what's going on.", true, .xhigh),
            ]
            let t0 = Date()
            var right = 0
            var misses: [String] = []
            for (text, tools, want) in labelled {
                let got = AutoEffort.level(for: AutoEffort.score(text, attachments: 0, tools: tools, failingLastTurn: false).value)
                if got == want { right += 1 } else { misses.append("\"\(text.prefix(40))\" \(got.rawValue)≠\(want.rawValue)") }
            }
            let perPrompt = Date().timeIntervalSince(t0) * 1000 / Double(labelled.count)
            check(Double(right) / Double(labelled.count) >= 0.85,
                  "auto effort: \(right)/\(labelled.count) labelled prompts get the intended level" + (misses.isEmpty ? "" : " (missed: " + misses.joined(separator: "; ") + ")"))
            check(perPrompt < 300, String(format: "auto effort: the heuristic takes %.2f ms per turn (limit 300)", perPrompt))

            let autoGW = Gateway(config: GatewayConfig(effort: .auto, enforceEffort: true, capThinking: true,
                                                       compaction: CompactionPolicy(enabled: false, trigger: 0.85, keep: 0.3)), effortFile: nil)
            func autoRequest(_ messages: [[String: Any]], override: Effort? = nil) -> ([String: Any], AutoEffort.Decision) {
                var body: [String: Any] = ["messages": messages, "tools": [["type": "function", "function": ["name": "bash"]]],
                                           "reasoning_effort": "auto"]
                let plan = autoGW.applyEffort(.chat, &body, link: llama, config: autoGW.config)!
                let snapshot = body
                let d = blocking { await autoGW.decide(plan, body: snapshot, link: llama, override: override) }
                autoGW.finishAuto(.chat, &body, decision: d, link: llama, config: autoGW.config)
                return (body, d)
            }
            let sys: [String: Any] = ["role": "system", "content": "You are a coding agent."]
            let u1: [String: Any] = ["role": "user", "content": "Debug why the cache misses after a restart."]
            let (r1, d1) = autoRequest([sys, u1])
            let call: [String: Any] = ["role": "assistant", "content": "", "tool_calls": [["id": "c1", "type": "function", "function": ["name": "bash", "arguments": "{}"]]]]
            let tool: [String: Any] = ["role": "tool", "tool_call_id": "c1", "content": "ok"]
            let (r2, d2) = autoRequest([sys, u1, call, tool])
            let answer: [String: Any] = ["role": "assistant", "content": "Fixed it."]
            let (r3, d3) = autoRequest([sys, u1, call, tool, answer, ["role": "user", "content": "thanks, now fix the typo in the README"]])
            let m1 = (r1["messages"] as! [[String: Any]]), m2 = (r2["messages"] as! [[String: Any]]), m3 = (r3["messages"] as! [[String: Any]])
            check(d1.level == .xhigh && d2.level == .xhigh && d2.source == .remembered && d3.level == .low,
                  "auto effort: decided once per user turn and held through its tool loop (\(d1.level.rawValue), \(d2.source.rawValue), then \(d3.level.rawValue))")
            let kw = r3["chat_template_kwargs"] as? [String: Any]
            check(m1[1]["content"] as? String == m3[1]["content"] as? String && m2[1]["content"] as? String == m1[1]["content"] as? String
                  && (m1[1]["content"] as? String ?? "").contains("xhigh") && kw?["reasoning_effort"] as? String == llama.model.spec.templateEffort("medium")
                  && m1[0]["content"] as? String == m3[0]["content"] as? String,
                  "auto effort: the template stays at Medium (Qwen 4's high) and earlier messages stay byte-identical, so the prefix cache keeps hitting")
            check(r3["thinking_budget_tokens"] as? Int == 2048 && r1["thinking_budget_tokens"] as? Int == 16_384, "auto effort: Cap thinking applies the chosen level's budget")
            let fail = "The project checks failed after your changes:\n\nerror: x"
            let (_, d4) = autoRequest([sys, u1, answer, ["role": "user", "content": fail], answer, ["role": "user", "content": fail + "!"]])
            check(d4.level == .xhigh && d4.source == .escalation, "auto effort: two failed check rounds escalate to XHigh")
            let (_, d5) = autoRequest([sys, ["role": "user", "content": "rename foo to bar please"]], override: .xhigh)
            autoGW.nextTurnOverride = .low
            let (_, d6) = autoRequest([sys, ["role": "user", "content": "Debug the parser crash on empty input"]])
            let (_, d7) = autoRequest([sys, ["role": "user", "content": "Debug the lexer crash on empty input"]])
            check(d5.level == .xhigh && d5.source == .override && d6.level == .low && d7.level == .xhigh,
                  "auto effort: a one-turn override applies to that turn only")
            var offAuto: [String: Any] = ["reasoning_effort": "none", "messages": [u1]]
            check(autoGW.applyEffort(.chat, &offAuto, link: llama, config: autoGW.config) == nil
                  && (offAuto["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool == false,
                  "auto effort: requests that turn thinking off stay off")

            var free = GatewayConfig(effort: .medium, enforceEffort: false, capThinking: false,
                                     compaction: .init(enabled: false, trigger: 0.85, keep: 0.3), apiKey: nil)
            free.effort = .medium
            var codex: [String: Any] = ["reasoning": ["effort": "high"]]
            g.applyEffort(.responses, &codex, link: llama, config: free)
            check((codex["chat_template_kwargs"] as? [String: Any])?["reasoning_effort"] as? String == "xhigh",
                  "effort: 'high' maps to the template's xhigh")
        }
        do {
            check(StreamMeter.kind(of: #"data: {"choices":[{"delta":{"reasoning_content":"Let me"}}]}"#) == .thinking, "nova: chat reasoning → thinking")
            check(StreamMeter.kind(of: #"data: {"choices":[{"delta":{"content":"Hi"}}]}"#) == .answering, "nova: chat content → answering")
            check(StreamMeter.kind(of: #"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"x"}}"#) == .thinking,
                  "nova: messages thinking_delta → thinking")
            check(StreamMeter.kind(of: #"data: {"choices":[{"delta":{"content":""}}]}"#) == nil, "nova: empty deltas change nothing")
        }
        do {
            // Tool calls: schema checks and the guard end to end (500 scripted calls).
            let schemas: [String: [String: Any]] = [
                "read_file": ["type": "object", "properties": ["path": ["type": "string"], "offset": ["type": "integer"], "limit": ["type": "integer"]], "required": ["path"]],
                "edit_file": ["type": "object", "properties": ["path": ["type": "string"], "old_string": ["type": "string"], "new_string": ["type": "string"], "replace_all": ["type": "boolean"]], "required": ["path", "old_string", "new_string"]],
                "bash": ["type": "object", "properties": ["command": ["type": "string"], "description": ["type": "string"], "timeout_seconds": ["type": "integer"], "run_in_background": ["type": "boolean"]], "required": ["command"]],
                "todo_write": ["type": "object", "properties": ["todos": ["type": "array", "items": ["type": "object", "properties": ["content": ["type": "string"], "status": ["type": "string", "enum": ["pending", "in_progress", "completed"]]], "required": ["content", "status"]]]], "required": ["todos"]],
                "task": ["type": "object", "properties": ["description": ["type": "string"], "prompt": ["type": "string"]], "required": ["description", "prompt"]],
                "mcp__notion__search": ["type": "object", "properties": ["query": ["type": "string"], "filter": ["type": "object"]], "required": ["query"]],
            ]
            func p(_ n: String, _ a: String) -> String? { ToolSchema.problem(name: n, arguments: a, catalog: schemas) }
            check(p("read_file", #"{"path":"a.swift","limit":20}"#) == nil && p("todo_write", #"{"todos":[{"content":"x","status":"completed"}]}"#) == nil,
                  "tool calls: valid calls pass")
            check(p("read_file", #"{"limit":20}"#)?.contains("path is required") == true && p("read_file", #"{"path":3}"#)?.contains("expected string") == true
                  && p("todo_write", #"{"todos":[{"content":"x","status":"done"}]}"#)?.contains("one of") == true
                  && p("bash", #"{"command":"ls""#)?.contains("not valid JSON") == true && p("rm_rf", "{}")?.contains("unknown tool") == true
                  && p("read_file", #"{"path":"a","offset":1.5}"#) != nil,
                  "tool calls: missing fields, wrong types, bad enums, broken JSON and unknown tools are caught")

            // End to end: a fake engine streams a malformed call on every fifth request; the gateway retries it.
            let enginePort = 18791, gatewayPort = 18792
            let counter = Box<Int>(); counter.value = 0
            let tools = Array(schemas.keys).sorted()
            let fake = HTTPServer { req, res in
                let json = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let streaming = json["stream"] as? Bool ?? false
                let n: Int = { counter.value! += 1; return counter.value! }()
                let seed = ((json["messages"] as? [[String: Any]])?.last?["content"] as? String).flatMap(Int.init) ?? n
                let name = tools[seed % tools.count]
                let good: [String: String] = ["read_file": #"{"path":"src/app.swift","offset":1,"limit":200}"#,
                    "edit_file": #"{"path":"a.py","old_string":"x = 1","new_string":"x = 2"}"#, "bash": #"{"command":"swift build","timeout_seconds":300}"#,
                    "todo_write": #"{"todos":[{"content":"Fix it","status":"in_progress"}]}"#, "task": #"{"description":"Explore","prompt":"Find the parser"}"#,
                    "mcp__notion__search": #"{"query":"roadmap","filter":{"any":"thing"}}"#]
                let bad: [String] = [#"{"path":42}"#, #"{"old_string":"x"}"#, #"{"command":"ls""#, #"{"todos":[{"content":"x","status":"doing"}]}"#, #"{}"#, #"{"query":7}"#]
                let args = streaming && seed % 5 == 0 ? bad[seed % bad.count] : good[name]!
                if streaming {
                    res.begin(status: 200, headers: [("Content-Type", "text/event-stream")])
                    let half = args.index(args.startIndex, offsetBy: args.count / 2)
                    for piece in [["index": 0, "id": "call_\(seed)", "type": "function", "function": ["name": name, "arguments": String(args[..<half])]],
                                  ["index": 0, "function": ["arguments": String(args[half...])]]] {
                        let ev = ["choices": [["index": 0, "delta": ["tool_calls": [piece]]]]]
                        res.write(Data(("data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ev), as: UTF8.self) + "\n\n").utf8))
                    }
                    res.write(Data((#"data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"# + "\n\ndata: [DONE]\n\n").utf8))
                    res.end()
                } else {
                    res.sendJSON(["choices": [["index": 0, "finish_reason": "tool_calls", "message": ["role": "assistant", "content": "",
                        "tool_calls": [["id": "call_r\(seed)", "type": "function", "function": ["name": name, "arguments": good[name]!]]]]]]])
                }
            }
            try? fake.start(port: enginePort, lan: false)
            let gw = Gateway(config: GatewayConfig(effort: .medium, enforceEffort: false, capThinking: false,
                                                   compaction: CompactionPolicy(enabled: false, trigger: 0.85, keep: 0.3)), effortFile: nil)
            gw.link = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:\(enginePort)")!, modelID: "m", context: 100_000, apiKey: nil)
            gw.config.lean = LeanPolicy(enabled: false, concise: false)
            gw.config.qualityPrompt = false
            let outcomes = Box<[ToolGuard.Outcome]>(); outcomes.value = []
            let lock = NSLock()
            gw.onToolCalls = { o, _ in lock.withLock { outcomes.value!.append(o) } }
            try? gw.start(port: gatewayPort, lan: false)
            let toolList: [[String: Any]] = schemas.map { ["type": "function", "function": ["name": $0.key, "parameters": $0.value]] }
            var delivered = 0, invalid = 0
            for i in 1...500 {
                var r = URLRequest(url: URL(string: "http://127.0.0.1:\(gatewayPort)/v1/chat/completions")!)
                r.httpMethod = "POST"
                r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": "m", "stream": true, "tools": toolList,
                                                                         "messages": [["role": "user", "content": "\(i)"]]])
                let request = r
                let data = blocking { try? await URLSession.shared.data(for: request).0 } ?? Data()
                // Reassemble the streamed call the client sees.
                var name = "", args = ""
                for line in String(decoding: data, as: UTF8.self).components(separatedBy: "\n") where line.hasPrefix("data: {") {
                    let o = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8))) as? [String: Any]
                    for c in (((o?["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["tool_calls"] as? [[String: Any]] ?? []) {
                        let f = c["function"] as? [String: Any] ?? [:]
                        if let n = f["name"] as? String { name = n }
                        args += f["arguments"] as? String ?? ""
                    }
                }
                delivered += 1
                if ToolSchema.problem(name: name, arguments: args, catalog: schemas) != nil { invalid += 1 }
            }
            // Dashboard: the JSON snapshot and the stream (an update within a second).
            let snapURL = URL(string: "http://127.0.0.1:\(gatewayPort)/asteral/metrics")!
            let snapData = blocking { try? await URLSession.shared.data(from: snapURL).0 } ?? Data()
            let snap = try? JSONDecoder().decode(MetricsSnapshot.self, from: snapData)

            check(snap?.requests == 500 && snap?.toolCallsRepaired == 100 && snap?.toolCallsValid == 400 && (snap?.samples.count ?? 0) == 60
                  && snap?.requestsPerHarness.values.reduce(0, +) == 500 && snap?.latest?.ttftMs != nil,
                  "dashboard: /asteral/metrics reports requests, harnesses, tool-call repairs and recent samples")
            let streamURL = URL(string: "http://127.0.0.1:\(gatewayPort)/asteral/metrics/stream")!
            let firstEvent: Double? = blocking { () async -> Double? in
                let t0 = Date()
                guard let (bytes, _) = try? await URLSession.shared.bytes(from: streamURL) else { return nil }
                do { for try await line in bytes.lines where line.hasPrefix("data: {") { return Date().timeIntervalSince(t0) } } catch {}
                return nil
            }
            check((firstEvent ?? 9) < 1, String(format: "dashboard: the stream delivers an update in %.2f s (under 1 s)", firstEvent ?? -1))
            let text = String(decoding: snapData, as: UTF8.self)
            check(!text.contains("roadmap") && !text.contains("src/app.swift"), "dashboard: numbers only, no prompts or tool arguments")
            // Asteral Code's Cowork offer: /asteral/model asks Asteral to serve another model; anything else is refused.
            let switched = Box<String>()
            gw.onModel = { switched.value = $0 }
            func postModel(_ m: String) -> Int {
                var r = URLRequest(url: URL(string: "http://127.0.0.1:\(gatewayPort)/asteral/model")!)
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": m])
                return blocking { ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode } ?? 0
            }
            let okStatus = postModel("inkling"), badStatus = postModel("gpt")
            check(okStatus == 200 && badStatus == 400 && switched.value == "inkling",
                  "gateway: /asteral/model switches the model for Asteral Code (\(okStatus), \(badStatus))")
            // Asteral Code's Memory tab: read, add, change, forget; never from a web page.
            let memoryFolder = Paths.temp.appendingPathComponent("memory-selftest-\(UUID().uuidString.prefix(6))", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: memoryFolder) }
            gw.learning = LearningStore(folder: memoryFolder)
            func memory(_ body: [String: Any]?, origin: String? = nil) -> (Int, [[String: Any]]) {
                var r = URLRequest(url: URL(string: "http://127.0.0.1:\(gatewayPort)/asteral/learning")!)
                if let body { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
                if let origin { r.setValue(origin, forHTTPHeaderField: "Origin") }
                let request = r
                let out = blocking { () -> (Int, Data)? in
                    guard let (d, res) = try? await URLSession.shared.data(for: request) else { return nil }
                    return ((res as? HTTPURLResponse)?.statusCode ?? 0, d)
                }
                let json = out.flatMap { try? JSONSerialization.jsonObject(with: $0.1) as? [String: Any] }
                return (out?.0 ?? 0, json?["preferences"] as? [[String: Any]] ?? [])
            }
            let added = memory(["action": "add", "text": "Prefers tabs"])
            let prefID = added.1.first?["id"] as? String ?? ""
            let changed = memory(["action": "save", "id": prefID, "text": "Prefers spaces", "enabled": false])
            check(added.0 == 200 && changed.1.first?["text"] as? String == "Prefers spaces" && changed.1.first?["enabled"] as? Bool == false && gw.learning?.note == nil,
                  "memory: Asteral Code adds, edits and switches off a preference")
            check(memory(nil, origin: "https://example.com").0 == 403 && memory(["action": "remove", "id": prefID], origin: "null").0 == 403 && memory(nil).1.count == 1,
                  "memory: a web page can neither read nor change it")
            func from(_ host: String, _ thisMac: Bool) -> Bool { HTTPRequest(method: "GET", target: "/", headers: ["host": host], body: Data(), fromThisMac: thisMac).isLocal }
            check(from("127.0.0.1:7777", true) && from("localhost:7777", true) && !from("evil.example:7777", true) && !from("localhost.evil.example", true) && !from("127.0.0.1:7777", false),
                  "memory: only for this Mac under its own name, not a disguised page or another device")
            check(memory(["action": "remove", "id": prefID]).1.isEmpty && memory(["action": "nope"]).0 == 400, "memory: a preference is forgotten when asked")
            gw.engineNote = "Not enough memory"; gw.progress = ("Downloading", 5, 10)
            let health = blocking { try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(gatewayPort)/health")!).0 }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            check(health?["note"] as? String == "Not enough memory" && (health?["progress"] as? [String: Any])?["done"] as? Int == 5, "health: says why the engine is off and how far a download is")
            gw.stop(); fake.stop()
            let repaired = outcomes.value!.filter { $0 == .repaired }.count
            check(delivered == 500 && invalid == 0 && repaired == 100,
                  "tool calls: 500 scripted streamed calls across 6 tools reach the client valid (\(invalid) invalid, \(repaired) repaired by one retry)")
        }

        do {
            // KV cache on disk (llama.cpp slots), against a fake engine that records slot calls.
            let tmp = Paths.temp.appendingPathComponent("kv-selftest-\(UUID().uuidString.prefix(6))", isDirectory: true)
            KVStore.rootOverride = tmp
            defer { try? FileManager.default.removeItem(at: tmp); KVStore.rootOverride = nil }
            try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("llama-b1-q8_0-old"), withIntermediateDirectories: true)
            let folder = KVStore.folder(.llama)
            check(!FileManager.default.fileExists(atPath: tmp.appendingPathComponent("llama-b1-q8_0-old").path)
                  && folder.lastPathComponent == KVStore.key(.llama),
                  "kv cache: folders keyed by engine, version, KV format and model; other keys are discarded silently")
            let calls = Box<[String]>(); calls.value = []
            let callLock = NSLock()
            let enginePort = 18793, gatewayPort = 18794
            let fake = HTTPServer { req, res in
                if req.path.hasPrefix("/slots/0") {
                    let action = req.target.contains("action=save") ? "save" : "restore"
                    let name = ((try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any])?["filename"] as? String ?? "?"
                    callLock.withLock { calls.value!.append("\(action) \(name.prefix(6))") }
                    if action == "save" { try? Data(count: 1000).write(to: folder.appendingPathComponent(name)) }
                    return res.sendJSON(action == "save" ? ["n_saved": 30_000] : ["n_restored": 30_000])
                }
                res.begin(status: 200, headers: [("Content-Type", "text/event-stream")])
                res.write(Data("data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
                res.end()
            }
            try? fake.start(port: enginePort, lan: false)
            let gw = Gateway(config: GatewayConfig(effort: .medium, enforceEffort: false, capThinking: false,
                                                   compaction: CompactionPolicy(enabled: false, trigger: 0.85, keep: 0.3)), effortFile: nil)
            let kvLink = EngineLink(kind: .llama, base: URL(string: "http://127.0.0.1:\(enginePort)")!, modelID: "m", context: 100_000, apiKey: nil)
            gw.link = kvLink
            let slot = SlotCache(folder: folder, cap: 10_000_000)
            slot.idleDelay = 0.3
            gw.kv = slot
            try? gw.start(port: gatewayPort, lan: false)
            func ask(_ first: String, _ more: String = "") {
                var r = URLRequest(url: URL(string: "http://127.0.0.1:\(gatewayPort)/v1/chat/completions")!)
                r.httpMethod = "POST"
                var msgs: [[String: Any]] = [["role": "system", "content": "sys"], ["role": "user", "content": first]]
                if !more.isEmpty { msgs += [["role": "assistant", "content": "ok"], ["role": "user", "content": more]] }
                r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": "m", "stream": true, "messages": msgs])
                let request = r
                _ = blocking { try? await URLSession.shared.data(for: request) }
            }
            let a = KVStore.fingerprint(system: "sys", firstUser: "session A", tools: [])
            let b = KVStore.fingerprint(system: "sys", firstUser: "session B", tools: [])
            ask("session A")
            Thread.sleep(forTimeInterval: 0.8)
            let afterIdle = callLock.withLock { calls.value! }
            check(afterIdle == ["save \(a.prefix(6))"], "kv cache: the slot is saved once the conversation goes idle (\(afterIdle))")
            ask("session B")
            ask("session A", "and then")
            let switched = callLock.withLock { Array(calls.value!.dropFirst()) }
            check(switched == ["save \(b.prefix(6))", "restore \(a.prefix(6))"],
                  "kv cache: switching back saves the other conversation and restores this one (\(switched))")
            slot.engineStarted()
            let warmed = blocking { await slot.warm(a, link: kvLink) }
            check(warmed && callLock.withLock { calls.value!.last } == "restore \(a.prefix(6))", "kv cache: opening a session restores its KV before the first message")
            let chatFP = KVStore.fingerprint(.chat, ["messages": [["role": "system", "content": "sys"], ["role": "user", "content": "session A"],
                                                                  ["role": "assistant", "content": "x"], ["role": "user", "content": "later"]]])
            check(chatFP == a, "kv cache: a conversation keeps its identity as it grows")
            try? Data(count: 6_000_000).write(to: folder.appendingPathComponent("big1.bin"))
            Thread.sleep(forTimeInterval: 0.05)
            try? Data(count: 6_000_000).write(to: folder.appendingPathComponent("big2.bin"))
            let evicted = KVStore.evict(in: folder, cap: 10_000_000)
            check(evicted >= 1 && FileManager.default.fileExists(atPath: folder.appendingPathComponent("big2.bin").path)
                  && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("big1.bin").path),
                  "kv cache: least recently used files go first beyond the cap")
            gw.stop(); fake.stop()
        }

        print(failures == 0 ? "All checks passed." : "\(failures) check(s) failed.")
        return failures == 0 ? 0 : 1
    }

    /// `Asteral --gateway-only <engine-url> llama <context> [port]`: serves the gateway in front of an
    /// already-running engine, without the UI. Used for integration tests and headless setups.
    static func gatewayOnly(_ args: [String]) -> Never {
        guard args.count >= 3, let url = URL(string: args[0]), let kind = EngineKind(rawValue: args[1]),
              let context = Int(args[2]) else {
            print("usage: Asteral --gateway-only <engine-url> llama <context> [port]")
            exit(2)
        }
        let port = args.count > 3 ? Int(args[3]) ?? 7777 : 7777
        let s = AppSettings()
        // `--model <qwen|inkling>`: the model the engine serves (defaults to the one chosen in Settings).
        var model = s.modelChoice
        if let i = CommandLine.arguments.firstIndex(of: "--model"), CommandLine.arguments.indices.contains(i + 1),
           let m = ModelChoice(rawValue: CommandLine.arguments[i + 1]) { model = m }
        Catalog.model = model.spec
        let gateway = Gateway(config: GatewayConfig(
            effort: s.effort, enforceEffort: s.enforceEffort, capThinking: s.capThinking,
            compaction: CompactionPolicy(enabled: s.compactionEnabled, trigger: s.compactTrigger, keep: s.compactKeep),
            apiKey: s.apiKey.isEmpty ? nil : s.apiKey))
        gateway.onCompaction = { e in
            print("compaction \(e.reused ? "reused" : "new"): \(e.beforeTokens) -> \(e.afterTokens) tokens, \(e.summarizedItems) turns")
        }
        gateway.onMetrics = { m in print("metrics \(m.path): decode \(m.decodeRate ?? 0) tok/s, prompt \(m.promptTokens ?? 0)") }
        gateway.onLean = { chars, pruned in print("lean: saved \(chars) chars, pruned \(pruned)") }
        // `--image-cli <path>`: serve images with a stand-in for sd-cli (tests); the text engine is paused as for real images.
        if let i = CommandLine.arguments.firstIndex(of: "--image-cli"), CommandLine.arguments.indices.contains(i + 1) {
            ImageEngine.cliOverride = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            gateway.imagesAvailable = { true }
            gateway.imageGenerator = { r in
                let started = Date()
                _ = try? await Upstream.shared.fetch(URLRequest.json(url.appendingPathComponent("v1/memory/release"), body: [String: Any]()))
                print("image: released the text engine")
                let o = try await ImageEngine.generate(ImageEngine.Job(prompt: r.prompt, width: r.width, height: r.height, seed: r.seed))
                print("image: drawn \(o.width)x\(o.height) in \(o.seconds) s")
                return ImageResult(png: o.png, width: o.width, height: o.height, seed: o.seed, seconds: o.seconds, pausedSeconds: Date().timeIntervalSince(started))
            }
        }
        Task {
            var modelID = Catalog.servedName
            if let (_, data) = try? await Upstream.shared.fetch(URLRequest.json(url.appendingPathComponent("v1/models"), method: "GET", body: nil)),
               let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let id = ((json["data"] as? [[String: Any]])?.first)?["id"] as? String { modelID = id }
            gateway.link = EngineLink(kind: kind, base: url, modelID: modelID, context: context, apiKey: nil,
                                      vision: CommandLine.arguments.contains("--vision"), model: model)
            print("gateway ready on :\(port) → \(url) (\(modelID), \(context) ctx, effort \(s.effort.rawValue))")
        }
        do { try gateway.start(port: port, lan: false) } catch { print(error); exit(1) }
        dispatchMain()
    }

    /// `Asteral --print-launch <inkling|qwen4|qwen4loop|glimmer|glimmerIQ2> <context> <budget-GB> [port] [--vision] [--no-stream]`: prints the memory plan and the
    /// exact llama-server command the app would run, for running the engine by hand in tests.
    static func printLaunch(_ args: [String]) -> Never {
        guard args.count >= 3, let model = ModelChoice(rawValue: args[0]), let context = Int(args[1]),
              let budget = Double(args[2]) else {
            print("usage: Asteral --print-launch <inkling|qwen4|qwen4loop|glimmer|glimmerIQ2> <context> <budget-GB> [port] [--vision] [--no-stream]")
            exit(2)
        }
        Catalog.model = model.spec
        Catalog.draftEnabled = !CommandLine.arguments.contains("--no-draft")
        let vision = CommandLine.arguments.contains("--vision")
        let plan = MemoryPlanner.plan(engine: .llama, context: context, budgetBytes: budget * MemoryPlanner.gib, vision: vision)
        for s in plan.slices { FileHandle.standardError.write(Data("plan: \(s.label) \(MemoryPlanner.formatGiB(s.bytes))\n".utf8)) }
        FileHandle.standardError.write(Data("plan: total \(MemoryPlanner.formatGiB(plan.usedBytes)) · batch \(plan.ubatch.map(String.init) ?? "default") · fits \(plan.fits)\n".utf8))
        let opts = EngineController.LaunchOptions(
            kind: .llama, port: args.count > 3 ? Int(args[3]) ?? 7778 : 7778, context: context, memoryCeilingGB: budget,
            effort: .medium, vision: vision, keepWarm: true, ubatch: plan.ubatch)
        print(([EngineController.installDir(.llama).appendingPathComponent("llama-server").path] + EngineController.llamaArguments(opts))
            .map { $0.contains(where: { " ()|\\\"{}".contains($0) }) ? "'\($0)'" : $0 }.joined(separator: " "))
        // The engine's own measurement of the same arguments (no model is loaded), for each batch size Asteral tries.
        if let tool = EngineMeasure.tool() {
            let sem = DispatchSemaphore(value: 0)
            let ubatches = MainActor.assumeIsolated { AppState.measuredUbatches }
            Task.detached {
                var largest: MemoryPlan?
                for ub in ubatches {
                    var o = opts
                    o.ubatch = ub
                    do {
                        let r = try await EngineMeasure.run(tool, arguments: EngineController.llamaArguments(o))
                        let p = EngineMeasure.plan(r, context: context, budgetBytes: budget * MemoryPlanner.gib, ubatch: ub,
                                                   smallestUbatch: ubatches.last!)
                        if largest == nil { largest = p }
                        let parts = p.slices.map { "\($0.label) \(MemoryPlanner.formatGiB($0.bytes))" }.joined(separator: " · ")
                        FileHandle.standardError.write(Data("measured batch \(ub): GPU \(MemoryPlanner.formatGiB(p.usedBytes)) (\(parts)) + RAM \(MemoryPlanner.formatGiB(p.hostBytes)) · fits \(p.fits) · largest \(MemoryPlanner.formatTokens(p.maxContext))\n".utf8))
                    } catch {
                        FileHandle.standardError.write(Data("measured batch \(ub): \(error.localizedDescription)\n".utf8))
                    }
                }
                // Expert streaming, as the app plans it when the model doesn't fit the GPU limit.
                let layers = Catalog.model.streamLayers
                if let base = largest, !base.fits, layers > 0, !CommandLine.arguments.contains("--no-stream") {
                    var measurements = 0
                    do {
                        let s = try await EngineMeasure.fewestStreamed(base: base, layers: layers, measure: { n in
                            measurements += 1
                            var o = opts
                            o.ubatch = base.ubatch
                            o.streamedLayers = n
                            let r = try await EngineMeasure.run(tool, arguments: EngineController.llamaArguments(o))
                            var p = EngineMeasure.plan(r, context: context, budgetBytes: budget * MemoryPlanner.gib,
                                                       ubatch: base.ubatch ?? 512, smallestUbatch: ubatches.last!)
                            p.streamedLayers = n
                            p.streamedBytes = max(0, p.mappedBytes - base.mappedBytes)
                            // A dense model's FFN weights on the CPU are copied into RAM (CPU_REPACK, already in hostBytes): what moved
                            // is what left the GPU.
                            if Catalog.model.streamsDenseFFN { p.streamedBytes = max(0, base.weightsBytes - p.weightsBytes) }
                            return p
                        }, over: { $0.usedBytes - $0.budgetBytes })
                        FileHandle.standardError.write(Data("streaming: \(s.streamedLayers) of \(layers) layers (\(MemoryPlanner.formatGiB(s.streamedBytes)) of \(Catalog.model.streamsDenseFFN ? "FFN weights to the CPU" : "experts")) · GPU \(MemoryPlanner.formatGiB(s.usedBytes)) + RAM \(MemoryPlanner.formatGiB(s.hostBytes)) · fits \(s.fits) · \(measurements) measurements\n".utf8))
                        if s.fits {
                            var o = opts
                            o.ubatch = s.ubatch
                            o.streamedLayers = s.streamedLayers
                            print(([EngineController.installDir(.llama).appendingPathComponent("llama-server").path] + EngineController.llamaArguments(o))
                                .map { $0.contains(where: { " ()|\\\"{}".contains($0) }) ? "'\($0)'" : $0 }.joined(separator: " "))
                        }
                    } catch {
                        FileHandle.standardError.write(Data("streaming: \(error.localizedDescription)\n".utf8))
                    }
                }
                sem.signal()
            }
            sem.wait()
        }
        exit(0)
    }
}
