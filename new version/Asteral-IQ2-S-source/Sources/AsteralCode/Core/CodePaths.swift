import AppKit
import Foundation

/// Asteral Code keeps everything in the same folder as Asteral: `<root>/data/code/`.
enum CodePaths {
    static let root: URL = {
        let appFolder = Bundle.main.bundleURL.deletingLastPathComponent()
        var dir = appFolder
        for _ in 0..<4 {
            if let text = try? String(contentsOf: dir.appendingPathComponent("Package.swift"), encoding: .utf8),
               text.contains("\"AsteralCode\"") {
                return dir
            }
            dir.deleteLastPathComponent()
        }
        return appFolder
    }()

    static let data = dir(root.appendingPathComponent("data/code", isDirectory: true))
    static let sessions = dir(data.appendingPathComponent("sessions", isDirectory: true))
    static let snapshots = dir(data.appendingPathComponent("snapshots", isDirectory: true))

    @discardableResult
    static func dir(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Asteral.app next to us (dist/) or in /Applications.
    static var asteralApp: URL? {
        let candidates = [
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Asteral.app"),
            root.appendingPathComponent("dist/Asteral.app"),
            URL(fileURLWithPath: "/Applications/Asteral.app"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Network session with no disk cache or cookie store, so nothing lands in ~/Library.
enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = 3600
        return URLSession(configuration: c)
    }()
}

/// Asteral Code's own preferences, in `data/code/settings.json`.
final class CodeSettings: ObservableObject {
    @Published var recentProjects: [String] { didSet { save() } }
    @Published var verifyAfterEdits: Bool { didSet { save() } }
    @Published var fixRounds: Int { didSet { save() } }
    /// Run the project's tests after its checks pass.
    @Published var runTests: Bool { didSet { save() } }
    /// Before finishing, the agent re-checks its work against the request (Medium and XHigh).
    @Published var finalReview: Bool { didSet { save() } }
    @Published var autocomplete: Bool { didSet { save() } }
    @Published var showNova: Bool { didSet { save() } }
    @Published var editorFontSize: Double { didSet { save() } }
    /// Mode and effort for new sessions, and per-project overrides (path → ["mode": …, "effort": …]).
    @Published var defaultMode: String { didSet { save() } }
    @Published var defaultEffort: String { didSet { save() } }
    @Published var projectDefaults: [String: [String: String]] { didSet { save() } }
    /// Send with ⌘⏎ (Return then adds a new line) instead of ⏎.
    @Published var sendWithCommandReturn: Bool { didSet { save() } }
    /// After each change, Design renders the result and has the model check and fix it once.
    @Published var designSelfCheck: Bool { didSet { save() } }
    /// Verify stage 1: a fast syntax/lint check of the files each edit batch changed.
    @Published var quickChecks: Bool { didSet { save() } }
    /// Seconds each verify stage may run.
    @Published var stageTimeout: Int { didSet { save() } }
    /// describe_video: frame budget, long edge in pixels (and with detail), frames per chunk, Whisper model.
    @Published var videoFrameBudget: Int { didSet { save() } }
    @Published var videoEdge: Int { didSet { save() } }
    @Published var videoDetailEdge: Int { didSet { save() } }
    @Published var videoChunkSize: Int { didSet { save() } }
    @Published var whisperModel: String { didSet { save() } }
    var videoSettings: VideoSettings {
        VideoSettings(frameBudget: videoFrameBudget, edge: videoEdge, detailEdge: videoDetailEdge, chunkSize: videoChunkSize, whisperModel: whisperModel)
    }
    /// In each fix round, attach one screenshot of the running preview or simulator (vision on only).
    @Published var verifyScreenshots: Bool { didSet { save() } }
    /// The ceiling on thinking per model step (see ThinkingLength).
    @Published var thinkingLength: ThinkingLength { didSet { save() } }

    // MARK: Safety (see SECURITY.md)
    /// Hugging Face SafeAgents in front of the model endpoint (block mode). When on and unavailable, the agent doesn't run.
    @Published var safeAgents: Bool { didSet { save() } }
    /// SafeAgents' --block-severity: "high" (default) or "critical" (fewer blocks).
    @Published var safeAgentsSeverity: String { didSet { save() } }
    /// Hosts added to the network allowlist (besides the built-in registries and GitHub).
    @Published var networkAllow: [String] { didSet { save() } }
    /// One step deleting at least this many files (or changing `massChangeLimit`) pauses the agent.
    @Published var massDeleteLimit: Int { didSet { save() } }
    @Published var massChangeLimit: Int { didSet { save() } }
    /// Pause when the agent repeats itself or makes no progress.
    @Published var loopDetection: Bool { didSet { save() } }
    /// Optional limit on model steps per message; 0 = off (the default).
    @Published var maxSteps: Int { didSet { save() } }
    /// Days to keep task checkpoints (0 = forever). The trash and backups are only emptied by you.
    @Published var checkpointDays: Int { didSet { save() } }

    /// Notice when the model's reasoning goes in circles and get it moving again (act now → nudge → ask you).
    @Published var reasoningLoopCheck: Bool { didSet { save() } }

    // MARK: Floating companion
    /// A pet above every app and Space showing what the agent is doing while you're elsewhere.
    @Published var floatingCompanion: Bool { didSet { save() } }
    @Published var floatingSize: Double { didSet { save() } }
    /// The status bubble beside it ("Thinking…", "Needs you", "Done").
    @Published var floatingStatus: Bool { didSet { save() } }
    /// Hide it while Asteral Code is the app in front.
    @Published var floatingOnlyInBackground: Bool { didSet { save() } }

    /// How much of Nova's work the chats show.
    @Published var transcriptView: TranscriptView { didSet { save() } }

    /// Sidebar rows the user took away ("duo", "imagine").
    @Published var hiddenRows: [String] { didSet { save() } }

    // MARK: Desktop (Desktop/)
    @Published var notifyDone: Bool { didSet { save() } }
    @Published var notifyNeedsYou: Bool { didSet { save() } }
    @Published var quickEntry: Bool { didSet { save() } }
    @Published var quickKey: HotKey { didSet { save() } }
    /// The first-launch welcome was seen.
    @Published var welcomed: Bool { didSet { save() } }

    // MARK: Design workspace
    /// The chat's width beside the canvas, set by dragging its edge; 0 = automatic (about 38% of the window).
    @Published var designChatWidth: Double { didSet { save() } }
    /// The width of the canvas's side panel (comments, tweaks, tokens) and of a design system's token editor.
    @Published var designPanelWidth: Double { didSet { save() } }

    private static var file: URL { CodePaths.data.appendingPathComponent("settings.json") }

    init() {
        let d = (try? Data(contentsOf: Self.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        recentProjects = d["recentProjects"] as? [String] ?? []
        verifyAfterEdits = d["verifyAfterEdits"] as? Bool ?? true
        fixRounds = d["fixRounds"] as? Int ?? 3
        runTests = d["runTests"] as? Bool ?? true
        finalReview = d["finalReview"] as? Bool ?? true
        autocomplete = d["autocomplete"] as? Bool ?? true
        showNova = d["showNova"] as? Bool ?? true
        editorFontSize = d["editorFontSize"] as? Double ?? 12.5
        defaultMode = d["defaultMode"] as? String ?? AgentMode.ask.rawValue
        // Auto became the default in milestone 5; earlier settings move to it once.
        defaultEffort = d["effortAutoDefault"] == nil ? "auto" : (d["defaultEffort"] as? String ?? "auto")
        projectDefaults = d["projectDefaults"] as? [String: [String: String]] ?? [:]
        sendWithCommandReturn = d["sendWithCommandReturn"] as? Bool ?? false
        designSelfCheck = d["designSelfCheck"] as? Bool ?? true
        quickChecks = d["quickChecks"] as? Bool ?? true
        stageTimeout = d["stageTimeout"] as? Int ?? 300
        verifyScreenshots = d["verifyScreenshots"] as? Bool ?? true
        videoFrameBudget = d["videoFrameBudget"] as? Int ?? 60
        videoEdge = d["videoEdge"] as? Int ?? 448
        videoDetailEdge = d["videoDetailEdge"] as? Int ?? 768
        videoChunkSize = d["videoChunkSize"] as? Int ?? 8
        whisperModel = d["whisperModel"] as? String ?? "base"
        thinkingLength = ThinkingLength(rawValue: d["thinkingLength"] as? String ?? "") ?? .balanced
        safeAgents = d["safeAgents"] as? Bool ?? true
        safeAgentsSeverity = d["safeAgentsSeverity"] as? String ?? "high"
        networkAllow = d["networkAllow"] as? [String] ?? []
        massDeleteLimit = max(1, d["massDeleteLimit"] as? Int ?? 25)
        massChangeLimit = max(1, d["massChangeLimit"] as? Int ?? 200)
        loopDetection = d["loopDetection"] as? Bool ?? true
        maxSteps = max(0, d["maxSteps"] as? Int ?? 0)
        checkpointDays = max(0, d["checkpointDays"] as? Int ?? 14)
        reasoningLoopCheck = d["reasoningLoopCheck"] as? Bool ?? true
        floatingCompanion = d["floatingCompanion"] as? Bool ?? true
        floatingSize = min(200, max(36, d["floatingSize"] as? Double ?? 64))
        floatingStatus = d["floatingStatus"] as? Bool ?? true
        floatingOnlyInBackground = d["floatingOnlyInBackground"] as? Bool ?? false
        designChatWidth = max(0, d["designChatWidth"] as? Double ?? 0)
        designPanelWidth = d["designPanelWidth"] as? Double ?? 280
        transcriptView = TranscriptView(rawValue: d["transcriptView"] as? String ?? "") ?? .normal
        hiddenRows = d["hiddenRows"] as? [String] ?? []
        notifyDone = d["notifyDone"] as? Bool ?? true
        notifyNeedsYou = d["notifyNeedsYou"] as? Bool ?? true
        quickEntry = d["quickEntry"] as? Bool ?? true
        quickKey = HotKey(d["quickKey"] as? [Int]) ?? .standard
        // Whoever used the app before the welcome existed doesn't need it.
        welcomed = d["welcomed"] as? Bool ?? !d.isEmpty
        if d["effortAutoDefault"] == nil, !d.isEmpty { save() }
    }

    /// The benchmark changes settings for its runs without touching the user's saved preferences.
    nonisolated(unsafe) static var readOnly = false

    private func save() {
        guard !Self.readOnly else { return }
        let d: [String: Any] = [
            "recentProjects": recentProjects, "verifyAfterEdits": verifyAfterEdits, "fixRounds": fixRounds,
            "autocomplete": autocomplete, "showNova": showNova, "editorFontSize": editorFontSize,
            "defaultMode": defaultMode, "defaultEffort": defaultEffort, "projectDefaults": projectDefaults,
            "sendWithCommandReturn": sendWithCommandReturn, "designSelfCheck": designSelfCheck,
            "runTests": runTests, "finalReview": finalReview, "effortAutoDefault": true,
            "quickChecks": quickChecks, "stageTimeout": stageTimeout, "verifyScreenshots": verifyScreenshots,
            "videoFrameBudget": videoFrameBudget, "videoEdge": videoEdge, "videoDetailEdge": videoDetailEdge,
            "videoChunkSize": videoChunkSize, "whisperModel": whisperModel, "thinkingLength": thinkingLength.rawValue,
            "safeAgents": safeAgents, "safeAgentsSeverity": safeAgentsSeverity, "networkAllow": networkAllow,
            "massDeleteLimit": massDeleteLimit, "massChangeLimit": massChangeLimit, "loopDetection": loopDetection,
            "maxSteps": maxSteps, "checkpointDays": checkpointDays,
            "floatingCompanion": floatingCompanion, "floatingSize": floatingSize, "floatingStatus": floatingStatus,
            "floatingOnlyInBackground": floatingOnlyInBackground,
            "designChatWidth": designChatWidth, "designPanelWidth": designPanelWidth,
            "reasoningLoopCheck": reasoningLoopCheck, "transcriptView": transcriptView.rawValue, "hiddenRows": hiddenRows,
            "notifyDone": notifyDone, "notifyNeedsYou": notifyNeedsYou, "quickEntry": quickEntry, "quickKey": quickKey.stored, "welcomed": welcomed,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Self.file, options: .atomic)
        }
    }

    /// The workspace lock: files and commands stay in this project folder (the web and connectors have their own setting).
    func isLocked(_ project: String) -> Bool { projectDefaults[project]?["locked"] == "true" }

    func setLocked(_ project: String, _ on: Bool) {
        var d = projectDefaults[project] ?? [:]
        d["locked"] = on ? "true" : nil
        projectDefaults[project] = d
    }

    /// Web access in a locked folder: full unless the user chose less (searching still needs a search service).
    func webLevel(_ project: String) -> WebLevel { WebLevel(rawValue: projectDefaults[project]?["web"] ?? "") ?? .full }

    func setWebLevel(_ project: String, _ level: WebLevel) {
        var d = projectDefaults[project] ?? [:]
        d["web"] = level.rawValue
        projectDefaults[project] = d
    }

    func defaults(for project: String) -> (mode: AgentMode, effort: String) {
        let p = projectDefaults[project] ?? [:]
        return (AgentMode(rawValue: p["mode"] ?? defaultMode) ?? .ask, p["effort"] ?? defaultEffort)
    }

    func touch(project: String) {
        var list = recentProjects.filter { $0 != project }
        list.insert(project, at: 0)
        recentProjects = Array(list.prefix(12))
    }
}
