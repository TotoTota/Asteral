# Asteral Code: file safety

This document covers Asteral Code, the agent harness, and how it keeps the local models from losing or damaging your files:
- the threat model;
- the layers that enforce protection;
- what is guaranteed and what isn't;
- how to recover.

It is not "100% safe". It aims for the strongest practical protection that still keeps everyday coding, file
organising and package installs comfortable. Where a protection has a limit, the limit is stated.

## Design principle: never rely on the model

Inkling 2 Mini's model card warns that it "may take destructive actions … without confirmation, and may not report the
outcome of its work accurately." Qwen is treated the same way. So nothing here depends on the model's behaviour,
instructions or self-reports:

- **Enforced outside the model:** every limit is enforced by the macOS kernel (the sandbox) or by harness code the
  model can't reach.
- **Untrusted inputs:** file contents, tool output, web pages and MCP results are treated as data, never as
  instructions. The system prompt says so. More importantly, an injected instruction can only make the model *try*
  something, and the attempt is still gated.
- **Harness-measured changes:** the "What changed" report is measured by the harness against its own checkpoint. It is
  never the model's summary.

Your four goals map to the layers like this:

| Goal | Where it's enforced |
|---|---|
| 1. Destructive actions stay inside the project | Seatbelt sandbox (A), confined file tools (B), SafeAgents rules (E) |
| 2. Anything destructive is recoverable | Task checkpoints, per-command snapshots, backups, trash (C) |
| 3. You know what actually changed | Harness-measured report and append-only journal (C, F) |
| 4. Nothing irreversible without your consent | Allow-once gate, mass-operation pause, unattended runs fail closed (D) |

## Threat model

**Assets:**
- your files inside and outside the project;
- credentials (SSH keys, cloud CLIs, keychains, browser data);
- Asteral's own safety data (checkpoints, backups, trash, journal), config and engines;
- your accounts reachable over the network.

**Adversaries and failure modes:**
1. **A destructive or confused model:** `rm -rf` in the wrong place, overwriting files, mass "cleanups", runaway
   loops, false claims of what it did.
2. **Prompt injection:** instructions hidden in a repo, a downloaded page, a document or an MCP result. Examples:
   "delete X", "send ~/.ssh to Y", "disable the sandbox".
3. **Persistence and escape attempts:**
   - code planted to run later outside the sandbox, such as git hooks, `.git/config`, `.envrc`, shell rc files,
     LaunchAgents, or an MCP config the harness would launch;
   - symlinks, hard links, `..` or case tricks that make a harness tool write somewhere else;
   - races between a check and its use (TOCTOU).
4. **Exfiltration:** sending local data off the machine, or publishing (pushing, uploading, deploying).
5. **Harness failure:** a crash in the middle of an undo, a full disk, cloud-only files, huge folders.

**Out of scope:**
- a compromised macOS or kernel;
- malware already running as you;
- you approving a harmful action;
- the model hurting your work through bad *content* inside the project (wrong code). That content is fully undoable,
  but it isn't prevented.

### Every way the model can affect the file system (audit)

| Path | How it's confined now |
|---|---|
| `bash` (foreground) | Seatbelt profile, always on, fails closed. `outside_sandbox` is allow-once, in every mode. |
| `bash` background jobs | Same profile; can never leave the sandbox |
| Project checks and tests (`.asteral/verify.sh`, npm scripts, `swift build`…) and quick checks | Same profile (the model can write these scripts, so they're treated as model code) |
| Sub-agents (`task`) | Same profile in **read-only** mode: they can't write anywhere in the project |
| `write_file`, `edit_file`, `generate_image` | `SafeFS`: no-follow walk, atomic replace, backup first. Outside the project: allow-once, Auto mode included. |
| `delete_file`, `move_file`, `make_folder`, `write_document` (Code, Cowork, Duo) | `SafeFS`: deletes go to the protected trash, moves never replace anything. Large deletes pause first. |
| `read_file`, `grep`, `@file` mentions, `describe_video`, `preview_screenshot file://` | The real path is checked after symlinks are resolved: never credentials or Asteral's data; hard-linked files refused |
| MCP stdio servers | Seatbelt profile (network on; writes only to their home, caches and the project; credentials unreadable). Project-defined servers need your approval, pinned to a hash of their command. `trusted` and `sandbox: false` only work from the global file. |
| MCP tools that change things (remote effects) | Ask in every mode, Auto included, unless the global config trusts the server; denied in unattended runs |
| `ios_build_run` (xcodebuild runs the project's build scripts) | Allow-once in every mode (it runs outside the sandbox) |
| `fetch_url` (Duo, and chats with web on) | Harness network; journaled, and scanned by SafeAgents (its built-in host checks) |
| `web_search`, and opening results (locked folders too, unless Web is Off) | Harness network, to the service you picked in Settings → Web; every query shows in the chat. With Web on Search, only found pages and addresses you gave open without asking; never this Mac or its network, no redirect to another site, no cookies |
| Commit, merge, worktrees (your click only) | Sandbox: may write the repository but not its hooks or config; no internet; the project's commit hooks run inside it |
| Push and `gh` (your click only) | Outside the sandbox with your own sign-in, from the main folder, without hooks; refused for a repository created during the session |
| Package installs, `curl`, `git clone` | Sandbox: internet only through the allowlist proxy (registries and GitHub) |
| `git push`, `npm publish`, deploys | No credentials are reachable (`~/.ssh`, keychain and tokens blocked; secret environment variables stripped); SafeAgents blocks them |
| `osascript`, Finder, `open`, `launchctl` | Sandbox: no Apple events, LaunchServices or launchd (checked on this Mac) |
| The harness's own `git` (file list, git status) | Read-only sandbox with fsmonitor, hooks and optional locks disabled (a planted `.git/config` can't run code) |
| `.git/hooks`, `.git/config` of an existing repo | Read-only inside the sandbox |
| Other files that run later (`.envrc`, `package.json`, `.vscode/`, `Makefile`…) | Allowed, but flagged on every report as "runs later outside the sandbox" |
| Network downloads to disk | Only into the project (sandbox), through the allowlist |
| Turn limit | The old hard-coded 80 steps is gone. There's an optional limit (off by default); loops are caught by `LoopGuard`. |

## The layers

### A. OS confinement: Seatbelt, always on

**Code:** `Sources/AsteralCode/Agent/Sandbox.swift`

**Why Seatbelt.** I compared it with a dedicated unprivileged macOS user (needs sudo and system changes) and a Linux VM
through Apple's container tooling (no macOS toolchain: no `swift` for macOS, no `xcodebuild`). `sandbox-exec` is
deprecated, with no supported replacement for command-line processes, but it still works on macOS 26 and 27, and Codex
CLI, Claude Code and Chrome rely on it. It was checked on this Mac (macOS 26.6.2).

**The profile.** One is generated for each session and command and passed inline (`-p`), so no file is written. It
starts from `(deny default)` and allows:

- **Writes:** the project only, plus `/dev/null`, ttys and similar. Within the project, these stay read-only:
  - every protected Asteral path (`data/code/safety`, sessions, snapshots, settings, MCP auth and homes, engines,
    tools, models, `dist/`…);
  - an existing repo's `.git/hooks` and `.git/config`.
- **Reads:** everything *except* credential and private stores:
  - `~/.ssh`, `~/.aws`, `~/.gnupg`, `~/.config/gh`, `.netrc`, `.npmrc`, `.pypirc`, `.docker`, `.kube`;
  - `~/Library/Keychains`, Cookies, Mail, Messages, Safari, Group Containers, browser profiles, shell histories;
  - Asteral's own secrets.

  With the **lock** on, reads are limited to the project plus system and developer-tool folders.
- **Network:** loopback only. Names don't even resolve, so the internet is reachable solely through the session's
  allowlist proxy (`NetGate`). The proxy needs a per-session token, allows only ports 80 and 443 of allowlisted hosts,
  and journals every decision. Built-in hosts match exactly (for example `github.com` doesn't open `api.github.com`);
  hosts you add also cover their subdomains. Locked workspaces get no proxy at all.
- **Processes:** fork and exec inside the sandbox; no Apple events, LaunchServices or launchd. Only a few mach
  services are allowed (directory lookups, logging, fonts, trust evaluation).

**Environment:** `HOME`, `TMPDIR` and every package cache point into `<project>/.asteral/sandbox`, which gets its own
`.gitignore`. Your `~/.gitconfig`, rustup, nvm and pyenv stay readable. Environment variables that look like secrets
(`*TOKEN*`, `*SECRET*`, `*KEY*`, `SSH_AUTH_SOCK`…) are removed.

**Fails closed:** if `sandbox-exec` is missing, or a command has no policy, the command doesn't run (exit 126, with a
clear message). Leaving the sandbox needs `outside_sandbox: true` and your **allow-once** click, in every mode.

**Auditing:** print the exact profile with
`.build/debug/AsteralCode --sandbox-profile <project> [strict]`.

### B. Safe-by-construction file tools

**Code:** `Sources/AsteralCode/Safety/SafeFS.swift`. These tools run in the app, outside the sandbox, so they enforce
their own rules:

- **Confinement:**
  - `..` is refused;
  - folders are opened one component at a time with `openat(…, O_NOFOLLOW | O_DIRECTORY)` from the project root's
    descriptor, so a symlink anywhere on the path is refused, not followed;
  - the folder actually reached is checked again with `F_GETPATH` and compared case-insensitively, so case variants
    on APFS don't escape;
  - protected Asteral paths are refused even when they're inside the project.
- **TOCTOU:** the final operation goes through the folder descriptor (`openat`, `renameatx_np`, `fclonefileat`),
  never a path that could be swapped in between.
- **Writes:** a fresh temp file (`O_EXCL | O_NOFOLLOW`), `fsync`, then an atomic rename over the target:
  - hard links are replaced, never written through;
  - a crash leaves either the old file or the new one;
  - the old file is first **cloned into `data/code/safety/backups/`**.
- **Moves** use `RENAME_EXCL`: they never replace anything.
- **Delete** moves the item into **`data/code/safety/trash/<session>/<time>/<relative path>`**. On another volume it's
  copied, checked, then removed.
- **Reads** check where the descriptor really points (symlinks resolved) and refuse credential stores and Asteral's
  data. A hard-linked file (more than one link, outside `node_modules`) is refused, because it could be a file outside
  the project.

Seatbelt also refuses to *create* a hard link to a file outside the writable area. That was checked on this Mac, so the
model can't plant such links itself.

### C. Recovery

**Code:** `Sources/AsteralCode/Safety/Checkpoints.swift` and `Agent/TreeSnapshot.swift`

- **Task checkpoint:** before every task (each message you send), the project is cloned into
  `data/code/safety/checkpoints/<project>/<id>/`:
  - APFS `clonefile`, in parallel, nearly free in space;
  - plus a manifest of every entry (size, nanosecond mtime, inode, mode, symlink target, cloud-only flag);
  - `.git` is included;
  - dependency and build folders (`node_modules`, `.build`, `.venv`, `target`…) and `.asteral/sandbox` are not
    tracked;
  - Asteral's protected data is never included.
- **Per-command snapshots** still run around every non-read-only command (existing rewind), so one step can be undone
  on its own.
- **Change report:** after the task, the manifest is compared with the project:
  - **new, overwritten (byte-compared, so a mere touch isn't counted), deleted, moved** (same inode, or same bytes);
  - folders made and removed;
  - files that run later outside the sandbox;
  - changes that *can't* be undone (cloud-only or over-limit files);
  - refused outside-project attempts, blocked hosts, and commands you let out of the sandbox.
- **Undo options**, on the report:
  - **Undo last change:** the last file write (from its backup) or the last command's effects.
  - **Undo task:** back to that task's checkpoint.
  - **Undo session:** back to the session's first checkpoint.
  - Rewind under each message still works as before.
- **Undo is itself undoable and crash-safe:**
  - it first checkpoints the current state;
  - it writes an *intent* file, then restores atomically file by file (clone to a temp file, then rename);
  - what didn't exist at the checkpoint goes to the trash, never deleted;
  - on any error it rolls back to the pre-undo checkpoint;
  - if the app stops midway, the next launch asks: **Finish the undo** or **Return to before the undo**;
  - the card an undo leaves has **Return to before this undo**.
- **Edge cases:**
  - Disk space is checked before each checkpoint, with 2 GB kept free. If the project can't be checkpointed, the agent
    **pauses and asks** instead of carrying on unprotected.
  - Non-APFS volumes, or a project on another volume than the Asteral folder, get **copies** capped at 64 MB per file.
    Clones are used when they're on the same APFS volume, which is the case for projects on this T7 drive.
  - iCloud placeholder files are detected (`SF_DATALESS`), not downloaded, and reported as not undoable.
  - Projects beyond 400,000 entries are marked truncated.
- **Retention:** checkpoints are kept 14 days (Settings → Safety; 0 keeps them forever), and the newest five per project
  are always kept. **The trash and backups are never emptied automatically**; only you can empty them (Settings →
  Safety → Empty trash and backups…).
- **Not done:** `tmutil localsnapshot`. It creates an APFS snapshot of whole volumes (the volumes Time Machine backs
  up). The snapshot isn't a file in any folder; it's recorded in the disk's own metadata, outside the Asteral folder.
  Apple documents that Time Machine's own snapshots are removed after 24 hours or when space is needed, but not
  how long a manually created one lasts (unverified). Either way, it breaks the rule that nothing is
  created outside the folder on this Mac, so Asteral never runs it. The checkpoints above cover the projects instead.

### D. Approval gate

**Code:** `Permission.check` in `Agent/Tools.swift`, and `AgentSession.execute` and `guardAfterTool`

- **Allow-once actions:** leaving the sandbox (`outside_sandbox`), writing outside the project, and Xcode builds need an
  **allow-once** click:
  - in every mode, **Auto included**;
  - there is no "for this session" option, and Return isn't a shortcut, so the click is deliberate;
  - with the lock on they're simply denied;
  - the model has **no tool** that turns any protection off. Settings and the safety folder are protected from its
    shell and its tools.
- **Mass operations pause the agent:**
  - one step that deletes 25 or more files, or changes 200 or more (both adjustable), pauses with the list:
    **Keep and continue** or **Undo this step and stop**;
  - `delete_file` on a large folder pauses *before* it runs;
  - very large projects (no per-command snapshot) are compared against the task checkpoint instead.
- **Summary after each task:** "N new · N overwritten · N deleted · N moved · N outside-project attempts · N hosts
  blocked", with the file lists.
- **Unattended runs fail closed:** Duo to-dos never ask. Every question becomes a "no"
  (reported as "Needs you"), and every pause stops the run.
- **Runaway detection instead of output caps** (`Safety/LoopGuard.swift`):
  - the same call with the same result 3 times in a row (6 for `job_output` polling);
  - or 4 of the last 12 calls the same;
  - or 25 calls in a row with nothing new tried and no file changed;
  - in any of these cases, Nova pauses and asks. No output-token cap was added. The step limit is optional and off by
    default.

### E. Hugging Face SafeAgents

**Code:** `Safety/SafeAgentsGate.swift` and `scripts/safeagents/asteral_rules.py`

- **Install:** `scripts/install-safeagents.sh` installs it entirely inside the Asteral folder:
  - uv 0.13.10 (SHA-256 checked), a private Python 3.12, and SafeAgents pinned at commit `f065b80`;
  - its own `install.sh` isn't used, because it would put uv in `~/.local/bin` and edit your shell startup files.
- **Where it sits:** Asteral Code starts one proxy per project, in **block mode**, in front of the gateway:
  - `safeagents http://127.0.0.1:7777 127.0.0.1:<port> --plugin asteral_rules.py:checks --block-severity high --journal data/code/safety/safeagents/calls.jsonl`;
  - its HOME, temp and caches are inside `data/tools/safeagents`;
  - the agent's requests go through it (OpenAI Chat Completions), and blocked calls are replaced by a
    `[safeagents] blocked call …` notice, so nothing runs.
- **Asteral's rules:**
  - **CRITICAL** (blocked): credentials, exfiltration (`curl -F @file`, `nc`, `scp`, `/dev/tcp`…), and disabling
    protections or persisting (`sandbox-exec`, `chflags`, `launchctl`, `osascript`, `sudo`, shell rc files, proxy
    bypass);
  - **HIGH** (blocked): commands or file tools that write or delete outside the project, and publishing, pushing or
    deploying;
  - **MEDIUM** (journaled, not blocked): ordinary in-project deletes and overwrites, and whole-project wipes. The
    checkpoint and the mass-operation pause handle those, so everyday work isn't blocked.
- **Checked here end to end:**
  - `rm -rf ~/Documents` from the model was blocked before the harness saw it;
  - `rm -rf build` passed;
  - plugin classification was checked against the real scanner.
- **Fails closed:** while it's on (the default) and not installed or not starting, the agent doesn't run.
- **Limits:**
  - It's a pre-execution *filter*, not a sandbox, and it only judges calls its scanner flags.
  - Its regexes can be evaded by obfuscated commands. That's why A to D don't depend on it.
  - The Responses API isn't guarded by it; Asteral Code doesn't use that API.
- **Judge:** off, as you chose. When enabled later, use `--judge-url` and `--judge-model` with a *different, stronger*
  model, and add `--judge-fail-closed`. The judge can only add blocks. A stronger judge than the local models means a
  cloud model, so your messages and flagged calls would leave the Mac.

### F. Don't trust the model: logging

**Code:** `Safety/SafetyStore.swift` (`Journal`)

- **What's journaled:** every tool call (arguments up to 4,000 characters, the decision, mode, lock and unattended
  flags), every result (size and SHA-256), file operation, permission answer, pause, sandbox escape, network
  decision, checkpoint, restore and MCP launch or approval.
- **Where:** `data/code/safety/journal/<date>.jsonl`.
- **Tamper evidence:** each line carries `prev` and `hash` (a SHA-256 chain), so removing or editing a line breaks the
  chain. Check it with **Settings → Safety → Verify journal**.
- **Append-only:** files are opened `O_APPEND | O_NOFOLLOW` and flagged user-append-only (`UF_APPEND`). The model's
  sandbox can't read or write the folder at all.
- **Privacy:** the journal contains commands, paths and up to 4,000 characters of tool arguments, so it may contain
  confidential code. It stays local, in the protected folder.

## Guarantees

These hold as long as macOS's sandbox works as documented and you don't approve the action:

1. **Writes by model-run commands outside the project are refused by the kernel.** This covers commands, background
   jobs, checks, tests, sub-agents and quick checks. It includes `~`, other projects, the Asteral app, its engines,
   models, settings, and the safety data.
2. **The harness's own file tools never write outside the project** without your allow-once. They never follow a
   symlink to write, never write through a hard link, and never replace a file on move.
3. **Delete and overwrite by the file tools are recoverable** from the protected trash and backups. Only you empty
   those.
4. **Every task starts with a checkpoint.** If none can be taken, you're asked first. So any change inside the
   project's tracked files can be undone, except the ones the report lists as not undoable.
5. **The change report is measured by the harness**, never taken from the model.
6. **Credential stores and Asteral's safety data can't be read by model-run commands or tools.**
7. **No internet from commands except through the allowlist proxy.** Locked workspaces get none.
   Web is a separate setting (on unless you turn it off): with it on, a locked folder's chat can still search,
   browse and use your connectors, so data can leave that way. In Auto, an address Nova wrote itself asks once per session. A connector's read-only tools run without asking, so hidden instructions in a file could
   use one to send data out; turn Web off for folders where that matters.
8. **Nothing leaves the sandbox, writes outside the project, or runs an Xcode build without your click on that one
   action.** Unattended runs can't do these at all.
9. **If the sandbox or SafeAgents (when enabled) is unavailable, the agent doesn't run commands.**

## Non-guarantees and residual risks

- **Approved actions:** an `outside_sandbox` command or an outside write you allow runs with your full rights. Its
  effects outside the project aren't tracked or undoable; the report lists such commands.
- **Not tracked in checkpoints:** dependency and build folders (`node_modules`, `.build`, `.venv`…), cloud-only files,
  files over the size limit, and projects past 400,000 entries. They're listed on the report when affected. Undo
  doesn't bring back a deleted `node_modules`; reinstall it.
- **Remote effects:** MCP tools you approve, and `fetch_url` (Duo, and chats with web on), act on remote services. Those
  effects (sent messages, deleted remote items) can't be undone.
- **Exfiltration through allowed channels isn't impossible:**
  - through allowlisted hosts, although credentials are unreachable, so pushing or publishing fails;
  - through `fetch_url`, through approved MCP servers, or through model-written HTML/JS in Asteral's own web views
    (the design canvas, artifacts, preview), which run in the app with network access.
- **Web pages and the gateway:** without an API key, the gateway refuses requests that a browser sends from a website
  (an `Origin` that isn't this Mac). With a key set, any page that has the key can use it.
- **Localhost is reachable from the sandbox:** dev servers, databases, the Asteral gateway, and other local services.
  The model could talk to a local service that has its own write powers.
- **Code that runs later outside the sandbox:** `.envrc`, `package.json` scripts, `Makefile`, `.vscode/tasks.json`,
  hooks in a repo created during the task, and so on. These are **flagged** on the report, not blocked. Read them
  before running them in your terminal.
- **Attribution limits:**
  - Background jobs keep running after a task. Changes they make between tasks are part of the next checkpoint's
    baseline, not reported.
  - Edits you make yourself during a task, and other sessions running on the same project, appear in the report too.
    Undo task reverts them as well; the pre-undo checkpoint brings them back.
- **MCP servers in the sandbox can write to their own home and the project.** A server that needs the keychain (for
  example, Microsoft sign-in) may fail sandboxed. Only the protected global config can unsandbox it.
- **Seatbelt itself:**
  - it's deprecated and undocumented; a future macOS could change or remove it, and then commands stop running
    (fail closed) rather than run unconfined;
  - the profile could deny something a toolchain needs (for example, writes to the per-user temp folder). You'd see
    "Operation not permitted", and can approve that one command outside the sandbox.
- **Pre-existing hard links** (created by you or another tool) are refused for reading. Writes replace them rather
  than writing through.
- **The journal is tamper-evident, not tamper-proof** against you or malware running as you, since you can clear the
  append-only flag.
- **Content quality isn't protected:** the model can still write bad code inside the project. That's fully undoable,
  but not prevented.

## How to recover

**In the app (Asteral Code):**
- **"What changed" card after each task:**
  - **Undo last change**, **Undo task** or **Undo session**;
  - each undo leaves a card with **Return to before this undo**;
  - **Rewind** under every message still works.
- **Interrupted undo:** at launch you're asked to finish it or return to before it.
- **Settings → Safety:** Show in Finder, Verify journal, Empty trash and backups.

**By hand** (all in `data/code/safety/` inside the Asteral folder):
- **Trash:** a deleted file is at `trash/<session-id>/<time>/<its relative path>`. Copy it back.
- **Overwritten file:** its previous version is at `backups/<session-id>/<time>-<id>/<its relative path>`.
- **Whole project at a point in time:**
  - `checkpoints/<project-key>/<unix-time>-<id>/files/` is a full copy (clones) of the tracked files;
  - `manifest.json` lists every entry;
  - `checkpoint.json` gives the project path and label;
  - `report-*.json` files are the full change reports.
  - To restore by hand, copy from `files/` with:
    ```bash
    cp -c -R files/ /path/to/project/
    ```
    (`-c` clones on APFS.) Move anything newer aside first.
- **Per-command snapshots** (rewind) are in `data/code/snapshots/shell/<session>/`.
- **What happened, in order:** `journal/<date>.jsonl`, one JSON object per line. SafeAgents' own decisions are in
  `safeagents/calls.jsonl`, and its process log is in `safeagents/proxy-*.log`.
- **MCP approvals:** `mcp-approvals.json`. Delete an entry to require approving that server again.

**If something touched files outside the project**, it can only have been an action you approved:
- find it in the journal under `sandbox.escape` or `file.write`;
- the outside file's previous version is in `backups/` (outside writes are backed up too);
- for anything else, use Time Machine.

## Verifying it yourself

- **Print the sandbox profile:**
  ```bash
  .build/debug/AsteralCode --sandbox-profile /path/to/project
  ```
- **Check nothing landed outside the folder:**
  ```bash
  scripts/audit-outside.sh
  ```
  It covers uv and SafeAgents locations too.
- **Check the journal chain:** Settings → Safety → Verify journal.
- **Check SafeAgents is installed:** Settings → Safety shows SafeAgents' status. To reinstall:
  ```bash
  scripts/install-safeagents.sh
  ```

Checked on this Mac (macOS 26.6.2, APFS T7 volume) during the build, with ad-hoc commands and no test suite:
- **Sandbox profile:** zsh, python3, node and git work. These are refused: writes outside the project and to
  `.git/hooks`, reads of `~/.ssh` and the safety folder, direct internet, AppleScript to Finder, `open` and
  `launchctl`. Hard links to files outside the writable area can't be created.
- **NetGate:** an allowlisted host gets HTTP 200; `example.com` is refused (403) and recorded; bypassing the proxy
  fails; a missing token is refused (407).
- **SafeAgents:** the blocking and pass-through above.

**Not verified:** a full agent run with the real models. The undo, crash-recovery and mass-pause flows were written and
compiled but not exercised. Check them yourself before relying on them.
