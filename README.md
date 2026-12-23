# ✦ Asteral

**Run capable AI models on your own Mac, and get real work done with them.**

Asteral is two native Mac apps:

- **Asteral** downloads a model, runs it on your Mac's GPU, and serves it to any OpenAI- or Anthropic-compatible tool.
- **Asteral Code** is a workspace on top of it for coding, everyday work and design, with a small star called Nova.

The model runs on your Mac: no account, no API key, no subscription. It is tuned for a MacBook Pro with **24 GB of memory**.

![Asteral Code: a coding session with its changes beside the chat](docs/code.png)

## What you can do

**Code.** Describe a task. Nova reads the project, edits files, runs your checks and shows every change to keep or undo.
Files, terminal, preview, plan and Git sit in one side panel.

**Cowork.** Ask a question, or hand over work in a folder: documents, spreadsheets, slides, tidying up. Longer jobs get a
checklist, and deleting a file always asks first.

**Design.** Describe a page, deck or prototype, compare a few directions on a board, pick one and refine it.

**Use your favourite tools.** Launch Claude Code, Codex CLI, OpenCode, CodeWhale or Aider already connected to your local model,
or point any compatible app at it.

| Cowork | Design |
|---|---|
| ![Cowork working through a checklist](docs/cowork.png) | ![Two design directions side by side](docs/design.png) |

## Requirements

- A Mac with Apple silicon and macOS 15 or later. The faster Splash engine needs macOS 26.4 or later.
- 24 GB of memory for the default settings (132K tokens of context).
- 13 to 39 GB of free disk space per model, plus about 12 GB if you run Novel on Splash.
- The Xcode Command Line Tools, to build the apps and the llama.cpp engine. Full Xcode isn't needed.

## Get started

There is no ready-made download yet, so you build the apps yourself:

```bash
xcode-select --install
```

```bash
git clone https://github.com/TotoTota/Asteral.git
```

```bash
cd Asteral && ./scripts/build-app.sh
```

```bash
open dist/Asteral.app
```

1. Choose a model in **Settings → Model**.
2. Press **Start engine**. The first start downloads the model, checks it, and sets up the engine. That takes a while.
3. Open **Asteral Code**, or connect another tool from **Launch**.

**On another Mac:** copy both apps from `dist` into the same folder. Asteral keeps its models and data next to the apps, so
when you update, replace only the apps and leave the `models` and `data` folders where they are. The other Mac needs the Command
Line Tools too, because the llama.cpp engine is built there on the first start.

## Models

| In the app | Model | Good for | Download | Memory at 132K |
|---|---|---|---|---|
| **Novel 1.5** | [Muse Glimmer 1.5 30B](https://huggingface.co/ISTA-DASLab/Muse-Glimmer-1.5-30B-GSQ-RCO-GGUF) | Demanding work | 17 GB | 14.6 GB |
| **Tale 4** | [Qwen4-35B-A3B](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) | The hardest problems | 39 GB | 15.5 GB |
| **Verse 2** | [Inkling 2 Mini](https://huggingface.co/ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF) | Everyday tasks | 13 GB | 14.1 GB |

**Novel 1.5 Light**, under More models, is Novel in DASLab's smaller IQ2_S weights: 0.8 GB less, a little less accurate and not faster.
**Tale 4 Deep**, also there, is an experimental version of Tale that is slower and thinks in three passes.

Memory is for text only; reading images needs more. Asteral plans with your memory ceiling and assumes other apps are closed,
so close big ones first. It never changes macOS's GPU limit on its own.

**Speed.** On an M5 Pro with 48 GB, Novel wrote about 60 tokens per second on Splash and 33 on llama.cpp, and Tale about 60 on
llama.cpp. Verse wrote about 114 on Splash and 34 on llama.cpp. An M4 Pro will be slower. [All measurements](docs/ENGINE.md)

**Engines.** Models run on [llama.cpp](https://github.com/ggml-org/llama.cpp), built from pinned source. Novel, Verse and Tale
can also use [Splash](https://github.com/incoai/splash) on macOS 26.4 or later: pick it once in the engine menu on the Overview page and Asteral installs it.

![Asteral's Overview page, with demo numbers](docs/overview.png)

## Connect any app

| | |
|---|---|
| OpenAI-compatible | `http://127.0.0.1:7777/v1` |
| Anthropic-compatible | `http://127.0.0.1:7777` |
| Model | `asteral` |
| Key | `asteral` |

```bash
curl http://127.0.0.1:7777/v1/chat/completions -H 'Content-Type: application/json' \
  -d '{"model":"asteral","messages":[{"role":"user","content":"Hello"}]}'
```

Websites open in your browser can't use this address unless you set an API key in Asteral and give it to them. Pages served from your
own Mac (`localhost`) can.

Asteral also shortens long conversations for you, reuses its cache between requests and picks how hard to think.

## Privacy and safety

- **Local by default.** Your chats and files go to the model on your Mac. Data leaves only through things you use, such as web
  search, Nova's browser, connectors, or downloads.
- **Commands are contained.** Everything Nova runs goes through a macOS sandbox. Leaving it needs your approval each time.
- **Undo.** Projects are checkpointed before each task, and Nova's delete tool moves files to a recoverable trash.
- **Folder lock.** Lock a project and Nova's files and commands stay inside that folder. The web and connectors have their own
  switch.

No sandbox is perfect. [SECURITY.md](SECURITY.md) explains the guarantees and their limits.

## Status

Asteral is an early project, built mainly for one kind of Mac. Expect rough edges:

- The apps are not notarized by Apple, so macOS blocks a copy that was downloaded. To give them to other people, build them with your
  own Apple Developer ID: `ASTERAL_SIGN_IDENTITY` and `ASTERAL_NOTARY_PROFILE` are explained at the top of `scripts/build-app.sh`.
- Splash has been measured on an M5 Pro, not yet on a 24 GB M4 Pro. Tale on Splash is untested.

## Learn more

- [Engine notes](docs/ENGINE.md): memory, engines, models, API and measurements
- [Asteral Code](ASTERAL_CODE.md): every feature in detail
- [Security](SECURITY.md) · [Brand](BRAND.md) · [Benchmark](bench/README.md)

**Run the checks** after building:

```bash
dist/Asteral.app/Contents/MacOS/Asteral --self-test
```

```bash
"dist/Asteral Code.app/Contents/MacOS/AsteralCode" --self-test
```

## License

[Apache License 2.0](LICENSE). Models and engines have their own licenses, so check each one before you use it. In particular,
the optional image model, Qwen-Image-2.1-Turbo, is for research and evaluation only; commercial use needs a license from Qwen.

Built on [llama.cpp](https://github.com/ggml-org/llama.cpp), [Splash](https://github.com/incoai/splash),
[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp), with
models quantized by [DASLab at IST Austria](https://huggingface.co/ISTA-DASLab).
