import AppKit
import AsteralBrand
import SwiftUI

/// "Build in code": a handoff bundle (the design's files, screenshots of every frame and a written spec) that
/// a Code session reads to implement the design in a real project.
@MainActor
enum DesignHandoff {
    static var root: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("handoffs", isDirectory: true)) }

    struct Bundle {
        var folder: URL
        var screens: [URL]
    }

    static func make(_ design: DesignProject, system: DesignSystem?, session: SessionRecord?) async -> Bundle? {
        let fm = FileManager.default
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmm"
        let folder = root.appendingPathComponent("\(design.title.safeFileName.replacingOccurrences(of: " ", with: "-"))-\(stamp.string(from: Date()))", isDirectory: true)
        try? fm.removeItem(at: folder)
        let files = CodePaths.dir(folder.appendingPathComponent("design", isDirectory: true))
        for name in (try? fm.contentsOfDirectory(atPath: design.folder.path)) ?? [] where !name.hasPrefix(".") && name != "design.json" {
            try? fm.copyItem(at: design.folder.appendingPathComponent(name), to: files.appendingPathComponent(name))
        }
        // Structured tokens travel with the handoff: JSON and a Tailwind config next to the CSS.
        if let system, let tokens = DesignTokens.sync(system.folder) {
            try? tokens.json().write(to: files.appendingPathComponent("tokens.json"))
            try? tokens.tailwind().write(to: files.appendingPathComponent("tailwind.config.js"), atomically: true, encoding: .utf8)
        }
        let renderer = DesignRenderer()
        let screensDir = CodePaths.dir(folder.appendingPathComponent("screens", isDirectory: true))
        var screens: [URL] = []
        for (label, img) in await renderer.images(design, includeMobile: design.kind.isScrollingPage) {
            guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            let url = screensDir.appendingPathComponent("\(label).png")
            if (try? png.write(to: url)) != nil { screens.append(url) }
        }
        let titles = await renderer.frameTitles(design)
        let spec = self.spec(design, system: system, session: session, titles: titles, screens: screens.map(\.lastPathComponent))
        guard (try? spec.write(to: folder.appendingPathComponent("HANDOFF.md"), atomically: true, encoding: .utf8)) != nil else { return nil }
        return Bundle(folder: folder, screens: screens)
    }

    static func spec(_ design: DesignProject, system: DesignSystem?, session: SessionRecord?, titles: [String], screens: [String]) -> String {
        var s = "# Handoff: \(design.title)\n\n"
        let what: String
        switch design.kind {
        case .slides: what = "A slide deck"
        case .prototype: what = "An interactive prototype"
        case .onepager: what = "A one-pager"
        case .landing: what = "A landing page"
        case .wireframe: what = "A wireframe"
        case .social: what = "A set of social posts"
        case .motion: what = "A motion design (a pixel-art or dithered animation in one HTML file, drawn by window.renderAt(t))"
        }
        s += "\(what) made in Asteral Design"
        if let system { s += " with the \(system.name) design system" }
        s += ". The HTML and CSS in `design/` are the reference implementation; the screenshots in `screens/` are the visual source of truth.\n\n"
        if let session {
            let asks = session.items.filter { $0.kind == .user && !$0.text.isEmpty }.map(\.text)
            if !asks.isEmpty {
                s += "## Brief and decisions (the designer's requests, in order)\n" + asks.prefix(30).map { "- " + $0.replacingOccurrences(of: "\n", with: " ").prefix(400) }.joined(separator: "\n") + "\n\n"
            }
        }
        let frameName = design.kind == .slides ? "Slide" : design.kind == .onepager ? "Page" : design.kind == .social ? "Frame" : "Page"
        if !titles.isEmpty {
            s += "## \(design.kind.frameSelector == nil ? "Page" : "Frames")\n" + titles.enumerated().map { "\($0.offset + 1). \(frameName): \($0.element.isEmpty ? "(no heading)" : $0.element)" }.joined(separator: "\n") + "\n\n"
        }
        s += "## Screens\n" + screens.map { "- `screens/\($0)`" }.joined(separator: "\n") + "\n\n"
        s += "## Files\n"
        s += "- `design/index.html`: structure and content.\n- `design/styles.css`: all styling, using the tokens.\n"
        if !CanvasEdits.load(design).isEmpty {
            s += "- `design/edits.css`: the designer's final style adjustments, made directly on the canvas (selectors by frame number and element position). Apply them; they win over styles.css.\n"
        }
        if FileManager.default.fileExists(atPath: design.folder.appendingPathComponent("script.js").path),
           let js = try? String(contentsOf: design.folder.appendingPathComponent("script.js"), encoding: .utf8),
           js.trimmingCharacters(in: .whitespacesAndNewlines).count > 30 {
            s += "- `design/script.js`: interactions and states to implement properly.\n"
        }
        s += "- `design/design-system.css`: the design tokens (CSS custom properties).\n"
        if system?.structuredTokens != nil {
            s += "- `design/tokens.json` and `design/tailwind.config.js`: the same tokens, structured and as a Tailwind theme.\n"
        }
        if !((try? FileManager.default.contentsOfDirectory(atPath: design.folder.appendingPathComponent("assets").path)) ?? []).isEmpty { s += "- `design/assets/`: images and icons used by the design.\n" }
        s += "- `design/asteral-runtime.*`: Asteral's canvas runtime. Don't port it.\n\n"
        let tweaks = DesignEditing.loadTweaks(design)
        if !tweaks.isEmpty {
            s += "## Final tweak values\nThese custom properties were tuned by the designer; use these values:\n" + tweaks.map { "- `\($0.name)`: \($0.cssValue)" }.joined(separator: "\n") + "\n\n"
        }
        if let system, !system.tokens.isEmpty {
            s += "## Design tokens (\(system.name))\n```css\n\(system.tokens.trimmedMiddle(6000))\n```\n\n"
            if !system.rules.isEmpty { s += "## Design system rules\n\(system.rules.trimmedMiddle(5000))\n\n" }
        }
        let comments = DesignEditing.loadComments(design).filter { $0.status != .open }
        if !comments.isEmpty {
            s += "## Review notes already addressed\n" + comments.prefix(30).map { "- \($0.label): \($0.text)" }.joined(separator: "\n") + "\n\n"
        }
        s += """
        ## How to implement
        - Build it in the project's existing stack and conventions. Reuse its components, styling approach and tokens where they exist; map the design's tokens onto the project's.
        - Match layout, spacing, type scale, colors, radii and states faithfully. Compare your result with the screenshots.
        - Make it responsive and accessible (semantic elements, labels, focus states, keyboard support).
        - Replace the prototype's plain JavaScript with the project's own state management and routing.
        - Use the real content from the design; keep `asteral.complete(…)` calls only if the project has its own model API to call instead.
        """
        return s + "\n"
    }

    /// For coding agents outside Asteral: the bundle travels as a .zip next to this prompt.
    static func agentPrompt(design: DesignProject, notes: String, zipName: String) -> String {
        var p = """
        Build the design "\(design.title)" from Asteral Design in this project.

        The handoff bundle is \(zipName). Unzip it and read HANDOFF.md first: it has the brief, the \
        \(design.kind.frameSelector == nil ? "pages" : "frames"), the design tokens and implementation notes.
        - design/index.html and design/styles.css (and design/script.js, if present): the reference implementation in plain HTML and CSS.
        - design/edits.css, if present: the designer's final style adjustments; they win over styles.css.
        - screens/: screenshots of every \(design.kind.frameSelector == nil ? "page" : "frame"), the visual source of truth.

        Explore this project first to find where the design belongs and which components, styles and tokens to reuse. \
        Then build it in the project's own stack, matching layout, spacing, type, colors and states, and compare your \
        result with the screenshots. Don't port design/asteral-runtime.*; it's the design tool's canvas runtime.
        """
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { p += "\n\nExtra instructions: \(n)" }
        return p
    }

    /// The bundle folder as a .zip.
    static func zip(_ folder: URL, to dest: URL) -> Bool {
        try? FileManager.default.removeItem(at: dest)
        return (try? Workspace.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", folder.path, dest.path], timeout: 120))?.status == 0
    }

    static func prompt(bundle: URL, design: DesignProject, notes: String, plan: Bool) -> String {
        var p = """
        Build the design "\(design.title)" from Asteral Design in this project.

        The handoff bundle is at \(bundle.path) (outside the project and read-only; read its files by absolute path):
        - HANDOFF.md: the brief, frames, tokens and implementation notes. Read it first.
        - design/index.html, design/styles.css and design/script.js: the reference implementation in plain HTML and CSS.
        - screens/: rendered screenshots of every frame or page.

        Explore the project first to find where this belongs and which components, styles and tokens to reuse. Then \
        \(plan ? "present a plan with exit_plan_mode before changing anything" : "implement it") faithfully in the project's \
        own stack, and check the result against the screenshots.
        """
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { p += "\n\nNotes from the designer: \(n)" }
        return p
    }
}

/// Hands the design off: to a Code session in a project (Asteral Code), or as a .zip and a copy-ready prompt for any
/// other coding agent.
struct HandoffSheet: View {
    let design: DesignProject
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @Environment(\.dismiss) private var dismiss
    enum Target: Hashable { case asteral, agents }
    @State private var target: Target
    @State private var project: URL?
    @State private var notes = ""
    @State private var plan = true
    @State private var working = false
    @State private var copied = false
    @State private var saved: URL?
    @State private var failed = false

    init(design: DesignProject, target: Target = .asteral) {
        self.design = design
        _target = State(initialValue: target)
    }

    private var zipName: String { design.title.safeFileName.replacingOccurrences(of: " ", with: "-") + "-handoff.zip" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Hand off to code").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                Picker("", selection: $target) {
                    Text("Asteral Code").tag(Target.asteral)
                    Text("Other coding agents").tag(Target.agents)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Text(target == .asteral
                 ? "Nova packs the design, screenshots of every \(design.kind.frameSelector == nil ? "page" : "frame") and a written spec, then opens a Code session in your project to build it with the project's own stack."
                 : "Download the bundle (the design's files, screenshots of every \(design.kind.frameSelector == nil ? "page" : "frame") and HANDOFF.md), then give it and this prompt to Claude Code, Codex, Cursor or any coding agent.")
                .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            if target == .asteral { projectPicker }
            VStack(alignment: .leading, spacing: 6) {
                Text("Extra instructions (optional)").font(Typo.label).foregroundStyle(Palette.ink)
                TextEditor(text: $notes)
                    .font(Typo.body).scrollContentBackground(.hidden).padding(8).frame(height: 56)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
                Text("For example: \"Use our React components and Tailwind\" or \"Only the settings screen\".").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            if target == .asteral {
                Picker("Start with", selection: $plan) {
                    Text("A plan to approve").tag(true)
                    Text("Building right away (accept edits)").tag(false)
                }
                .pickerStyle(.radioGroup)
            } else {
                promptBlock
            }
            HStack {
                if working { ProgressView().controlSize(.small); Text(target == .asteral ? "Rendering screens…" : "Packing the bundle…").font(Typo.caption).foregroundStyle(Palette.ink2) }
                else if target == .agents, let saved {
                    Image(systemName: "checkmark.circle").foregroundStyle(Palette.aquaInk)
                    Button("Saved \(saved.lastPathComponent) · Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                        .buttonStyle(PlainLinkStyle()).font(Typo.caption).lineLimit(1)
                } else if failed { Text("Couldn't pack the bundle.").font(Typo.caption).foregroundStyle(Palette.roseInk) }
                Spacer()
                Button(target == .asteral ? "Cancel" : "Done") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28)).keyboardShortcut(.cancelAction)
                if target == .asteral {
                    Button("Build in Asteral Code") {
                        guard let project else { return }
                        working = true
                        Task {
                            await app.handoff(design, to: project, notes: notes, plan: plan)
                            working = false
                            dismiss()
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction).disabled(project == nil || working)
                } else {
                    Button { downloadZip() } label: { Label("Download .zip", systemImage: "arrow.down.circle") }
                        .buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction).disabled(working)
                }
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(Palette.canvas)
        .onAppear { project = app.project ?? settings.recentProjects.first.map { URL(fileURLWithPath: $0) } }
        .onChange(of: notes) { _, _ in copied = false }
    }

    private var projectPicker: some View {
        HStack {
            Image(systemName: "folder").foregroundStyle(Palette.ink2)
            Menu {
                ForEach(settings.recentProjects.prefix(8), id: \.self) { path in
                    Button(URL(fileURLWithPath: path).lastPathComponent) { project = URL(fileURLWithPath: path) }
                }
                if !settings.recentProjects.isEmpty { Divider() }
                Button("Choose folder…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                    p.prompt = "Build here"
                    if p.runModal() == .OK { project = p.url }
                }
            } label: {
                Text(project?.path ?? "Choose a project").font(Typo.body).lineLimit(1).truncationMode(.middle)
            }
            .menuStyle(.button).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
    }

    /// The prompt to paste into another agent, with the extra instructions folded in.
    private var promptBlock: some View {
        let text = DesignHandoff.agentPrompt(design: design, notes: notes, zipName: zipName)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Prompt").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(SecondaryButtonStyle(height: 24)).help("Copy the prompt")
            }
            ScrollView {
                Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
            }
            .frame(height: 150)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
        }
    }

    private func downloadZip() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = zipName
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = true
        failed = false
        saved = nil
        Task {
            let bundle = await app.handoffBundle(design)
            let ok = bundle.map { DesignHandoff.zip($0.folder, to: url) } ?? false
            working = false
            if ok { saved = url } else { failed = true }
        }
    }
}
