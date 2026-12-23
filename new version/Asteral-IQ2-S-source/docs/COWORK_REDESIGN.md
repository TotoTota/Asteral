# Asteral Code redesign: Cowork and app layout

Status: **built 2026-12-02, all eight steps.** As built: a 12th and 13th tool (`use_skill`, `look_at`); Excel
formulas and several sheets; Word files written directly (textutil dropped tables); Faster steps as a chip on the
home; the Inkling offer through a new `/asteral/model` endpoint in Asteral; `create_artifact` left out of the task
tools.

Changes since the design was agreed: **projects work like ChatGPT's** (a folder to work in and a place to file
chats; chats can be moved or dragged into one, and chats in a project leave Recents), so the sidebar has a Projects
section instead of a Projects row and project pins. The sidebar's popups (Search, More, Nova) are Asteral panels,
not system glass menus. Customize uses the briefcase icon. Code's side pane starts closed. Once built, this replaces the current Cowork and the current
sidebar layout described in [ASTERAL_CODE.md](../ASTERAL_CODE.md#workspaces).

Goals:

- **Cowork** works like Claude Cowork: you write any task, it plans, works through it and reports back while you
  watch progress. It's built around **Inkling 2 Mini**'s strengths and limits. **No templates.**
- **The whole app** gets a Claude-style layout: one mode switch, one short sidebar, the same shape everywhere.
- **The look stays Asteral's.** Only the layout changes.

## Decisions

1. **Tuned for Inkling, still works on Qwen.** If Qwen is the loaded model, Cowork offers to switch the engine to
   Inkling (that needs an engine restart). If you say no, the task runs on Qwen.
2. **Effort stays XHigh** for Inkling, with no thinking cap (unchanged rule). A per-task **Faster steps** switch, off
   by default, runs routine execution steps at Medium. Planning and checking always run at XHigh.
3. **Approve the plan once.** For a task with changes, you approve the plan, then its changes go through without
   asking one by one. Each change still lands in Changes with Keep / Undo / Undo all. **Deleting always asks.**
4. **Side chat: kept, only while no task runs.** It shares the one engine, so it's disabled (with a note) while a
   task is running or queued.
5. **Existing work chats become finished tasks**, keeping their files, changes and Keep/Undo history.
6. **No templates.** The template sheet, the eight work types and the template suggestions are removed. You write
   the task in your own words, and the agent picks the skill it needs (deck, sheet, document, organize…).
7. **Claude-style layout** for the whole app (below). Design moves into the mode switch. Duo, Imagine and Customize
   live in a **More** popup.
8. **Projects are working folders** shared by Cowork, Design and Code (below).
9. **Visual style unchanged:** Nebula palette, type, Nova and pets as in [BRAND.md](../BRAND.md).
10. **No schedules.** Scheduled tasks are removed: no Scheduled row, no schedule chip, no scheduler.

## Unchanged

Locked to the task's folder, no shell in Cowork, no web or connectors unless turned on for the task, the protected
trash, Keep/Undo for every change, and nothing written outside the Asteral folder.

## App layout

```
┌ sidebar ────────────────────────┬ main ─────────────────────────────────────┐
│ ● ● ●          [💬 | 🎨 | </>]   │                                           │
│ + New task                 ⌘N   │         What should we get done?          │
│ Search                          │   ┌─────────────────────────────────────┐ │
│ Projects                        │   │ Describe the task, or drop files    │ │
│ Artifacts                       │   │ [Q3 material] [plug]  Inkling 2  (↑) │ │
│ More  → popup: Imagine, Duo,    │   └─────────────────────────────────────┘ │
│         ─────  Customize        │                                           │
│                                 │                                           │
│                                 │                                           │
│ Pinned                          │                                           │
│  Q3 material                    │                                           │
│    Q3 pitch deck  ⟳             │                                           │
│    View all                     │                                           │
│ Recents                         │                                           │
│  Client kickoff deck       ▭    │                                           │
│  Invoice tracker           ▦    │                                           │
│  Launch poster             🎨   │                                           │
│  Fix login bug            </>   │                                           │
│ ─────────────────────────────── │                                           │
│ Nova  [Inkling · Ready]     ▾   │                                           │
└─────────────────────────────────┴───────────────────────────────────────────┘
```

### Mode switch (title bar)

Three icons: **Cowork** (chat bubble), **Design** (palette), **Code** (`</>`). It decides the home screen and what
**New** makes (New task, New design, New session). The sidebar keeps the same shape in all three modes. It
replaces today's Code | Design switch, the workspace pills, and the sidebar that swapped out per workspace.

### Sidebar

- **Five fixed rows:** New (⌘N), Search, Projects, Artifacts, More. Nothing else is permanent.
- **More** opens a small popup menu (it doesn't expand the sidebar): Imagine, Duo, then a divider and Customize.
  Each opens in the main area, as they do today.
- **Customize** holds connectors (MCP marketplace), skills, pets and the other settings pages that aren't app-wide
  Settings.
- **Pinned:** pinned projects and tasks. A pinned project shows its one or two latest tasks, then **View all**.
- **Recents:** one mixed list of everything (Cowork tasks, designs, Code sessions, images). A small gray icon on
  the right shows the type (deck, sheet, document, design, code, image). A dot marks unseen results and a
  spinner marks a running task. Each row has a ⋯ menu (pin, rename, move to project, delete).
- **Bottom row:** Nova, with the model and engine state as an aqua chip ("Inkling · Ready"). Its menu has start and
  stop engine, switch model, effort, and Settings (⌘,).
- Images and Dashboard (today's library pages) move into Artifacts (as a filter) and the Nova menu.

### Projects

A project is **a folder on your Mac that the agent works in**, as in Claude:

- the **folder**, which every task in the project is locked to;
- its **instructions and memory** (`ASTERAL.md` / project memory), which every task in it reads;
- **all its tasks**, from Cowork, Design and Code, listed together on the project page.

The folder chip in the composer picks the project. A task started without one gets its own folder in
`data/code/cowork/work/` and can be turned into a project later. The **Projects** page lists them with their
latest activity, and **+** adds a folder. Code's separate project menu goes away.

### Home

A centered **"What should we get done?"** (rounded heading) and one composer with chips for **project**,
**connectors** and **Faster steps**, the model name, and the send button. Dropping files or a folder
on it sets the project. No cards or templates under it; at most a rotating example sentence as the placeholder.
Design and Code use the same home, with their own heading and chips.

### Task view

- **Middle:** the conversation. Tool steps fold into one line per step ("Worked 4 min · read 12 files · 3
  changes"), which expands on click. Plan approval appears as a card with **Approve**, **Edit plan** and **Stop**.
- **Right panel (can be collapsed)** with four sections:
  - **Progress:** the plan as a live checklist (from `todo_write`), with the current step and elapsed time.
  - **Outputs:** the viewer (decks as slides, sheets as tables, PDFs, images, HTML), as today's viewer.
  - **Context:** the project folder, files read, connectors and skills used.
  - **Changes:** each change with Keep / Undo, and Undo all.
- **Header:** title, Nova and its state, the model in use, Side chat button.

Code sessions keep their own right panel (Files, Changes, Terminal, Preview…) in the same place.

### Visual style

Unchanged and per [BRAND.md](../BRAND.md): canvas `#FBFAF7` and sidebar `#F4F1EA` (and the dark equivalents),
ink text, lilac for selection, the switch's active icon and the send button, aqua for ready and live states,
butter for busy and attention, rose for errors, SF Pro Rounded for headings, Nova in the bottom row and pets as
today. The layout gets quieter: plain text rows with no boxes, gray section headers, color only for the selection,
status chips, the running spinner and the unseen dot.

## The Cowork loop

1. **Understand:** list the folder and read what matters, in chunks.
2. **Plan:** a checklist of steps, each with what it reads and what it writes. The agent picks the skill here.
3. **Approve:** shown when the plan makes changes. Read-only tasks skip it.
4. **Steps:** each step runs in a **fresh context** with the task, the plan, the step and `notes.md` (the
   agent's running notes for the task, kept in the task's record, not the user's folder). The step adds its
   results to the notes before it ends.
5. **Check:** re-read what was written. Decks, PDFs and documents are rendered to page images and Inkling looks at
   them (cut-off text, empty or overfull slides, figures that don't match the sources), then fixes what it finds.
   At most two fix rounds.
6. **Report:** what was done, where it is, and anything that needs the user.

Tasks run **one at a time** on the engine. More tasks wait in a queue (shown with the spinner and a "Queued" label
in Recents).

## Why this shape for Inkling 2 Mini

- **Short working context.** Most of its layers see a 1,024-token window and only 8 see everything, so long
  transcripts are risky. Fresh-context steps plus `notes.md` keep each request small.
- **One engine slot.** Parallel sub-agents would need more llama.cpp slots and more memory (no SSD streaming, no
  GPU-limit raise). Fresh-context steps run in sequence instead.
- **Fewer tools.** A small model chooses better from fewer tools with strict schemas. ToolGuard and the grammars stay.
- **Vision is already loaded** (about 0.85 GiB in the memory plan), so the visual check costs no extra memory.
- **Long thinking at XHigh** makes progress hard to see, so the Progress checklist and folded steps show where it is.

## Tools (about 10)

| Tool | Notes |
|---|---|
| `find` | Replaces `list_dir`, `glob`, `grep` and `search_documents`: names, patterns or text across the folder |
| `read_document` | Also replaces `read_file`; chunks as today |
| `write_document` | docx, xlsx, pptx, pdf, md, csv; uses the loaded skill's template |
| `edit_document` | Small text edits to md/csv/txt (was `edit_file`) |
| `move_file`, `make_folder`, `delete_file` | As today; delete always asks |
| `find_duplicates` | As today |
| `todo_write` | The plan / Progress checklist |
| `note` | Appends to the task's `notes.md` |
| `look_at` | Renders a document's pages and looks at them (the Check step) |
| `fetch_url` and connector tools | Only with Connectors on |

`describe_video` and `create_artifact` stay available when a skill asks for them.

## Skills

`data/code/cowork/skills/<name>/SKILL.md` plus assets (deck theme and layouts, docx styles, sheet styles).
Built in: **pptx**, **docx**, **xlsx**, **pdf**, **organize**, **notes**, **inbox**, **calendar**. A short list of
skill names and one-line descriptions is in the prompt, and the agent loads the full skill when the task needs it
(this replaces the work types). Decks get a theme and title, section, two-column and figure layouts, instead of
bullets on white. Your own skills go in the same folder and are listed under Customize.

## Migration

- Old work chats (`purpose == "cowork"`) show in Recents as finished tasks, with their files, changes and Keep/Undo
  history. Their folder becomes a project if it's a folder you chose, or stays a task folder if it was made for them.
- `CoworkOptions` keeps its fields and gains `plan`, `approved`, `fasterSteps`, `status` and `notesPath`. Its
  `template` field is still read so old chats show a type icon, but nothing new sets it.
- `WorkType`, `NewWorkSheet`, `CoworkTemplate` and the built-in templates are removed. Saved files in
  `data/code/cowork/templates` are left on disk and no longer shown.
- Scheduling is removed (`CoworkSchedule`, the scheduler started by `startScheduler()`, the schedule options).
  `data/code/cowork/schedules.json` is left on disk and no longer read, so nothing runs on its own.
- Code's projects become Projects. The workspace pills, `AreaSwitch` and the per-workspace sidebars are replaced by
  the mode switch and the one sidebar.

## Build order

1. **Layout shell:** mode switch, the one sidebar (five rows, More popup, Pinned, mixed Recents, Nova row), Projects
   page, the shared home composer. Existing screens plug into it unchanged.
2. **Cowork task model and queue:** status, plan approval, fresh-context steps, `notes.md`, migration of old
   chats, templates and schedules removed.
3. **New tool set** and the approve-plan-once permission rule (delete still asks).
4. **Task view** with the right panel.
5. **Skills** and better pptx/docx/xlsx output.
6. **`look_at`** and the Check step.
7. **Engine switch offer, Faster steps, side chat lock** while running.
8. **Docs and test code** updated. Per the standing rules: no `--self-test` runs and no speed tests unless you ask.
