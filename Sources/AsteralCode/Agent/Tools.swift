import Foundation

/// Tool schemas sent to the model. Descriptions are written for the local models: concrete, with the rules
/// that keep edits reliable.
enum ToolCatalog {
    static func definitions(mode: AgentMode, images: Bool = false, ios: Bool = false) -> [[String: Any]] {
        // The same list in plan and act mode, so approving a plan keeps the prompt prefix (and the engine's cache):
        // plan mode stays read-only through the permission rules, which refuse every change until approval.
        var tools = [searchCode, readFile, listDir, globTool, grepTool, bash, jobOutput, jobStop, todoWrite, task, exitPlanMode]
        // delete_file and move_file keep a recoverable copy (protected trash, no-clobber moves), unlike rm and mv.
        tools += [editFile, applyPatch, writeFile, CoworkTools.moveFile, CoworkTools.deleteFile] + (images ? [generateImage] : [])
        if ios { tools += [iosBuildRun, iosScreenshot, iosLogs] }
        tools.append(previewScreenshot)
        tools.append(describeVideo)
        tools.append(createArtifact)
        // Skills that work with file tools (motion-design, the user's own).
        tools.append(CoworkTools.useSkill)
        tools.append(askUser)
        return tools
    }

    /// Figma's REST API (Settings → Figma, a personal access token): read-only.
    static var figmaDefinitions: [[String: Any]] { Figma.connected ? [figmaFile, figmaNode, figmaImage] : [] }

    static let figmaFile = fn("figma_file", """
    Open a Figma file: its pages and top-level frames with their node ids, its components and styles. Start here \
    when the user gives a Figma link, then read frames with figma_node and see them with figma_image.
    """, ["file": ["type": "string", "description": "The figma.com link or the file key"]], required: ["file"])

    static let figmaNode = fn("figma_node", """
    Read a Figma frame or component as exact specs: each layer's type, name, size, auto layout (direction, gap, \
    padding, alignment), fills and strokes as hex, corner radius, effects, and text with its font, weight, size and \
    line height. Use these numbers when building the UI instead of guessing from a picture.
    """, [
        "file": ["type": "string", "description": "The figma.com link (a link with ?node-id= names the node) or the file key"],
        "node_id": ["type": "string", "description": "The node id, e.g. 12:34 (from figma_file)"],
        "depth": ["type": "integer", "description": "How many levels of children (default 6, max 12)"],
    ], required: ["file"])

    static let figmaImage = fn("figma_image", """
    Render a Figma frame or component to an image and look at it, to compare with what you build.
    """, [
        "file": ["type": "string", "description": "The figma.com link or the file key"],
        "node_id": ["type": "string", "description": "The node id, e.g. 12:34"],
        "scale": ["type": "number", "description": "0.5 to 3 (default 1)"],
    ], required: ["file"])

    /// Pages, decks, documents, whiteboards and spreadsheets (the schema is in ArtifactKinds.swift).
    static var createArtifact: [String: Any] { ArtifactKinds.toolDefinition }

    static let iosBuildRun = fn("ios_build_run", """
    Build the project's iOS app with Xcode for the iOS Simulator, install it and launch it (the user watches it in the \
    Simulator tab). Returns the build errors when the build fails, so use it to check iOS code compiles and runs. Takes \
    from seconds to a few minutes.
    """, [
        "scheme": ["type": "string", "description": "Xcode scheme to build (default: the project's main scheme)"],
    ], required: [])

    static let iosScreenshot = fn("ios_screenshot", """
    Take a screenshot of the running iOS Simulator to see the app's current screen. The image arrives in the next \
    message (needs Vision input on in Asteral).
    """, [:], required: [])

    static let previewScreenshot = fn("preview_screenshot", """
    See a web page as it renders: a local dev server (http://localhost:5173), a file in the project (index.html) or the \
    page open in the Preview tab (the default). Captures the viewport, the full page, or one element by CSS selector, at \
    desktop or phone width. With vision on, the image arrives in the next message; otherwise you get the page's text \
    and an accessibility outline. Use it after changing UI code to check the result.
    """, [
        "url": ["type": "string", "description": "Address or project file (default: the page in the Preview tab)"],
        "mode": ["type": "string", "enum": ["viewport", "full", "element"], "description": "What to capture (default viewport)"],
        "selector": ["type": "string", "description": "CSS selector, for mode element"],
        "width": ["type": "string", "enum": ["desktop", "phone"], "description": "desktop (1280 px, default) or phone (390 px)"],
    ], required: [])

    static let describeVideo = fn("describe_video", """
    Watch a video file in the project and get a precise chronological description: what happens, who and what \
    appears, on-screen text, camera movement, and the speech (transcribed locally). Costs few tokens: key frames are \
    picked without a model and described in small batches, and results are cached, so asking again about the same \
    file is free. Use detail for small text or fine visual detail. Give the user's question to focus the answer.
    """, [
        "path": ["type": "string", "description": "The video file (mp4, mov, mkv, webm, avi…)"],
        "detail": ["type": "boolean", "description": "Sharper frames (768 px) for small text and fine detail"],
        "question": ["type": "string", "description": "What the user wants to know about the video"],
        "timeline": ["type": "boolean", "description": "Also return the timestamped notes per part"],
    ], required: ["path"])

    static let iosLogs = fn("ios_logs", """
    Read the running iOS app's recent log output (print, os_log and crashes) from the simulator.
    """, ["lines": ["type": "integer", "description": "How many recent lines (default 80)"]], required: [])

    /// Design sessions: file tools plus the design checks; no shell, MCP or sub-agents.
    static func designDefinitions(canSee: Bool, images: Bool = false, motion: Bool = false) -> [[String: Any]] {
        [readFile, listDir, globTool, grepTool, editFile, writeFile, todoWrite]
            + (motion ? [inspectMotion] + (canSee ? [lookAtMotion] : []) : [addFrame, inspectDesign] + (canSee ? [lookAtDesign] : []))
            + (images ? [generateImage] : []) + figmaDefinitions + [createArtifact]
    }

    static let inspectMotion = fn("inspect_motion", """
    Play the motion design frame by frame and get a measured report: script errors, frames that depend on real time, \
    elements that start moving at the same moment, too much moving at once, dead time, text on screen too briefly, \
    linear (uneased) movement, elements that pop in, clipped text, text outside the title-safe area, overlapping text, \
    elements resting off-frame, exits slower than entrances, no settle at the end, and every beat in beats.json \
    compared with when it actually plays. Call it after writing or changing the animation and fix what it reports.
    """, [:], required: [])

    static let lookAtMotion = fn("look_at_motion", """
    See the motion design: contact sheets of frames across every scene (each labelled with its time and scene) and a \
    motion-path picture (each line is an element's path; dots every 0.1s, so spread dots = fast, dense = slow). Pass \
    times to see up to 6 specific moments larger instead. The images arrive in the next message.
    """, [
        "times": ["type": "array", "items": ["type": "number"], "description": "Seconds to show as single large frames (default: contact sheets and paths)"],
    ], required: [])

    static let generateImage = fn("generate_image", """
    Create a photo-quality image or illustration with the local image model (Qwen-Image-2.1-Turbo) and save it as a \
    PNG. Use it when the work needs real imagery: hero images, product shots, backgrounds, illustrations, social \
    visuals. Don't use it for icons, logos or UI elements; draw those as SVG or CSS. While the image is drawn, your \
    text model is paused (about a minute), then you continue where you left off, so plan the images you need and \
    write specific prompts: subject, setting, composition and camera angle, style, colours that match the design, \
    lighting and mood. Text inside images is supported but keep it short. Pick a size that matches where the image \
    goes (16:9 hero 1664x928, square 1024x1024, portrait 928x1664).
    """, [
        "prompt": ["type": "string", "description": "A detailed description of the image"],
        "path": ["type": "string", "description": "Where to save the PNG, e.g. assets/hero.png or public/images/hero.png"],
        "width": ["type": "integer", "description": "Pixels, multiple of 32 (default 1024)"],
        "height": ["type": "integer", "description": "Pixels, multiple of 32 (default 1024)"],
        "seed": ["type": "integer", "description": "Repeat a seed to reproduce an image; omit for a new one"],
    ], required: ["prompt", "path"])

    /// Design-system builder: read anything in the source project, write only in the system folder.
    static let systemBuilderDefinitions: [[String: Any]] = [readFile, listDir, globTool, grepTool, editFile, writeFile, todoWrite]

    static let addFrame = fn("add_frame", """
    Add a frame to the design's board: a separate page next to the existing ones, in its own folder (frames/<id>/). Use \
    it for an alternative, another screen, or another piece of a set (site, app, social post). Then write its files.
    """, [
        "name": ["type": "string", "description": "What the frame shows, in 1 to 4 words"],
        "kind": ["type": "string", "enum": DesignKind.allCases.filter { $0 != .motion }.map(\.rawValue), "description": "Default: the design's kind"],
        "width": ["type": "integer", "description": "Page width to show it at, for prototypes, landing pages and wireframes (390 for a phone screen; default 1440)"],
    ], required: ["name"])

    static let inspectDesign = fn("inspect_design", """
    Render the design and get an automatic layout report: content overflowing or clipped in a frame, text with low \
    contrast, text that is too small, broken images, horizontal scrolling (desktop and mobile) and console errors. \
    Call it after building or changing layout, and fix what it reports.
    """, ["board_frame": boardFrame], required: [])

    static let lookAtDesign = fn("look_at_design", """
    See screenshots of the rendered design: every frame (slide, page, post), or the full page at desktop and mobile \
    widths for prototypes and landing pages. The images arrive in the next message. Use it to judge the visual result \
    as an art director would, then fix what's off.
    """, [
        "frames": ["type": "array", "items": ["type": "integer"], "description": "Numbers of the slides, pages or posts to capture (default: all, up to 8)"],
        "board_frame": boardFrame,
    ], required: [])

    private static let boardFrame: [String: Any] = ["type": "string", "description": "The board frame's name (default: the one you changed last)"]

    static func fn(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
        ["type": "function", "function": [
            "name": name, "description": description,
            "parameters": ["type": "object", "properties": properties, "required": required],
        ]]
    }

    static let readFile = fn("read_file", """
    Read a text file. Returns lines prefixed with their line numbers (`   12\\tcode`). The prefix is not part of the file: \
    never copy it into edits. Reads up to 2000 lines; use offset and limit for longer files. Read a file before editing it, \
    and read several related files in parallel when exploring.
    """, [
        "path": ["type": "string", "description": "File path, relative to the project root or absolute"],
        "offset": ["type": "integer", "description": "First line to read (1-based)"],
        "limit": ["type": "integer", "description": "Number of lines to read"],
    ], required: ["path"])

    static let editFile = fn("edit_file", """
    Change an existing file by exact string replacement. Each edit replaces old_string with new_string. old_string must match \
    the file exactly, including indentation and blank lines, and must be unique: include 2-3 lines of surrounding context. \
    Use replace_all to rename something everywhere in the file. Put several edits to the same file in one call; they are applied \
    in order and either all succeed or none do. You must read the file first.
    """, [
        "path": ["type": "string"],
        "edits": ["type": "array", "items": ["type": "object", "properties": [
            "old_string": ["type": "string", "description": "Exact text to replace"],
            "new_string": ["type": "string", "description": "Replacement text"],
            "replace_all": ["type": "boolean", "description": "Replace every occurrence (default false)"],
        ], "required": ["old_string", "new_string"]]],
    ], required: ["path", "edits"])

    static let applyPatch = fn("apply_patch", """
    Change several files, or several places far apart in one file, in one call. All or nothing: if any hunk doesn't \
    match, no file changes. Prefer edit_file for one change in one file. Format:
    *** Begin Patch
    *** Update File: path/to/file.py
    @@ def handler(request):
     unchanged context line
    -line to remove
    +line to add
    *** Add File: path/to/new_file.py
    +every line of the new file, each starting with +
    *** Delete File: path/to/old_file.py
    *** End Patch
    Rules: every line inside an Update starts with a space (context), - (remove) or + (add). Give 2-3 context lines \
    around each change, copied exactly from the file. An optional @@ line names a nearby line (a function or class) \
    to find the place. *** Move to: new/path right after *** Update File renames the file. Read files before patching them.
    """, ["patch": ["type": "string", "description": "The whole patch, from *** Begin Patch to *** End Patch"]], required: ["patch"])

    static let webFetch = fn("web_fetch", """
    Fetch a web page or text file (documentation, an API reference, a changelog, a GitHub file) and return its text. \
    The user approves web access. Give the exact address; it doesn't search.
    """, ["url": ["type": "string", "description": "Full http(s) address"]], required: ["url"])

    static let writeFile = fn("write_file", """
    Create a new file, or completely replace a file you have read. Prefer edit_file for changes to existing files. \
    Parent folders are created automatically.
    """, [
        "path": ["type": "string"],
        "content": ["type": "string", "description": "The complete file contents"],
    ], required: ["path", "content"])

    static let searchCode = fn("search_code", """
    Find code by concept or name across the whole project, ranked by relevance (symbol names, paths and identifiers; \
    e.g. "session token expiry", "parseConfig"). Returns files with matching symbols and their best lines. Start \
    exploring unfamiliar code with it, then read_file the top results; use grep for exact text or regex.
    """, [
        "query": ["type": "string"],
        "max_results": ["type": "integer", "description": "Default 8"],
    ], required: ["query"])

    static let listDir = fn("list_dir", "List a folder as a tree (respects .gitignore). Defaults to the project root.", [
        "path": ["type": "string"],
        "depth": ["type": "integer", "description": "Folder depth to expand (default 2)"],
    ], required: [])

    static let globTool = fn("glob", "Find files by name pattern, newest first. Examples: `**/*.swift`, `src/**/test_*.py`, `*.{ts,tsx}`.", [
        "pattern": ["type": "string"],
        "path": ["type": "string", "description": "Folder to search in (default: project root)"],
    ], required: ["pattern"])

    static let grepTool = fn("grep", """
    Search file contents with a regular expression (ICU syntax). Returns `path:line: text`. Use it to find definitions, \
    usages and error messages before changing code. Narrow with path or glob.
    """, [
        "pattern": ["type": "string"],
        "path": ["type": "string", "description": "File or folder to search (default: project root)"],
        "glob": ["type": "string", "description": "Only search files matching this pattern, e.g. `*.swift`"],
        "case_insensitive": ["type": "boolean"],
        "max_results": ["type": "integer", "description": "Default 100"],
    ], required: ["pattern"])

    static let bash = fn("bash", """
    Run a shell command (zsh) in the project. The working directory persists between calls. Use it to build, run tests, \
    use git, and run project scripts. Don't use it to read or search files (use read_file, grep, glob) or to edit files \
    (use edit_file). Commands time out after 120 s unless you set timeout_seconds (max 600). For servers, watchers and \
    anything that doesn't exit, set run_in_background: it returns a job id right away; read its output with job_output and \
    stop it with job_stop. Output is trimmed when very long. Commands run in a macOS sandbox (writes only inside the \
    project, internet only through an allowlist proxy). Only if a command truly must run outside it, set \
    outside_sandbox with a reason: the user approves that single run.
    """, [
        "command": ["type": "string"],
        "description": ["type": "string", "description": "What the command does, in 5-10 words"],
        "timeout_seconds": ["type": "integer"],
        "run_in_background": ["type": "boolean", "description": "Start it as a background job (dev servers, watchers)"],
        "outside_sandbox": ["type": "boolean", "description": "Ask the user to run this one command outside the sandbox"],
        "reason": ["type": "string", "description": "With outside_sandbox: why it can't run inside the sandbox"],
    ], required: ["command"])

    static let jobOutput = fn("job_output", "Read the latest output of a background job started with bash run_in_background.", [
        "job_id": ["type": "integer"],
        "lines": ["type": "integer", "description": "How many of the last lines to return (default 80)"],
    ], required: ["job_id"])

    static let jobStop = fn("job_stop", "Stop a background job and everything it started.", [
        "job_id": ["type": "integer"],
    ], required: ["job_id"])

    static let task = fn("task", """
    Delegate a focused, read-only investigation to a sub-agent with its own context window, for example "find where \
    access tokens are validated and how they expire". Use it to explore large or unfamiliar code without filling your own \
    context. For independent questions, call task several times in the same turn: they run in parallel. Each returns a \
    report with `path:line` references. Sub-agents can't edit files or run non-read-only commands.
    """, [
        "description": ["type": "string", "description": "3-6 word summary of the question"],
        "prompt": ["type": "string", "description": "The full question, with any context the sub-agent needs"],
    ], required: ["description", "prompt"])

    static let todoWrite = fn("todo_write", """
    Create or update your task list for this request; the user follows your progress through it. Use it for any task \
    with 3 or more steps. First call: send the full list in `todos`. After that, the short form is enough: `complete` \
    (item numbers, from 1, that are now done) and `start` (the item you are starting now). Update it every time you \
    finish an item or move to another, before continuing. Keep exactly one item in_progress while working.
    """, [
        "todos": ["type": "array", "items": ["type": "object", "properties": [
            "content": ["type": "string"],
            "status": ["type": "string", "enum": ["pending", "in_progress", "completed"]],
        ], "required": ["content", "status"]]],
        "complete": ["type": "array", "items": ["type": "integer"]],
        "start": ["type": "integer"],
    ], required: [])

    static let exitPlanMode = fn("exit_plan_mode", """
    Present your implementation plan to the user for approval. Call this once you have explored enough to propose concrete \
    steps (files to change, approach, how you will verify). Write the plan in Markdown.
    """, ["plan": ["type": "string"]], required: ["plan"])
}

/// Permission decisions for one tool call.
enum Permission {
    /// `askOnce`: only the user can allow it, for this one call (no "for the session"), in every mode, Auto included.
    /// Unattended runs turn every ask into a deny.
    enum Need: Equatable { case allow, ask(reason: String), askOnce(reason: String), deny(String) }

    static let readOnlyCommands: [String] = [
        "ls", "pwd", "cat", "head", "tail", "wc", "echo", "which", "file", "stat", "du", "df", "tree", "find", "grep", "rg",
        "git status", "git diff", "git log", "git show", "git branch --show-current", "git branch -a", "git branch -v",
        "git branch --list", "git rev-parse", "git ls-files", "git blame",
        "swift --version", "node --version", "python3 --version", "uname", "date", "sw_vers",
    ]

    static let dangerous = [
        #"rm\s+(-[a-zA-Z]*r[a-zA-Z]*f|-[a-zA-Z]*f[a-zA-Z]*r)"#, #"\bsudo\b"#, #"git\s+push"#, #"git\s+reset\s+--hard"#,
        #"git\s+clean\s+-[a-zA-Z]*f"#, #"\bmkfs\b"#, #"\bdd\s+if="#, #"curl[^|]*\|\s*(ba|z)?sh"#, #"chmod\s+-R\s+777"#,
        #">\s*/dev/sd"#, #"\bshutdown\b|\breboot\b"#, #"git\s+checkout\s+--\s"#, #"npm\s+publish"#,
    ]

    static func isReadOnly(_ command: String) -> Bool {
        let c = command.trimmingCharacters(in: .whitespaces)
        if c.contains(">") || c.contains("`") || c.contains("$(") || c.contains("-delete") || c.contains("-exec") { return false }
        // Every part of a pipeline or command list must be read-only.
        let parts = c.components(separatedBy: CharacterSet(charactersIn: "|;&\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return !parts.isEmpty && parts.allSatisfy { part in readOnlyCommands.contains { part == $0 || part.hasPrefix($0 + " ") } }
    }

    static func isDangerous(_ command: String) -> Bool {
        dangerous.contains { command.range(of: $0, options: .regularExpression) != nil }
    }

    /// `sessionAllows` holds tool names or command prefixes the user allowed for this session.
    static func check(tool: String, args: [String: Any], mode: AgentMode, workspace: Workspace,
                      sessionAllows: Set<String>, verifyCommands: [String], locked: Bool = false) -> Need {
        // Locked workspace: nothing outside the folder, whatever the mode; iOS builds write outside, so they're off.
        if locked {
            if ["read_file", "list_dir", "glob", "grep", "edit_file", "write_file", "generate_image"].contains(tool),
               let p = args["path"] as? String, !workspace.isInside(workspace.resolve(p)) {
                return .deny("This workspace is locked to its folder; \(p) is outside it.")
            }
            if tool.hasPrefix("ios_") { return .deny("This workspace is locked to its folder, so iOS builds are off.") }
            if tool == "bash", args["outside_sandbox"] as? Bool == true {
                return .deny("This workspace is locked to its folder, so commands can't leave the sandbox.")
            }
        }
        // Cowork: reading is free inside the folder; every change asks first (unless the user allowed changes).
        if CoworkTools.reading.contains(tool) || CoworkTools.writing.contains(tool) {
            for key in ["path", "from", "to"] {
                if let p = args[key] as? String, !workspace.isInside(workspace.resolve(p)) { return .deny("Only files inside the task folder can be used; \(p) is outside it.") }
            }
            if CoworkTools.reading.contains(tool) { return .allow }
            if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
            // Deleting always asks, whatever was approved.
            if tool == "delete_file" { return .askOnce(reason: "Deletes a file (to the folder's trash)") }
            if mode == .acceptEdits || mode == .auto || sessionAllows.contains("cowork-changes") { return .allow }
            return .ask(reason: tool == "delete_file" ? "Deletes a file (to the folder's trash)" : tool == "move_file" ? "Moves a file" : tool == "make_folder" ? "Creates a folder" : "Writes a document")
        }
        switch tool {
        case "fetch_url", "describe_video":
            if tool == "describe_video", let p = args["path"] as? String, !workspace.isInside(workspace.resolve(p)), locked || mode != .auto {
                return locked ? .deny("This workspace is locked to its folder; \(p) is outside it.")
                    : (sessionAllows.contains("read-outside") ? .allow : .ask(reason: "Reads a video outside the project"))
            }
            return .allow
        case "search_code":
            return .allow
        case "read_file", "list_dir", "glob", "grep":
            let path = (args["path"] as? String).map(workspace.resolve) ?? workspace.root
            if workspace.isInside(path) || mode == .auto { return .allow }
            // Design handoff bundles are Asteral's own read-only material.
            if Workspace(root: CodePaths.data.appendingPathComponent("handoffs", isDirectory: true)).isInside(path) { return .allow }
            // Long command outputs the harness saved in full.
            if Workspace(root: CodePaths.data.appendingPathComponent("outputs", isDirectory: true)).isInside(path) { return .allow }
            return sessionAllows.contains("read-outside") ? .allow : .ask(reason: "Reads outside the project")
        case "figma_file", "figma_node", "figma_image":
            return .allow
        case "todo_write", "exit_plan_mode", "ask_user", "note", "use_skill", "task", "job_output", "job_stop", "add_frame", "inspect_design", "look_at_design", "inspect_motion", "look_at_motion", "ios_screenshot", "ios_logs", "create_artifact", "preview_screenshot":
            return .allow
        case "ios_build_run":
            if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
            return .askOnce(reason: "Builds with Xcode outside the sandbox (the project's build scripts run unconfined) and runs it in the simulator")
        case "generate_image":
            if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
            let path = workspace.resolve(args["path"] as? String ?? "")
            if !workspace.isInside(path) { return .askOnce(reason: "Saves an image outside the project folder") }
            if mode == .acceptEdits || mode == .auto || sessionAllows.contains("generate_image") { return .allow }
            return .ask(reason: "Generates an image (pauses the text model for about a minute)")
        case "apply_patch":
            if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
            let paths = Patch.paths(args["patch"] as? String ?? "")
            if paths.contains(where: { !workspace.isInside(workspace.resolve($0)) }) {
                return locked ? .deny("This workspace is locked to its folder.") : .askOnce(reason: "Patches files outside the project folder (backups are kept)")
            }
            if mode == .acceptEdits || mode == .auto || sessionAllows.contains("edits") { return .allow }
            return .ask(reason: "Applies a patch to \(paths.count) file\(paths.count == 1 ? "" : "s")")
        case "browser_read", "browser_screenshot":
            return .allow
        case "browser_open":
            return mode == .auto || sessionAllows.contains("web") ? .allow : .ask(reason: "Opens a web page in Nova's browser")
        case "browser_act":
            if mode == .plan { return .deny("Plan mode is read-only: Nova can read pages but not click or type in them until the plan is approved.") }
            return mode == .auto || sessionAllows.contains("browser") ? .allow : .ask(reason: "Clicks or types in a web page in Nova's browser")
        case "web_fetch":
            return mode == .auto || sessionAllows.contains("web") ? .allow : .ask(reason: "Fetches a web page")
        case "edit_file", "write_file":
            if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
            let path = workspace.resolve(args["path"] as? String ?? "")
            // Outside the project: only the user, once per call, in every mode (Auto included).
            if !workspace.isInside(path) { return .askOnce(reason: "Writes outside the project folder (a backup is kept)") }
            if mode == .acceptEdits || mode == .auto || sessionAllows.contains("edits") { return .allow }
            return .ask(reason: "Edits a file")
        case "bash":
            let command = args["command"] as? String ?? ""
            if args["outside_sandbox"] as? Bool == true {
                if mode == .plan { return .deny("Plan mode is read-only. Present your plan with exit_plan_mode first.") }
                let why = (args["reason"] as? String).map { ": " + $0.prefix(200) } ?? ""
                return .askOnce(reason: "Runs OUTSIDE the macOS sandbox, with your full permissions\(why)")
            }
            // Inside the sandbox; Auto runs it, and the task checkpoint makes it recoverable.
            if mode == .auto { return .allow }
            if isDangerous(command) { return .ask(reason: "Potentially destructive command") }
            if isReadOnly(command) || verifyCommands.contains(command) { return .allow }
            if mode == .plan { return .ask(reason: "Runs a command during planning") }
            let key = commandKey(command)
            if sessionAllows.contains("bash:" + key) || sessionAllows.contains("bash:*") { return .allow }
            return .ask(reason: "Runs a command")
        default:
            return .deny("Unknown tool \(tool).")
        }
    }

    /// MCP tools have unknown side effects: they ask unless the server is trusted or the tool is marked read-only.
    /// Remote effects (sending, deleting, publishing) can't be undone, so changing tools ask in every mode unless the
    /// server is trusted in Asteral's own (protected) global config. A project file can't make a server trusted.
    static func checkMCP(_ tool: MCPTool, trusted: Bool, mode: AgentMode, sessionAllows: Set<String>) -> Need {
        if tool.readOnly { return .allow }
        // Plan mode refuses anything that may change things, trusted or not (the tools are listed in both modes).
        if mode == .plan { return .deny("Plan mode is read-only, and \(tool.name) may change things. Present your plan with exit_plan_mode first.") }
        if trusted || sessionAllows.contains("mcp:" + tool.server) { return .allow }
        return .ask(reason: "Uses the \(tool.server) MCP server")
    }

    /// "npm test -- --watch" → "npm test": what "Allow for this session" remembers.
    static func commandKey(_ command: String) -> String {
        let words = command.trimmingCharacters(in: .whitespaces).split(separator: " ").prefix(2).map(String.init)
        if words.count == 2, words[1].hasPrefix("-") || words[1].contains("/") || words[1].contains(".") { return words[0] }
        return words.joined(separator: " ")
    }
}
