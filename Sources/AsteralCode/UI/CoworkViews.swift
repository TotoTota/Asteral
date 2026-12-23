import AppKit
import AsteralBrand
import SwiftUI

// Cowork's task view (docs/COWORK_REDESIGN.md, step 4): the right panel with Progress, Outputs, Context and Changes.

/// Where a Cowork task stands, in a few words (the header, the panel, the sidebar).
@MainActor
enum CoworkPhase {
    static func text(_ s: AgentSession) -> String {
        if s.record.cowork?.queued != nil { return "Queued" }
        if s.pendingPlan != nil { return "Plan ready for you" }
        if s.pendingPermission != nil || s.pendingPause != nil { return "Needs you" }
        let staged = s.record.cowork?.staged == true
        if s.running {
            guard staged else { return "Working" }
            if s.record.cowork?.approved != true { return s.record.cowork?.flow == true ? "Working" : "Looking and planning" }
            let todos = s.record.todos
            if let i = todos.firstIndex(where: { $0.status == "in_progress" }) { return "Step \(i + 1) of \(todos.count)" }
            return todos.allSatisfy { $0.status == "completed" } && !todos.isEmpty ? "Checking the work" : "Working"
        }
        if staged && s.record.cowork?.approved == true { return "Done" }
        return s.record.items.isEmpty ? "Not started" : s.record.cowork?.flow == true ? "" : "Waiting for you"
    }

    /// When the current step (or the turn) started, for the elapsed time.
    static func stepStart(_ s: AgentSession) -> Date? {
        let items = s.record.items
        guard let i = items.lastIndex(where: { $0.kind == .user || ($0.kind == .notice && CoworkSteps.isStepNotice($0.text)) }) else { return nil }
        return items[i].date
    }
}

/// The task panel's remembered layout: open or closed, and which sections are folded. Kept in the Asteral folder
/// (`data/code/cowork/panel.json`), since the app clears its macOS preferences.
struct CoworkPanelPrefs: Codable, Equatable {
    var open = true
    var folded: Set<String> = []
    /// "Keep Qwen" on the Cowork home's offer to switch to Inkling.
    var keepQwen: Bool?

    private static var file: URL { CoworkStore.folder.appendingPathComponent("panel.json") }
    static func load() -> CoworkPanelPrefs { (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? CoworkPanelPrefs() }
    func save() { try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic) }
}

/// The right panel of a Cowork task: Progress, Outputs (with the viewer), Context, and Changes (keep or undo).
struct CoworkTaskPanel: View {
    @ObservedObject var session: AgentSession
    @Binding var prefs: CoworkPanelPrefs
    @EnvironmentObject var engine: EngineConnection
    @State private var shown: URL?

    var body: some View {
        let changes = session.coworkChanges
        let pending = changes.filter { !$0.kept }
        ScrollView {
            // One quiet column, sections divided by hairlines (no stacked cards); empty sections stay out of the way.
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 6)
                // (One conversation shows its checklist in the chat.)
                if session.record.cowork?.flow != true {
                    section("progress", "Progress", systemImage: "list.bullet.circle", trailing: CoworkPhase.text(session)) { progress }
                }
                if let browser = session.browser {
                    section("browser", "Browser", systemImage: "globe", trailing: browser.loading ? "loading…" : nil) { CoworkBrowserView(model: browser, annotator: browser.annotator, session: session) }
                }
                section("outputs", "Outputs", systemImage: "doc.richtext", trailing: outputCount == 0 ? nil : "\(outputCount)") { outputs }
                if !changes.isEmpty {
                    section("changes", "Changes", systemImage: "arrow.triangle.2.circlepath",
                            trailing: pending.isEmpty ? "all reviewed" : "\(pending.count) to review") { changeList(changes, pending) }
                }
                section("context", "Context", systemImage: "folder", trailing: nil, last: true) { context }
            }
            .padding(.horizontal, 8).padding(.bottom, 16)
        }
    }

    // MARK: Sections

    @ViewBuilder private var progress: some View {
        let todos = session.record.todos
        if todos.isEmpty {
            Text(session.running ? "Nova is looking at the folder; the steps appear here with the plan." : "The steps appear here once Nova plans the task.")
                .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(todos.enumerated()), id: \.element.id) { i, t in
            HStack(alignment: .top, spacing: 8) {
                Group {
                    if t.status == "in_progress" && session.running {
                        ProgressView().controlSize(.mini).frame(width: 13, height: 13)
                    } else {
                        Image(systemName: t.status == "completed" ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12)).foregroundStyle(t.status == "completed" ? Palette.lilacStrong : Palette.ink3)
                    }
                }
                .padding(.top, 1)
                Text("\(i + 1). \(t.content)").font(t.status == "in_progress" ? Typo.caption.weight(.semibold) : Typo.caption)
                    .foregroundStyle(t.status == "completed" ? Palette.ink3 : Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if session.running {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let since = CoworkPhase.stepStart(session).map { ctx.date.timeIntervalSince($0) } ?? 0
                Text("\(nowLine) · \(Self.elapsed(since))").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).monospacedDigit()
            }
            .padding(.top, 2)
        }
    }

    private var madeArtifacts: [MadeThing] {
        session.made(session.record.items).filter { if case .artifact = $0 { return true }; return false }
    }
    private var outputCount: Int { session.coworkResults.count + madeArtifacts.count }

    @ViewBuilder private var outputs: some View {
        let files = session.coworkResults, artifacts = madeArtifacts
        ForEach(artifacts, id: \.self) { MadeCard(thing: $0, session: session) }
        if files.isEmpty, !artifacts.isEmpty {
            EmptyView()
        } else if files.isEmpty {
            Text(session.running ? "Documents appear here as Nova writes them." : "No documents yet.").font(Typo.caption).foregroundStyle(Palette.ink3)
        } else {
            let current = shown.flatMap { files.contains($0) ? $0 : nil } ?? files.last!
            ForEach(files, id: \.self) { url in
                Button { shown = url } label: {
                    HStack(spacing: 8) {
                        Image(systemName: DocumentViewer.symbol(url)).font(.system(size: 12)).foregroundStyle(Palette.ink2).frame(width: 16)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(url.lastPathComponent).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(session.relative(url.deletingLastPathComponent().path)).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(url == current ? Palette.selection : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Open") { NSWorkspace.shared.open(url) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            VStack(spacing: 0) {
                HStack {
                    Text(current.lastPathComponent).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2).lineLimit(1)
                    Spacer()
                    Button { session.showMade = MadeRequest(thing: .file(current)) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Open beside the chat")
                    Button { NSWorkspace.shared.open(current) } label: { Image(systemName: "arrow.up.forward.app") }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Open in its app")
                }
                .padding(.horizontal, 10).frame(height: 30)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                DocumentViewer(url: current).id(current).frame(height: 380)
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.canvas))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var context: some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([session.workspace.root]) } label: {
            Label(session.workspace.root.lastPathComponent, systemImage: "folder.fill").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
        }
        .buttonStyle(.plain).help(session.workspace.root.path)
        Label("Locked to this folder", systemImage: "lock").font(Typo.caption).foregroundStyle(Palette.ink2)
        Label(session.webLevel == .full ? "Web, browser and connectors on" : session.canSearch ? "Web search and connectors on" : session.connectorsAllowed ? "Connectors on" : "No web or connectors", systemImage: "globe")
            .font(Typo.caption).foregroundStyle(Palette.ink2)
        Label(engine.brand.title, systemImage: "cpu").font(Typo.caption).foregroundStyle(Palette.ink2)
        // What this task drew on: the skills it loaded and the connectors it called.
        let tools = session.record.items.filter { $0.kind == .tool && $0.status == .done }
        let skills = Array(Set(tools.filter { $0.toolName == "use_skill" }.compactMap(\.detail))).sorted()
        let connectors = Array(Set(tools.compactMap { t in t.toolName.flatMap { session.mcp.tool(named: $0)?.server } })).sorted()
        if !skills.isEmpty {
            Label("Skills: " + skills.joined(separator: ", "), systemImage: "book.closed").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
        }
        if !connectors.isEmpty {
            Label("Connectors used: " + connectors.joined(separator: ", "), systemImage: "puzzlepiece.extension").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
        }
        ForEach(session.record.memoryFiles, id: \.self) { f in
            Label(session.relative(f), systemImage: "text.book.closed").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
        }
        let read = filesRead
        if !read.isEmpty {
            Text("Read (\(read.count))").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3).padding(.top, 4)
            ForEach(read.prefix(12), id: \.self) { f in
                Label(f, systemImage: "doc.text").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
            }
            if read.count > 12 { Text("…and \(read.count - 12) more").font(.system(size: 10.5)).foregroundStyle(Palette.ink3) }
        }
    }

    @ViewBuilder private func changeList(_ changes: [CoworkChange], _ pending: [CoworkChange]) -> some View {
        if pending.isEmpty {
            Text(changes.isEmpty ? "Every change Nova makes is listed here, to keep or undo." : "All \(changes.count) reviewed.")
                .font(Typo.caption).foregroundStyle(Palette.ink3)
        }
        ForEach(pending.reversed().prefix(30)) { c in
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: icon(c.title)).font(.system(size: 11)).foregroundStyle(Palette.ink2).frame(width: 14).padding(.top, 1)
                Text(c.title).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(2)
                Spacer(minLength: 4)
                Button("Keep") { session.keep(c) }.buttonStyle(.plain).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                Button("Undo") { session.undo(c) }.buttonStyle(.plain).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.roseInk)
                    .disabled(session.running)
            }
        }
        if pending.count > 30 { Text("…and \(pending.count - 30) more").font(.system(size: 10.5)).foregroundStyle(Palette.ink3) }
        if !pending.isEmpty {
            HStack {
                Button("Keep all") { pending.forEach(session.keep) }.buttonStyle(SecondaryButtonStyle(height: 24))
                Spacer()
                Button("Undo all") { session.undoAll() }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
                    .help("Put the folder back as it was before this task. You can redo it until you send another message.")
            }
            .padding(.top, 4)
        }
    }

    // MARK: Pieces

    /// The documents the task read, newest first, once each.
    private var filesRead: [String] {
        var seen = Set<String>(), out: [String] = []
        for item in session.record.items.reversed() where ["read_document", "read_file"].contains(item.toolName ?? "") && item.status == .done {
            if let d = item.detail, seen.insert(d).inserted { out.append(d) }
        }
        return out
    }

    private var nowLine: String {
        switch session.activity {
        case .tool(let name): return "Now: " + name.replacingOccurrences(of: "_", with: " ")
        case .thinking: return "Now: thinking"
        case .answering: return "Now: writing"
        case .waiting: return "Waiting for you"
        default: return "Working"
        }
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let s = Int(max(0, t))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s" }
        return "\(s / 3600) h \((s % 3600) / 60) min"
    }

    private func icon(_ title: String) -> String {
        title.hasPrefix("Move") ? "arrow.right.doc.on.clipboard" : title.hasPrefix("Delete") ? "trash"
            : title.hasPrefix("New folder") ? "folder.badge.plus" : title.hasPrefix("Edit") ? "pencil" : "doc.badge.plus"
    }

    /// A section with a header that folds it; the folded ones are remembered.
    private func section<C: View>(_ key: String, _ title: String, systemImage: String, trailing: String?, last: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        let open = !prefs.folded.contains(key)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.15)) { if open { prefs.folded.insert(key) } else { prefs.folded.remove(key) } }
                prefs.save()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: systemImage).font(.system(size: 12)).foregroundStyle(Palette.ink2).frame(width: 16)
                    Text(title).font(Typo.label).foregroundStyle(Palette.ink)
                    Spacer(minLength: 4)
                    if let trailing { Text(trailing).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1) }
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.ink3)
                }
                .frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { VStack(alignment: .leading, spacing: 6) { content() }.padding(.bottom, 12) }
        }
        .padding(.horizontal, 10)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, 10) } }
    }
}

// MARK: Folded steps in the conversation

/// The task's steps in the transcript: everything a step did folds under one line.
enum CoworkSteps {
    static func isStepNotice(_ text: String) -> Bool { text.hasPrefix("Step ") || text.hasPrefix("Checking the work") }

    struct Group: Identifiable {
        let id: UUID
        let title: String
        var items: [TranscriptItem]
        let start: Date
    }

    enum Row: Identifiable {
        case item(TranscriptItem)
        case group(Group)
        var id: UUID {
            switch self {
            case .item(let i): return i.id
            case .group(let g): return g.id
            }
        }
    }

    /// The transcript as rows: tool calls and the model's working text fold into groups, one per step (and one for
    /// looking and planning); messages, plans, notices and reports stay as they are.
    /// `flow` (one conversation): only tool work folds; a plain answer is just an answer.
    static func rows(_ items: [TranscriptItem], flow: Bool = false) -> [Row] {
        var out: [Row] = []
        var group: Group?
        var nextTitle: String?
        var users = 0
        func close() { if let g = group { out.append(.group(g)); group = nil } }
        for (n, it) in items.enumerated() {
            switch it.kind {
            case .user:
                close()
                users += 1
                out.append(.item(it))
                nextTitle = flow ? "Looked into it" : users == 1 ? "Looking and planning" : "Working on your message"
            case .notice where isStepNotice(it.text):
                close()
                nextTitle = it.text
                group = Group(id: it.id, title: it.text, items: [], start: it.date)
            case .tool, .assistant:
                let answer = flow && it.kind == .assistant && !(n + 1 < items.count && items[n + 1].kind == .tool)
                if group == nil, !answer, let t = nextTitle { group = Group(id: it.id, title: t, items: [], start: it.date) }
                if group != nil { group!.items.append(it) } else { out.append(.item(it)) }
            default:
                close()
                out.append(.item(it))
            }
        }
        close()
        return out
    }

    /// "2 min · read 3 files · 2 changes".
    static func summary(_ g: Group, end: Date) -> String {
        let reading: Set<String> = ["read_document", "read_file", "find", "search_documents", "list_dir", "glob", "grep", "find_duplicates"]
        let writing: Set<String> = ["write_document", "edit_document", "move_file", "make_folder", "delete_file", "edit_file", "write_file"]
        let tools = g.items.filter { $0.kind == .tool }
        let reads = tools.filter { reading.contains($0.toolName ?? "") }.count
        let changes = tools.filter { writing.contains($0.toolName ?? "") && $0.status == .done }.count
        let time = end.timeIntervalSince(g.start)
        var parts = time < 1 ? [] : [CoworkTaskPanel.elapsed(time)]
        if reads > 0 { parts.append("\(reads) look\(reads == 1 ? "" : "s")") }
        if changes > 0 { parts.append("\(changes) change\(changes == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}


/// Nova's browser in the Cowork panel: the live page Nova is reading or filling in. It is a real browser: the user can
/// scroll, click and type in it too (sign-ins and payments are theirs to do). Separate from the user's own browser;
/// nothing it loads is kept on disk.
struct CoworkBrowserView: View {
    @ObservedObject var model: PreviewModel
    @ObservedObject var annotator: PageAnnotator
    @ObservedObject var session: AgentSession
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).disabled(!model.webView.canGoBack).help("Back")
                Button { model.reload() } label: { Image(systemName: model.loading ? "xmark" : "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Reload")
                Text(model.address.isEmpty ? "about:blank" : model.address)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline))
                    .textSelection(.enabled)
                Button { annotator.toggle() } label: {
                    Image(systemName: "pencil.and.scribble").foregroundStyle(annotator.active ? Palette.lilacStrong : Palette.ink2)
                }
                .buttonStyle(.plain).disabled(model.webView.url == nil)
                .help("Annotate: select elements, draw and add notes, then send them to Nova")
                Button { if let u = model.webView.url { NSWorkspace.shared.open(u) } } label: { Image(systemName: "safari") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).disabled(model.webView.url == nil).help("Open in your browser")
            }
            .font(.system(size: 11, weight: .medium))
            PreviewWebView(webView: model.webView)
                .frame(height: 340)
                .overlay(alignment: .bottom) {
                    if annotator.active {
                        AnnotateBar(annotator: annotator) {
                            let page = model.address
                            Task {
                                guard let r = await annotator.collect(page: page) else { return }
                                if let img = r.image, engine.supportsImages { session.attachments.append(img) }
                                session.draft = r.text + session.draft
                            }
                        }
                        .scaleEffect(0.9)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            Text("Nova's own browser, separate from yours; nothing is kept after the task. You can scroll, click and type in it — sign-ins and payments are yours to do.")
                .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
    }
}
