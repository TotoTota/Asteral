# Asteral Code: plan

Asteral Code is a native Mac app for writing professional code with the local model served by Asteral (Qwen4-35B-A3B, Looped Qwen 4, Inkling 2 Mini or Muse Glimmer 1.5; Qwen3.8-27B until December 12, 2026).

- **Interaction model:** conversation-first, like the Claude Code desktop app. You give a task, the agent works through it with tools, and you review the changes.
- **Editor tools:** Cursor-style, beside the conversation: file tree, editor, inline edit, Tab autocomplete, diff review, terminal.
- **Look:** follows [BRAND.md](BRAND.md): Nebula pastels, with Nova as the companion.

## Why a dedicated harness

The same model, prompt and effort give different results in different harnesses. The difference comes from the system prompt, the tool design, how edits are applied, what context the model sees, and whether work is checked. Asteral Code's harness is written for this exact model:

- **Native tool calling:** tool calls use the model's own trained format, through llama.cpp's parser, with no fragile text protocols.
- **Few, sharp tools:** each tool has a precise description and examples of good use. Errors teach the model how to recover, for example "old_string matched 3 places; add surrounding lines".
- **Robust edits:**
  - exact `old_string → new_string` replacement first;
  - if that fails, a whitespace-tolerant match, and the agent is told it was used;
  - a file must be read before it is edited;
  - files are re-read after an outside change.
- **Verify loop:** Asteral Code detects the project's checks (Swift, Node, Python, Rust, Go, Make). After the agent edits, it runs them and feeds failures back for up to two fix rounds.
- **Planning:** a todo list tool keeps long tasks on track, and plan mode explores read-only and proposes before touching anything.
- **Context:**
  - **Project memory:** reads `ASTERAL.md`, plus `AGENTS.md` and `CLAUDE.md` for compatibility.
  - **Starting context:** a project map and git status at session start.
  - **Tool output:** large outputs are trimmed with their head and tail kept.
  - **Long sessions:** auto-compaction through the gateway, plus `/compact` on demand.
- **Effort per job:** XHigh for agent planning by default, Low for autocomplete and quick inline edits. You set the session's effort in the message box.

## Model names

The apps show Asteral's own names, from one table (`Sources/AsteralBrand/ModelBrand.swift`): **Tale 4** (Qwen4-35B-A3B, for the
hardest problems), **Novel 1.5** (Muse Glimmer 1.5, demanding work), **Verse 2** (Inkling 2 Mini, everyday tasks) and, under
More models, **Tale 4 Deep** (Looped Qwen 4). The picker (⇧⌘I; effort ⇧⌘E) is the same
in every box; hover shows the real model, engine and memory. Ids and the API name `asteral` never change.

## Layout

```
┌ sidebar ─────────┬ conversation ───────────────────────┬ panes ───────────────────┐
│       [ 💬 | </> ] │ Session title              lock  ▯▯ │ [Changes] ▯ ▯ ▯ ▯   ⊟ ✕  │
│ + New session ⌘N │  you: task…                         │  diff review, accept or  │
│ Search           │  Read 5 files, searched twice ›     │  revert per file         │
│ Artifacts        │  ● Edit Login.swift  +12 −3         ├──────────────────────────┤
│ Design Duo Imagine│  Progress: ☑ ☑ ☐                    │ Terminal (zsh)           │
│ Projects/Recents │  [ message…                       ] │ drag a tab to an edge    │
│ Customize        │  [ + mode ▾     context 🎤 Tale 4 ▾] │ to split                 │
│ Nova · Tale 4    │  folder · Local · branch            │                          │
└──────────────────┴─────────────────────────────────────┴──────────────────────────┘
```

The sidebar is shared by every mode (see [Layout shell](#layout-shell)). The window reopens where it was and at the size it had. Its frame is kept in `data/code/window-frame.json`, not in
macOS window restoration, which stays off. If that spot is no longer on a screen, the window is moved onto one and
shrunk to fit.

## Features by milestone

### Milestone 1: agent core (built)

- **App and sessions:**
  - [x] A separate app (`Asteral Code.app`) that shares the brand, Nova and Asteral's local endpoint, and starts Asteral if it isn't running.
  - [x] Projects (any folder) with a session list per project. Sessions are saved in `data/code/` and resume across launches.
- **Agent loop:**
  - [x] Streaming with live thinking, answer text and tool calls.
  - [x] A Stop button.
  - [x] A turn limit.
  - [x] A context meter.
- **Tools:**
  - [x] `read_file`, `write_file`, `edit_file` (with multiple edits), `list_dir`, `glob`, `grep`.
  - [x] `bash`: persistent working directory, timeout, output trimming.
  - [x] `todo_write` and `exit_plan_mode`.
- **Permissions:**
  - [x] Modes: **Ask**, **Accept edits**, **Plan**, **Auto**.
  - [x] Per-call Allow once / Allow for session / Deny cards.
  - [x] Commands that are always risky (rm -rf, sudo, git push, writes outside the project) ask in every mode except Auto.
- **System prompt and memory:**
  - [x] A system prompt tuned for agentic coding (first for Qwen3.8).
  - [x] Project memory files (`ASTERAL.md`, `AGENTS.md`, `CLAUDE.md`).
  - [x] Environment, git status and a project map at session start.
- **Verification:** [x] detect the project's checks, run them after edits, and run auto-fix rounds.
  - [x] Then the project's tests (the package's test script, pytest or unittest, `cargo test`, `go test`, `swift test`, or `.asteral/test.sh`), with failures handed back the same way.
  - [x] Then, at Medium and XHigh, one final review: the agent lists each requirement of the request, checks it against the code and by running it, fixes gaps without touching working code, and ends with a "Verified: …" line.
- **Conversation UI:**
  - [x] Markdown answers and a collapsible thinking section.
  - [x] Tool cards: file reads, edits with a mini diff, command output.
  - [x] A todo checklist and permission cards.
- **Composer:**
  - [x] `@file` mentions, which attach the file.
  - [x] Slash commands: `/clear`, `/compact`, `/init` (writes ASTERAL.md), `/plan`, `/verify`, `/review`, `/btw`.
- **Side pane:**
  - [x] File tree and editor tabs.
  - [x] A native editor with syntax highlighting, line numbers, find and ⌘S. Open tabs reload when the agent edits them.
  - [x] A Changes tab listing every file the session touched, with its diff and Revert.
  - [x] A terminal tab (SwiftTerm, a real zsh).
- **Nova:** [x] mirrors the agent: thinking, answering, running tools (tidying), waiting for permission, napping when idle.

### Milestone 2: review and safety (built)

- [x] Checkpoints on every user turn, with **Rewind** (hover a message) that restores code and conversation, conversation only, or code only. Changes made by shell commands aren't undone.
- [x] Hunk-level **Keep** and **Undo** in the Changes tab, Keep/Undo per file and for everything, and a unified or side-by-side diff.
- [x] Plan mode: a plan card you can approve (and choose how carefully it builds), **edit** before approving, or send back with feedback.
- [x] A sub-agent `task` tool: read-only explorers with their own context that return `path:line` reports. Several run in parallel, with live progress in their cards.
- [x] Background commands (`run_in_background`) for dev servers and watchers. Output streams into the Terminal tab, and the agent reads it with `job_output` and stops it with `job_stop`.
- [x] Image input: attach, paste or drop screenshots and mockups. They are downscaled and stored in `data/code/attachments`, and sent when Asteral's Vision input is on.

### Milestone 3: Cursor features (built; git controls came later, see [Sessions and git](#sessions-and-git))

- [x] **⌘K inline edit** in the editor: select lines (or just place the cursor on one), describe the change, and review the diff inline. Keep it (⏎), retry or discard (esc). It uses Low effort by default, with Medium one click away.
- [x] **Tab autocomplete:**
  - [x] Ghost text from the local model at the end of a line, accepted with Tab and dismissed with Esc.
  - [x] Runs with thinking off.
  - [x] Pauses automatically while any agent is working.
  - [x] Toggle it from the editor's status bar or the command palette.
- [x] **Code index:**
  - [x] Symbols (functions, types, classes) for Swift, TypeScript and JavaScript, Python, Rust, Go, the C family, Java and Kotlin, and Ruby.
  - [x] BM25 ranking over identifier words, boosted by symbol names and paths.
  - [x] Used by `@codebase` in the composer, by a new `search_code` tool for the agent and its sub-agents, and by `@symbol` in quick open.
  - [x] No external embeddings.
- [x] **Problems tab:**
  - [x] Build, type-check and lint output is parsed into clickable problems: clang and swiftc, tsc, ruff, flake8 and eslint, rustc, go and Python tracebacks.
  - [x] **Fix** a single problem, or **Fix all with agent**.
- [x] **Editor polish:**
  - [x] Quick open (⌘P, with `@` for symbols).
  - [x] A command palette (⇧⌘P).
  - [x] Project search (⇧⌘F) with case and regex options and jump-to-line.

### Milestone 4: extensibility and polish (built: MCP, Preview and Settings only)

- [x] **MCP servers:**
  - [x] Over stdio or Streamable HTTP, configured in `.asteral/mcp.json` or `.mcp.json` per project, or `data/code/mcp.json` globally.
  - [x] Tools reach the agent as `mcp__server__tool`.
  - [x] Read-only tools and servers marked `"trusted"` run without asking; others ask (or are blocked in Plan mode).
  - [x] Server package caches (npm, pip, uv, XDG) live in `data/code/mcp-cache`.
  - [x] Status, tools, restart and config editing are in Settings.
- [x] **Preview tab:**
  - [x] A web view for local dev servers. It offers the addresses that background jobs print.
  - [x] Has back, forward and reload, and opens the page in your browser.
  - [x] Captures console errors and uncaught exceptions, with **Send to agent**.
  - [x] Stores nothing on disk.
- [x] **Settings (⌘,):**
  - [x] Show Nova.
  - [x] Default mode and effort for new sessions, with per-project overrides.
  - [x] Verification and fix rounds.
  - [x] Editor font size, autocomplete, and send with ⏎ or ⌘⏎.
  - [x] MCP servers.
  - [x] Keyboard shortcut reference.
- Not built, by request: hooks, headless mode, session search and export, usage statistics.

### Milestone 5 (built; tested by `--m5-test <dir>`)

- [x] **Auto effort** in the message box (Auto · Low · Medium · XHigh, Auto by default). The gateway picks the level per user turn; the composer shows it ("Auto · XHigh") and its menu sets a level for the next turn only. A repeated check failure escalates to XHigh.
- [x] **One-click rewind**: a Rewind button under each message (the chevron has code-only and conversation-only), Undo last turn and ⌥⌘Z, Redo (⇧⌥⌘Z) until the next message. Shell commands are snapshotted (APFS clones of what they change), so rewinding restores files they created, changed or deleted, byte for byte. Background jobs aren't snapshotted.
- [x] **ASTERAL.md**: precedence over AGENTS.md and CLAUDE.md, `data/code/ASTERAL.md` for every project, `@path` imports, subfolder files loaded on first use as part of a tool result, `# note` to add a line, `/memory` to open it, a shorter `/init`. The context meter's popover lists what's loaded. Each session's system prompt is built once and kept (mode or lock changes rebuild it).
- [x] **Verify loop**: quick per-file checks after each edit batch (py_compile/ruff, node --check/eslint, swiftc -parse, bash -n, JSON…), project checks and tests at turn end, structured failures with snippets and the previous attempt's diff, a strategy change on a repeated failure. Settings: quick checks, rounds (3), time limit per stage, one screenshot per fix round.
- [x] **preview_screenshot**: any local page, project file or the Preview's page; viewport, full page or element; desktop or phone; text and an accessibility outline when vision is off.
- [x] **Dashboard** (Nova's menu → Dashboard, ⌥⌘8): the gateway's live numbers plus this session's agent: the turn, tool calls with durations, failures, verify rounds, context. Per-session numbers in `data/metrics/code`.
- [x] **Design tokens**: tokens.json per design system (tokens.css generated; existing systems converted), export CSS/JSON/Tailwind, the Tokens panel on the canvas (raw colors, off-scale spacing, unknown font sizes, one-click swap), a token editor beside the style guide that updates open designs live. The builder can read Figma variables when a Figma MCP server is connected.
- [x] **Live design preview**: the canvas patches the page from each written file instead of reloading, renders files still streaming in, and outlines what changed.
- [x] **Cowork** (⌥⌘K): tasks on a folder of documents with Keep/Undo for every change; a mode of the main window, see [Workspaces](#workspaces).
- [x] **describe_video**: key frames picked by FFmpeg (no model), speech by OpenAI's Whisper, parts of 8 frames each in its own request, a text-only final pass, everything cached by file hash. Tools installed from ffmpeg.org's source and OpenAI's package by `scripts/install-video-tools.sh`.

## Asteral Design (Design mode)

Design mode follows Claude Design's workflow, in Asteral's brand and running on the local model. Open it from the sidebar's Design row, with `/design` in Code, or by asking for a design in any chat. Designs show in Recents, and design systems are in Customize.

Be realistic about quality: Claude Design runs on Opus 4.7, while Asteral Design runs on a local model (Qwen 4 or Inkling 2 Mini). The app makes up part of the gap with three things:
- **Design-specific instructions:** a format contract per design kind and craft standards.
- **Automatic layout inspection:** finds overflow, clipping, contrast, tiny text, broken images, mobile overflow and script errors.
- **A look-and-fix pass:** the model sees screenshots of its own work and fixes what's off. This needs Vision input on in Asteral.

### D1 (done)
- [x] **Design kinds:** prototypes, slides (16:9), one-pagers (A4), landing pages, wireframes and social posts, each with a frame contract.
- [x] **Live canvas:** frames are laid out and scaled; prototypes and landing pages switch between desktop, tablet and mobile widths.
- [x] **Present:** full-screen slides, with arrow keys or click to advance.
- [x] **Design systems:**
  - [x] Two built-in systems: Asteral Nebula and Clean neutral.
  - [x] Build new ones from a codebase (read-only) or from notes. Each produces `tokens.css`, `system.md` and a style-guide page.
  - [x] Designs use the system's tokens and rules.
  - [x] **Setup form** like Claude Design's ("Set up your design system"): name (required), blurb, GitHub link (cloned
    shallowly, no hooks), a folder on this Mac, a Figma link, files (fonts, logos, images, documents), a website and
    notes, then **Continue to generation →**.
  - [x] **Generation checklist:** eight stages (sources, README, fonts and tokens, foundations, brand assets,
    components, UI kit, caveats) tick as Nova works; a stopped run can continue.
  - [x] **Review:** each style-guide section gets Looks good / Needs work (Needs work asks Nova to redo only that
    section); the README's caveats are listed. A **missing brand fonts** banner offers Upload fonts….
  - [x] **Draft / Published**, **Default for new designs** (one at a time), Remix, Download as .zip, Duplicate, Show
    in Finder, Delete.
- [x] **Self-check:**
  - [x] `inspect_design` and `look_at_design` tools.
  - [x] One automatic render-and-review pass after every change.
  - [x] **Look & fix** on demand.
  - [x] Screenshot thumbnails in the chat.
- [x] **Exports:** PDF (one page per slide or page), PNG per frame, standalone HTML (everything inlined) and ZIP.
- [x] **Safety:** design chats can only write inside their own folder; the system builder can only write in the system folder. Designs live in `designs/` at the top of the Asteral folder (older ones in `data/code/designs` move there at launch); design systems in `data/code/design-systems`.

### D2 (done)
- [x] Comments pinned to elements on the canvas, sent to the agent with the element's selector.
- [x] Direct text editing on the canvas, written back to the HTML.
- [x] Tweak sliders: the agent exposes CSS variables (tweaks.json), and the canvas shows sliders, color pickers and menus that update live, save to tweaks.css and carry into exports.
- [x] Resizable panes: drag the edge between the chat and the canvas (260 points up to all but 360 of the canvas), or the edge of the side panel (comments, tweaks, tokens) and of a design system's token editor (220–560). Double-click an edge for the default width. Widths are kept in data/code/settings.json.
- [x] "Apply everywhere" for component-wide changes (a toggle on each comment).

### D3 (done)
- [x] **Inputs**, from the chat's **+** menu, by dropping files on the chat, or when creating a design:
  - [x] Images and mockups: copied to `assets/` so the design can use them; Nova sees them when Vision is on.
  - [x] Word, PowerPoint, Excel, PDF, RTF, CSV and text: converted to Markdown in `inputs/` (headings, lists, tables, slide titles, speaker notes, sheets). Images inside Word and PowerPoint files go to `assets/`.
  - [x] Website look: Asteral loads the site offscreen (nothing kept) and records its real colors, fonts, type scale, radii, shadows, buttons, fields, CSS tokens, navigation and outline, plus a screenshot.
  - [x] New design systems can also start from a website.
- [x] **PowerPoint export** for slides, one-pagers and social posts. Each slide carries the design as a picture with all text as real, editable text boxes on top, keeping fonts, sizes, weights, colors, opacity, letter-spacing and line height.
- [x] **Build in code:** packs the design files, screenshots of every frame and a `HANDOFF.md` spec (brief, frames, tokens, tweak values, addressed comments, how to implement) into `data/code/handoffs/`. It then opens a Code session in the project you pick, starting with a plan to approve or building straight away. Code sessions can read handoff bundles without asking.
- [x] **Built-in AI in prototypes:** `await asteral.complete("…")` or `asteral.complete({ system, messages }, { json: true })` calls the local model through Asteral, at low effort. Offscreen renders get a fixed answer so checks stay fast. Exported HTML falls back to Asteral's endpoint on port 7777 when it runs without an API key.

Not planned (cloud-only in Claude Design): Canva export, organization sharing links, group chats.

### The board (December 2026)
- [x] **Frames** (`DesignBoard.swift`, `DesignBoardView.swift`): a design is a board of frames: options, phone and desktop,
  or a set (app, site, social post). Click selects, double-click opens, drag arranges; filter by kind and zoom. Each
  frame has its own HTML files, or shows another frame's page at a phone or tablet width. Older designs open as a board
  with one frame.
- [x] **Options:** "Show me 3 directions" draws quick versions one after another; you pick one and only that one is finished.
- [x] **Select** opens a column with the page's **layers** and the **properties** of what's selected (with nothing
  selected: the controls for the whole frame). Edits go straight into the file, without the model.
- [x] **Checks** show as a small badge on the frame, with Fix. **Test:** `--board-test`.

### Claude Design parity (December 2026)
- [x] **Home** (Design with no design open): a prompt card (attach, website look, design system, Send), a chip that
  opens the new-design panel, and tabs **Recent · Your designs · Examples · Design systems** with thumbnails.
  Right-click a design: Open, Duplicate, Duplicate as template, Delete….
- [x] **New design panel:** Prototype (Wireframe or High fidelity) · Slide deck (Use speaker notes) · From template
  (only your own templates, made with Duplicate as template) · Other (document, landing page, social, animated video).
  Project name required; design system picker defaults to the system marked Default (drafts are labelled).
- [x] **Design skills** (`Agent/DesignSkills.swift`): interactive-prototype, make-a-deck, make-tweakable,
  frontend-design, wireframe, make-a-doc. The composer's + menu has "Skills and design systems" (switching the
  system restyles from the next message).
- [x] **Edit** (inspector): click an element for a card with type, colour, padding, radius, opacity, offset and
  width; changes are live and saved to `edits.css` without a model call. Double-click edits text.
- [x] **Draw:** pin elements, sketch, box areas and add notes on the design (⌥ measures gaps), then **Send to Nova**:
  the marked-up picture (when the model can see) and a list of each mark go into the box.
- [x] **Undo / Redo Nova's passes** (⌘Z, ⇧⌘Z, or the ⋯ menu): the design is kept before each message (last 20).
- [x] **Present** or **Present with speaker notes** (`<aside class="notes">`): a notes window with current and next
  slide, timer and clock; slides go to a second display when there is one.
- [x] **Comments** have checkboxes ("Send N to Nova") and Send now. **Tweaks** with none yet offer **Ideas**.
- [x] **Export:** PPTX editable or as screenshots; the handoff sheet has Asteral Code and Other coding agents (a
  copy-ready prompt and Download .zip).
- [x] A page at Desktop 1440 in a narrow window is scaled to fit, so the canvas and the Tweaks card stay inside the
  window.

### Motion (a Design kind)

Motion design for video, animated by the local model in plain HTML, CSS, SVG and JavaScript. No animation libraries or outside tools: Asteral's own small kit, WebKit and AVFoundation.

- [x] **Motion kit** (`asteral-motion.js`, `MotionKit.swift`): `motion.render(t => …)` is a pure function of time, so playback, scrubbing and export show the same frame for the same t. CSS and Web Animations are synced to the same clock. Helpers: easing curves (including bezier and spring), `tween`, `track`, `envelope`, `set`, masked `split` (words, chars, lines), `drawPath`, seeded `random`.
- [x] **`motion-design` skill** (December 2026, `MotionSkill.swift`): replaces the blocks library and the templates. Pixel-art or dithered motion in one self-contained `index.html` (vanilla HTML, CSS and JS) that defines `window.MOTION` and `window.renderAt(t)`; Asteral renders frame i at t = i / fps. It covers integer scaling, palettes, Bayer and error-diffusion dithering, a timeline helper, a 5×7 pixel font and a checklist. Inlined in Design motion projects; loadable with `use_skill` in Code and Cowork. Canvas pieces get pixel checks (same t gives the same frame, no blank frames, something moves, loops close).
- [x] **`inspect_motion`**: plays the piece at 20 fps and measures it. Reports script errors, frames that depend on real time, starts with no stagger, too much moving at once, dead time, text on screen too briefly, linear moves, pops, clipped text, title-safe, overlaps, off-frame, slow exits, no settle at the end, and each beat in `beats.json` against when it really plays. Motion is measured relative to the parent, so a camera push doesn't hide what the children do.
- [x] **`look_at_motion`** (Vision on): contact sheets labelled with time and scene, plus a motion-path picture (dots every 0.1 s). With `times`, larger single frames.
- [x] **Automatic rounds**: after each change, the inspection runs (up to the fix-round setting, max 3), and only reports with issues go back to the model. In the first round, a fresh-eyes director review (a separate request without the conversation) looks at the pictures.
- [x] **Canvas timeline**: play/pause, scrub, scene blocks, loop, space and arrow keys. Commenting pauses playback.
- [x] **Export**: MP4 (H.264, HEVC) and ProRes 4444 MOV (keeps transparency), rendered frame by frame through AVFoundation, with optional motion blur (5 samples per frame, averaged with Accelerate). Also a poster frame as PNG.
- [x] **Test**: `--motion-test [dir]` (headless, no model) checks the kit, the inspection on a good and a flawed piece, the pictures, frame-exactness, the canvas and all three exports.
- [x] **Pacing** (`Pacing.swift`): a thinking budget per step, enforced by llama.cpp `thinking_budget_tokens` (Settings → Agent → Thinking length). If the model is cut off at the output limit, it continues automatically. Streamed text reaches the transcript about 8× a second. The working row shows a time estimate learned from finished turns (`data/code/turn-times.json`).

## Layout shell

Built from [docs/COWORK_REDESIGN.md](docs/COWORK_REDESIGN.md) (step 1), in `UI/AppShell.swift`. One sidebar keeps the
same shape in every mode:

- **Title bar:** a two-icon switch, **Cowork** (⌥⌘K) · **Code** (⌃⌘0), as in Claude's app. It picks the home screen
  and what **New** makes. **Design** is a sidebar row under Artifacts.
- **Rows:** **New** (⌘N), **Search** (every chat and project), **Artifacts** (one gallery), **Design**, **Duo** (⌥⌘J) and
  **Imagine** (⌥⌘I); Duo and Imagine can be hidden (right-click, or Settings → General). **Customize** (skills,
  connectors, design systems) is at the bottom. Search and Nova's menu open as Asteral panels (solid surface, hairline,
  soft shadow), not system glass menus.
- **Pinned** (right-click → Pin): chats. Pins are in `data/code/pins.json`.
- **Projects ⌄ +:** each project with a chevron that shows its chats (five, then View all), and a count. The grid icon
  opens every project; **+** creates one.
- **Recents:** chats that aren't in a project, newest first, with a type icon on the right, a spinner while one works,
  a clock while it's queued, a lilac hand when it needs you (a plan to approve, a question) and a dot for unseen
  results. Unused "New session" entries stay out. The filter icon picks which chats are listed. Right-click: open beside,
  new window, rename, pin, archive, delete.
- **Nova row:** the pet, and the model and engine state as a chip ("Verse 2 · Ready"). Its panel starts the engine
  and opens the Dashboard and Settings.

**Projects** work like ChatGPT's: a project is a folder Nova works in, and also a place to keep chats together. A
chat is in a project when it works in the project's folder or was moved there (right-click → Move to project, or
drag it onto the project). Moving only files it; a chat keeps working in its own folder. Code projects and the
folders Cowork tasks use join the list by themselves; **Remove from projects** takes one off (its folder and chats
stay). The list and where chats are filed are in `data/code/projects.json`. A project's page lists its chats from
every mode, shows its instructions file (`ASTERAL.md`, `AGENTS.md` or `CLAUDE.md`), and has **New task** and
**Open in Code**. Duo and Imagine keep their own list (agents, imaginations) in a column beside their screen.

### Panes and windows

`UI/Panes.swift`, `UI/SplitView.swift`, `UI/TranscriptView.swift`.

- **Side panel:** the button at the top right of a code session (or ⌥⌘0) shows or hides one panel with a tab for each of
  Changes, Files (with Search and Problems), Terminal, Preview, Plan, Tasks (background jobs and sub-agents) and
  Simulator. ⌥⌘1–9 go straight to one. The split button shows two at once, up to four; or drag a tab onto an edge of the
  panel. Drag the lines to resize; ⌘\ closes the part in use. The layout is kept per project
  (`data/code/layouts.json`). A terminal keeps its shell while it's hidden or moved.
- **Two chats at once:** right-click a chat → open beside, or in a window of its own.
- **Chat shows** (the lines icon in the header): *Normal* folds reading and searching into one line ("Read 5 files, searched twice"),
  *Thinking* also shows the reasoning, *Verbose* shows every step opened.
- **Taking turns:** the engine answers one request at a time. A chat that waits says for whom ("Waiting for “Login fix”").

### Sessions and git

`Agent/GitWork.swift`, `UI/GitBar.swift`. Git runs only when you click.

- **Own copy:** before a session's first message, the place bar offers a git worktree on a branch of its own (in
  `.asteral/worktrees/`), so two sessions can't overwrite each other. **Bring into project…** merges it back. Deleting
  a session whose copy holds work the project doesn't have asks first.
- **Commit, push, pull request** are under the Changes list. Commits take only the files you see there and run in the
  sandbox without internet, commit hooks included. Push and `gh` use your own sign-in, so they run outside it, and are
  refused for a repository that was created during the session. A pull request's checks show when `gh` is signed in.

### Feels like one app

`Desktop/`: `Notifier`, `QuickEntry`, `Dictation`, `MemorySettings`, `Welcome`.

- **The engine starts by itself.** Send a message with the engine off: it shows at once, Asteral starts the engine, and
  Nova answers when the model is loaded. If it can't start, the message goes back into the box with Asteral's reason.
  A model that isn't on this Mac is never downloaded without asking.
- **First launch:** pick a model, see its download size, follow the download, say hello.
- **Notifications** when work is done, stops, or needs an answer, only while you're in another app. They show the chat's
  name and what happened, nothing you or Nova wrote. A click opens the chat. Settings → General.
- **Quick entry** (⌥⇧Space, can be changed or turned off): a small box over any app; what you type starts a conversation.
- **Dictation:** the microphone in the message boxes. Click, speak, click again; the text lands in the box for you to
  check. Whisper writes it down if it's installed (Settings → Agent → Video), else macOS's on-device speech recognition,
  never Apple's servers. The recording is deleted right after; five minutes at most.
- **Memory** (Settings → Memory): what Asteral learned about how you work, to read, correct, switch off, add or forget.
  Asteral keeps it and must be open; its route `/asteral/learning` answers programs on this Mac only.

## Workspaces

Everything Cowork, Duo and Imagine keep is in `data/code/` (`cowork/`, `duo/`, `imagine/`).

### Cowork

- **One conversation** (December 2026): there is no Chat / Cowork switch. You type; a question gets an answer, and work gets
  a short checklist that ticks off. A folder can be attached at any point. Nova shows a plan to approve when it will
  move, overwrite or delete files, or when you ask for one; deleting always asks. The box holds **+** (files, folder,
  web, connectors, skills), the microphone, the model and effort, and send. ⏎ sends, ⇧⏎ adds a line.
- **Web search** (`Agent/WebSearch.swift`): pick a service once in Settings → Web (Exa without a key, Brave with your key,
  or your own SearXNG); nothing is searched before that. The search words go to that service and show in the chat.
  Per folder, from the **+** menu: *Off*, *Search* (find pages, read them and use connectors) or *Full* (also Nova's browser; the default
  in Code, locked or not). Nova opens pages it found or that you gave, and asks before
  any other address. Page text is marked as coming from outside. Commands in a locked folder stay offline. **Test:**
  `--web-test` (`--live` for a real search).
- **How planned work runs:**
  1. **Plan.** The task starts read-only: Nova looks at the folder, writes the steps with `todo_write` and presents
     the plan. Nothing changes before you approve it. **Approve and start** lets the changes go through (deleting
     still asks every time); **Approve, ask before each change** asks for each one; **Keep planning** sends feedback.
     Approving starts the work at once: the plan folds to one line ("Plan approved · 3 steps", click to read it) and
     step 1 begins. If Nova answers with what it's going to do instead of doing it, it gets one automatic nudge to
     start (also at the start of each step).
  2. **Steps.** Each step runs in a fresh context: the model sees the task, the plan, the task's notes and that step,
     not the whole conversation (the transcript still shows everything, and rewind works as before). Nova records
     what later steps need with `note`, and each step's closing summary is added to the notes too.
  3. **Check and report.** A last fresh step re-reads what was written, fixes what's wrong, and reports.

  **Tools** (step 3): new tasks get eleven: `find` (the folder's layout, files by name, or words inside documents),
  `read_document` (any file as text, in chunks), `write_document`, `edit_document` (exact replacements in Markdown,
  CSV, text, JSON or HTML; Word, Excel, PowerPoint and PDF are rewritten with `write_document`), `move_file`,
  `make_folder`, `delete_file`, `find_duplicates`, `todo_write`, `exit_plan_mode` and `note`, plus `describe_video`
  when the folder has videos and `fetch_url` and connectors when they're on. Every change, edits included, is
  snapshotted and listed with Keep and Undo.

  **Skills and documents** (step 5): skills are folders in `data/code/cowork/skills/`, each with a `SKILL.md` (a
  name and a one-line description, then the instructions). The task prompt lists them; Nova loads one with
  `use_skill` in the step that does that kind of work (12 tools in all). Built in: pptx, docx, xlsx, pdf, organize,
  notes, inbox and calendar; they're written once and your edits are kept; **Customize → Skills** lists them,
  opens them, and makes new ones of your own.
  - **Decks** are written in Markdown with layouts: `# Title` (title slide, subtitle lines below), `## Section: …`,
    `## Slide title` (bullets and **bold**), `## Two columns: …` (a `---` line splits the columns), and
    `## Figure: …` with `![caption](image.png)` from the folder. Each layout is drawn in the theme (accent blocks,
    bar, slide numbers) with every piece of text an editable text box; long slides get a smaller size. The theme's
    colors and font are in `skills/pptx/theme.json` (Nebula by default).
  - **Workbooks**: CSV with `## Sheet: Name` lines for several sheets; numbers stay numbers, `=` cells are
    formulas (calculated when the file opens), and the header row is bold, filled, frozen and filterable, with
    columns sized to fit. Reading a workbook back shows a formula that hasn't been calculated yet as the formula.
  - **Word and PDF**: the theme's font and colors, a ruled title, and tables with a filled header row.

  **What it made** (`UI/MadeFiles.swift`): each deck, workbook, document or artifact gets a card in the chat with a small
  preview. A click opens it beside the conversation (in Code: the Files pane, or the Artifacts library): decks drawn as
  slides, workbooks and CSV files as a grid with formulas worked out (first 1,000 rows, 40 columns). Office
  files written by a command get a card too. A deck whose text positions come from a template shows as text cards.

  **Editing there** (`Agent/OfficeEdit.swift`): change cells, a slide's text or a sentence yourself, or select it and ask
  Nova. Only the parts that change are rewritten inside the Excel, Word or PowerPoint file, so formatting, charts and
  pictures stay. Everything made is in one gallery, **Artifacts**. **Test:** `--office-test <dir>`.

  **Checking the work** (step 6): `look_at` draws what a step wrote the way you'd see it and sends the pages to
  the model as images (up to six a call; `pages` picks others): decks slide by slide from the file itself, PDFs page
  by page, and Word, Excel, Markdown and HTML laid out by WebKit and cut into A4-shaped pages. A layout report comes
  with it, and is all there is when Vision is off in Asteral: text running past its box or off the slide, and empty
  slides. The last step looks at every deck, document, PDF and workbook the task wrote and fixes what's wrong, at most
  twice (a file can be looked at three times a step). Word files are written directly as OOXML (headings, lists and
  real tables), since textutil dropped tables.

  **Inkling and effort** (step 7): with Qwen as the model, the Cowork home offers **Switch to Inkling** (Asteral
  restarts its engine on it through `/asteral/model`; with Asteral closed, the choice is saved for its next start; it
  says when Inkling still has to be downloaded) or **Keep Qwen** (remembered). The **Faster steps** chip (the hare)
  runs a task's steps at Medium while planning and the check keep the task's effort (XHigh for Inkling).

  The notes are in `data/code/cowork/notes/<task id>.md`, not in your folder. A message after the task runs with the
  task and its notes in a fresh context. **Queue:** one task works at a time; a task started meanwhile waits
  ("Queued") and starts when the one before it is done, or once the engine is ready after a restart. Work chats from
  before this keep working as they did.
- **Task view** (step 4):
  - **Header:** the task's name, Nova, and where it stands ("Looking and planning", "Plan ready for you", "Step 2 of
    3", "Checking the work", "Done", "Queued"), with the folder and the model.
  - **Conversation** (laid out like Claude's Cowork): once the plan is approved it becomes a **Progress** card in
    the chat, with numbered circles (✓ done, filled while it runs, outlined when next) and a Plan link to read it.
    Each step is a header line ("Step 2 of 3: Write overview.md · 2 min · 1 look"); under it the step's actions form
    a thin timeline, an icon in a circle per action joined by a line, each with a **Result** chip that opens what it
    returned, and "Thought process" rows for the model's thinking. The step that's working is open, finished ones fold
    to their header and closing words (a click flips either). A request for your permission keeps its full card.
  - **Right panel** (the sidebar button folds it away; it stays as you left it): **Progress** (the steps as a
    checklist, the current one with a spinner, what Nova is doing and for how long), **Outputs** (the documents it
    wrote, opened in the viewer below the list; the arrows make the panel wider), **Context** (the folder, the lock,
    web and connectors, the model, instructions files and the files it read) and **Changes** (Keep, Undo, Keep all,
    Undo all). Each section folds; the panel's state is in `data/code/cowork/panel.json`.
  - **Side chat** (the bubble button): a plain chat for anything else, in place of the panel. It shares the engine,
    so it's off while a task works.

  The viewer renders inside Asteral and doesn't use Quick Look, so nothing is cached outside the folder.
- **Connectors:** the work-related MCP servers from the marketplace: Notion, Google Calendar, Outlook & Microsoft
  365, Slack, Linear, GitHub and Canva. Notion Calendar shows Google calendars, so it's managed through Google
  Calendar. There is no Gmail connector yet.
- **Artifacts:** every document the work chats made, newest first, with the viewer.

### Duo

**Layout** (like Claude Duet): one thing on screen at a time. The header has the agent (its avatar, name and
state; click it for the switcher panel with every agent and New agent) and a tab pill: **Chat** (one centred thread,
reports from finished work as cards on top, your messages in the agent's colour and its replies in soft bubbles),
**Tasks** (Active · Up next · Done: a circle, the title and a coloured status like "Working · started 3 min ago",
"Waiting for you" or "Done · 2 h ago", click a row to read the task or the report, and + in the corner for a new one),
**Computer** (the agent's screen framed on its colour, the dock, and "Kitty has control · Take over") and **Made**
(what it produced). The Tasks tab shows how many tasks are waiting.

- **Sidebar:** **Agents +** lists your agents with their characters and state (Working…, Waiting for you, n to do,
  Asleep while the engine is off). **To do** sits at the bottom.
- **New Duo (+):** a name, "Describe it" (the agent's brief: "You are a…, your goal is to…, rules"), and one of
  five original characters (Kitty, Cloud, Bunny, Robot, Sprout) in pixel art, in Nova's pastels. They move with what the
  agent does: idle, thinking, working, waiting, asleep, or something went wrong. Reduce Motion holds them still.
- **The agent's chat:** the header shows the character and name. On the right are **What it made** (files on its
  computer, with the viewer) and **its computer**.
- **Its computer:** a folder, `data/code/duo/computers/<name>_computer` (agents made earlier are renamed to this at launch), with Desktop, Documents and Downloads. The panel
  shows it as a small screen:
  - time and date in the menu bar;
  - a dock with **Files** (browse; drop files or folders to copy them in), **Browser** (keeps nothing on disk) and
    **Terminal** (zsh in the computer, with HOME there). The browser asks sites for their phone layout and zooms
    out pages that are still wider than the window;
  - while the agent works, its live activity: commands and output, pages it reads, files it touches.

  **Take control** works only while the agent isn't working. While you have control the agent starts no to-dos,
  and sending it a message hands control back.
- **How agents work:** the session runs in Auto mode, always sandboxed to its computer (the workspace lock). It
  has the coding tools, documents (read and write docx, xlsx, pptx, pdf), `fetch_url` for the web, and every
  connected MCP server. It's told never to send, accept or change anything outside its computer without your yes,
  and to end each task with **Done / Results / While you were away / Needs you**.
- **To do:** "What should agents do?" with **Add**. Each row has the agent, title, due date and ✕.
  - **Add** asks for a title, the task, an optional due date, and the agent (picked by its character).
  - While the app is open and the engine is on, a free agent picks up its next task (earliest due first), one task
    at a time across agents.
  - When it finishes, the task leaves the list and its report shows on the To do page ("While you were away"), at
    the top of the agent's chat, and as a dot in the sidebar.
- **Not built:** agents don't yet watch mail or calendars by themselves. They use connectors only when working on
  a task or a message.

### Imagine

- **Sidebar:** **Imaginations +** lists the image chats with a thumbnail. **Images** (every result) sits at the
  bottom.
- **Image chat:** the title can be renamed (pencil or double-click). Your prompt shows on the right; the result
  shows on the left with an animated dot-field while drawing (with the elapsed time, or "Frame 2 of 6"). Under each
  result are **Share**, **Edit** and **Download**.
- **Gear (image settings):**
  - **Style:** None, Photo, Illustration, Anime, 3D render, Watercolor, Pixel art, Line art or Cinematic. Each
    adds to the prompt.
  - **Size:** presets up to 1328×1328, 16:9 and 9:16, or any custom size (256–2752 px, multiples of 32, at most
    about 2.4 MP).
  - **Reference:** upload or drop an image. New images start from it (image-to-image, strength 0.75), keeping its
    colors and composition.
  - **Type:** PNG or GIF (3–12 frames).
- **GIFs:** each frame is drawn image-to-image from the one before (strength 0.42), and the frames loop forward
  and back. Expect a gentle morph, not video.
- **Brush edit:** paint over the part to change (+ adds, − removes, with a brush size slider and undo). Then the
  **× selection** chip and "Type what to change" appear. Only the painted part is redrawn (inpainting, strength
  0.9) and the result arrives as a new image in the chat.
- **Engine:** Asteral's `/v1/images/generations` now also takes `image` (base64), `mask` (base64, white = redraw)
  and `strength`, passed to stable-diffusion.cpp as `-i`, `--mask` and `--strength` at the drawn size. The build
  passes; image-to-image, the GIF frames and inpainting haven't been tried with the real model yet.

## Cookies

Every web view in Asteral Code refuses cookies: the Preview tab, Duo's browser, artifacts, design canvases, website
captures and screenshots.
- Nothing is stored on disk.
- Third-party cookies are blocked outright, by a WebKit content rule compiled into `data/code/webkit-rules`.
- Cookie and consent banners are declined automatically: in every frame, a script clicks the banner's "Reject all"
  ("Tout refuser", "Alle ablehnen", "Hylkää kaikki"…), including Google's and the common consent platforms'.
- It only clicks buttons inside something that talks about cookies or consent, so ordinary "Decline" buttons are
  left alone.
- The agent's own `fetch_url` keeps no cookies at all.

## Skills you choose

Type `/` in any box: the commands, then every skill (built-in and your own). `/skill-name what to do` sends the request
with that skill's instructions, so Nova follows it without deciding to load it. The book button in the box lists the
skills too and has Manage skills… (Customize → Skills).

Customize → Skills: each skill has an On/Off switch (a skill that is off is hidden from Nova, the / menu and the book
button) and a ⋯ menu (use it in a new message, show in Finder, remove: your own skills go to the Trash). **Import…**
takes a skill folder or a .zip. **New skill** offers *Create with Nova…* (a Cowork chat running the built-in
`skill-creator` skill: a few questions, then it writes `<name>/SKILL.md`) or a blank SKILL.md.

## Composer: rewind, context, queue and suggestions

- **Rewind list:** `/rewind`, or Esc twice in an empty box, lists your past messages (newest first). Pick one, then
  Restore code and conversation, Restore conversation, Restore code, **Summarize from here** (that message and what
  follows become one summary, earlier messages stay), or Never mind. Arrow keys and ⏎ work.
- **Context meter:** the ring and "NN% context" at the right of the box. Click for the breakdown (system prompt, memory,
  tools, messages, tool results, files and images, free), scaled to the engine's measured count, with Compact and
  Rewind. `/context` prints the same.
- **Queue:** while Nova works, ⏎ queues the message above the box (Edit, Remove). Queued messages go one at a time as
  each turn ends; Stop puts them back in the box. `/btw` still asks a side question without waiting.
- **Suggested prompt:** after a turn, a gray suggestion in the empty box, taken from Nova's closing offer (or "Run the
  tests" / "Commit these changes" after edits). Tab or → accepts it.
- **Questions:** Nova can ask with the `ask_user` tool: a card with 2–4 choices, your own answer, or Skip. Unattended
  runs don't wait: Nova picks the most reasonable choice and says so.
- **Comments on a diff:** in the Changes view (unified), hover a line and press + to comment; "Send N comments to Nova"
  (⇧⌘⏎) sends them as one message, queued if Nova is busy.

## Where a code session works

Under the box of a code session: the folder (click to switch or choose another), Local (it runs on this Mac), and the
git branch.

## Instruction following

Pinned requirements were removed in December 2026: the extra request after every message and the reminders cost
time on a local model without enough benefit. What stays:

- **Task list kept current.** `todo_write` has a short form (`complete: [2], start: 3`) so updating costs a few
  tokens. If three tool batches pass with unfinished tasks and no update, a one-line note on the last tool result
  asks the agent to update the list (appended for good, so the prompt cache keeps hitting).
- **Final review** against your request, at Medium and XHigh, with evidence from running the code.

## Thinking less (Qwen)

- XHigh steps that plan (the first step after your message, or after a tool error or a failed check) can think up to
  16K tokens. Steps that carry on after tool results that worked get 6K (Settings → Thinking length scales both).
- The system prompt tells the model to keep thinking decisive and never write code or the answer in its thinking,
  where Qwen otherwise drafts everything twice.

## Reasoning loops

Local models sometimes circle in their thinking, saying the same things over and over without calling a tool.
Asteral Code watches each step's reasoning and answer as they stream. It flags a loop when at least 40% of the recent
text is sentences repeated three or more times, or when half of its 8-word sequences are repeats. Long thinking that
keeps moving forward isn't affected, and no output cap is added. When a loop is found, the step is stopped and:

1. **It's told to act:** the same step is asked again with a short thinking limit (1.5K tokens), so it acts on what it
   already worked out.
2. **It's restarted with a nudge:** if it circles again, a quick summary of what it had established and what it kept
   circling replaces the loop. The circling text is never sent back. A direct instruction follows ("pick the most
   likely explanation and test it with one tool call"), at Medium effort. On Inkling (llama.cpp) that one request
   also uses the DRY repetition penalty.
3. **You're asked:** "Nova seems stuck in its reasoning". You can type a hint (it becomes the next instruction), let
   it act now, or stop. Unattended runs stop.

Switch: Settings → Safety → Pauses. Every detection is journaled.

## Pets

**The floating companion** (on by default) keeps you informed while you're in other apps:
- **Where it shows:** your pet floats above every app, on every Space and over full-screen apps.
- **What it shows:** what the agent is doing across all open sessions, most urgent first:
  - **Needs your OK**, or a pause or plan waiting (butter);
  - **Thinking** or working ("Editing Login.swift · 2 sessions");
  - **Something went wrong**;
  - **Done** when a task finishes (aqua, until you're back in the app);
  - engine off, or ready.
- **Moving and resizing:** drag it anywhere; its spot is remembered and kept on screen. Resize it from the right-click
  menu (Small to Extra large) or with the Size slider in Settings.
- **Clicking:** a click brings Asteral Code forward with that session on screen.
- **Hiding:** right-click → Hide, or turn it off in Settings. You can also have it show only while Asteral Code is in
  the background, and hide the status bubble.

The pet that follows the agent (floating, and in the conversation, the sidebar and the workspaces) can be changed under
**Settings → General → Companion**:
- **Built in:** Nova or one of the five original Duo characters (Kitty, Cloud, Bunny, Robot, Sprout).
- **Imported:** **Import animation sheet…** takes a PNG, JPEG, WebP or GIF sheet of equal-sized frames, one row per
  state, or a folder with the image and a `pet.json`.
  - The importer guesses square frames, then shows the frame grid over the sheet and a live preview of each state.
  - You set the frame size, speed and pixel-art scaling, and map each state to a row and frame count.
  - The pet is saved to `data/code/pets/<id>/` as `sheet.png` (re-encoded, pixels only) and `pet.json`.
  - Right-click a pet to remove it.

States, from what the agent is really doing:
- `idle`: ready;
- `thinking`;
- `working`: answering, running tools, compacting;
- `waiting`: a permission card, pause or plan waits for you;
- `sleeping`: the engine is off;
- `error`.

Only `idle` is required; a missing state uses it. Reduce Motion shows the first frame.

```json
{ "name": "Fox", "frameWidth": 64, "frameHeight": 64, "fps": 8, "pixelArt": true,
  "animations": { "idle": { "row": 0, "frames": 4 }, "thinking": { "row": 1, "frames": 6, "fps": 10 },
                  "working": { "row": 2, "frames": 6 }, "waiting": { "row": 3, "frames": 2 },
                  "sleeping": { "row": 4, "frames": 2, "fps": 2 }, "error": { "row": 5, "frames": 1 } } }
```

Rows are counted from 0 at the top. An optional `column` starts a strip partway along a row. Sheets are limited to
8192 × 8192 pixels and 40 MB. Asteral (the engine app) keeps Nova.

## Safety (always on)

Every command the agent runs is confined by a per-session macOS sandbox, whether or not the lock is on:
- **Writes:** only inside the project.
- **Reads:** credential stores and Asteral's own data are unreadable.
- **Internet:** only through an allowlist proxy.

The project is checkpointed before each task. The file tools back up, trash and never clobber. A harness-measured
"What changed" card follows each task, with Undo last change, task or session. Leaving the sandbox or writing outside
the project asks you once, every time, in every mode. Mass deletions and loops pause the agent. Hugging Face
SafeAgents filters tool calls in block mode. Details, guarantees and limits: [SECURITY.md](SECURITY.md). Settings → Safety.

## Workspace lock

The lock button in a session's header locks the agent to that project folder. It's set per project, for every
session in it. When on, in any mode, Auto included:

- **File tools** (read, list, search, write, edit, images) refuse paths outside the folder.
- **Commands, background jobs, project checks and sub-agents** run in macOS's own sandbox (Seatbelt, as Codex CLI uses
  on Mac). They can write only inside the folder, read only the folder plus system and developer-tool folders, reach
  only localhost, and can't open other apps. HOME, temp and package caches point to `.asteral/sandbox` in the project.
- **The web, Nova's browser, Figma and connectors (MCP servers) still work**, in Code and Cowork, unless you turn Web down
  or off (+ menu). The lock is for files and commands: search words, and what Nova sends to a page or connector, leave
  this Mac. In Auto, an address Nova wrote itself asks once per session. Connector tools that
  change something still ask first, unless you marked the server as trusted.
- **iOS builds are off**, because they write outside the folder. Artifacts are kept in the project's
  `.asteral/artifacts`.
- **The model is told about the lock**, so it asks for what it needs (an internet install, say) instead of trying.

Tested with the real agent in Auto mode against a scripted model:
- **Refused:** reading `/etc/hosts`, writing `../escape.txt`, `echo > ../leak.txt` and `curl https://example.com`.
- **Still worked:** writing inside, python3, node, git and a localhost dev server.

## Artifacts

**Decks, documents, whiteboards and spreadsheets** (December 2026, `ArtifactKinds.swift`, `SheetFormula.swift`,
`UI/ArtifactViewers.swift`): `create_artifact` takes `kind` deck, doc, whiteboard or sheet with a short source (deck
and doc: Markdown; whiteboard: small JSON of nodes, arrows and notes, positions optional; sheet: CSV with `=` formulas).
Each opens in a native viewer in the Artifacts library: slides with thumbnails, a readable page, a whiteboard you can
pan, zoom and edit, a grid with a formula bar. Exports: PPTX/PDF, DOCX/PDF/Markdown, PNG/SVG, XLSX/CSV. Passing `id`
without content gives the model the current source, including your edits. Available in Code, Cowork and Design.

The agent's `create_artifact` tool makes a standalone page for things better seen than read: reports, dashboards,
charts, diagrams, explainers and small tools.

- It opens in **Artifacts → Pages** (⌥⌘6) when the turn ends, so the chat isn't swapped out while Nova works.
- Passing the same `id` makes a new version, and earlier versions stay viewable.
- The page can export HTML, open the page in your browser, show it in Finder, ask Nova to change it, or delete it.
- Artifacts stay on this Mac in `data/code/artifacts`; nothing is published.

**Editing artifacts** (`UI/ArtifactNova.swift`):
- **Edit with Nova** in every viewer's header (a selection shows as a chip). The request goes to the session that made
  the artifact; while Nova works the field shows progress with Show chat and Stop, and the viewer reloads after.
- **Version history:** each version says You or Nova and when; Restore saves the old one as the newest.
- **Docs:** Read / Edit. Edit is a Markdown editor with autosave; selected text has Edit with Nova and Ask Nova about
  this….
- **Decks:** Present (full screen; arrows, space, click; N shows speaker notes; Esc ends), drag thumbnails to reorder,
  new / duplicate / delete slides, an Edit slide panel with title, text and speaker notes (`Notes:` lines).
- **Sheets:** edit cells in place, select ranges; type `=` and a description, then **Write this formula** (Keep or
  Discard); **Fix with Nova** on formula errors; cells Nova changed are outlined with Undo; Insert chart (bar or line)
  from a range; right-click Ask Nova.
- **Whiteboards:** drag an area, then Ask Nova about this or Turn into a doc or deck; shapes and colours menus.

## Images

**Artifacts → Images** (⌥⌘7) collects every image generated by the image model or pasted, dropped or attached in this
project's sessions and in your designs (marked with the design's name), newest first, filterable by Generated and
Pasted. Open one to see it large, attach it to your next
message, copy it, show it (or the generated project file) in Finder, or jump to its session or design.

## Chat while Nova works

- **Follows the output:** the chat scrolls with Nova's reasoning and answer while you're at the bottom. Scroll up and
  it stays where you are (a "Follow latest" button appears); scroll back to the bottom and it follows again.
- **Timing:** a running clock shows while Nova works, and every finished prompt shows how long it took and when it
  finished ("Worked for 2m 14s · finished 21:10").
- **`/btw <question>`:** a quick side question, even mid-task, with follow-ups. It sees the conversation so far and is answered without
  tools in a card above the composer; Nova keeps working, and neither the question nor the answer joins the
  conversation. It reuses the agent's system prompt so the engine's prompt cache can serve the shared prefix. Esc
  dismisses it.

## Preview opens by itself

- **Address bar:** type an address (`localhost:5173`, `example.com`) to open it, or anything else to search Google.

- **Links:** web links in the chat open in the Preview tab instead of your browser.
- **Finished sites:** when a turn builds or serves a site, the local address from the answer, or the one a new
  background job printed, opens in the Preview.

## Harness tools (December 2026)

Ideas taken from DeepSeek Harness (deepseek-ai/deepseek-harness, MIT) and from Claude Code's public tool reference:

- **apply_patch:** one call changes several files, or several places far apart in one file, in the
  `*** Begin Patch` format. Every file's new text is worked out first, so a hunk that doesn't match changes
  nothing. Hunks are found by their context (exact, then ignoring trailing spaces, then indentation) after the
  `@@` line. Writes go through the same path as edit_file: backups, the Changes tab and checkpoints.
- **Argument checks:** each call is checked against its tool's schema before it runs. Numbers, booleans and
  arrays sent as text are fixed. Anything else comes back as one line per field (`edits[0].new_string is
  missing`), so the model corrects exactly that.
- **Long command output:** output over 30,000 characters is saved whole in `data/code/outputs`. The model gets
  the start, the end and the file's path, and can grep it or read it in parts.
- **web_fetch:** reads a documentation page or text file in coding sessions, after the user approves web access.
- **Figma:** see below.
- **MCP images:** images an MCP tool returns (a rendered frame, a screenshot) go to the model when vision is on.

## Figma

Settings → Figma takes a personal access token you create in Figma (Settings → Security → Personal access tokens,
with File content read access). The agent then gets three read-only tools: `figma_file` (pages, frames, components,
styles), `figma_node` (exact layer specs: size, auto layout, fills, radius, text styles) and `figma_image` (a
rendered frame, which it can look at with vision on). This works on every Figma plan. Figma's MCP servers aren't
used: the remote one accepts only the clients in Figma's MCP catalog (others get HTTP 403), and the desktop one
needs a paid Dev or Full seat. The token stays in `data/code/figma-token` and is sent only to api.figma.com.

The same tools also run as an MCP server: `AsteralCode --figma-mcp` (stdio, protocol 2025-06-18). Settings → MCP
servers → Figma installs it (asking for the token, which it saves to the same file), and any other MCP client on
this Mac can run the command. While it's installed, the built-in copies of the tools are left out so the model
doesn't see them twice.

## MCP marketplace

**Settings → MCP servers → Marketplace** installs ready-made servers into Asteral Code's own `data/code/mcp.json`:

| Server | Source | How it connects |
| --- | --- | --- |
| Figma | Figma (official) | The Figma desktop app's local MCP server |
| Blender | mcp-for-blender | `uvx mcp-for-blender`, with its Blender add-on |
| Canva | Canva (official) | Remote, sign in with your browser |
| Notion | Notion (official) | Remote, sign in with your browser |
| Outlook & Microsoft 365 | Softeria | `npx @softeria/ms-365-mcp-server` (mail, calendar, OneDrive; optional work-account mode) |
| Google Calendar | nspady | `npx @cocal/google-calendar-mcp` with your Google OAuth client file |
| Slack | korotovsky | `npx slack-mcp-server` with a user token (Slack's own server only accepts approved apps) |
| GitHub | GitHub (official) | Remote with a personal access token |
| Linear | Linear (official) | Remote, sign in with your browser |
| Playwright | Microsoft (official) | `npx @playwright/mcp` |
| Context7 | Upstash (official) | `npx @upstash/context7-mcp` |

- **Browser sign-in:** remote servers use the MCP authorization flow: discovery, client registration, PKCE and a
  loopback redirect on 127.0.0.1. Tokens refresh automatically and are kept in `data/code/mcp-auth`, not the
  keychain. Each card shows Connected, Needs you to sign in, or the error, with Sign in, Sign out, Restart and Remove.
- **Local servers** run with their own HOME in `data/code/mcp-home/<name>`, so the tokens and files they save stay in
  the folder. Some services still keep their own sign-in elsewhere: the Microsoft sign-in may use the macOS keychain.
- **Tested:** sign-in was tested against a mock OAuth server. The real services haven't been tried from here.

## Preview tab

**Annotate** (the pencil-and-scribble button in the address bar, also in a Cowork task's browser), like Claude's
browser: hover shows each element's selector; click picks it (a numbered pin); hold ⌥ over another element to measure
the gap to the last picked one; the pen, box and note tools draw on the page; ⌫ removes the last mark, esc leaves.
**Send** puts a screenshot with the marks (when the model can see images) and a list of what was marked (selectors,
text, positions) into the chat box, where you add what to change.

**Nova's browser** (`browser_open`, `browser_read`, `browser_act`, `browser_screenshot`): when a task needs a site,
Nova opens it, reads its text and a numbered list of links, buttons and fields, clicks, types, chooses options,
scrolls and goes back. In Code it uses this tab (it opens by itself); a Cowork task with web access gets its own
browser in the task panel. You can scroll, click and type in it too. It stores nothing on disk, is separate from your
own browser, never types into password fields or types card numbers (it asks you to do sign-ins and payments), asks
before its first page and before clicking or typing unless the session allows it, and in plan mode only reads.
`--browser-test <dir>` checks all of it against a local page.

The web preview identifies as current Safari, so sites serve their modern, responsive pages, and fits fixed-width
pages to the pane automatically. A zoom menu (fit, 50–150%) and a phone-width view (iPhone user agent, 390 px) are
in the address bar.

## iOS Simulator

The **Simulator** tab (⌥⌘5) builds and runs the project's iOS app, as in Claude Code's desktop app.

- **Setup inside the phone:** a two-step checklist, **Install Xcode** (with **Open Mac App Store**) and then
  **Install Simulator** (with **Open Xcode**, for Settings → Components). It checks again every few seconds while the
  tab is open, ticks steps off by itself and switches to the simulator when both are done.
- **With Xcode:**
  - **Build & Run** builds the project's `.xcodeproj` or `.xcworkspace` scheme for the simulator with `xcodebuild`,
    installs the app and launches it.
  - The live screen shows in the same iPhone frame. A bar under it has relaunch app, open in Simulator (for Home,
    gestures and the keyboard), attach the screen to your next message, record the screen, light/dark appearance,
    open a URL, and the **Build** and **App log** consoles, each with **Send to agent**.
  - The device menu has boot and shutdown, new iPhone and iPad simulators, erase, and delete.
- **Tools for the agent:** `ios_build_run` (returns compiler errors), `ios_screenshot` (the agent sees the screen when
  Vision is on) and `ios_logs`.
- **Kept in this folder:** the simulators live in Asteral's own device set (`data/code/simulators`) and builds in
  `data/code/ios-build`, so nothing goes into `~/Library/Developer`. Xcode itself and its simulator runtimes are
  Apple's own installs.
- **Tapping and typing:** Apple's public tools can't send taps to a simulator, so clicking the screen opens that same
  device in Simulator.app.
- **Not tried with Xcode yet:** this Mac has only the Command Line Tools. The tab's no-Xcode state and the parsers
  were tested here; building and running assume a working Xcode.

## Images

When Asteral has its image model installed (Qwen-Image-2.1-Turbo, see [the engine notes](docs/ENGINE.md)), code and design sessions get a
`generate_image` tool. The agent uses it when the work needs real imagery, such as a hero photo for a landing page,
and saves a PNG into the project (for example `assets/hero.png`). The text model pauses for about a minute while the
image is drawn, then the agent continues. With Vision on, the agent also sees the result and can redo it. In Ask mode
it asks first; Accept edits and Auto allow it inside the project. The image shows in the tool card. It isn't part of
Changes or Rewind.

## Benchmark

`scripts/bench.sh` runs eight tasks with hidden checks through the agent at each effort level, plus a speed test,
and writes an HTML report to `data/bench/reports/`. The tasks cover a bug fix, a feature, a refactor, debugging,
writing tests, codebase navigation, new code from a spec and a design. See [bench/README.md](bench/README.md),
including how to add your own tasks.

## Using it

```bash
./scripts/build-app.sh   # builds dist/Asteral.app and dist/Asteral Code.app
open "dist/Asteral Code.app"
```

1. Open a project folder from the sidebar.
2. Pick a mode, a model and an effort in the message box (Ask, Accept edits, Plan, Auto), then describe the task. If
   Asteral's engine is off, it starts by itself.

Tips:

- **Speed versus depth:** use XHigh for planning and hard bugs, and Medium for routine edits.
- **Project memory:** run `/init` once per project to write `ASTERAL.md`. Every session reads it.
- **Project checks:** to control what "verify" runs, add `.asteral/verify.sh`; for the test step, `.asteral/test.sh`.

Developer modes:

```bash
scripts/dev.sh build                                          # debug build that leaves nothing outside the folder
scripts/dev.sh run AsteralCode --self-test                          # edit engine, permissions, globbing, highlighting
.build/debug/AsteralCode --agent-test <dir> <mode> "<task>"   # one headless agent run against Asteral's endpoint
.build/debug/AsteralCode --m2-test <dir>                      # rewind, hunks, sub-agents, jobs, images (needs a scripted mock)
.build/debug/AsteralCode --m3-test <dir>                      # index, search_code, @codebase, inline edit, autocomplete, problems
.build/debug/AsteralCode --d1-test                            # Design mode end to end (needs a scripted mock)
scripts/bench.sh [--effort medium] [--tasks …] [--validate]     # the benchmark (see bench/README.md)
.build/debug/AsteralCode --d3-test [--ai]                     # inputs, PowerPoint export, handoff; --ai needs a mock endpoint on 7777
.build/debug/AsteralCode --m4-test <dir>                      # MCP (stdio, HTTP, permissions), preview console, settings defaults
.build/debug/AsteralCode --work-test <dir> [--shell]           # panes, two chats, worktrees, commits, engine off, notifications
.build/debug/AsteralCode --office-test <dir>                  # Office previews and edits (files from scripts/office-fixture.py)
.build/debug/AsteralCode --board-test                         # Design board
.build/debug/AsteralCode --web-test [--live]                  # web search, the lock, planted pages
.build/debug/AsteralCode --snapshot <out> <dir> [--dark]      # render the window to PNG
```

Everything Asteral Code stores lives in `data/code/`: sessions, file snapshots and settings.


## Plan mode: approving starts the work

Plan and act mode share one system prompt and one tool list, so approving a plan doesn't throw away the engine's
prompt cache (before, the switch made the engine read the whole conversation again before the first edit). The mode
travels with your message instead ("(Plan mode: read-only…)"), and plan mode stays read-only through the
permission rules: every edit, write, delete, build and connector tool that may change things is refused until the
plan is approved, trusted connectors included. After approval the work starts in the same turn; a reply that only
describes what Nova will do gets one nudge to act. Approved plans fold to one line. Return sends and Shift+Return
adds a line in every message box (⌥Return still works).

## Opening, attaching and resizing

- The app opens in Cowork with an empty box; ⌘N starts a new chat there, or a new session in Code.
- **Attaching** (the paperclip in every chat box, always on, or drop files on the box): images go with the next
  message as images (with a note when Vision input is off in Asteral); in Code, a file of the project goes in as an
  `@path` mention so Nova reads it there; any other document (Word, Excel, PowerPoint, PDF, text) goes in as its text.
- **Right panels resize:** drag the line on their left edge (it turns lilac); double-click it to reset. Cowork's task
  panel remembers its width in `data/code/panes.json`; Code's panes are in `data/code/layouts.json`.

## Streaming text fades in

While a reply streams, each new piece of text fades in over about 0.4 s (opacity only, like Claude; the last words finish their fade after the reply ends), drawn by a
SwiftUI text renderer on the paragraph being written. Only the newest pieces animate, the redraw stops as soon as they
settle, finished messages are drawn as before (and selectable again), and nothing animates with Reduce Motion on.
`AsteralCode --snapshot <out> . --fade` draws a reply mid-fade.
