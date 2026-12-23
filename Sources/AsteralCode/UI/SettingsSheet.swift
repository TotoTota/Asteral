import AppKit
import AsteralBrand
import SwiftUI

/// Asteral Code settings (⌘,). Saved to data/code/settings.json; MCP servers to data/code/mcp.json and the project's
/// .asteral/mcp.json.
struct CodeSettingsSheet: View {
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var tab = CodeSettingsSheet.initialTab
    /// Snapshots open a given page.
    static var initialTab = "General"

    private let tabs = [("General", "gearshape"), ("Agent", "person.crop.circle.badge.checkmark"), ("Memory", "brain"), ("Editor", "doc.text"),
                        ("Web", "globe"), ("MCP servers", "point.3.connected.trianglepath.dotted"), ("Safety", "lock.shield"), ("Shortcuts", "keyboard")]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(Typo.title).foregroundStyle(Palette.ink).padding(.horizontal, 10).padding(.bottom, 10)
                ForEach(tabs, id: \.0) { t in
                    Button { tab = t.0 } label: {
                        Label(t.0, systemImage: t.1).font(Typo.body).foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(tab == t.0 ? Palette.selection : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction)
                    .padding(.horizontal, 10)
            }
            .padding(14)
            .frame(width: 200)
            .background(Palette.sidebar)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            Group {
                switch tab {
                case "Agent": AgentSettings()
                case "Memory": MemorySettings()
                case "Editor": EditorSettings()
                case "Web": WebSettings()
                case "MCP servers": MCPSettings()
                case "Safety": SafetySettings()
                case "Shortcuts": ShortcutList()
                default: GeneralSettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
        }
        .frame(width: 880, height: 640)
        .tint(Palette.lilacStrong)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings

    var body: some View {
        Form {
            PetPickerSection()
            Section {
                Picker("Mode", selection: $settings.defaultMode) {
                    ForEach(AgentMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Effort", selection: $settings.defaultEffort) {
                    ForEach(Effort.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } header: { Text("New sessions") } footer: { note("Used when this project has no defaults of its own.") }
            if let project = app.project?.path {
                Section {
                    Toggle("Use project defaults", isOn: Binding(
                        get: { settings.projectDefaults[project] != nil },
                        set: { on in settings.projectDefaults[project] = on ? ["mode": settings.defaultMode, "effort": settings.defaultEffort] : nil }))
                    if settings.projectDefaults[project] != nil {
                        Picker("Mode", selection: projectBinding(project, "mode", settings.defaultMode)) {
                            ForEach(AgentMode.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        Picker("Effort", selection: projectBinding(project, "effort", settings.defaultEffort)) {
                            ForEach(Effort.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                    }
                } header: { Text("This project · \(URL(fileURLWithPath: project).lastPathComponent)") }
            }
            Section {
                Toggle("When work is done or stops", isOn: $settings.notifyDone)
                Toggle("When Nova needs an answer", isOn: $settings.notifyNeedsYou)
            } header: { Text("Notifications") } footer: { note("Only while you're in another app. They show the chat's name and what happened, nothing you or Nova wrote.") }
            QuickEntrySection()
            Section("Sidebar") {
                Toggle("Duo", isOn: row("duo"))
                Toggle("Imagine", isOn: row("imagine"))
            }
            FigmaSection()
            Section {
                LabeledContent("Folder") { Text(CodePaths.data.path).font(Typo.mono).lineLimit(1).truncationMode(.middle) }
            } header: { Text("Storage") } footer: { note("Sessions, attachments, settings and MCP caches stay in this folder.") }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private func row(_ id: String) -> Binding<Bool> {
        Binding(get: { !settings.hiddenRows.contains(id) }, set: { on in settings.hiddenRows.removeAll { $0 == id }; if !on { settings.hiddenRows.append(id) } })
    }

    private func projectBinding(_ project: String, _ key: String, _ fallback: String) -> Binding<String> {
        Binding(get: { settings.projectDefaults[project]?[key] ?? fallback },
                set: { var d = settings.projectDefaults[project] ?? [:]; d[key] = $0; settings.projectDefaults[project] = d })
    }
}

private struct QuickEntrySection: View {
    @EnvironmentObject var settings: CodeSettings
    @ObservedObject private var quick = QuickEntry.shared
    var body: some View {
        Section {
            Toggle("Ask from any app", isOn: $settings.quickEntry).onChange(of: settings.quickEntry) { _, _ in quick.update() }
            if settings.quickEntry { LabeledContent("Shortcut") { HotKeyRecorder() } }
            if let p = quick.problem { Text(p).font(Typo.caption).foregroundStyle(Palette.roseInk) }
        } header: { Text("Quick entry") } footer: { note("Opens a small box over the app you're in while Asteral Code is running. The microphone there and in the message boxes writes down what you say on this Mac.") }
    }
}

private struct AgentSettings: View {
    @EnvironmentObject var settings: CodeSettings
    var body: some View {
        Form {
            Section {
                Toggle("Quick check of the changed files after each edit batch (syntax and lint)", isOn: $settings.quickChecks)
                Toggle("Run the project's checks at the end of a turn", isOn: $settings.verifyAfterEdits)
                Toggle("Also run the tests", isOn: $settings.runTests).disabled(!settings.verifyAfterEdits)
                Stepper("Automatic fix rounds: \(settings.fixRounds)", value: $settings.fixRounds, in: 0...6)
                Stepper("Time limit per stage: \(settings.stageTimeout / 60 > 0 ? "\(settings.stageTimeout / 60) min" : "\(settings.stageTimeout) s")",
                        value: $settings.stageTimeout, in: 30...1800, step: 30)
                Toggle("Attach a screenshot of the running preview or simulator to each fix round (vision on)", isOn: $settings.verifyScreenshots)
                Toggle("Final review against the request", isOn: $settings.finalReview)
            } header: { Text("Verification") } footer: {
                note("After the agent changes code, Asteral Code runs the project's build, type-check or lint commands (or `.asteral/verify.sh`), then its tests (or `.asteral/test.sh`), and hands failures back to the agent this many times. Then, at Medium and XHigh effort, the agent checks each requirement of your request against the code and by running it before it answers. Verification works because it uses real evidence: test results and program output, not the model rereading its own answer.")
            }
            Section {
                Picker("Thinking length", selection: $settings.thinkingLength) {
                    ForEach(ThinkingLength.allCases) { Text($0.title).tag($0) }
                }
            } header: { Text("Speed") } footer: {
                note("The most the model may think in one step before it must act. Balanced: Low 1K and Medium 3K tokens when it plans (half that while it carries on after tool results), XHigh 16K on every step for Qwen; Inkling 2 Mini's XHigh is never capped. Short halves these, Long doubles them. At this Mac's speed 1K tokens is about a minute and a half. With No limit, XHigh can think for 20+ minutes per step.")
            }
            Section {
                LabeledContent("Project instructions") { Text("ASTERAL.md, AGENTS.md, CLAUDE.md, .asteral/rules/").font(Typo.mono) }
                LabeledContent("Custom commands") { Text(".asteral/commands/*.md").font(Typo.mono) }
                LabeledContent("Project checks") { Text(".asteral/verify.sh").font(Typo.mono) }
            } header: { Text("Per-project files") }
            VideoSettingsSection()
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

/// describe_video: the tools (installed from the original projects) and the pipeline's settings.
private struct VideoSettingsSection: View {
    @EnvironmentObject var settings: CodeSettings
    @State private var status: String?
    @State private var installing = false
    @State private var refresh = 0

    var body: some View {
        let ffmpeg = VideoTools.hasFFmpeg, whisper = VideoTools.hasWhisper(settings.whisperModel)
        Section {
            LabeledContent("FFmpeg") { Text(ffmpeg ? "Installed (compiled from ffmpeg.org's source)" : "Not installed").foregroundStyle(ffmpeg ? Palette.ink : Palette.ink3) }
            LabeledContent("Whisper") { Text(whisper ? "Installed (OpenAI's openai-whisper, \(settings.whisperModel) model)" : "Not installed").foregroundStyle(whisper ? Palette.ink : Palette.ink3) }
            HStack {
                if installing { ProgressView().controlSize(.small) }
                Text(status ?? (ffmpeg && whisper ? "Ready." : "About 10 minutes the first time: FFmpeg is compiled on this Mac.")).font(Typo.caption).foregroundStyle(Palette.ink2)
                Spacer()
                Button(ffmpeg && whisper ? "Reinstall missing parts" : "Install") { install() }.disabled(installing || (ffmpeg && whisper))
            }
            Picker("Whisper model", selection: $settings.whisperModel) {
                Text("Tiny (fastest)").tag("tiny"); Text("Base (default)").tag("base"); Text("Small (more accurate)").tag("small")
            }
            Stepper("Frame budget: \(settings.videoFrameBudget) frames", value: $settings.videoFrameBudget, in: 8...240, step: 4)
            Picker("Frame size", selection: $settings.videoEdge) { ForEach([336, 448, 512, 640], id: \.self) { Text("\($0) px").tag($0) } }
            Picker("Frame size with detail", selection: $settings.videoDetailEdge) { ForEach([640, 768, 1024], id: \.self) { Text("\($0) px").tag($0) } }
            Stepper("Frames per part: \(settings.videoChunkSize)", value: $settings.videoChunkSize, in: 4...16)
        } header: { Text("Video (describe_video)") } footer: {
            note("Frames are picked without a model (scene changes, plus one every 2 s through still stretches, near-duplicates dropped), sized to the long edge above, and described a few at a time; speech is transcribed locally with Whisper. Results are cached per file, so asking again is free. FFmpeg is built from the official source release on ffmpeg.org, and Whisper is OpenAI's own package with the model from OpenAI's server, all inside the Asteral folder (data/engines/video-tools, models/whisper).")
        }
        .id(refresh)
    }

    private func install() {
        installing = true
        status = "Starting…"
        Task {
            do { try await VideoTools.install(whisperModel: settings.whisperModel) { status = $0 } }
            catch { status = error.localizedDescription }
            installing = false
            refresh += 1
        }
    }
}

private struct EditorSettings: View {
    @EnvironmentObject var settings: CodeSettings
    var body: some View {
        Form {
            Section("Editor") {
                LabeledContent("Font size") {
                    HStack {
                        Slider(value: $settings.editorFontSize, in: 10...18, step: 0.5).frame(width: 200)
                        Text(String(format: "%.1f pt", settings.editorFontSize)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle("Tab autocomplete", isOn: $settings.autocomplete)
            }
            Section {
                Picker("Send messages with", selection: $settings.sendWithCommandReturn) {
                    Text("⏎ Return").tag(false)
                    Text("⌘⏎ Command-Return").tag(true)
                }
            } header: { Text("Composer") } footer: { note("With ⌘⏎, Return adds a new line, which suits long prompts.") }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

private struct MCPSettings: View {
    @EnvironmentObject var app: CodeApp
    @ObservedObject private var mcp: MCPManager
    @Environment(\.dismiss) private var dismiss

    init() { _mcp = ObservedObject(wrappedValue: MCPManagerHolder.current ?? MCPManager()) }

    var body: some View {
        Form {
            Section {
                MCPMarketplace(mcp: mcp)
            } header: { Text("Marketplace") } footer: {
                note("Official servers from the service itself where one exists, otherwise the most used community server. Remote servers that sign in with your browser keep their token in data/code/mcp-auth.")
            }
            Section {
                if mcp.servers.isEmpty {
                    Text("No MCP servers configured.").foregroundStyle(Palette.ink2)
                }
                ForEach(mcp.servers) { s in
                    HStack(spacing: 10) {
                        Circle().fill(color(s.status)).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(s.config.name).font(Typo.label)
                                Text(s.config.source).font(Typo.caption).foregroundStyle(Palette.ink3)
                                if s.config.trusted { StatusPill(text: "Trusted", kind: .neutral) }
                            }
                            Text(s.config.summary).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                            Text(statusText(s)).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
                        }
                        Spacer()
                        if s.status == .needsApproval {
                            Button("Approve") { mcp.approve(s.id) }.buttonStyle(PrimaryButtonStyle(height: 22))
                                .help("Run exactly this command: \(s.config.summary)")
                        } else if case .needsSignIn = s.status {
                            Button("Sign in") { mcp.signIn(s.id) }.buttonStyle(PrimaryButtonStyle(height: 22))
                        } else if s.config.url != nil, mcp.isSignedIn(s.id) {
                            Button("Sign out") { mcp.signOut(s.id) }.buttonStyle(PlainLinkStyle())
                        }
                        Button("Restart") { mcp.start(s.id) }.buttonStyle(SecondaryButtonStyle(height: 22)).disabled(s.config.disabled)
                    }
                }
            } header: {
                HStack {
                    Text("Servers")
                    Spacer()
                    Button("Reload") { mcp.reload() }.buttonStyle(PlainLinkStyle())
                }
            }
            Section {
                HStack {
                    Button("Edit project servers") { open(app.project?.appendingPathComponent(".asteral/mcp.json")) }
                        .buttonStyle(SecondaryButtonStyle(height: 26)).disabled(app.project == nil)
                    Button("Edit global servers") { open(CodePaths.data.appendingPathComponent("mcp.json")) }
                        .buttonStyle(SecondaryButtonStyle(height: 26))
                }
                Text(Self.example).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink2).textSelection(.enabled)
            } header: { Text("Configuration") } footer: {
                note("Same format as Claude Code's .mcp.json (also read from the project root). Tools appear to the agent as mcp__server__tool. Tools that change things ask every time (in every mode) unless the tool is read-only or the server has \"trusted\": true in the global file; a project's file can't mark a server trusted, and its servers need your approval first. Local servers run in a macOS sandbox (network on; writes only to their own folder, caches and the project; credentials unreadable), with their npm, pip and other caches inside the Asteral folder. Only the global file can set \"sandbox\": false.")
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }

    static let example = """
    {
      "mcpServers": {
        "docs": { "command": "npx", "args": ["-y", "some-mcp-server"] },
        "tracker": { "url": "http://localhost:8080/mcp", "headers": { "Authorization": "Bearer …" } }
      }
    }
    """

    private func open(_ url: URL?) {
        guard let url else { return }
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "{\n  \"mcpServers\": {\n  }\n}\n".write(to: url, atomically: true, encoding: .utf8)
        }
        app.openFile(url)
        dismiss()
    }

    private func color(_ s: MCPManager.Status) -> Color {
        switch s {
        case .ready: return Palette.aqua
        case .starting: return Palette.butter
        case .failed: return Palette.rose
        case .disabled, .stopped: return Palette.ink3
        case .needsSignIn, .signingIn, .needsApproval: return Palette.lilacStrong
        }
    }

    private func statusText(_ s: MCPManager.Server) -> String {
        switch s.status {
        case .ready: return "\(s.tools.count) tool\(s.tools.count == 1 ? "" : "s"): " + s.tools.prefix(6).map(\.name).joined(separator: ", ")
        case .starting: return "Starting…"
        case .failed(let m): return m
        case .disabled: return "Disabled"
        case .stopped: return "Stopped"
        case .needsSignIn: return "Needs you to sign in"
        case .signingIn: return "Finish signing in in your browser…"
        case .needsApproval: return "Defined by the project's own files: runs only after you approve this exact command (sandboxed)"
        }
    }
}

/// Gives the MCP settings page the app's manager without threading it through every view.
@MainActor
enum MCPManagerHolder { static weak var current: MCPManager? }

private struct ShortcutList: View {
    private let rows: [(String, String)] = [
        ("⌘N", "New session"), ("⌘O", "Open project"), ("⌘P", "Go to file (@ for symbols)"), ("⇧⌘P", "Command palette"),
        ("⇧⌘F", "Search in project"), ("⇧⌘M", "Problems"), ("⌘K", "Edit selection with AI (in the editor)"),
        ("Tab / Esc", "Accept / dismiss an autocomplete suggestion"), ("⌘S", "Save file"), ("⌘F", "Find in file"),
        ("⌘.", "Stop the agent"), ("⌥⌘1 – ⌥⌘4", "Files, Changes, Terminal, Preview"), ("⌥⌘5 – ⌥⌘9", "Simulator, Artifacts, Plan, Dashboard, Tasks"), ("⌥⌘0", "Show or hide the side panel"), ("⌘\\", "Close the part in use"), ("⌥⇧Space", "Ask from any app (change it in General)"), ("⌘,", "Settings"),
    ]
    var body: some View {
        Form {
            Section("Keyboard shortcuts") {
                ForEach(rows, id: \.0) { r in
                    LabeledContent(r.1) { Text(r.0).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink2) }
                }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
    }
}

private func note(_ text: String) -> some View {
    Text(LocalizedStringKey(text)).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
}


/// Figma via its REST API: the user pastes a personal access token they create in Figma (works on every plan).
private struct FigmaSection: View {
    @State private var connected = Figma.connected
    @State private var draft = ""
    @State private var status: String?
    @State private var checking = false

    var body: some View {
        Section {
            if connected {
                LabeledContent("Figma") {
                    HStack {
                        Text("Connected").foregroundStyle(.secondary)
                        Button("Disconnect") { Figma.setToken(nil); connected = false; status = nil }
                    }
                }
            } else {
                SecureField("Personal access token", text: $draft)
                HStack {
                    Button(checking ? "Checking…" : "Connect") { Task { await connect() } }
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                    Link("Create a token in Figma", destination: URL(string: "https://help.figma.com/hc/en-us/articles/8085703771159-Manage-personal-access-tokens")!)
                }
            }
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
        } header: { Text("Figma") } footer: {
            Text("Paste a token from Figma → Settings → Security → Personal access tokens, with File content read access. The agent can then open Figma links: pages, frames, exact layer specs and rendered images. It works on every Figma plan, including Starter. Asteral also runs this as its own MCP server (Settings → MCP servers → Figma, or `AsteralCode --figma-mcp` for any MCP app), so Figma's paid Dev Mode server isn't needed. The token stays in data/code/figma-token and is sent only to api.figma.com.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func connect() async {
        checking = true
        defer { checking = false }
        let previous = Figma.token
        Figma.setToken(draft)
        do {
            let me = try await Figma.get("/v1/me")
            connected = true
            draft = ""
            status = "Signed in to Figma as \(me["handle"] as? String ?? "your account")."
        } catch {
            Figma.setToken(previous)
            status = error.localizedDescription
        }
    }
}
