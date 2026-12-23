# Asteral Code: plan for a Claude-desktop experience on local models

Status: **built, December 22, 2026.** Every step in [Order](#order) is done; what that doesn't cover yet is listed there. The
sections below are the plan as approved, with changes marked. How it works now: [ASTERAL_CODE.md](../ASTERAL_CODE.md).

Goal: Asteral Code works like Claude's desktop app, runs on local models, and still looks like Asteral
([BRAND.md](../BRAND.md) unchanged: Nebula pastels, SF Rounded, Nova).

**Sources.** The current code and screenshots of the current build. Anthropic's
[desktop docs](https://code.claude.com/docs/en/desktop) and
[Design guide](https://support.claude.com/en/articles/14604416-get-started-with-claude-design). Still frames from two
video tours: [Futurepedia, Nov 3](https://moderncreator.app/2026-11-03-futurepedia-claude-2-0-is-here-everything-new-in-the-desktop-app)
and [Jay E, Oct 28](https://moderncreator.app/2026-10-28-jay-e-robonuggets-anthropic-just-shipped-claude-2-0-11-desktop-app-updates).
Written tours: [conversations and artifacts](https://agentfactory.panaversity.org/claude-and-chatgpt-2/tour/claude-conversations/)
and [the Code tab](https://agentfactory.panaversity.org/claude-and-chatgpt-2/tour/claude-code-tab/). The videos were not
watched in full, some of their screens look re-created, and everything except Anthropic's pages is second-hand.

## What Claude has, and what is missing

| Claude's desktop app | Asteral Code before this plan | Missing then |
|---|---|---|
| **One conversation** for chat and tasks (Cowork's own tab is gone) | A Chat / Cowork switch you must choose before typing | **Large** |
| Generated files are cards in the chat; a click opens them beside it | ✅ Now the same | Editing the file from there |
| **Web search** in any conversation, plus Research with sources | **No search tool at all.** Only "open this address" | **Large** |
| Design is made from any conversation | A separate place with its own home, chat and list | **Large** |
| A design is a board of several frames; ask for 2 or 3 variations | One page, or slides in a column. No variations, no layers | **Large** |
| One Artifacts gallery: a tile per type, real previews | Three tabs (Documents, Artifacts, Images); some grey icons | Medium |
| **Every control in the message box**: +, mode, model, effort, context ring | Cowork home: yes. Code: split between header and box, **no model picker** | **Large** |
| Right rail: environment, context, connectors, outputs, changes | Cowork has most of it, Code has none | Medium |
| Panes you open together, drag and resize | One side pane, one tab at a time | **Large** |
| Split view, extra windows | One window, one session | Medium |
| Parallel sessions, each in its own git worktree | Sessions share the folder | **Large** |
| Commit, pull request and CI from the app | Diff, Keep / Undo, line comments, `/review` | Medium |
| Sections to group chats, archive, filters | Projects, pins, search | Small |
| Scheduled tasks | Removed on purpose on December 2 | Your call |
| Fork a chat, output styles, Normal / Thinking / Verbose view | None found | Small |
| Voice, open from anywhere, finished notifications | Dock bounce and the floating pet | Medium |
| Computer use | None | Large, later |
| Cloud sessions, phone control, team sharing | None | Left out: they need a server |
| Browser, terminal, simulator, connectors, skills, side question, rewind | All there | None |

Asteral Code also has things these sources don't show for Claude: one-click undo of shell commands, a floating
companion, local image generation, and an automatic verify loop.

## 1. Cowork, redone

**Now:** you pick Chat or Cowork first, then a folder, then Plan first or Just start. Chat has no tools at all, so a
wrong pick is a dead end. The side panel repeats what the chat says.

**New: one conversation that decides for itself.**

- **No Chat / Cowork switch.** You type. A question gets an answer. Work gets a short checklist inside the reply that
  ticks off as it goes. Attach a folder at any point, not only at the start.
- **A plan only when it matters.** Small jobs just run. Nova shows a plan to approve when it will move, overwrite or
  delete files, or when you pick Plan mode. Deleting always asks, as now.
- **Questions as buttons** in the chat, two to four choices plus "Something else".
- ✅ **What it makes shows as what it is.** A card with a real preview in the chat; a click opens the slides or the grid
  beside the conversation. Formulas show their results.
- **Next: edit from there.** Select cells, a slide or a sentence, say what to change, and only that part changes. To do
  this, `write_document` keeps the source (Markdown or CSV) beside the finished file, so an Excel or PowerPoint file
  gets the same editor and version history the artifacts have.
- **One kind of output.** Today there are two: files (`write_document`) and artifacts (`create_artifact`), and the model
  picks. Merge them: everything it makes is an artifact with versions, and in a folder it's also saved as a real file.
- **The right rail** gets the same cards in Cowork and Code: Folder, Context, Connectors, Outputs, Changes. Progress
  moves into the chat. The rail stays closed until there is something in it.
- **Gallery:** Documents, Artifacts and Images become one page, with a row of tiles to start from (Doc, Slides, Sheet,
  Design, Whiteboard, Image, Motion) and real previews below.

Kept from the December 2 redesign: a fresh context per step (it matters on local models), the final check with
`look_at`, skills, Keep and Undo. Changed: "plan approved once, every time" becomes "only when it matters".

## 2. Design, redone

**Now:** its own home, sidebar list and chat. "New design" appears in the sidebar and again on the home, next to a box
that does the same. You choose type, fidelity and design system before you start. A design is one HTML page.

**New: a board, opened from any conversation.**

```
┌ chat ──────────┬ Harbor Coffee ─ All · App · Web · Social ──── Export ┐
│ Make a launch  │  ┌ A ───────┐  ┌ B ───────┐  ┌ C ───────┐           │
│ page           │  │          │  │          │  │          │  Layers   │
│ ┌────────────┐ │  │  hero    │  │  hero    │  │  hero    │  ▸ Hero   │
│ │ 3 options  │ │  │          │  │          │  │          │    Title  │
│ └────────────┘ │  └──────────┘  └── picked ┘  └──────────┘    Button │
│ [ message    ] │  Select · Comment · Draw          Properties         │
└────────────────┴──────────────────────────────────────────────────────┘
```

- **Start anywhere:** "design a…" in any chat, `/design` in Code, or the Design tile. The separate home goes away;
  examples and design systems move to the gallery.
- **A board of frames.** One design holds several frames: three options, phone and desktop, or a whole set (app, site,
  social post). Filter by kind, zoom, arrange. Each frame stays its own HTML file, so today's designs still open, as a
  board with one frame.
- **Variations.** "Show me 3 directions" draws three small, quick versions; you pick one and only that one gets
  finished. A local model makes them one after another, so each appears as soon as it's ready.
- **Edit like a design tool:** a layers list, a properties panel (size, spacing, colour, type), drag, resize and snap,
  several things selected at once. It builds on today's direct editing. A small edit never calls the model.
- **One toolbar at the bottom:** Select, Comment, Draw. Tweaks move into Properties, as sliders for the whole frame.
- **Fewer questions first:** Nova works out type and size. The design system is one chip in the message box.
- **Checks stay, quieter:** layout and contrast problems appear as a small badge on the frame, with Fix.
- **Kept:** design systems, tokens, Figma, motion, every export, handoff to Code.

## 3. Web search, also when locked

**Why it can't today.** Two separate reasons:

1. **There is no search tool.** Nova can only open an address it already knows, in any mode.
2. **The lock blocks the web on purpose.** With the web open, a page containing hidden instructions could tell the
   agent to put your files' contents into an address or a search and send them out. A lock that stops Nova from
   *writing* outside the folder doesn't stop that.

But "locked" now means two things at once, and they should be two settings:

| | Files and commands | Web |
|---|---|---|
| **Folder lock** (as now) | Only this folder; commands have no internet | – |
| **Web: Off** | – | Nothing leaves the Mac |
| **Web: Search** (proposed default) | – | Search, and open results or links you gave. No forms, no typing into pages |
| **Web: Full** | – | Also the browser and connectors |

- Every search shows in the chat with its exact words, because **the search words themselves leave your Mac**. That is
  the risk that remains with Search on, and why Off stays one click away for private folders.
- Commands and scripts stay offline when the folder is locked, whatever the web setting.
- The words from a web page are marked as untrusted text for the model, and an address Nova made up itself (not from a
  result or from you) asks first.
- **Answers list their sources** as small numbered links. "Research" is the same tool with more rounds.
- **Search service: you pick it** in Settings → Web, and nothing is searched before that. Exa works without a key (free,
  rate limited; how long it keeps searches isn't stated), Brave needs your key ($5 per 1,000 searches with $5 free a
  month, card needed; checked December 22, 2026), SearXNG you run yourself.

## 4. Model picker and names

### Names

Claude's names are kinds of writing. Asteral's are too, in short words that are easy to say after "Asteral". (Night music,
stars, jewels, art and nature names were turned down.)

| Claude | Asteral | Runs on | Line in the picker |
|---|---|---|---|
| Fable | **Tale 4** | Qwen4-35B-A3B | For your hardest problems |
| Opus | **Novel 1.5** | Muse Glimmer 1.5 | Most capable for demanding work |
| Sonnet | **Verse 2** | Inkling 2 Mini | Everyday tasks |
| Haiku | No name yet | Nothing yet | Not listed until there is one |

A quick search on December 22, 2026 found Verse.ai (customer messaging), UT Verse (a university's assistant) and NovelAI
(story writing), and no model called Tale. That isn't a trademark check; do one before a public release. They change in one file, `Sources/AsteralBrand/ModelBrand.swift`.

- The number follows the real model's version, so an upgrade shows.
- **Looped Qwen 4** is "Tale 4 Deep", under "More models".
- **The Haiku slot stays hidden until a small model fills it.** Relabelling another model would be misleading.
- "Nova" is left out: it's the companion.
- The taglines are positioning, not measurements. Check them with `Bench` on your own tasks first.

### Picker

```
┌──────────────────────────────────────────┐
│ Novel 1.5                     ● Loaded ✓ │
│ Most capable for demanding work          │
│ Tale 4                                   │
│ For your hardest problems                │
│ Verse 2                                  │
│ Everyday tasks                           │
├──────────────────────────────────────────┤
│ Effort                          XHigh  › │
│ More models                            › │
└──────────────────────────────────────────┘
```

- The same picker everywhere: Code, Cowork, Chat, Design, Duo. Shortcut ⇧⌘I, effort ⇧⌘E (as in Claude).
- Hover shows the honest details: real model, quant, engine, memory needed, tokens per second last measured here.
- **Local difference:** only one model fits in memory, so switching restarts the engine. The picker says so, shows
  loading progress in the row, and waits for a running task to finish.
- Each session remembers its model. Opening one that used another model offers to switch; it never switches by itself.
- The real name stays in the details, Settings and logs, for credit and for debugging.

**Code:** names are written out separately in `Engine.swift`, `AppShell.swift` and `Catalog.swift`. First move them to
one table in `AsteralBrand` (id, brand name, tagline, real name, order) that both apps read. Internal ids
(`qwen4`, `glimmer`, `inkling`) and the API name `asteral` don't change, so settings and other tools keep working.

## 5. One message box

- **Move into the box:** permission mode (left), model and effort (right), as on the Cowork home.
- **Merge** attach, skills, files, connectors into one **+** menu.
- **Remove:** the header's mode and effort controls, the second "Auto" chip, the "⏎ send · ⇧⏎ new line" hint after the
  first few messages. The Send button becomes the round-cornered arrow the home already uses.
- **Header keeps:** title, undo, workspace lock, pane buttons.
- One `Composer` component for all modes. Today the home and the session each have their own.

## 6. Panes and windows

- Replace the single side pane with panes you open together, drag, resize and close: Changes, Files, Terminal, Preview,
  Plan, Tasks (background jobs and sub-agents), Simulator. Search and Problems move into Files.
- Remember the layout per project. ⌘\ closes the focused pane.
- Split view for two sessions, then "Open in new window".
- Transcript view: Normal, Thinking, Verbose. In Normal, a run of read and search steps folds into one line
  ("Read 5 files, searched twice"), which removes most of the card stack in the current chat.

## 7. Sessions and git

- **Worktree** switch when starting a session, kept in `.asteral/worktrees/`, so two sessions can't overwrite each other.
- Archive, rename from the sidebar, filter by status and project.
- Commit, push and open a pull request from Changes, each only when you click it. Show CI status if `gh` is signed in.
- Turn `/btw` into a small side chat that takes follow-ups.
- **Local limit:** the engine answers one request at a time, so parallel sessions take turns. Show the queue honestly
  ("Waiting for Login fix"). Two requests at once cost memory for a second context: test on the 48 GB Mac, not on 24 GB.

## 8. Duo in pixel art

- Redraw Kitty, Cloud, Bunny, Robot and Sprout as 32 × 32 sprites in the Nebula colours, shown at whole-number scale so
  pixels stay sharp.
- Six states each, matching what the app already tracks: idle, thinking, working, waiting, sleeping, error. Two to six
  frames per state, 6–10 frames a second.
- Reuse the pet system: it already plays pixel-art sheets with these six states. `DuoAvatar` keeps its interface and
  draws a sprite instead of shapes, so its 13 uses don't change.
- Agents can also use an imported sheet, so you can add your own characters.
- Duo's waiting and error faces become distinct. Today an error looks like idle.
- **Nova stays smooth.** She's the logo and the brand; pixel art marks "this is one of your agents".
- Draw one character first and approve the style before the other four.

## 9. Feels like one app

- Asteral Code starts the engine quietly on first use, without the yellow "engine is off" banner. Asteral stays the
  engine room (menu bar, memory, downloads).
- First launch: pick a model, see whether it fits this Mac, download, say hello.
- Real macOS notifications for finished, failed and needs-you.
- Quick entry: a global shortcut opens a small box over any app.
- Voice input with the Whisper already used for videos, fully offline.
- Learned preferences (Asteral's Learning) shown and editable in Asteral Code as **Memory**.

## Remove

- Duplicate effort and mode controls (section 5).
- Raw model names outside the details and Settings.
- The Chat / Cowork switch, the separate Design home, and the three Artifacts tabs.
- **More** as a hiding place: Duo and Imagine become sidebar rows you can hide; Customize moves to the bottom.
- The start tiles in an empty Code session once recent projects and sessions can fill that space.

## Leave out

- Cloud sessions, remote control, plan limits, team sharing: they need Anthropic's servers.
- Computer use, for now: it's slow and error-prone with local vision, and it needs broad macOS permissions.
- Anthropic's names, logo, icons and wording. Copy how it works, not its identity.

## Order

| Step | What | Size | Done when |
|---|---|---|---|
| ✅ | Generated decks and sheets show as slides and grids, as cards in the chat | S | Built, see below |
| ✅ 1 | Web search, and the web setting separate from the lock | M | A locked folder can search; a planted "send this file" page fails to get anything out |
| ✅ 2 | Names, picker, one message box | M | Same box and picker in every mode; no raw model names; old settings still load |
| ✅ 3 | Cowork as one conversation | L | No switch; a question and a 10-step task both start from the same box |
| ✅ 4 | One kind of output, editable beside the chat, one gallery | L | Select three cells in an Excel file, ask for a change, only those change |
| ✅ 5 | Design board: frames, variations, layers, properties | L | Three options on one board; old designs open unchanged |
| ✅ 6 | Pixel Duo | M | Five characters, six states, sharp at every size used |
| ✅ 7 | Panes, split view, transcript views | L | Changes, Terminal and Preview open together |
| ✅ 8 | Worktrees, archive, commit and PR | L | Two sessions edit one repo without touching each other's files |
| ✅ 9 | Notifications, quick entry, voice, first launch, Memory | M | Each works offline |

`AppShell.swift`, `ConversationView.swift` and `AgentSession.swift` get split as each step touches them, not in a
separate rewrite.

**Different from the plan:** Design kept its sidebar row, which lists your designs. The panes are one side panel with tabs that can be
split, after a menu of separate panes proved confusing.
Scheduled tasks stayed out.

**Not covered yet:**
- Decks made in PowerPoint that take their text positions from a template show as text cards; dates in workbooks made in
  Excel can show as numbers; formulas that point to another sheet may show an error in the preview (Excel still
  calculates them); long sheets show the first 1,000 rows and 40 columns.
- **Not tried for real:** a 24 GB M4 Pro; whole tasks with a live model; edited files opened in Excel, Word and
  PowerPoint; push and pull requests on GitHub (tested against a local copy and a stand-in for `gh`); dictation, the
  notification banners and the quick-entry shortcut, which need a person at the Mac.

## Decisions taken

1. **Names:** Verse, Novel, Tale.
2. **Web in a locked folder:** the lock covers files and commands only. Search (once a service is picked), Nova's browser and connectors work, in Code and Cowork; Off per folder in the + menu.
3. **Search service:** yours to pick in Settings → Web.
4. **Scheduled tasks:** stay removed.
5. **Git:** commit, push and pull requests are back, each only on a click.
