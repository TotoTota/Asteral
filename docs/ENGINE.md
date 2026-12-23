# Asteral: engine notes

How the engine app works in detail: memory plans, engines, models, measurements and limits. For what Asteral is and how
to install it, start with the [README](../README.md). The other app is described in [ASTERAL_CODE.md](../ASTERAL_CODE.md).

In the apps, Muse Glimmer 1.5 is called **Novel 1.5**, Qwen4-35B-A3B **Tale 4**, Looped Qwen 4 **Tale 4 Deep** and Inkling 2 Mini **Verse 2**.

## Build & run

```bash
./scripts/build-app.sh      # → dist/Asteral.app and dist/Asteral Code.app (release, icons, ad-hoc signed)
open dist/Asteral.app
```

Only the Xcode Command Line Tools are needed (Swift 6, macOS 15+). With Command Line Tools 27.2, which lack SwiftUI's macro plugin for the macOS 27 SDK, the script builds against the macOS 26 SDK the tools still include (and SwiftTerm takes its pre-6.4 code path); full Xcode isn't needed. Press **Start engine** in the toolbar. On first run Asteral downloads the chosen model's missing files, verifies each against its published SHA-256, builds its llama.cpp from source (several minutes), then starts the engine.

### Everything stays in this folder

Asteral writes nothing to `~/Library`. All of its data lives next to the project, or next to `Asteral.app` if you move the app on its own. At launch both apps restart themselves once with macOS's home folder for the app pointed at `data/macos-home` and `TMPDIR` at `data/tmp`, so the caches, cookies, web data and window state that macOS frameworks keep for every app land here too. Two things macOS can't redirect, Metal's shader cache and WebKit's temporary folders, live in the system's per-user cache and temp folders only while an app runs and are deleted when it exits. `scripts/audit-outside.sh` lists anything of this project found outside the folder:

```
QwEngine/
  models/            Qwen 4/ (model, n-gram table, projector, loop file), Inkling-2-Mini-…gguf, its DSpark draft and projector, whisper/ (OpenAI's model)
  designs/           every Asteral Design design, one folder each (its pages, assets and inputs)
  data/
    settings.json    your preferences
    window-frame.json  where Asteral's window was and its size (Asteral Code's is in code/)
    macos-home/      what macOS frameworks keep for the apps (caches, cookies, web data), redirected here
    engines/         llama.cpp builds (one per model family) and their sources in src/
    engine-home/     the engine's private HOME: crash logs, caches
    kvcache/         the KV cache on disk, one folder per engine, version, KV format and model
    engines/video-tools/  FFmpeg (compiled from ffmpeg.org's source) and OpenAI's Whisper, for describe_video
    code/video-cache/     describe_video's frames, transcripts and descriptions, by file hash
    metrics/         dashboard history: numbers only, never prompts or outputs
    effort-turns.json  Auto effort's level for each user turn (message hashes only)
    logs/engine.log
    launchers/       Terminal scripts for the harnesses
    tmp/
```

Asteral launches the engine with `HOME`, `HF_HOME` and `TMPDIR` pointing into `data/`, so anything it writes lands here too. Window-state restoration is off, so macOS keeps no saved state for the app either. Instead, each app reopens its window where it was and at the size it had: the frame is saved in `data/window-frame.json` (Asteral) and `data/code/window-frame.json` (Asteral Code) on every move or resize, on close and at quit. If that spot is no longer on a screen (a display was unplugged), the window is moved onto one and shrunk to fit. Coding agents you launch (Claude Code, Codex…) still keep their own sessions in their usual places.

Closing the window keeps Asteral serving from the menu bar (Nova's star glyph, filled while the engine runs), just like Ollama. Quitting stops the engine.

## Look and Nova

The visual identity is defined in [BRAND.md](../BRAND.md):

- **Palette:** Nebula triadic pastels (lilac, butter, aqua) on warm neutrals, with deep-ink text. Every text pairing is at least 4.5:1.
- **Layout:** a native Mac layout with system type and controls. Light and dark mode follow the system.

**Nova**, the little star companion, lives in the sidebar, the chat and the menu bar panel:

- **Engine states:** she naps while the engine is off, fetches during downloads, wakes up while loading, and blinks when ready.
- **While the model works:** she looks up while it reasons, talks while it answers (faster at higher tok/s), and squishes while compacting context.
- **Effort:** her face follows the effort level.
- **Settings:** she holds still with Reduce Motion, and **Settings → Show Nova** hides her.

![Overview](overview.png)

## Fitting 132K context in 24 GB

Qwen4-35B-A3B is a mixture of experts (256 experts, 8 per token) with a 3:1 mix of Gated DeltaNet and sparse attention, so only 10 of its 40 layers keep a KV cache. Measured with `asteral-measure` at 132K (135,168 tokens):

| Component | Size |
|---|---|
| Weights on the GPU (IQ3_XXS; the BF16 token embedding stays in RAM, the n-gram table on disk) | 13.1 GB |
| KV cache, q8_0 (10 layers × 2 KV heads × 256, plus the indexer key) | 1.7 GB |
| Compute (512-token batch) | 0.6 GB |
| **Total** | **≈ 15.5 GB** (+1.1 GB with Vision input) |

Asteral caps the engine at **19 GB**, which leaves about 5 GB for macOS on a 24 GB Mac. The limit is adjustable in Settings.

**Note:** by default macOS lets the GPU use only part of unified memory, roughly 16–18 GB on a 24 GB Mac. If the plan exceeds that limit, the Context card offers **Raise GPU limit**, which opens Terminal with `sudo sysctl iogpu.wired_limit_mb=<n>`, which you approve with your password. The change resets at reboot.

### When the model doesn't fit: experts stream from the SSD

All three models are mixtures of experts, and most of their weights are experts, of which each token uses only a few. When a model doesn't fit, under the GPU limit or your memory ceiling, Asteral streams experts from the SSD, in the spirit of Strata. **Settings → Engine → Stream experts from the SSD when the model doesn't fit** is on by default; turned off, the engine doesn't start until it fits.

- **How:** the experts of the first N layers stay in the model file instead of GPU memory (llama.cpp `--n-cpu-moe N`), and the CPU runs them. The file is memory-mapped, so macOS keeps as much of it in RAM as it can spare and reads the rest from the drive the `models/` folder is on when a token needs it. Nothing is copied, and the swap file isn't used. Keep `models/` on the internal SSD for speed: an external USB drive is several times slower when RAM runs short.
- **How many layers:** as few as possible. Asteral measures the full plan, then the plan with every expert streamed, estimates N from the difference, measures that, corrects upward and steps back while it still fits. It uses llama.cpp's own code in no-allocation mode: 2–8 measurements of about 2 s.
- **What you see:** the Overview's Context card says how many layers stream and how many GB of experts that is, and the pill reads "Fits · streaming experts". If a higher GPU limit would run the model without streaming, **Raise GPU limit** says so.
- **No GPU expert cache:** llama.cpp's `--moe-cache-mib` keeps hot experts on the GPU, as Strata does. On Apple Silicon, where the GPU and CPU share one memory, it only duplicated them and was slower in every setup tried, so it isn't used.

Measured on the dev Mac (M5 Pro, 48 GB, so everything stayed in RAM and nothing was actually read from the SSD; 200-token answers):

| | Answer speed | 4K-token prompt |
|---|---|---|
| Qwen 4, all on the GPU | 58–64 tok/s | 1,169 tok/s |
| 10 of 40 layers streamed | 48–51 tok/s | 995 tok/s |
| 20 of 40 | 40 tok/s | 837 tok/s |
| 40 of 40 | 23 tok/s | |
| 20 of 40, with a 2 GB GPU expert cache | 29 tok/s | |
| Inkling, all on the GPU | 37 tok/s | 579 tok/s |
| 6 of 24 layers streamed | 33 tok/s | 422 tok/s |
| 12 of 24 | 24 tok/s | 311 tok/s |

Plans from `--print-launch`: Qwen 4 at 132K under a 12 GB limit streams 14 of 40 layers (3.5 GB of experts). **Looped Qwen 4 streams poorly:** llama.cpp's GPU compute buffer grows with every streamed layer when the core layers loop (0.7 GB, then 5.3 GB at 35 layers), so it needs 35 of 40 layers under the same limit. The measurement catches this, so its plan is still exact. Prefer plain Qwen 4 when memory is short.

**Not verified:** speed when RAM is short and experts really are read from the SSD, and anything on the 24 GB M4 Pro.

## Effort: Auto · Low · Medium · XHigh

**Auto** (the default) picks Low, Medium or XHigh once per user turn and keeps it through that turn's tool calls; see Milestone 5 below. Each model's chat template gets the level on its own scale (Qwen 4: low, high, xhigh; Inkling: low, medium, high). Asteral maps each one onto every protocol:

- OpenAI Chat → `reasoning_effort`
- Responses → `reasoning.effort`
- Anthropic Messages → `thinking` + `output_config.effort`

With **Apply to all harnesses** on (the default), your choice wins over whatever an agent asks for. Requests that turn thinking off, such as title or summary calls, stay off. **Cap thinking** bounds the thinking length at 2K tokens for Low and 12K for Medium; XHigh is capped at 16K for Qwen 4 and never capped for Inkling 2 Mini. Changing effort takes effect on the next request, with no restart.

## Auto-compaction

The gateway watches every request. When a prompt passes 85% of the usable window:

1. It keeps the system prompt and the newest 30% of the conversation word for word.
2. It asks the model, with thinking off, to fold the older turns into a structured summary: goal, progress, files and identifiers, decisions, current state, next steps.
3. It cuts only at safe turns, never between a tool call and its result. Anthropic user/assistant alternation is preserved.
4. It remembers the summary by a hash of the turns it covers. Later requests in the same session reuse it unchanged, so the compacted prefix stays byte-identical and the engine's prefix cache keeps hitting. When the session outgrows the window again, the old summary is folded into a new one.
5. If one turn is enormous (a giant tool output), it trims that block in the middle as a last resort.

This works with Chat Completions, Anthropic Messages and Responses (except `previous_response_id` sessions, whose state lives on the server). Each compaction appears under **Activity** and in the `X-Asteral-Compacted: before->after` response header. Thresholds are in Settings.

## Token economy

Before a request reaches the engine, the gateway uses fewer tokens for the same work. It never changes what the model needs to see:

- **Cleaning:** strips terminal colour codes, progress-bar redraws, runs of 8 or more identical log lines and minified mega-lines from tool output. File contents are otherwise untouched, so the model can still quote them exactly for edits.
- **Pruning:** once a session passes half the window, tool outputs and screenshots older than the newest eight are replaced by a one-line note; the model can rerun the tool if it needs one. Pruning happens in blocks of eight, so the prompt prefix stays byte-identical in between and the engine's prefix cache keeps hitting. This postpones the much costlier summary compaction.
- **Economical answers:** one line in the system prompt asks for no preamble, recaps or repeated code.

Asteral Code adds its own saving on top: when the agent re-reads a file that hasn't changed and whose earlier output is still recent, it gets a pointer to that output instead of a second copy (a second request in a row gets the content).

Both settings are under **Token economy**, which also shows roughly how many tokens were saved.

## Images: switching to Qwen-Image-2.1-Turbo

Asteral can pause the text model to draw an image and then continue. Download **Qwen-Image-2.1-Turbo** under **Image generation** in Settings: about 10 GB, made up of a 4-bit denoiser, a 4-bit Qwen3-VL text encoder and the VAE. It runs through [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp) with Metal at 8 steps.

When a client calls `POST /v1/images/generations` (Asteral Code's `generate_image` tool does this when the work needs an image):

1. New text requests wait, and requests already streaming finish first.
2. llama.cpp is stopped (the conversation's KV cache is saved to disk first).
3. stable-diffusion.cpp draws the image in its own process and exits, which frees its memory.
4. llama.cpp is restarted and the conversation's KV cache comes back from disk, so the agent continues where it left off.

```bash
curl http://127.0.0.1:7777/v1/images/generations -H 'Content-Type: application/json' \
  -d '{"prompt":"A calm harbour at dawn, small sailboats, soft pastel light","size":"1664x928"}'
```

The response is OpenAI-shaped (`data[0].b64_json`) plus an `asteral` block with the size, seed, drawing time and how long the text model was paused. Sizes are rounded to multiples of 32 and capped at about 2.4 megapixels for 24 GB Macs.

**License:** Qwen-Image-2.1-Turbo is under the Qwen Research License, which allows research and evaluation only. Commercial use, including images for clients, needs a separate license from Qwen. Have someone with the authority to do so review it before using images commercially.

## Launch (harnesses)

Like `ollama launch`: pick a folder and press **Launch**. Terminal opens with the agent already pointed at Asteral, with the context window and compaction limits set.

Each harness shows its real app icon when the app is installed, otherwise a coloured initial.

**Launch** (Terminal opens the agent already connected):
- **Asteral Code**: opens the app.
- **Claude Code**: `ANTHROPIC_BASE_URL`, model `asteral`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW`.
- **Codex CLI**: a custom `asteral` provider (Responses API), `model_context_window`, `model_auto_compact_token_limit`.
- **OpenCode**: an inline provider config with Low/Medium/XHigh variants and context/output limits.
- **CodeWhale (formerly DeepSeek TUI)**: its OpenAI-compatible route from environment variables.
- **Aider**: OpenAI-compatible base URL.

Launch never writes to the agents' own config files.

**Setup** (copy-paste config): OpenClaw (`models.providers`), Hermes Agent and Hermes Desktop (custom endpoint), Cline,
Continue, Zed, Open WebUI and other chat apps, and the OpenAI/Anthropic SDKs and curl. ChatGPT is listed too, with
why it can't connect: the app only talks to OpenAI's servers.

## System prompt

Under **Settings → System prompt**, Asteral adds two things to every request's system prompt, after the harness's own:

- **Quality guidance** (on by default, about 90 tokens): check facts with tools instead of guessing, think through
  edge cases, match the existing style, and verify the result against the whole request.
- **Your instructions**: standing preferences such as a language, tone or house style.

Both stay identical between requests, so the engine's prefix cache keeps hitting.

## API

Any OpenAI or Anthropic client works:

```bash
curl http://127.0.0.1:7777/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"asteral","stream":true,"messages":[{"role":"user","content":"Hello"}]}'
```

Routes: `/v1/chat/completions`, `/v1/responses`, `/v1/completions`, `/v1/messages`, `/v1/messages/count_tokens`, `/v1/images/generations` (when the image model is installed), `/v1/models`, `/health`, `/asteral/metrics` (live numbers as JSON) and `/asteral/metrics/stream` (the same, streamed twice a second), `/asteral/kv/warm` (restore a session's KV cache), and for Asteral Code `/asteral/ignite` (start the engine) and `/asteral/model` (`{"model": "inkling"}` or `"qwen"`: switch the model, restarting a running engine) and `/asteral/learning` (the learned preferences: read, add, change, forget; only for programs on this Mac, never for web pages). Responses carry `X-Asteral-Effort` (and `X-Asteral-Effort-Reason` under Auto). Any other path is passed through to the engine. You can set an API key and turn on LAN access in Settings; set a key before sharing on a network.

## Project layout

```
Sources/Asteral/
  AsteralApp.swift          app, window, menu bar, Engine menu
  AppState.swift            orchestration: downloads, verify, start/stop, metrics, Nova's mood
  Core/  Catalog            model/engine facts, pinned versions and hashes
         Hardware           chip, RAM, GPU cores, Metal working set, wired limit
         MemoryPlanner      context ↔ memory math
         Downloader         resumable HTTP + SHA-256
         EngineController   install, launch flags, supervision, readiness
         Harnesses          agent detection, launch scripts, setup snippets
         Settings           persisted preferences
  Gateway/ HTTPServer       HTTP/1.1 on Network.framework (keep-alive, chunked)
           Gateway          routing, auth, model aliasing, effort, streaming proxy
           Compactor        auto-compaction with reusable summaries
           Upstream         chunk-level streaming client
  UI/    Nova (companion), Theme (brand tokens), RootView (sidebar, toolbar, menu bar),
         OverviewPage, ChatPage, LaunchPage, SettingsPage
  SelfTest.swift            --self-test and --gateway-only modes
```

Developer modes:

```bash
.build/debug/Asteral --self-test                                     # logic checks (no XCTest in CLT)
.build/debug/Asteral --gateway-only http://127.0.0.1:8000 llama 135168 7777    # gateway in front of a running engine
.build/debug/Asteral --print-launch qwen4 131072 12                  # plan, measurements, llama-server command (streams experts if needed)
.build/debug/Asteral --snapshot ./shots [--demo] [--dark]           # render every page to PNG
```

## Qwen4-35B-A3B and Looped Qwen 4

**Settings → Model** (and Asteral Code's model menu) also offers two models from `models/Qwen 4/`:

- **Qwen4-35B-A3B** · [`ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF`](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) `IQ3_XXS` (15.5 GB; 14.0 GB on the GPU), its n-gram table `ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf` (21.8 GB, memory-mapped from the disk, never on the GPU or in RAM) and unsloth's `mmproj-BF16.gguf` for vision, all SHA-256 verified. llama.cpp loads the table as the model's second file, so Asteral links it as `…-IQ3_XXS-00002-of-00002.gguf` (the published file keeps its name). Effort: Low → `low`, Medium → `high`, XHigh → `xhigh`; thinking off → `off`. Sampling follows Qwen's model card: thinking mode temperature 1.0, top-p 0.95, top-k 20, min-p 0 (the server's defaults); requests with thinking off get its non-thinking set, temperature 0.7, top-p 0.80, top-k 20, min-p 0, presence penalty 1.5, unless the client sends its own values.
- **Looped Qwen 4** · the same files plus Jason Titus's looped (recurrent-depth) adapter v2.2 (MIT), from [`netprojects/Looped-Qwen4`](https://huggingface.co/netprojects/Looped-Qwen4) `Qwen4-35B-A3B/looped-qwen4-loop.gguf` (94 MB, pinned revision and SHA-256). Layers 12–27 run 3 times from the same weights (`--loop-file … --loop 3`). It answers at about 55% of the plain model's speed and its KV cache is about 1.8× larger; its author's re-test ties plain Qwen 4 overall with about half the thinking on planning and bug fixing, and suggests plain Qwen 4 for olympiad math and competition code. Experimental; image input with the loop is untested upstream.

Both run on a llama.cpp built here from source by `scripts/build-llama-qwen4.sh`: commit `4066b9d` (with Qwen 4 support, #33626) plus `scripts/engine-tools/qwen4exp-loop.patch` from [internet-projects/looped-qwen4](https://github.com/internet-projects/looped-qwen4) (MIT, pinned by SHA-256), into `data/engines/llama-4066b9d-loop/` with its `asteral-measure`. No prebuilt binary is downloaded. Measured on that build (GPU memory, no vision): Qwen 4 14.3 GB at 64K and 15.5 GB at 132K; Looped 15.1 GB at 64K and 17.0 GB at 132K; vision adds 1.1 GB.

## Splash (Qwen4-35B-A3B and Muse Glimmer 1.5)

Settings → Engine (or the engine menu on the Overview card) picks what serves the model: **Auto** (Splash when it is
installed, llama.cpp otherwise; it never installs it by itself), **Splash** (installed the first time if needed) or
**llama.cpp**. Qwen 4, Muse Glimmer 1.5 and Inkling 2 Mini can run on Splash; Tale 4 Deep always uses llama.cpp. A change applies when the
engine restarts. The rest of this section is about Qwen 4, which Splash serves with Splash 1.9.1 (incoai/splash, Apache-2.0) instead of llama.cpp. Splash
keeps attention and the shared weights in memory and streams the routed experts and the n-gram table from the SSD
through whatever the budget leaves. It stores the KV cache as 4-bit nvfp4 (6.4 KB per token, against 13.6 KB at q8_0)
and drafts with its DFlash2 draft (0.79 GB, `incoai/Qwen4-35B-A3B-DFlash2`, downloaded and hash-checked the first
time it's used). It loads the same files in `models/Qwen 4/` as llama.cpp: the first GGUF part, with the n-gram
table linked as the last part.

- **Memory:** Asteral passes `--max-memory` as your ceiling, or less when that much isn't free at start (minus the
  1 GB headroom and 1 GB for the RAM Splash uses outside that budget: its Python server and the engine's own buffers). Splash plans everything inside it. Auto context shrinks the context when its floors don't fit.
- **Folders:** Splash's data, weight cache, Hugging Face cache, pip cache and prompt cache are pointed into
  `data/engine-home/splash` and `data/kvcache`, like the llama.cpp engines.
- **Install:** `scripts/build-splash.sh` makes `data/engines/splash-1.9.1-asteral`, the engine Asteral runs, in about a
  minute with Apple's Command Line Tools. It takes the official 1.9.1 release (126 MB, SHA-256 checked, with its own
  Python, kept unchanged in `data/engines/splash-1.9.1`) and rebuilds its engine from source with
  `scripts/engine-tools/splash-m4.patch`: a faster kernel for M3 and M4 GPUs, and use of macOS's whole GPU limit.
  Splash's own Metal kernels stay the release's, because compiling them needs Xcode; macOS compiles Asteral's when the
  engine starts. A Splash installed with Homebrew is ignored: it can be another version and lacks the Python that
  prepares Muse Glimmer.
- **Status:** Splash runs Muse Glimmer 1.5 here. Qwen 4 on Splash has not been run yet; its draft downloads at its
  first start. Splash publishes no 24 GB figure for Qwen 4.

## Muse Glimmer 1.5

**Settings → Model** (and Asteral Code's model menu) also offers Meta's **Muse Glimmer 1.5** (30B dense, Apache-2.0, released December 18, 2026), from `models/Muse Glimmer 1.5/`:

- [`ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF`](https://huggingface.co/ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF) `IQ3_XXS` (12.6 GB, 3.00 bits per weight; it replaced Unsloth's `UD-Q4_K_XL` on December 22, 2026). DASLab reports 99.7% of the BF16 model's average on AIME25, GPQA-Diamond and LiveCodeBench v6. 9.9 GB goes to the GPU, against 14.9 GB before. The vision projector is Unsloth's `mmproj-…-Q4_K_M.gguf` (1.66 GB; the Q8_0 one before it was 2.06 GB).
- **Engine.** Auto runs it on **Splash 1.9.1** when Splash is installed and the model fits its budget, else on llama.cpp. Each engine has its own DFlash-2 drafter: Splash uses Meta's [INT4 assistant](https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B-INT4-assistant) (1.75 GB; its default BF16 one is 5.5 GB), llama.cpp DASLab's `dflash-…-Q4_K.gguf` (1.65 GB). Neither can load the other's file.
- **Architecture.** It has 52 layers in a [local, local, local, global] pattern, so only the 13 global layers keep a KV entry for every token: 7,072 bytes per token at q8_0, or 0.96 GB at 132K. The other 39 layers attend over a 2,048-token window (59 MB in total). What decides whether it fits is the weights, not the context.
- **Effort.** Low → `low`, Medium → `high`, XHigh → `xhigh`. The template's own levels are low/medium/high/xhigh ("Reasoning strength" 8/32/256/512). Its template has no off switch, so thinking-off requests get `low`. There is no Auto: Auto requests run at XHigh, the model's default.
- **Sampling.** Meta's model card: temperature 1.0, top-p 0.95, top-k 64.
- **llama.cpp build.** Built here from source by `scripts/build-llama-glimmer.sh`. That is commit `b4db4eb`, the merge of #35153, which adds Glimmer 1.5 vision and video; the text model has been supported since Glimmer 1.0. Output goes to `data/engines/llama-b4db4eb/`, with its `asteral-measure`. No patches are applied.

**Speed.** Same prompts (code, prose, a file edit), temperature 1.0, on the M5 Pro dev Mac (20 GPU cores). Not measured on an M4 Pro yet:

| Setup | tok/s |
|---|---|
| Before: UD-Q4_K_XL on llama.cpp, no drafter (code prompt only) | 17.7 |
| IQ3_XXS on llama.cpp, no drafter (code prompt only) | 21.9 |
| IQ3_XXS on llama.cpp, drafting 4 tokens, probabilistic | 33–34 |
| **IQ3_XXS on Splash, 132K context in a 15 GB budget** | **60** |

llama.cpp decodes about as fast with the M4's Metal kernels as with the M5's (34.4 against 35.3 drafting 7 tokens, `GGML_METAL_TENSOR_DISABLE=1`). Splash loses most of its lead there: made to use its M3/M4 kernels on the M5 Pro, it ran the same file at 34 tok/s instead of 55. Its M5 kernels use the GPU's neural accelerators, which an M4 doesn't have.

**Asteral's kernel and copy for M3 and M4 GPUs (December 23, 2026).** Splash checks eight drafted tokens at a time, and 97% of that time is multiplying by the model's weights. An M4's GPU has no neural accelerators, so the work runs on its ordinary math units, and Splash's kernels for that are slow in the 2- and 3-bit formats DASLab's file is mostly made of. Two things help:
- **The kernel** (`chain.metal` in `splash-m4.patch`). It unpacks and scales each weight once for all eight tokens. One feed-forward layer takes 0.45 ms instead of 0.74 in Q3_K, 0.40 instead of 0.70 in Q2_K and 0.49 instead of 0.81 in IQ2_S. It gives the same results: Splash's own accuracy tests pass for all five formats it takes. The other formats keep Splash's kernels, which are faster there. `ASTERAL_KERNELS=off` in the environment turns it off.
- **The copy** (`gguf-embedding-q8.py --m4 <bytes>`). DASLab's weights with the slowest formats re-stored as Q4_K, as many as fit. Asteral makes it the first time (3 to 8 minutes on the M5 Pro) and picks it by memory. Settings → Splash turns it off.

Time for one draft-and-check cycle, on the M5 Pro with its neural accelerators kept out of the weight kernels, as a stand-in for an M4's GPU (it has more and faster cores than an M4 Pro):

| File | Size | Splash 1.9.1 | With Asteral's kernel | Difference from DASLab's file |
|---|---|---|---|---|
| DASLab's (`…-embd-Q8_0`) | 11.4 GB | 128 ms | 101 ms | – |
| `…-M4-vision`, with images | 12.7 GB | 104 ms | 92 ms | perplexity +0.3%, same top word 97.1% |
| `…-M4-text`, without images | 14.4 GB | 95 ms | 86 ms | perplexity +0.4%, same top word 96.7% |

Multiplying alone needs about 68 ms of that cycle at any format, so kernels and formats can't take it much lower. An M4 Pro ran Splash 1.9.1 at 20.5 tok/s with the earlier 11.6 GB copy (121 ms here). Over six 400-token answers at 132K with images on, the same stand-in went from 29.0 to 35.5 tok/s (118 to 93 ms a cycle, the same share of drafted tokens accepted), which suggests about 26 tok/s on that M4 Pro. **The new engine and copy have not been measured on an M4 Pro yet.** Every start writes the Mac's real cycle times to `data/logs/speed.log` ("8:8:" is the one that matters).

**First run on the M4 Pro (December 23, 2026).** 142 ms for a draft-and-check cycle of eight tokens ("8:8:" in `speed.log`), and 24, 27 and 17 tok/s in three answers, against about 20.5 with Splash 1.9.1. The third is the longest conversation.

**IQ2_S (Novel 1.5 Light, December 23, 2026).** DASLab's 2.75-bit file, added as a second choice. **It isn't faster on an M4**, where the GPU's math sets the time and not the size of the weights. Same stand-in as above, timed with empty files that have IQ2_S's exact layout (its answers haven't been tried): 106 ms per cycle for the plain copy against 101 for IQ3_XXS, 91 against 93 with the M4 copy and images, 87 against 86 without images. What it saves is memory: about 1 GB at 132K. DASLab reports 98.1% of the BF16 model's average against 99.7% for IQ3_XXS, and 62 against 69 on DeepSWE (one run each).

**Other Splash settings (December 22, 2026, 64K context, one run each).** The int8 KV format and temperature 0.6 make no difference beyond the noise on code and prose (50–61 tok/s). `--weights auto` has nothing to do: this file has no large 16-bit weights. What does change the wait is effort. Two small coding tasks took 4 s at the template's low, 11 s at medium, 18 s at high (Asteral's Medium) and 19 s at xhigh.

**llama.cpp drafting.** `--spec-draft-n-max 4 --spec-draft-sampling probabilistic`. Four tokens is your choice; it measured 33.5 tok/s against 34.3 at 7 (code, prose, edit, two seeds, M4 kernels), with 55% of the drafted tokens accepted against 35%. In an earlier, shorter test 11 and 15 dropped to 16 tok/s: checking more than 8 tokens at once is much slower on Metal. Splash picks how many drafted tokens to check itself, at every step, and has no fixed setting.

**On a 24 GB Mac.** macOS's default GPU limit differs by Mac: about 17.8 GB was seen on an M4 Pro, and 16 GB is the older two-thirds rule. Splash 1.9.1 stays 1 GB below it; Asteral's build uses all of it, at most your memory ceiling.
- **Splash, text:** 14.9 GB at 132K with the 8-bit KV cache, so it fits the default limit (up to about 155K). 8-bit replaced the model's 4-bit KV on December 22: with a 13K-token prompt more drafted tokens were accepted (4.3 against 3.6 per step, 9 seeds, M5 Pro). It also takes about 1 GB of ordinary RAM.
- **Splash with Vision:** 16.4 GB at 132K with the 8-bit KV, or 17.6 GB with the M4 copy (up to 159K), so both fit a 17.8 GB limit. The Q4 projector is what makes the 8-bit KV fit (Splash allows up to 184K with DASLab's file). Where images don't fit, Splash and Auto start without them and say so.
- **llama.cpp:** 12.7 GB at 132K with the drafter, about 14.5 GB with Vision too. Settings → Engine → Read images on the CPU (`--no-mmproj-offload`) keeps the projector off the GPU: the first image then took 55 s instead of 16 on the M5 Pro. Splash has no such option.
- **The Splash copy.** Splash keeps the token embedding on the GPU, and as BF16 (2.69 GB) the model misses the default budget by 0.2 GB. `scripts/engine-tools/gguf-embedding-q8.py` writes a copy with only that table at Q8_0 (`…-embd-Q8_0.gguf`, 11.4 GB); every other tensor is byte-for-byte the download's. Asteral makes it the first time it's needed. llama.cpp loads the original.
- **Safety stop.** While the engine runs, Asteral reads the Mac's memory twice a second and kills the engine after about two seconds of critical pressure or under 0.5 GB available (at once while it loads).

## Second model: Inkling 2 Mini

**Settings → Model** also offers Thinking Machines' **Inkling 2 Mini** ([`ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF`](https://huggingface.co/ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF) · `Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf`, 11.4 GB, SHA-256 verified; Apache-2.0). This is the quant from IST Austria's DASLab, the makers of GSQ-RCO and of Asteral's Qwen 4 quant. Clients still call it `asteral`. Switching takes effect at the next engine start, and every model and its KV cache stays on disk.

Inkling is a looped mixture-of-experts model: 26.4B parameters, 3.4B active, and 24 layers, of which 6–17 run three times per token.
- **Precision:** the IQ3_S build averages 3.50 bits per weight. It keeps the routers and loop controllers in F32 and attention in Q4_K–Q6_K, puts the experts in IQ1_S–IQ3_S, IQ4_NL and Q2_0, and leaves the token embedding in BF16.
- **Quality:** DASLab reports **99.2%** of the base model's average across AIME25, GPQA-Diamond and LiveCodeBench v6, measured at xhigh effort (98.33 / 86.20 / 79.05 against 99.33 / 86.87 / 79.62).

**Everything stays in memory when it fits.** When it doesn't, its experts stream from the SSD (see "When the model doesn't fit"). Asteral never changes macOS's GPU limit on its own.

| At 132K context (measured) | Size |
|---|---|
| Weights on the GPU (the 0.93 GB BF16 token embedding stays in system memory) | 9.8 GiB |
| KV cache (q8_0 K and V; only 8 global-attention slots grow with context) | 2.2 GiB |
| Compute buffer (512-token batch) | 1.1 GiB |
| Sliding-window KV + state | 0.13 GiB |
| **Total** | **≈ 13.2 GiB** (+0.85 GiB with Vision input) |

If the chosen context doesn't fit under the Mac's GPU limit, the engine doesn't start: Asteral names the largest context that fits, and you lower the slider yourself. It never shrinks the context on its own.

**Measured, not estimated (every model).** The engine build also makes `asteral-measure` (scripts/engine-tools/asteral-measure.cpp): given llama-server's exact arguments, it sets the model, context, DSpark draft and vision projector up with llama.cpp's own code in no-allocation mode (no weights read, no GPU memory reserved, about 2 s) and reports every buffer. Asteral measures whenever a setting changes and again right before starting, tries batch sizes 512, 256 and 128 (the compute buffer grows with the batch), and starts only with one whose measured GPU memory fits the limit and whose GPU + RAM fits what's available. While the engine loads, a safety stop kills it if memory pressure turns critical or under 0.5 GB stays available. The measurement found that the b12720+#32808 build reserved a dense relative-position bias (13 GB of compute at 132K with a 512 batch), which is what froze the Mac at 256K: master merged only the ggml operation of #32740, not Inkling's graph side. `scripts/engine-tools/inkling-indexed-bias.patch` (from the 167ad27 branch) restores it and the build script applies it: compute is 1.1 GB at 132K again, and the whole engine measures 15.3 GB at 132K with vision and DSpark (19.0 GB at 256K).

**Memory is planned for the whole Mac** (every model, since December 22, 2026). The engine may use your memory ceiling, as long as macOS keeps 4 GB of the Mac's RAM and the plan fits the GPU limit. What other apps hold at that moment isn't counted: Asteral assumes they're closed, or that macOS compresses or swaps them. If they aren't, the start can slow the Mac down, so while the engine loads a watchdog stops it if less than 0.5 GB stays available or memory pressure turns critical. Weights llama.cpp memory-maps and keeps off the GPU (token embeddings, Qwen 4's n-gram table) are file-backed and aren't counted. If that doesn't fit, experts stream from the SSD (above) until it does; with streaming off, or when even that isn't enough, the engine doesn't start, or starts with a shorter context when Auto context is on. The Overview page shows the same warning, and its **Memory on this Mac** card shows the Mac's memory live (every 2 s): Locked, Apps in use, Apps idle, Compressed, Cached files and Free, plus swap and memory pressure. Hovering Apps lists the eight apps using the most (helper processes counted under their app); it stays open while the pointer is on it, and a click keeps it open. While the engine is off, a dashed block shows what it would need (plan + 1 GB headroom) and how much app memory macOS would have to compress or move to disk; while it runs, the card shows its Activity Monitor footprint next to the plan. The check came after a start at 256K with DSpark and vision, with many apps open, froze the Mac's screen until macOS restarted (GPU memory can't be compressed or swapped).

**Two engines (December 23, 2026).** Inkling also runs on Splash, from the same download, with [`incoai/Inkling-2-Mini-DFlash2`](https://huggingface.co/incoai/Inkling-2-Mini-DFlash2) (0.99 GB) as its draft. Until then the Engine setting didn't apply to it. Measured on an M5 Pro at 64K with images on, six 400-token answers: **114 tok/s on Splash** (78 for prose to 148 for editing code), against 34 in one answer on llama.cpp. Asteral's launch settings at 132K were checked with an image, a tool call, all four effort levels and a 20,000-token prompt. Under a 17.8 GB limit everything stays in memory at 132K with images. **Not tried on an M3 or M4:** simulated on the M5 Pro, Splash's M4 attention kernel for Inkling writes gibberish, with the official release too. That kernel is written for the M4's own data layout, so the simulation can't show whether it's right on a real M4. If answers there are nonsense, set the engine to llama.cpp.

**Engine: a local llama.cpp build with flash attention for Inkling.** Released llama.cpp (up to b12633) has no Metal flash attention for Inkling's relative-position bias. It builds the bias as a dense table every token, which makes long conversations slow and memory-hungry. Asteral runs Inkling on llama.cpp with the open pull requests [#32740](https://github.com/ggml-org/llama.cpp/pull/32740) and [#32808](https://github.com/ggml-org/llama.cpp/pull/32808), which apply the bias inside the flash-attention kernels.

- **Pinned:** release b12720 (which added Inkling's DSpark draft, [#32218](https://github.com/ggml-org/llama.cpp/pull/32218)) merged with #32808's head `4bc642e`, as commit `69acba1` (fixed author and date, so the merge is reproducible), plus Inkling's indexed-bias graph patch. `scripts/build-llama-inkling.sh` builds it into `data/engines/llama-b12720-pr32808/`. CMake 4.5.1, SHA-256 checked, goes in `data/tools/` and the source in `data/engines/src/`. Nothing is installed on the Mac or on PATH. The older `data/engines/llama-pr32808-167ad27/` is no longer used and can be deleted.
- **Rebuilding:** when the engine is missing (a new Mac, or a copy of just the apps), Asteral builds it itself the first time you start the engine, from the folder's script or the copy inside Asteral.app (several minutes; log in `data/logs/engine-build.log`). Running the script by hand still works.
- **Verified on an M2 Max:**
  - `test-flash-attn-indexed-bias`: 44 cases pass, max error 1.0e-7.
  - `test-backend-ops -o FLASH_ATTN_EXT` on Metal: 5,381 of 5,381 pass.
  - Inkling's answers are correct, including recall at 17.6K tokens.
- **Later:** once llama.cpp ships the fix in a release, switch Inkling to that download.

The model-specific settings are:

- **Flash attention on**, with a q8_0 K and V cache and 512-token batches.
- **`--cache-ram 0`:** llama.cpp's in-RAM prompt cache would compete with the model for a 24 GB Mac's RAM. Asteral keeps the KV cache on disk instead.
- **Sampling:** temperature 1.0, with no top-k or top-p truncation.
- **Effort:** Low goes to Inkling as `low` (0.2), Medium as `medium` (0.7), and XHigh as `high` (0.9, the template's default). **Context:** up to 1M tokens (1,048,576, from the GGUF): the slider goes that far for Inkling, and the memory plan still decides what fits on your Mac. **Auto is off for Inkling**: an Auto request (from any harness) runs at XHigh (0.9), and the Auto choice is hidden in both apps while Inkling is the model. Low and Medium stay available by hand. Qwen 4 keeps Auto. The values come from the chat template in the GGUF; the model card doesn't list them. The template's 0.99 maximum (`xhigh`) isn't used. `X-Asteral-Effort` still reports Asteral's level.
- **Thinking off:** requests where the client turns thinking off get the template's lowest level (`none`), because the template ignores `enable_thinking`.
- **Speculative decoding with DSpark** (Settings → Speed, on by default): DASLab's 3-layer DSpark draft (`dspark-Inkling-2-Mini-Q8_0.gguf`, 0.40 GB, SHA-256 checked, from the same Hugging Face repo) proposes tokens that Inkling checks in one pass (`-md … -ngld 99 -ctkd q8_0 -ctvd q8_0`). Output is the same as without it; only speed changes. The memory plan counts the draft and its KV cache (a "DSpark draft" slice: about 14.1 GB in all at 132K). It downloads at the next engine start; switching it off takes effect at the next start.

**Not verified:** speed on your Mac (with or without DSpark), and the fix itself is an unmerged draft that its author tested on an Apple M5.

## Learning (inspired by Songe's Quick Dream)

Asteral gets to know how you like to work, all on this Mac (idea from [sous-labs/songe](https://github.com/sous-labs/songe); Songe itself isn't used, because it installs outside this folder and runs a second engine).

- **Recording:** the gateway keeps the newest message you write in each request, from any harness, with emails, keys, tokens, secrets and long numbers masked, in `data/learning/learning.json` (at most 400). A message containing `#nolearn`, or a request with the header `X-Asteral-Learn: off`, isn't kept.
- **Dreaming:** when the engine has been idle for 10 minutes, there are at least 3 new messages and the last dream was over 30 minutes ago, Asteral asks the model (at low effort) which lasting preferences and corrections the messages show. Up to 5 are added per dream; one is dropped only when you clearly contradicted it. **Dream now** in Settings runs it at once.
- **Using it:** the preferences that are on go into every request as one system note. The note changes only after a dream or an edit, so the KV cache keeps working between those.
- **Control:** Settings → Learning lists every preference with the words it came from. Switch each on or off, edit, delete, add your own, forget the recorded messages, or turn learning off.
- **Later:** a LoRA trained on the kept messages (Songe's Deep Dream) isn't built yet.

## Milestone 5

Eleven features, built in the order Auto effort, rewind, ASTERAL.md, grammars, verify loop, KV cache, dashboard, screenshots, design tokens, live design preview, Cowork. Each is ticked only because its test passes (`Asteral --self-test`, `Asteral\ Code --m5-test <dir>`).

- [x] **KV cache to disk.** llama.cpp: `--slot-save-path`; Asteral saves the slot when a conversation goes idle, before the engine stops, before an image pause and when the app quits, and restores it when the session is opened again (`/asteral/kv/warm`) or when its next request arrives. Folders are keyed by engine, version, KV format and model hash; other keys are deleted silently. Settings → Engine: on/off, cap (16 GB default), size, Clear cache; least recently used conversations go first. *Measured on this Mac (M2 Max, llama.cpp b12284, the real model):* a 26,097-token conversation took 323 s to first token cold; after an engine restart, restore 1.7 s + first token 0.5 s = 2.3 s, a **99.3% cut**, with identical greedy output (`scripts/kv-acceptance.py`).
- [x] **Auto effort.** Decided once per user turn in the gateway (so every harness gets it), held through the turn's tool loop. Heuristic first (request words, length, attachments, tools, failed checks last turn; about 2.6 ms); ambiguous turns stay with the heuristic (asking the model would evict llama.cpp's one slot). Two failed check rounds escalate to XHigh; plain chat stays Low or Medium; thinking-off requests stay off; Cap thinking applies. Shown in `X-Asteral-Effort`, Activity, on Nova, and with a one-turn override (Overview, and the composer in Asteral Code). 28 of 30 labelled prompts get the intended level (93%). **Prefix cost:** the template writes the effort sentence at the very start of the system prompt, so switching the template's level re-prefills everything: measured 26,121 of 26,121 tokens re-evaluated, 295 s, versus 4 tokens at the same level (`scripts/effort-switch-cost.py`). Auto therefore never switches the template: it stays at Medium (no sentence) and each turn's level travels as that sentence appended to the turn's own message, remembered by message hash so history is rebuilt byte for byte.
- [x] **Checked tool calls.** The gateway validates every call (known tool, JSON object, required fields, types, enums), holding streamed calls back until they're complete, and retries an invalid one once (non-streaming, same prompt, served from the prefix cache); retries are counted on the dashboard. Chat and Messages streams are covered; Responses is validated and counted. 500 scripted calls across six tools, 100 deliberately broken: 0 invalid reached the client, 100 repaired.
- [x] **Live dashboard.** `/asteral/metrics` and its stream; Asteral's Overview (Live) and Asteral Code's Dashboard (Nova's menu, ⌥⌘8). Engine: tokens/s, time to first token, prefix-cache hit rate, disk cache, memory against the cap, queue, image pauses. Gateway: compactions, tokens saved, requests per harness, Auto's choices, tool-call repairs. Agent: the turn, tool calls with durations and failures, verify rounds, context. History in `data/metrics` (numbers only). Updates arrive in under a second.
- [x] **One-click rewind.** A Rewind button under every message (code and conversation; the menu has code-only and conversation-only), Undo last turn in the header (⌥⌘Z), Redo until the next message (⇧⌥⌘Z). Shell commands are snapshotted around each run (APFS clones, kept only for files that changed), so they're undone too, byte for byte. Not undoable, and said so: changes outside the project, installed packages, network effects.
- [x] **Screenshots.** `preview_screenshot`: a page (local server, project file, or the Preview tab's), viewport, full page or one element, desktop or phone width, about 1024 px on the long edge. With vision off it returns the page text and an accessibility outline. One capture of the running preview or simulator rides along with each fix round (setting). Thumbnails in the tool card and Artifacts → Images.
- [x] **Verify loop.** A quick per-file check (syntax and lint) after every edit batch, the project's checks and tests at the end of the turn, then the final review. Failures come back structured: file, line, message, the failing lines, and what the previous attempt changed; your own feedback (rejected hunks, Problems → Fix) uses the same format. The same failure twice changes strategy and escalates Auto to XHigh. Settings: rounds (3), stages, time limit per stage.
- [x] **ASTERAL.md project memory.** ASTERAL.md wins over AGENTS.md and CLAUDE.md; a user-level `data/code/ASTERAL.md` loads in every project; `@path` imports; a subfolder's file loads when Nova first works there, appended to that tool result; `# note` in the chat adds a line; `/memory` opens it; `/init` writes a short one from what it verified. The context meter's popover lists what's loaded. The system prompt is now built once per session (it used to change whenever the project tree did), so nothing earlier in the prompt changes mid-session.
- [x] **Design tokens.** `tokens.json` (color with light and dark, fonts, type scale, spacing, radii, shadows, motion) is the source; `tokens.css` is generated. Export as CSS, JSON or a Tailwind config; the handoff carries all three. `inspect_design` and the canvas's Tokens panel flag raw hex colors, off-scale spacing and unknown font sizes, with one-click swap. Editing a token in the style guide updates open designs in place.
- [x] **Live design preview.** Each write or edit patches the canvas from the file (DOM morph, stylesheet swap) instead of reloading, so scroll, selection and tweaks survive; a file still streaming renders its last complete state every 300 ms, marked as updating; what changed is outlined briefly. A new h1 appears 10 ms after the edit lands, with no reload.
- [x] **describe_video** (added after milestone 5). A precise chronological description of a video for few tokens: frames are picked without a model (FFmpeg scene changes plus one every 2 s through still stretches, near-duplicates dropped by perceptual hash and average color, 448 px on the long edge or 768 with `detail`, capped at the frame budget), speech is transcribed locally with OpenAI's Whisper (skipped without audio), frames are described 8 at a time (overlapping by one, timestamps in text, "say 'unclear' instead of guessing, max 80 words"), each part in its own request so no image stays in any context, and a final text-only pass writes one description. Frames, transcript, notes and the result are cached by the file's hash, so asking again costs nothing. Settings → Agent → Video: frame budget, frame sizes, frames per part, Whisper model. **The tools come from the original projects**, installed into the Asteral folder by `scripts/install-video-tools.sh` (or the Install button): FFmpeg 9.0.2 compiled here from ffmpeg.org's source release (ffmpeg.org publishes source only), and OpenAI's own `openai-whisper` 20250625 package in a private Python environment, with the model from OpenAI's server (Whisper checks its SHA-256). Whisper's dependencies (PyTorch, NumPy, Numba, tiktoken) come from PyPI.
- [x] **Cowork.** A mode of Asteral Code's main window (the chat icon in the title-bar switch, or ⌥⌘K), redesigned around Inkling 2 Mini to work like Claude Cowork ([COWORK_REDESIGN.md](COWORK_REDESIGN.md), [ASTERAL_CODE.md](../ASTERAL_CODE.md#cowork)). You describe the task in your own words (no templates, no schedules); Nova looks at the folder and shows a plan, and nothing changes until you approve it. Then each step runs in a fresh context with the task's notes, and a last step looks at what was written (`look_at`: decks, Word, PDF and Excel drawn as pages for the vision model, with a layout report) and fixes it, at most twice. One task works at a time; others queue. Thirteen tools (`find`, `read_document`, `write_document`, `edit_document`, `look_at`, `use_skill` and the rest); skills in `data/code/cowork/skills`; themed decks with layouts, Word files with real tables, workbooks with sheets and formulas. Every change lands in Changes with Keep and Undo; deleting always asks. Always locked to its folder, no shell, no web or connectors unless enabled for the task. With Qwen loaded, the Cowork home offers to switch to Inkling. Older work chats keep working as they were.

**Tests.** `Asteral --self-test` (gateway logic, including the 500-call tool-call run and the dashboard endpoints) and `Asteral\ Code --m5-test <dir>` (starts its own scripted engine, `scripts/m5-mock.mjs`, and removes everything it creates). Real-engine measurements: `scripts/kv-acceptance.py` and `scripts/effort-switch-cost.py` (llama.cpp and the real model, about 15 minutes, everything in `.scratch`). The scripted engines for `--lock-agent-test` and `--btw-test` are in `scripts/mocks/`.

**Not verified here, and why:**
- Tool-call parse failures with the real model over 500 calls: the 500-call test drives the gateway with scripted calls; no long real-model run.
- Bench pass rate and median fix rounds for the new verify loop: the benchmarks weren't rerun, as asked.
- preview_screenshot describing a CSS change with the real model: tested with scripted calls and pixel checks of the capture, not a model's description.
- Figma variables import: needs a connected Figma MCP server and file.
- describe_video with the real model's vision: tested end to end with a scripted engine and real FFmpeg and Whisper (frames, speech, parts, cache), not with the real model describing frames.
