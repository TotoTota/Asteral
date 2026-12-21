import AppKit
import AsteralBrand
import SwiftTerm
import SwiftUI

struct SidePane: View {
    let tab: SidePaneTab
    @EnvironmentObject var app: CodeApp

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(SidePaneTab.allCases) { t in
                    Button { app.sidePane = t } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.symbol)
                            if tab == t { Text(t.title).lineLimit(1) }
                            if t == .problems, !app.problems.isEmpty {
                                Text("\(app.problems.count)").font(Typo.caption.weight(.semibold)).padding(.horizontal, 5)
                                    .background(Capsule().fill(Palette.rose)).foregroundStyle(Palette.roseInk)
                            }
                            if t == .changes, let n = app.current?.changes.count, n > 0 {
                                Text("\(n)").font(Typo.caption.weight(.semibold)).padding(.horizontal, 5)
                                    .background(Capsule().fill(Palette.butter)).foregroundStyle(Palette.onPastel)
                            }
                        }
                        .font(Typo.label)
                        .foregroundStyle(tab == t ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, tab == t ? 10 : 7).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(tab == t ? Palette.selection : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(t.title)
                }
                Spacer(minLength: 4)
                Button { app.sidePane = nil } label: { Image(systemName: "sidebar.right") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Hide side pane")
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())

            if let session = app.current {
                switch tab {
                case .files: FilesTab(session: session)
                case .search: SearchTab(session: session)
                case .changes: ChangesTab(session: session)
                case .problems: ProblemsTab(session: session)
                case .preview: PreviewTab(session: session, model: app.preview)
                case .simulator: SimulatorTab(session: session, model: app.simulator)
                case .terminal: TerminalTab(project: session.workspace.root)
                }
            }
        }
    }
}

// MARK: Files

private struct FilesTab: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @State private var showTree = true
    @State private var documents: [URL: EditorDocument] = [:]

    var body: some View {
        GeometryReader { geo in
            // In a narrow pane the editor gets the whole width; the tree button brings the files back.
            let roomForTree = geo.size.width >= 600
            content(tree: showTree && (roomForTree || app.activeFile == nil || treeForced))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .onChange(of: session.filesVersion) { _, _ in documents.values.forEach { $0.refreshFromDisk() } }
    }

    @State private var treeForced = false

    @ViewBuilder private func content(tree: Bool) -> some View {
        HStack(spacing: 0) {
            if tree || app.activeFile == nil {
                FileTree(root: session.workspace.root, version: session.filesVersion)
                    .frame(width: app.activeFile == nil ? nil : 200)
                    .frame(maxWidth: app.activeFile == nil ? .infinity : 200)
                if app.activeFile != nil { Rectangle().fill(Palette.hairline).frame(width: 1) }
            }
            if let url = app.activeFile {
                VStack(spacing: 0) {
                    tabs
                    if let doc = document(url) {
                        EditorArea(document: doc, fontSize: settings.editorFontSize)
                    }
                }
            }
        }
    }

    private func document(_ url: URL) -> EditorDocument? {
        if let d = documents[url] { return d }
        let d = EditorDocument(url: url)
        DispatchQueue.main.async { documents[url] = d }
        return d
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            Button { if showTree && !treeForced { treeForced = true } else { showTree.toggle(); treeForced = showTree } } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).padding(.horizontal, 10).help("Show files")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(app.openFiles, id: \.self) { url in
                        let active = app.activeFile == url
                        HStack(spacing: 6) {
                            Text(url.lastPathComponent).font(Typo.caption.weight(active ? .semibold : .regular))
                            if documents[url]?.dirty == true { Circle().fill(Palette.lilacStrong).frame(width: 6, height: 6) }
                            Button { app.closeFile(url); documents.removeValue(forKey: url) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                .buttonStyle(.plain).foregroundStyle(Palette.ink3)
                        }
                        .foregroundStyle(active ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(active ? Palette.surface : Palette.sidebar)
                        .onTapGesture { app.activeFile = url }
                    }
                }
            }
        }
        .frame(height: 30)
        .background(Palette.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

private struct EditorArea: View {
    @ObservedObject var document: EditorDocument
    @ObservedObject var controller: EditorController
    let fontSize: Double
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    @State private var inlineEdit: InlineEditor?
    @State private var autocompleter = Autocompleter()

    init(document: EditorDocument, fontSize: Double) {
        self.document = document
        self.controller = document.controller
        self.fontSize = fontSize
    }

    private var client: LLMClient { LLMClient(base: engine.base, apiKey: engine.apiKey) }
    private var autocompletePaused: Bool { app.isAnySessionRunning }

    var body: some View {
        VStack(spacing: 0) {
            if document.conflict {
                Banner(text: "This file changed on disk while you had unsaved edits.", action: ("Reload", { document.load() }))
                    .padding(8)
            }
            if let e = document.error {
                Text(e).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                CodeEditor(document: document, fontSize: fontSize)
                    .overlay(alignment: .top) {
                        if let edit = inlineEdit {
                            InlineEditBar(edit: edit,
                                          generate: { edit.generate(client: client, document: document) },
                                          accept: { result in
                                              controller.replace(edit.range, with: result)
                                              closeInlineEdit()
                                          },
                                          close: closeInlineEdit)
                        }
                    }
            }
            ViewThatFits(in: .horizontal) {
                statusBar(compact: false)
                statusBar(compact: true)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(Palette.sidebar)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
        .onAppear { hookAutocomplete(); jumpIfNeeded() }
        .onChange(of: app.pendingLine) { _, _ in jumpIfNeeded() }
        .onChange(of: controller.inlineEditRange) { _, range in
            guard let range else { return }
            autocompleter.cancel()
            inlineEdit = InlineEditor(range: range, original: controller.text(in: range))
        }
        .onDisappear { autocompleter.cancel() }
    }

    private func closeInlineEdit() {
        inlineEdit?.cancel()
        inlineEdit = nil
        controller.inlineEditRange = nil
        if let tv = controller.textView { tv.window?.makeFirstResponder(tv) }
    }

    /// The editor's bottom bar; in a narrow pane the labels become icons instead of wrapping.
    private func statusBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Text(document.language?.name.capitalized ?? "Plain text").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            if !compact {
                Text("\(document.text.components(separatedBy: "\n").count) lines").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Button { controller.requestInlineEdit() } label: {
                if compact { Image(systemName: "sparkles") } else { Label("Edit with AI", systemImage: "sparkles").lineLimit(1) }
            }
                .buttonStyle(.plain).font(Typo.caption).foregroundStyle(Palette.ink2).help("Rewrite the selected lines (⌘K)")
                .disabled(engine.state != .ready)
            Spacer(minLength: 6)
            Button { settings.autocomplete.toggle() } label: {
                HStack(spacing: 4) {
                    Circle().fill(!settings.autocomplete ? Palette.ink3 : autocompletePaused ? Palette.butter : Palette.aqua)
                        .frame(width: 6, height: 6)
                    if !compact {
                        Text(!settings.autocomplete ? "Autocomplete off" : autocompletePaused ? "Autocomplete paused" : "Autocomplete").lineLimit(1)
                    }
                }
                .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            .buttonStyle(.plain)
            .help(!settings.autocomplete ? "Autocomplete is off; click to turn on" : autocompletePaused ? "Paused while an agent is working, so it doesn't slow the agent down" : "Tab accepts a suggestion; click to turn off")
            if document.dirty {
                Button("Save") { document.save() }.buttonStyle(SecondaryButtonStyle(height: 22)).keyboardShortcut("s")
            } else {
                Text("Saved").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
        }
    }

    private func hookAutocomplete() {
        let doc = document
        controller.onTextChanged = { [autocompleter, settings, engine, app] in
            guard settings.autocomplete, engine.state == .ready, !app.isAnySessionRunning else { autocompleter.cancel(); return }
            autocompleter.schedule(document: doc, client: LLMClient(base: engine.base, apiKey: engine.apiKey)) {
                settings.autocomplete && engine.state == .ready && !app.isAnySessionRunning
            }
        }
    }

    private func jumpIfNeeded() {
        guard let target = app.pendingLine, target.url == document.url else { return }
        DispatchQueue.main.async {
            controller.goTo(line: target.line)
            app.pendingLine = nil
        }
    }
}

private struct FileTree: View {
    let root: URL
    let version: Int
    @State private var expanded: Set<URL> = []
    @EnvironmentObject var app: CodeApp

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows, id: \.url) { row in
                    Button {
                        if row.isDir { if expanded.contains(row.url) { expanded.remove(row.url) } else { expanded.insert(row.url) } }
                        else { app.openFile(row.url) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: row.isDir ? (expanded.contains(row.url) ? "chevron.down" : "chevron.right") : "doc")
                                .font(.system(size: row.isDir ? 9 : 11)).frame(width: 12).foregroundStyle(Palette.ink3)
                            if row.isDir { Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(Palette.lilacStrong) }
                            Text(row.url.lastPathComponent).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, CGFloat(row.depth) * 12 + 8).padding(.vertical, 3.5)
                        .background(app.activeFile == row.url ? Palette.selection : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([row.url]) }
                        Button("Copy path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(row.url.path, forType: .string) }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .id(version)
    }

    private struct Row { let url: URL; let isDir: Bool; let depth: Int }

    private var rows: [Row] {
        var out: [Row] = []
        func walk(_ dir: URL, _ depth: Int) {
            let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let sorted = items.filter { u in
                let n = u.lastPathComponent
                return !(n.hasPrefix(".") && n != ".asteral") && !Workspace.ignoredDirs.contains(n) && n != ".DS_Store"
            }.map { ($0, (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) }
                .sorted { $0.1 != $1.1 ? $0.1 : $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
            for (u, isDir) in sorted.prefix(500) {
                out.append(Row(url: u, isDir: isDir, depth: depth))
                if isDir && expanded.contains(u) { walk(u, depth + 1) }
            }
        }
        walk(root, 0)
        return out
    }
}

// MARK: Changes

private struct ChangesTab: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var expanded: Set<String> = []
    @State private var sideBySide = false
    @State private var confirmRevert: String?

    var body: some View {
        let changes = session.changes
        VStack(spacing: 0) {
            if changes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "plusminus").font(.system(size: 26)).foregroundStyle(Palette.lilacStrong)
                    Text("Nothing to review").font(Typo.title).foregroundStyle(Palette.ink)
                    Text("Files this session creates or edits appear here. Keep or undo each change, hunk by hunk.")
                        .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 300)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    Text("\(changes.count) file\(changes.count == 1 ? "" : "s")").font(Typo.label).foregroundStyle(Palette.ink)
                    Text("+\(changes.map(\.added).reduce(0, +))").font(Typo.caption.monospacedDigit()).foregroundStyle(SwiftUI.Color(nsColor: Highlighter.addedFg))
                    Text("−\(changes.map(\.removed).reduce(0, +))").font(Typo.caption.monospacedDigit()).foregroundStyle(SwiftUI.Color(nsColor: Highlighter.removedFg))
                    Spacer()
                    Picker("", selection: $sideBySide) {
                        Image(systemName: "rectangle.split.1x2").tag(false).help("Unified")
                        Image(systemName: "rectangle.split.2x1").tag(true).help("Side by side")
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 76)
                    Button("Undo all") { confirmRevert = "*" }.buttonStyle(SecondaryButtonStyle(height: 24))
                    Button("Keep all") { session.acceptAll() }.buttonStyle(PrimaryButtonStyle(height: 24))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider().overlay(Palette.hairline)
                if !session.reviewComments.isEmpty { ReviewCommentsBar(session: session) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(changes) { c in fileCard(c) }
                    }
                    .padding(14)
                }
            }
        }
        .confirmationDialog(confirmRevert == "*" ? "Undo every change from this session?" : "Undo all changes to this file?",
                            isPresented: Binding(get: { confirmRevert != nil }, set: { if !$0 { confirmRevert = nil } })) {
            Button("Undo", role: .destructive) {
                if confirmRevert == "*" { changes.forEach { session.revert($0.path) } } else if let p = confirmRevert { session.revert(p) }
                confirmRevert = nil
            }
        } message: {
            Text("Files go back to how they were before the session changed them. New files are deleted. You can still rewind from the conversation.")
        }
        .onAppear { if expanded.isEmpty, let first = changes.first { expanded.insert(first.path) } }
    }

    private func fileCard(_ c: AgentSession.Change) -> some View {
        let open = expanded.contains(c.path)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { if open { expanded.remove(c.path) } else { expanded.insert(c.path) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundStyle(Palette.ink3)
                        Text(session.relative(c.path)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink)
                            .lineLimit(1).truncationMode(.middle)
                        if c.created { StatusPill(text: "New", kind: .ready) }
                        if c.deleted { StatusPill(text: "Deleted", kind: .error) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text("+\(c.added)").font(Typo.caption.monospacedDigit()).foregroundStyle(SwiftUI.Color(nsColor: Highlighter.addedFg))
                Text("−\(c.removed)").font(Typo.caption.monospacedDigit()).foregroundStyle(SwiftUI.Color(nsColor: Highlighter.removedFg))
                Menu {
                    if !c.deleted { Button("Open in editor") { app.openFile(URL(fileURLWithPath: c.path)) } }
                    Button("Keep file") { session.acceptFile(c.path) }
                    Button("Undo file…") { confirmRevert = c.path }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
            }
            if open {
                ForEach(session.hunks(for: c.path)) { h in
                    HunkView(hunk: h, sideBySide: sideBySide,
                             keep: { session.acceptHunk(h, in: c.path) },
                             undo: { session.rejectHunk(h, in: c.path) },
                             comments: session.reviewComments.filter { $0.path == c.path },
                             addComment: { line, text in
                                 session.reviewComments.append(.init(path: c.path, line: line.newLine ?? line.oldLine, code: line.text, text: text))
                             },
                             removeComment: { id in session.reviewComments.removeAll { $0.id == id } })
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
    }
}

/// One change with its own Keep and Undo, in unified or side-by-side form.
private struct HunkView: View {
    let hunk: Hunk
    let sideBySide: Bool
    let keep: () -> Void
    let undo: () -> Void
    /// Line comments (unified view): this file's, shown under the hunk they belong to.
    var comments: [AgentSession.ReviewComment] = []
    var addComment: ((DiffLine, String) -> Void)?
    var removeComment: ((UUID) -> Void)?
    @State private var hover = false
    @State private var commenting: DiffLine?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(hunk.newLines.isEmpty ? "Removed at line \(hunk.newStart + 1)"
                     : hunk.newLines.count == 1 ? "Line \(hunk.newStart + 1)" : "Lines \(hunk.newStart + 1)–\(hunk.newStart + hunk.newLines.count)")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                Button("Undo", action: undo).buttonStyle(SecondaryButtonStyle(height: 22)).help("Restore the original lines in the file")
                Button("Keep", action: keep).buttonStyle(SecondaryButtonStyle(height: 22)).help("Accept this change and remove it from review")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Palette.sidebar)
            if sideBySide { splitView } else {
                DiffView(lines: unifiedLines, onComment: addComment == nil ? nil : { commenting = $0 })
                    .overlay(RoundedRectangle(cornerRadius: 0).stroke(.clear))
            }
            let mine = comments.filter { c in unifiedLines.contains { ($0.newLine ?? $0.oldLine) == c.line && $0.text == c.code } }
            if let addComment, !mine.isEmpty || commenting != nil {
                HunkComments(comments: mine, editing: $commenting, add: addComment, remove: { removeComment?($0) })
                    .background(Palette.sidebar.opacity(0.5))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
    }

    private var unifiedLines: [DiffLine] {
        var out: [DiffLine] = []
        for (k, l) in hunk.before.enumerated() { out.append(DiffLine(kind: .context, text: l, newLine: hunk.newStart - hunk.before.count + k + 1)) }
        for (k, l) in hunk.oldLines.enumerated() { out.append(DiffLine(kind: .removed, text: l, oldLine: hunk.oldStart + k + 1)) }
        for (k, l) in hunk.newLines.enumerated() { out.append(DiffLine(kind: .added, text: l, newLine: hunk.newStart + k + 1)) }
        for (k, l) in hunk.after.enumerated() { out.append(DiffLine(kind: .context, text: l, newLine: hunk.newStart + hunk.newLines.count + k + 1)) }
        return out
    }

    private var splitView: some View {
        let rows = max(hunk.oldLines.count, hunk.newLines.count)
        return VStack(spacing: 0) {
            ForEach(Array(hunk.before.enumerated()), id: \.offset) { _, l in row(l, .context, l, .context) }
            ForEach(0..<rows, id: \.self) { i in
                row(i < hunk.oldLines.count ? hunk.oldLines[i] : nil, .removed, i < hunk.newLines.count ? hunk.newLines[i] : nil, .added)
            }
            ForEach(Array(hunk.after.enumerated()), id: \.offset) { _, l in row(l, .context, l, .context) }
        }
    }

    private func row(_ left: String?, _ lk: DiffLine.Kind, _ right: String?, _ rk: DiffLine.Kind) -> some View {
        HStack(spacing: 0) {
            cell(left, lk)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            cell(right, rk)
        }
    }

    private func cell(_ text: String?, _ kind: DiffLine.Kind) -> some View {
        let bg: SwiftUI.Color = text == nil ? Palette.sidebar.opacity(0.6)
            : kind == .added ? SwiftUI.Color(nsColor: Highlighter.addedBg) : kind == .removed ? SwiftUI.Color(nsColor: Highlighter.removedBg) : .clear
        let fg: SwiftUI.Color = kind == .added ? SwiftUI.Color(nsColor: Highlighter.addedFg) : kind == .removed ? SwiftUI.Color(nsColor: Highlighter.removedFg) : Palette.ink2
        return Text(text.map { $0.isEmpty ? " " : $0 } ?? " ")
            .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(fg)
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bg)
    }
}

// MARK: Terminal

private struct TerminalTab: View {
    let project: URL
    @EnvironmentObject var app: CodeApp
    @State private var generation = 0
    @State private var selection: Int = 0 // 0 = shell, otherwise a job id

    var body: some View {
        if let session = app.current { content(jobs: session.jobs) }
    }

    private func content(jobs: JobManager) -> some View {
        JobsAware(jobs: jobs) { list in
            VStack(spacing: 0) {
                if !list.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            chip("Shell", id: 0, running: true)
                            ForEach(list) { job in chip("Job \(job.id): \(job.command)", id: job.id, running: job.running) }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .background(Palette.sidebar)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                }
                if selection != 0, let job = list.first(where: { $0.id == selection }) {
                    JobLogView(job: job, stop: { jobs.stop(job.id) }, close: { jobs.remove(job.id); selection = 0 })
                } else {
                    TerminalView(project: project).id("\(project.path)#\(generation)")
                    HStack {
                        Text("zsh · \(project.lastPathComponent)").font(Typo.caption).foregroundStyle(Palette.ink3)
                        Spacer()
                        Button("New shell") { generation += 1 }.buttonStyle(SecondaryButtonStyle(height: 22))
                    }
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Palette.sidebar)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                }
            }
        }
    }

    private func chip(_ title: String, id: Int, running: Bool) -> some View {
        Button { selection = id } label: {
            HStack(spacing: 6) {
                Circle().fill(running ? Palette.aqua : Palette.ink3).frame(width: 6, height: 6)
                Text(title).font(Typo.caption).lineLimit(1).frame(maxWidth: 220)
            }
            .foregroundStyle(selection == id ? Palette.ink : Palette.ink2)
            .padding(.horizontal, 10).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(selection == id ? Palette.selection : .clear))
        }
        .buttonStyle(.plain)
    }
}

/// Re-renders when the job list changes.
private struct JobsAware<Content: View>: View {
    @ObservedObject var jobs: JobManager
    @ViewBuilder let content: ([JobManager.Job]) -> Content
    var body: some View { content(jobs.jobs) }
}

private struct JobLogView: View {
    @ObservedObject var job: JobManager.Job
    let stop: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(job.log.isEmpty ? "(no output yet)" : job.log)
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: job.log.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            HStack(spacing: 8) {
                Text(job.command).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                Spacer()
                if job.running {
                    StatusPill(text: "Running", kind: .ready)
                    Button("Stop", action: stop).buttonStyle(SecondaryButtonStyle(height: 22))
                } else {
                    StatusPill(text: "Exited \(job.exitCode ?? 0)", kind: job.exitCode == 0 ? .neutral : .error)
                    Button("Close", action: close).buttonStyle(SecondaryButtonStyle(height: 22))
                }
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(Palette.sidebar)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
    }
}

/// A real terminal (SwiftTerm) running a login zsh in the project folder.
struct TerminalView: NSViewRepresentable {
    /// Fully flexible: take whatever width and height the layout offers (otherwise AppKit reports the content's
    /// width as a minimum and the side pane grows wider than the window).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LocalProcessTerminalView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: proposal.height ?? 240)
    }

    let project: URL
    /// HOME for the shell (a Duo agent's computer keeps its shell history and dotfiles inside itself).
    var home: URL? = nil

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let tv = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.nativeBackgroundColor = NSColor(Palette.surface)
        tv.nativeForegroundColor = NSColor(Palette.ink)
        tv.caretColor = NSColor(Palette.lilacStrong)
        tv.selectedTextBackgroundColor = NSColor(Palette.selection)
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("HOME=\(home?.path ?? NSHomeDirectory())")
        if home != nil { env.append("HISTFILE=\(project.appendingPathComponent(".zsh_history").path)") }
        env.append("PATH=\(Shell.environment["PATH"] ?? "/usr/bin:/bin")")
        env.append("LANG=en_US.UTF-8")
        tv.startProcess(executable: "/bin/zsh", args: ["-l"], environment: env, execName: "-zsh", currentDirectory: project.path)
        return tv
    }

    func updateNSView(_ nsView: LocalProcessTerminalView, context: Context) {}

    static func dismantleNSView(_ nsView: LocalProcessTerminalView, coordinator: ()) {
        nsView.terminate()
    }
}
