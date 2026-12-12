import Foundation

/// Tool schemas sent to the model. Descriptions are written for the local models: concrete, with the rules
/// that keep edits reliable.
enum ToolCatalog {
    static func definitions(mode: AgentMode, images: Bool = false, ios: Bool = false) -> [[String: Any]] {
        // The same list in plan and act mode, so approving a plan keeps the prompt prefix (and the engine's cache):
        // plan mode stays read-only through the permission rules, which refuse every change until approval.
        var tools = [searchCode, readFile, listDir, globTool, grepTool, bash, jobOutput, jobStop, todoWrite, task, exitPlanMode]
        // delete_file and move_file keep a recoverable copy (protected trash, no-clobber moves), unlike rm and mv.
        tools += [editFile, writeFile, CoworkTools.moveFile, CoworkTools.deleteFile] + (images ? [generateImage] : [])
        if ios { tools += [iosBuildRun, iosScreenshot, iosLogs] }
        tools.append(previewScreenshot)
        tools.append(describeVideo)
        tools.append(createArtifact)
        return tools
    }

    static let createArtifact = fn("create_artifact", """
    Show the user a standalone page in their Artifacts library (it opens when you finish, keeps every version and stays on \
    this Mac). Use it when the result is better seen than read: reports, dashboards, charts, diagrams, comparison \
    tables, explainers, small interactive tools or calculators. Not for project code: write project files with the \
    file tools. Give a complete, self-contained HTML document (inline CSS and JS, no remote scripts unless essential), \
    responsive, readable in light and dark, with real content. To change one you made, pass its id: that creates a \
    new version instead of a new artifact. You can also publish an existing HTML file from the project with path.
    """, [
        "title": ["type": "string", "description": "Short name shown in the gallery"],
        "html": ["type": "string", "description": "The full HTML document"],
        "path": ["type": "string", "description": "Instead of html: an HTML file in the project to publish"],
        "summary": ["type": "string", "description": "One sentence on what it shows"],
        "id": ["type": "string", "description": "An existing artifact's id, to publish a new version of it"],
    ], required: ["title"])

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
            + (motion ? [inspectMotion] + (canSee ? [lookAtMotion] : []) : [inspectDesign] + (canSee ? [lookAtDesign] : []))
            + (images ? [generateImage] : [])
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

    static let inspectDesign = fn("inspect_design", """
    Render the design and get an automatic layout report: content overflowing or clipped in a frame, text with low \
    contrast, text that is too small, broken images, horizontal scrolling (desktop and mobile) and console errors. \
    Call it after building or changing layout, and fix what it reports.
    """, [:], required: [])

    static let lookAtDesign = fn("look_at_design", """
    See screenshots of the rendered design: every frame (slide, page, post), or the full page at desktop and mobile \
    widths for prototypes and landing pages. The images arrive in the next message. Use it to judge the visual result \
    as an art director would, then fix what's off.
    """, [
        "frames": ["type": "array", "items": ["type": "integer"], "description": "Frame numbers to capture (default: all, up to 8)"],
    ], required: [])

    private static func fn(_ name: String, _ description: String, _ properties: [String: Any], required: [String]) -> [String: Any] {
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
    Create or update your task list for this request. Use it for any task with 3 or more steps. Send the full list each time. \
    Keep exactly one item in_progress while working, and mark items completed as soon as they are done.
    """, [
        "todos": ["type": "array", "items": ["type": "object", "properties": [
            "content": ["type": "string"],
            "status": ["type": "string", "enum": ["pending", "in_progress", "completed"]],
        ], "required": ["content", "status"]]],
    ], required: ["todos"])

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
            return sessionAllows.contains("read-outside") ? .allow : .ask(reason: "Reads outside the project")
        case "todo_write", "exit_plan_mode", "note", "use_skill", "task", "job_output", "job_stop", "inspect_design", "look_at_design", "inspect_motion", "look_at_motion", "ios_screenshot", "ios_logs", "create_artifact", "preview_screenshot":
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
