import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// Code's side panel: one panel with a tab for each of Changes, Files, Terminal, Preview, Plan, Tasks and Simulator.
// The split button (or dragging a tab onto an edge) shows a second one with it; drag the line between them to resize.
// ⌥⌘0 shows or hides the panel, ⌘\ closes the part in use.
// The layout is kept per project in data/code/layouts.json.

/// What the Files pane shows.
enum FilesMode: String, CaseIterable { case files = "Files", search = "Search", problems = "Problems" }

struct PaneLayout: Codable, Equatable {
    /// `share`: its part of the column's height, or of the panes' width, next to its neighbours.
    struct Slot: Codable, Equatable { var tab: SidePaneTab; var share = 1.0 }
    struct Column: Codable, Equatable { var slots: [Slot]; var share = 1.0 }
    enum Edge: Equatable { case top, bottom, leading, trailing }

    var columns: [Column] = []

    var tabs: [SidePaneTab] { columns.flatMap { $0.slots.map(\.tab) } }
    var isEmpty: Bool { columns.isEmpty }
    func has(_ t: SidePaneTab) -> Bool { tabs.contains(t) }

    private func place(_ t: SidePaneTab) -> (Int, Int)? {
        for (c, col) in columns.enumerated() { if let s = col.slots.firstIndex(where: { $0.tab == t }) { return (c, s) } }
        return nil
    }

    /// Opens a pane: under the others while a column has room (two), then in a second column.
    mutating func open(_ t: SidePaneTab) {
        guard !has(t) else { return }
        if let c = columns.indices.last(where: { columns[$0].slots.count < 2 }) {
            columns[c].slots.append(Slot(tab: t, share: average(columns[c].slots.map(\.share))))
        } else if columns.count < 2 {
            columns.append(Column(slots: [Slot(tab: t)], share: average(columns.map(\.share))))
        } else {
            columns[columns.count - 1].slots.append(Slot(tab: t, share: average(columns[columns.count - 1].slots.map(\.share))))
        }
    }

    /// Shows a tab in the part that shows `current` (or the last one). A tab that's already open elsewhere trades places.
    mutating func show(_ t: SidePaneTab, insteadOf current: SidePaneTab?) {
        guard let (c, s) = current.flatMap(place) ?? tabs.last.flatMap(place) else { return open(t) }
        let old = columns[c].slots[s].tab
        if old != t, let (c2, s2) = place(t) { columns[c2].slots[s2].tab = old }
        columns[c].slots[s].tab = t
    }

    /// The tab a split starts with: the most useful one that isn't showing.
    var next: SidePaneTab? { [.terminal, .changes, .files, .preview, .plan, .tasks, .simulator].first { !has($0) } }

    mutating func close(_ t: SidePaneTab) {
        guard let (c, s) = place(t) else { return }
        columns[c].slots.remove(at: s)
        if columns[c].slots.isEmpty { columns.remove(at: c) }
    }

    /// Puts a pane at an edge of another; one that isn't open yet opens there.
    mutating func move(_ t: SidePaneTab, to edge: Edge, of target: SidePaneTab) {
        guard t != target, has(target) else { return }
        close(t)
        guard let (c, s) = place(target) else { return }
        switch edge {
        case .top, .bottom:
            columns[c].slots.insert(Slot(tab: t, share: average(columns[c].slots.map(\.share))), at: edge == .top ? s : s + 1)
        case .leading, .trailing:
            // At most three columns: beyond that, it joins the target's.
            guard columns.count < 3 else { columns[c].slots.insert(Slot(tab: t, share: average(columns[c].slots.map(\.share))), at: s + 1); return }
            columns.insert(Column(slots: [Slot(tab: t)], share: average(columns.map(\.share))), at: edge == .leading ? c : c + 1)
        }
    }

    private func average(_ v: [Double]) -> Double { v.isEmpty ? 1 : v.reduce(0, +) / Double(v.count) }

    /// Moves the line after column `i` (or after slot `i` of a column) by a part of the whole.
    mutating func resize(column i: Int, by part: Double) {
        guard columns.indices.contains(i + 1) else { return }
        (columns[i].share, columns[i + 1].share) = Self.shift(columns[i].share, columns[i + 1].share, part * columns.map(\.share).reduce(0, +), minimum: 0.18 * columns.map(\.share).reduce(0, +))
    }
    mutating func resize(slot i: Int, in c: Int, by part: Double) {
        guard columns.indices.contains(c), columns[c].slots.indices.contains(i + 1) else { return }
        let total = columns[c].slots.map(\.share).reduce(0, +)
        (columns[c].slots[i].share, columns[c].slots[i + 1].share) = Self.shift(columns[c].slots[i].share, columns[c].slots[i + 1].share, part * total, minimum: 0.12 * total)
    }
    private static func shift(_ a: Double, _ b: Double, _ d: Double, minimum: Double) -> (Double, Double) {
        let low = min(minimum, a, b), d = min(b - low, max(low - a, d))
        return (a + d, b - d)
    }

    // MARK: Per project

    private static var file: URL { CodePaths.data.appendingPathComponent("layouts.json") }
    private static func all() -> [String: PaneLayout] { (try? JSONDecoder().decode([String: PaneLayout].self, from: Data(contentsOf: file))) ?? [:] }
    static func load(_ project: String) -> PaneLayout {
        var l = all()[project] ?? PaneLayout()
        // A hand-edited file can't show one pane twice (two terminals would share one shell).
        var seen = Set<SidePaneTab>()
        for c in l.columns.indices { l.columns[c].slots.removeAll { !SidePaneTab.panes.contains($0.tab) || !seen.insert($0.tab).inserted } }
        l.columns.removeAll { $0.slots.isEmpty }
        return l
    }
    func save(_ project: String) {
        guard !CodeSettings.readOnly else { return }
        var d = Self.all()
        d[project] = isEmpty ? nil : self
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(d).write(to: Self.file, options: .atomic)
    }
}

extension CodeApp {
    /// The tab in use. Setting one shows it where the current one was (Search and Problems are parts of Files); nil hides the panel.
    var sidePane: SidePaneTab? {
        get { focusedPane.flatMap { panes.has($0) ? $0 : nil } ?? panes.tabs.last }
        set {
            guard var t = newValue else {
                if !panes.isEmpty { hiddenPanes = panes }
                panes = PaneLayout(); focusedPane = nil
                return
            }
            if t == .search || t == .problems || t == .files { filesMode = t == .search ? .search : t == .problems ? .problems : .files; t = .files }
            if !panes.has(t) { panes.show(t, insteadOf: sidePane) }
            focusedPane = t
        }
    }

    func closePane(_ t: SidePaneTab) {
        if panes.tabs == [t] { sidePane = nil; return }
        panes.close(t)
        if focusedPane == t { focusedPane = panes.tabs.last }
    }

    /// The panel button and ⌥⌘0: hides the panel, or brings it back as it was.
    func togglePanes() {
        if panes.isEmpty {
            if let h = hiddenPanes, !h.isEmpty { panes = h; focusedPane = h.tabs.first } else { sidePane = .changes }
        } else { sidePane = nil }
    }
}

// MARK: Views

/// The panes beside the chat.
struct PaneArea: View {
    @EnvironmentObject var app: CodeApp
    @State private var dragging: PaneLayout?

    var body: some View {
        GeometryReader { geo in
            let layout = app.panes
            let total = max(0.01, layout.columns.map(\.share).reduce(0, +)), w = geo.size.width - CGFloat(max(0, layout.columns.count - 1))
            HStack(spacing: 0) {
                ForEach(Array(layout.columns.enumerated()), id: \.offset) { c, col in
                    if c > 0 { handle(.horizontal, length: w) { base, part in var l = base; l.resize(column: c - 1, by: part); return l } }
                    column(col, c).frame(width: max(0, w * col.share / total))
                }
            }
        }
    }

    private func column(_ col: PaneLayout.Column, _ c: Int) -> some View {
        GeometryReader { geo in
            let total = max(0.01, col.slots.map(\.share).reduce(0, +)), h = geo.size.height - CGFloat(max(0, col.slots.count - 1))
            VStack(spacing: 0) {
                ForEach(Array(col.slots.enumerated()), id: \.element.tab) { i, slot in
                    if i > 0 { handle(.vertical, length: h) { base, part in var l = base; l.resize(slot: i - 1, in: c, by: part); return l } }
                    SidePane(tab: slot.tab, top: i == 0).frame(height: max(0, h * slot.share / total)).clipped()
                }
            }
        }
    }

    private func handle(_ axis: Axis, length: CGFloat, change: @escaping (PaneLayout, Double) -> PaneLayout) -> some View {
        SplitHandle(axis: axis) { moved in
            if dragging == nil { dragging = app.panes }
            if let base = dragging { app.panes = change(base, Double(moved / max(1, length))) }
        } onEnd: { dragging = nil }
    }
}

/// The line between two panes.
struct SplitHandle: View {
    let axis: Axis
    let onMove: (CGFloat) -> Void
    var onEnd: () -> Void = {}
    @State private var active = false

    var body: some View {
        Rectangle().fill(active ? Palette.lilacStrong : Palette.hairline)
            .frame(width: axis == .horizontal ? 1 : nil, height: axis == .vertical ? 1 : nil)
            .overlay {
                Color.clear.frame(width: axis == .horizontal ? 9 : nil, height: axis == .vertical ? 9 : nil).contentShape(Rectangle())
                    .onHover { h in
                        active = h
                        if h { (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { v in onMove(axis == .horizontal ? v.translation.width : v.translation.height) }
                        .onEnded { _ in onEnd() })
            }
            .zIndex(2)
            .help("Drag to resize")
    }
}

/// One part of the side panel: the tabs, a split button and a close button, and what the chosen tab shows.
struct SidePane: View {
    let tab: SidePaneTab
    /// The first in its column: its title bar moves the window and lines up with the chat's.
    var top = true
    @EnvironmentObject var app: CodeApp
    @State private var drop: PaneLayout.Edge?

    var body: some View {
        VStack(spacing: 0) {
            header
            if shown == .files { filesModes }
            if let session = app.current { content(session) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.surface)
        .background(ClickProbe { app.focusedPane = shown; app.draggedPane = nil })
        .overlay { GeometryReader { geo in dropMark(geo.size) }.allowsHitTesting(false) }
        .overlay { GeometryReader { geo in
            // Only there while a pane is being dragged, so clicks and file drops go to the pane itself.
            if app.draggedPane != nil && app.draggedPane != shown {
                Color.clear.contentShape(Rectangle())
                    .onDrop(of: [.text], delegate: PaneDrop(target: shown, size: geo.size, app: app, edge: $drop))
            }
        } }
    }

    /// Search and Problems are parts of Files.
    private var shown: SidePaneTab { tab == .search || tab == .problems ? .files : tab }

    private var header: some View {
        HStack(spacing: 2) {
            // The chosen tab's name goes first when the panel is narrow.
            ViewThatFits(in: .horizontal) { tabs(named: true); tabs(named: false) }
            Spacer(minLength: 0)
            if app.panes.tabs.count < 4, let next = app.panes.next {
                icon("rectangle.split.1x2", "Split: show two at once") {
                    withAnimation(.snappy(duration: 0.18)) { app.panes.move(next, to: .bottom, of: shown) }
                    app.focusedPane = next
                }
            }
            icon("xmark", app.panes.tabs.count > 1 ? "Close this part (⌘\\)" : "Hide the panel (⌥⌘0)") { app.closePane(shown) }
        }
        .padding(.leading, 10).padding(.trailing, 8)
        .frame(height: top ? 52 : 40)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(top ? WindowDragGesture() : nil)
    }

    private func icon(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 24, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Palette.ink3).help(help).accessibilityLabel(help)
    }

    private func tabs(named: Bool) -> some View {
        HStack(spacing: 2) { ForEach(SidePaneTab.panes) { t in tab(t, named: named) } }
    }

    private func tab(_ t: SidePaneTab, named: Bool) -> some View {
        let on = t == shown
        let n = t == .changes ? app.current?.changes.count ?? 0 : t == .files ? app.problems.count : 0
        return HStack(spacing: 5) {
            Image(systemName: t.symbol).font(.system(size: 12))
                .overlay(alignment: .topTrailing) {
                    if n > 0 && !(on && named) { Circle().fill(t == .files ? Palette.roseInk : Palette.lilacStrong).frame(width: 5, height: 5).offset(x: 4, y: -2) }
                }
            if on && named {
                Text(t.title).font(Typo.label).lineLimit(1).fixedSize()
                if n > 0 { count(n, t == .files ? Palette.rose : Palette.butter, t == .files ? Palette.roseInk : Palette.onPastel) }
            }
        }
        .foregroundStyle(on ? Palette.ink : Palette.ink3)
        .padding(.horizontal, on && named ? 9 : 0).frame(minWidth: 27).frame(height: 27)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Palette.selection : .clear))
        .contentShape(Rectangle())
        .onTapGesture { app.panes.show(t, insteadOf: shown); app.focusedPane = t }
        .onDrag {
            app.draggedPane = t
            return NSItemProvider(object: "asteral-pane:\(t.rawValue)" as NSString)
        }
        .help(n > 0 ? "\(t.title) (\(n))" : t.title)
        .accessibilityElement().accessibilityLabel(t.title).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { app.panes.show(t, insteadOf: shown); app.focusedPane = t }
    }

    private var filesModes: some View {
        HStack(spacing: 4) {
            ForEach(FilesMode.allCases, id: \.self) { m in
                Button { app.filesMode = m } label: {
                    HStack(spacing: 4) {
                        Text(m.rawValue).font(app.filesMode == m ? Typo.label : Typo.body)
                        if m == .problems, !app.problems.isEmpty { count(app.problems.count, Palette.rose, Palette.roseInk) }
                    }
                    .foregroundStyle(app.filesMode == m ? Palette.ink : Palette.ink3)
                    .padding(.horizontal, 6).frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(app.filesMode == m ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func count(_ n: Int, _ fill: Color, _ ink: Color) -> some View {
        Text("\(n)").font(Typo.caption.weight(.semibold)).padding(.horizontal, 5).background(Capsule().fill(fill)).foregroundStyle(ink)
    }

    @ViewBuilder private func content(_ session: AgentSession) -> some View {
        switch shown {
        case .files, .search, .problems:
            switch app.filesMode {
            case .files: FilesTab(session: session)
            case .search: SearchTab(session: session)
            case .problems: ProblemsTab(session: session)
            }
        case .changes: ChangesTab(session: session)
        case .preview: PreviewTab(session: session, model: app.preview)
        case .simulator: SimulatorTab(session: session, model: app.simulator)
        case .terminal: TerminalTab(session: session)
        case .plan: PlanPane(session: session)
        case .tasks: TasksPane(session: session, jobs: session.jobs)
        }
    }

    @ViewBuilder private func dropMark(_ size: CGSize) -> some View {
        if let drop {
            let half = drop == .top || drop == .bottom ? CGSize(width: size.width, height: size.height / 2) : CGSize(width: size.width / 2, height: size.height)
            RoundedRectangle(cornerRadius: 8).fill(Palette.lilac.opacity(0.45))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.lilacStrong, lineWidth: 1.5))
                .padding(4)
                .frame(width: half.width, height: half.height)
                .offset(x: drop == .trailing ? size.width / 2 : 0, y: drop == .bottom ? size.height / 2 : 0)
        }
    }
}

/// Where a dragged pane would land: the edge nearest the pointer.
private struct PaneDrop: DropDelegate {
    let target: SidePaneTab
    let size: CGSize
    let app: CodeApp
    @Binding var edge: PaneLayout.Edge?

    static func nearest(_ p: CGPoint, _ size: CGSize) -> PaneLayout.Edge {
        let x = p.x / max(1, size.width), y = p.y / max(1, size.height)
        let d: [(PaneLayout.Edge, CGFloat)] = [(.leading, x), (.trailing, 1 - x), (.top, y), (.bottom, 1 - y)]
        return d.min { $0.1 < $1.1 }!.0
    }
    func validateDrop(info: DropInfo) -> Bool { MainActor.assumeIsolated { app.draggedPane != nil } }
    func dropEntered(info: DropInfo) { edge = Self.nearest(info.location, size) }
    func dropUpdated(info: DropInfo) -> DropProposal? { edge = Self.nearest(info.location, size); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { edge = nil }
    func performDrop(info: DropInfo) -> Bool {
        let e = Self.nearest(info.location, size)
        edge = nil
        MainActor.assumeIsolated {
            if let t = app.draggedPane { withAnimation(.snappy(duration: 0.18)) { app.panes.move(t, to: e, of: target) }; app.focusedPane = t }
            app.draggedPane = nil
        }
        return true
    }
}

/// Tells when a click lands inside this view, also on the terminal and web views, which keep clicks to themselves.
private struct ClickProbe: NSViewRepresentable {
    let onClick: () -> Void
    final class Probe: NSView {
        var onClick: () -> Void = {}
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                if let self, e.window === self.window, self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.onClick() }
                return e
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context: Context) -> Probe { let v = Probe(); v.onClick = onClick; return v }
    func updateNSView(_ v: Probe, context: Context) { v.onClick = onClick }
}

// MARK: Plan and Tasks

/// The task's plan and checklist.
private struct PlanPane: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        let plan = session.record.items.last { $0.kind == .plan && $0.status != .denied }, todos = session.record.todos
        if plan == nil && todos.isEmpty {
            PaneEmpty(symbol: "map", title: "No plan yet", text: "For bigger work Nova writes a checklist here. Choose Plan in the message box to see a plan before any change.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !todos.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("\(todos.filter { $0.status == "completed" }.count) of \(todos.count) done").font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                            ForEach(todos) { t in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: t.status == "completed" ? "checkmark.circle.fill" : t.status == "in_progress" ? "circle.dotted.circle" : "circle")
                                        .foregroundStyle(t.status == "pending" ? Palette.ink3 : Palette.lilacStrong)
                                    Text(t.content).font(Typo.body).foregroundStyle(t.status == "completed" ? Palette.ink3 : Palette.ink).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let plan { MarkdownView(text: plan.text) }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// What runs beside the conversation: background jobs and sub-agents, with their output.
private struct TasksPane: View {
    @ObservedObject var session: AgentSession
    @ObservedObject var jobs: JobManager
    @State private var open: Int?

    private var agents: [TranscriptItem] { session.record.items.filter { $0.toolName == "task" }.suffix(12).reversed() }

    var body: some View {
        if let open, let job = jobs.jobs.first(where: { $0.id == open }) {
            VStack(spacing: 0) {
                HStack {
                    Button { self.open = nil } label: { Label("All tasks", systemImage: "chevron.left").font(Typo.caption.weight(.medium)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2)
                    Spacer()
                }
                .padding(.horizontal, 14).frame(height: 32)
                JobLogView(job: job, stop: { jobs.stop(job.id) }, close: { jobs.remove(job.id); self.open = nil })
            }
        } else if jobs.jobs.isEmpty && agents.isEmpty {
            PaneEmpty(symbol: "square.stack.3d.up", title: "Nothing in the background", text: "Dev servers, watchers and helpers Nova sends to look around show up here while they work.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(jobs.jobs) { j in JobRow(job: j, open: { open = j.id }, stop: { jobs.stop(j.id) }) }
                    ForEach(agents) { a in agent(a) }
                }
                .padding(12)
            }
        }
    }

    private func agent(_ a: TranscriptItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle").font(.system(size: 12)).foregroundStyle(Palette.ink2)
                Text(a.detail ?? a.title ?? "Helper").font(Typo.body).foregroundStyle(Palette.ink).lineLimit(2)
                Spacer(minLength: 6)
                if a.status == .running { ProgressView().controlSize(.mini) } else { Text(a.status == .done ? "Done" : "Stopped").font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            ForEach(Array((session.subagentLogs[a.id] ?? []).suffix(a.status == .running ? 5 : 0).enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.canvas))
    }

    private struct JobRow: View {
        @ObservedObject var job: JobManager.Job
        let open: () -> Void
        let stop: () -> Void
        var body: some View {
            HStack(spacing: 8) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        Circle().fill(job.running ? Palette.aqua : job.exitCode == 0 ? Palette.ink3 : Palette.rose).frame(width: 7, height: 7)
                        Text(job.command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Show its output")
                if job.running { Button("Stop", action: stop).buttonStyle(SecondaryButtonStyle(height: 22)) }
                else { Text("Exited \(job.exitCode ?? 0)").font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.canvas))
        }
    }
}

struct PaneEmpty: View {
    let symbol: String, title: String, text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(Palette.lilacStrong)
            Text(title).font(Typo.title).foregroundStyle(Palette.ink)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 290)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The chat header's panel button: one click shows or hides the side panel.
struct PanelButton: View {
    @EnvironmentObject var app: CodeApp
    var body: some View {
        let on = !app.panes.isEmpty
        Button { app.togglePanes() } label: {
            Image(systemName: "sidebar.right").foregroundStyle(on ? Palette.onPastel : Palette.ink2).frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? Palette.lilac : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .help(on ? "Hide the side panel (⌥⌘0)" : "Changes, files, terminal, preview… (⌥⌘0)").accessibilityLabel(on ? "Hide the side panel" : "Show the side panel")
    }
}

/// How much of the work the chat shows.
struct TranscriptMenu: View {
    @EnvironmentObject var settings: CodeSettings
    var body: some View {
        Menu {
            Picker("Chat shows", selection: $settings.transcriptView) {
                ForEach(TranscriptView.allCases) { v in Text(v.title).tag(v) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "text.alignleft").foregroundStyle(Palette.ink2).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("How much of the work the chat shows").accessibilityLabel("Chat shows")
    }
}
