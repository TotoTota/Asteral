import AppKit
import AsteralBrand
import SwiftUI

// Duo, laid out like Claude Duet: one thing on screen at a time. A header with the agent (a switcher for the others)
// and a tab pill, Chat · Tasks · Computer · Made, over a single centred column.

enum DuoTab: String, CaseIterable, Identifiable {
    case chat, tasks, computer, made
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: return "Chat"
        case .tasks: return "Tasks"
        case .computer: return "Computer"
        case .made: return "Made"
        }
    }
    var symbol: String {
        switch self {
        case .chat: return "bubble.left"
        case .tasks: return "checklist"
        case .computer: return "desktopcomputer"
        case .made: return "square.on.square"
        }
    }
}

/// One agent: the header (agent switcher, tabs, state) and the tab's content.
struct DuoAgentPage: View {
    let agent: DuoAgent
    @ObservedObject var session: AgentSession
    @ObservedObject var duo: DuoModel
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @State private var tab: DuoTab = .chat
    @State private var switcher = false
    /// Snapshots open a tab.
    nonisolated(unsafe) static var snapshotTab: DuoTab?

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch tab {
                case .chat: chat
                case .tasks: DuoTasksView(agent: agent, session: session, duo: duo)
                case .computer: DuoComputerPanel(agent: agent, session: session, duo: duo, stage: true)
                case .made: DuoArtifactsPanel(agent: agent, session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .topLeading) {
            if switcher {
                Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { switcher = false }
                    .overlay(alignment: .topLeading) { DuoSwitcherPanel(duo: duo, close: { switcher = false }).padding(.leading, 14).padding(.top, 50) }
            }
        }
        .onChange(of: duo.showTodo) { _, show in if show { tab = .tasks; duo.showTodo = false } }
        .onAppear { if let t = Self.snapshotTab { tab = t } }
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            HStack(spacing: 10) {
                Button { switcher.toggle() } label: {
                    HStack(spacing: 8) {
                        DuoAvatar(character: agent.character, mood: app.duoMood(agent), size: 30)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(agent.name).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(state).font(.system(size: 10.5)).foregroundStyle(stateColor).lineLimit(1)
                        }
                        Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.ink3)
                    }
                    .padding(.leading, 4).padding(.trailing, 10).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(switcher ? Palette.selection : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Your agents")
                Spacer()
            }
            DuoTabPill(tab: $tab, badge: { t in
                switch t {
                case .tasks: return duo.todos.filter { $0.agent == agent.id }.count
                case .chat: return duo.reports.filter { $0.agent == agent.id }.count
                default: return 0
                }
            })
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    private var state: String {
        if engine.state != .ready { return "Asleep · engine off" }
        if session.pendingPermission != nil { return "Waiting for you" }
        if session.running { return "Working" }
        let n = duo.todos.filter { $0.agent == agent.id }.count
        return n > 0 ? "\(n) to do" : "Ready"
    }

    private var stateColor: Color {
        if session.pendingPermission != nil { return Palette.onPastel }
        if session.running { return Palette.lilacStrong }
        return Palette.ink3
    }

    // MARK: Chat

    /// The one thread, as in Duet: reports from finished work come first, as cards, then the conversation.
    private var chat: some View {
        VStack(spacing: 0) {
            let mine = duo.reports.filter { $0.agent == agent.id }.prefix(2)
            if !mine.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(mine)) { r in DuoReportCard(report: r, agent: agent, duo: duo, compact: true) }
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, 24).padding(.top, 14)
            }
            ConversationView(session: session, customHeader: AnyView(EmptyView()), emptyState: AnyView(empty))
                .environment(\.chatTint, agent.character.tint)
                .environment(\.replyBubbles, true)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            DuoAvatar(character: agent.character, mood: engine.state == .ready ? .idle : .sleeping, size: 84)
            Text("Hi, I'm \(agent.name).").font(Typo.title).foregroundStyle(Palette.ink)
            Text("Message me here, or give me tasks and I'll work through them on my own computer and tell you when they're done.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 8) {
                Button("Add a task") { duo.selected = agent.id; duo.showNewTodo = true }.buttonStyle(SecondaryButtonStyle(height: 28))
                Button("See its computer") { tab = .computer }.buttonStyle(SecondaryButtonStyle(height: 28))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }
}

/// Chat · Tasks · Computer · Made, as a pill (Duet's tab bar, placed in the header on the Mac).
struct DuoTabPill: View {
    @Binding var tab: DuoTab
    var badge: (DuoTab) -> Int = { _ in 0 }
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DuoTab.allCases) { t in
                let on = tab == t
                Button { withAnimation(.snappy(duration: 0.2)) { tab = t } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.symbol).font(.system(size: 11.5, weight: .medium))
                        Text(t.title).font(Typo.caption.weight(.medium))
                        if badge(t) > 0 {
                            Text("\(badge(t))").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Palette.onPastel)
                                .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15).background(Capsule().fill(Palette.butter))
                        }
                    }
                    .foregroundStyle(on ? Palette.ink : Palette.ink2)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background {
                        if on {
                            Capsule().fill(Palette.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.sidebar))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }
}

/// The agent switcher's panel: every agent with its state, and New agent. An Asteral panel, not a system menu.
private struct DuoSwitcherPanel: View {
    @ObservedObject var duo: DuoModel
    let close: () -> Void
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Your agents").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 4)
            ForEach(duo.agents) { a in
                SwitcherRow(selected: duo.selected == a.id, action: { app.openDuo(a.id); close() }) {
                    DuoAvatar(character: a.character, mood: app.duoMood(a), size: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.name).font(Typo.body).foregroundStyle(Palette.ink)
                        Text(state(a)).font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
                    }
                    Spacer(minLength: 8)
                    if a.unseen { Circle().fill(Palette.lilacStrong).frame(width: 7, height: 7) }
                }
                .contextMenu {
                    Button("Show computer in Finder") { NSWorkspace.shared.activateFileViewerSelecting([a.computer]) }
                    Button("Delete \(a.name)", role: .destructive) { app.deleteDuo(a.id) }
                }
            }
            Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
            SwitcherRow(selected: false, action: { duo.showNewAgent = true; close() }) {
                Image(systemName: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2).frame(width: 26, height: 26)
                Text("New agent").font(Typo.body).foregroundStyle(Palette.ink)
                Spacer()
            }
        }
        .padding(5)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: Palette.onPastel.opacity(0.14), radius: 16, y: 6)
    }

    private func state(_ a: DuoAgent) -> String {
        let s = app.duoSession(a)
        if engine.state != .ready { return "Asleep · engine off" }
        if s.pendingPermission != nil { return "Waiting for you" }
        if s.running { return "Working" }
        let n = duo.todos.filter { $0.agent == a.id }.count
        return n > 0 ? "\(n) to do" : "Ready"
    }
}

private struct SwitcherRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) { content }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Palette.selection : hovered ? Palette.selection.opacity(0.5) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: Tasks

/// Duet's Tasks: Active · Up next · Done, rows with a circle, a title and a coloured status, and + in the corner.
struct DuoTasksView: View {
    enum Filter: String, CaseIterable { case active = "Active", next = "Up next", done = "Done" }
    let agent: DuoAgent
    @ObservedObject var session: AgentSession
    @ObservedObject var duo: DuoModel
    @EnvironmentObject var engine: EngineConnection
    @State private var filter = Filter.active

    private var mine: [DuoTodo] { duo.todos.filter { $0.agent == agent.id } }
    private var working: [DuoTodo] { mine.filter { $0.started != nil } }
    private var upNext: [DuoTodo] { mine.filter { $0.started == nil }.sorted { ($0.due ?? .distantFuture, $0.created) < ($1.due ?? .distantFuture, $1.created) } }
    private var done: [DuoReport] { duo.reports.filter { $0.agent == agent.id }.sorted { $0.date > $1.date } }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        ForEach(Filter.allCases, id: \.self) { f in
                            Button { filter = f } label: {
                                HStack(spacing: 5) {
                                    Text(f.rawValue).font(.system(size: 15, weight: filter == f ? .semibold : .regular))
                                    let n = count(f)
                                    if n > 0 { Text("\(n)").font(Typo.caption).foregroundStyle(Palette.ink3) }
                                }
                                .foregroundStyle(filter == f ? Palette.ink : Palette.ink3)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(.top, 20)
                    switch filter {
                    case .active: activeList
                    case .next: nextList
                    case .done: doneList
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 28).padding(.bottom, 90)
                .frame(maxWidth: .infinity)
            }
            Button { duo.selected = agent.id; duo.showNewTodo = true } label: {
                Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).foregroundStyle(Palette.onPastel)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Palette.lilacStrong))
                    .shadow(color: Palette.onPastel.opacity(0.25), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .help("New task for \(agent.name)")
            .padding(24)
        }
    }

    private func count(_ f: Filter) -> Int {
        switch f {
        case .active: return working.count + (session.pendingPermission != nil && working.isEmpty ? 1 : 0)
        case .next: return upNext.count
        case .done: return done.count
        }
    }

    @ViewBuilder private var activeList: some View {
        if working.isEmpty {
            emptyNote(engine.state != .ready ? "\(agent.name) is asleep until Asteral's engine is on." : "Nothing running. \(agent.name) picks up the next task as soon as it's free.")
        } else {
            section("Working \(working.count)")
            ForEach(working) { t in
                TaskRow(state: session.pendingPermission != nil ? .waiting : .working, title: t.title,
                        status: session.pendingPermission != nil ? "Waiting for you" : "Working · started \(shortAge(t.started ?? Date())) ago",
                        detail: t.detail)
            }
        }
    }

    @ViewBuilder private var nextList: some View {
        if upNext.isEmpty {
            emptyNote("No tasks waiting. Add one with +, and \(agent.name) starts it when it's free.")
        } else {
            section("Up next \(upNext.count)")
            ForEach(upNext) { t in
                TaskRow(state: .next, title: t.title,
                        status: t.due.map { "Due \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Starts when \(agent.name) is free",
                        detail: t.detail)
                    .contextMenu {
                        Button("Remove", role: .destructive) { duo.todos.removeAll { $0.id == t.id }; duo.saveTodos() }
                    }
            }
        }
    }

    @ViewBuilder private var doneList: some View {
        if done.isEmpty {
            emptyNote("Finished tasks and \(agent.name)'s reports show up here.")
        } else {
            section("Done \(done.count)")
            ForEach(done) { r in
                TaskRow(state: r.failed ? .failed : .done, title: r.task,
                        status: (r.failed ? "Stopped · " : "Done · ") + "\(shortAge(r.date)) ago", detail: r.summary, markdown: true)
                    .contextMenu {
                        Button("Dismiss") { duo.reports.removeAll { $0.id == r.id }; duo.saveReports() }
                    }
            }
        }
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ink3).padding(.top, 4)
    }

    private func emptyNote(_ t: String) -> some View {
        Text(t).font(Typo.body).foregroundStyle(Palette.ink3).padding(.top, 30).frame(maxWidth: .infinity)
    }
}

/// A task: a circle (spinner while working, check when done), the title, a coloured status; click to read more.
private struct TaskRow: View {
    enum State { case working, waiting, next, done, failed }
    let state: State
    let title: String
    let status: String
    var detail: String = ""
    var markdown = false
    @SwiftUI.State private var open = false
    @SwiftUI.State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { if !detail.isEmpty { withAnimation(.snappy(duration: 0.15)) { open.toggle() } } } label: {
                HStack(alignment: .top, spacing: 12) {
                    mark.frame(width: 20, height: 20).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 14)).foregroundStyle(state == .done ? Palette.ink2 : Palette.ink).lineLimit(2)
                        Text(status).font(Typo.caption).foregroundStyle(statusColor)
                    }
                    Spacer(minLength: 8)
                    if !detail.isEmpty {
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.ink3).padding(.top, 5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Group {
                    if markdown { MarkdownView(text: detail) } else { Text(detail).font(Typo.body).foregroundStyle(Palette.ink2) }
                }
                .padding(.leading, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovered || open ? Palette.surface : Palette.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .onHover { hovered = $0 }
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .working: ProgressView().controlSize(.small)
        case .waiting: Image(systemName: "hand.raised.circle.fill").font(.system(size: 18)).foregroundStyle(Palette.butter)
        case .next: Circle().strokeBorder(Palette.ink3, lineWidth: 1.4)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Palette.lilacStrong)
        case .failed: Image(systemName: "exclamationmark.circle.fill").font(.system(size: 18)).foregroundStyle(Palette.rose)
        }
    }

    private var statusColor: Color {
        switch state {
        case .working: return Palette.lilacStrong
        case .waiting: return Palette.onPastel
        case .failed: return Palette.roseInk
        default: return Palette.ink3
        }
    }
}
