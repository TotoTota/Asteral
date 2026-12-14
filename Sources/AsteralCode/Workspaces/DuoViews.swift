import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// MARK: Sidebar

struct DuoSidebarContent: View {
    @EnvironmentObject var app: CodeApp
    var body: some View { Inner(duo: app.duo) }

    private struct Inner: View {
        @ObservedObject var duo: DuoModel
        @EnvironmentObject var app: CodeApp

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                // The to-do list sits on top, like the main sidebar's fixed rows; the agents follow.
                SidebarPageRow(symbol: "checklist", title: "To do", count: duo.todos.count, selected: duo.showTodo,
                               help: "What your agents should do; they pick tasks up while the engine is on") { duo.showTodo = true }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                SidebarSectionHeader(title: "Agents", addHelp: "New Duo agent") { duo.showNewAgent = true }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if duo.agents.isEmpty {
                            Text("Create an agent with +.").font(Typo.caption).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 4)
                        }
                        ForEach(duo.agents) { a in
                            DuoAgentRow(agent: a, session: app.duoSession(a), selected: duo.selected == a.id && !duo.showTodo,
                                        todos: duo.todos.filter { $0.agent == a.id }.count)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                Spacer(minLength: 0)
                NovaFooter(session: duo.agent(duo.selected).map { app.duoSession($0) })
            }
        }
    }
}

private struct DuoAgentRow: View {
    let agent: DuoAgent
    @ObservedObject var session: AgentSession
    let selected: Bool
    let todos: Int
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        SidebarListRow(title: agent.name, subtitle: status, selected: selected, dot: agent.unseen, action: { app.openDuo(agent.id) }) {
            DuoAvatar(character: agent.character, mood: app.duoMood(agent), size: 28)
        }
        .contextMenu {
            Button("Show computer in Finder") { NSWorkspace.shared.activateFileViewerSelecting([agent.computer]) }
            Button("Delete \(agent.name)", role: .destructive) { app.deleteDuo(agent.id) }
        }
    }

    private var status: String {
        if engine.state != .ready { return "Asleep · engine off" }
        if session.pendingPermission != nil { return "Waiting for you" }
        if session.running { return "Working…" }
        return todos > 0 ? "\(todos) to do" : "Idle"
    }
}

// MARK: Main

struct DuoMain: View {
    @EnvironmentObject var app: CodeApp
    var body: some View { Inner(duo: app.duo) }

    private struct Inner: View {
        @ObservedObject var duo: DuoModel
        @EnvironmentObject var app: CodeApp

        var body: some View {
            Group {
                // Like Claude Duet: one agent at a time, with Chat · Tasks · Computer · Made.
                if let agent = duo.agent(duo.selected) ?? duo.agents.first {
                    DuoAgentPage(agent: agent, session: app.duoSession(agent), duo: duo).id(agent.id)
                } else {
                    DuoStart(duo: duo)
                }
            }
            .sheet(isPresented: $duo.showNewAgent) { NewDuoSheet() }
            .sheet(isPresented: $duo.showNewTodo) { NewTodoSheet(duo: duo) }
            .onAppear { if duo.selected == nil { duo.selected = duo.agents.first?.id } }
        }
    }
}

/// No agents yet: meet the characters.
private struct DuoStart: View {
    @ObservedObject var duo: DuoModel

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 14) {
                ForEach(Array(DuoCharacter.allCases.enumerated()), id: \.offset) { i, c in
                    DuoAvatar(character: c, mood: i == 2 ? .working : .idle, size: i == 2 ? 92 : 70)
                }
            }
            Text("Meet Duo").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("Duo agents work on their own while Asteral's engine is on. Each has a computer of its own (files, a browser, a terminal), works through your to-do list, and tells you what it did while you were away.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 520)
            Button("New Duo") { duo.showNewAgent = true }.buttonStyle(PrimaryButtonStyle(height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Color.clear.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture()) }
    }
}

/// "Finished “task”" with the agent's summary.
struct DuoReportCard: View {
    let report: DuoReport
    let agent: DuoAgent
    @ObservedObject var duo: DuoModel
    var compact = false
    @EnvironmentObject var app: CodeApp
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                DuoAvatar(character: agent.character, mood: .idle, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(report.failed ? "\(agent.name) stopped on “\(report.task)”" : "\(agent.name) finished “\(report.task)”")
                        .font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(report.date.formatted(date: .omitted, time: .shortened)).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 6)
                if !compact || duo.selected != agent.id {
                    Button("Open chat") { app.openDuo(agent.id) }.buttonStyle(SecondaryButtonStyle(height: 24))
                }
                Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(expanded ? "Less" : "Read the report")
                Button { duo.reports.removeAll { $0.id == report.id }; duo.saveReports() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Dismiss")
            }
            if expanded || !compact {
                MarkdownView(text: report.summary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(report.failed ? Palette.rose : agent.character.tint, lineWidth: 1.5))
        .shadow(color: .black.opacity(compact ? 0.08 : 0), radius: 10, y: 3)
    }
}

// MARK: Artifacts panel

/// Everything on the agent's computer, newest first, with the viewer.
struct DuoArtifactsPanel: View {
    let agent: DuoAgent
    @ObservedObject var session: AgentSession
    @State private var files: [URL] = []
    @State private var selected: URL?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("What \(agent.name) made", systemImage: "square.on.square").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Refresh")
            }
            .padding(.horizontal, 14).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            if files.isEmpty {
                Text("Files \(agent.name) makes on its computer show up here.").font(Typo.caption).foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(files, id: \.self) { f in
                            Button { selected = selected == f ? nil : f } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: DocumentViewer.symbol(f)).foregroundStyle(Palette.lilacStrong).frame(width: 18)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(f.lastPathComponent).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                        Text(Workspace(root: agent.computer).relative(f.deletingLastPathComponent()))
                                            .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected == f ? Palette.selection : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: selected == nil ? .infinity : 180)
                if let selected {
                    Rectangle().fill(Palette.hairline).frame(height: 1)
                    DocumentViewer(url: selected).id(selected)
                }
            }
        }
        .onAppear(perform: reload)
        .onChange(of: session.running) { _, _ in reload() }
    }

    private func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let en = fm.enumerator(at: agent.computer, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return }
        var out: [(URL, Date)] = []
        for case let u as URL in en {
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true, u.lastPathComponent != "Welcome.md" else { continue }
            out.append((u, v?.contentModificationDate ?? .distantPast))
            if out.count > 400 { break }
        }
        files = out.sorted { $0.1 > $1.1 }.prefix(120).map(\.0)
    }
}

// MARK: To do

private struct DuoTodoPage: View {
    @ObservedObject var duo: DuoModel
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceChatHeader(title: "To do", status: "\(duo.todos.count) task\(duo.todos.count == 1 ? "" : "s") for \(duo.agents.count) agent\(duo.agents.count == 1 ? "" : "s")") {
                Image(systemName: "checklist").font(.system(size: 15)).foregroundStyle(Palette.lilacStrong)
            } trailing: { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("What should agents do?").font(Typo.title).foregroundStyle(Palette.ink)
                            Spacer()
                            Button { duo.showNewTodo = true } label: { Label("Add", systemImage: "plus") }
                                .buttonStyle(PrimaryButtonStyle(height: 28)).disabled(duo.agents.isEmpty)
                                .help(duo.agents.isEmpty ? "Create an agent first" : "Add a task")
                        }
                        if engine.state != .ready {
                            Banner(text: "Agents pick tasks up while Asteral's engine is on.", kind: .busy,
                                   action: engine.launching ? nil : (engine.external ? "Retry" : "Start engine", { engine.startAsteral() }))
                        }
                        if duo.todos.isEmpty {
                            Text(duo.agents.isEmpty ? "Create an agent, then give it tasks here." : "Nothing to do. Add a task and assign it to an agent; it starts as soon as that agent is free.")
                                .font(Typo.body).foregroundStyle(Palette.ink3).padding(.vertical, 8)
                        }
                        VStack(spacing: 6) {
                            ForEach(sorted) { t in row(t) }
                        }
                    }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))

                    if !duo.reports.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("While you were away").font(Typo.title).foregroundStyle(Palette.ink)
                                Spacer()
                                Button("Clear all") { duo.reports.removeAll(); duo.saveReports() }.buttonStyle(PlainLinkStyle())
                            }
                            ForEach(duo.reports) { r in
                                if let a = duo.agent(r.agent) { DuoReportCard(report: r, agent: a, duo: duo) }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var sorted: [DuoTodo] {
        duo.todos.sorted { ($0.started != nil ? 0 : 1, $0.due ?? .distantFuture, $0.created) < ($1.started != nil ? 0 : 1, $1.due ?? .distantFuture, $1.created) }
    }

    private func row(_ t: DuoTodo) -> some View {
        let agent = duo.agent(t.agent)
        let overdue = (t.due ?? .distantFuture) < Date()
        return HStack(spacing: 10) {
            if let agent { DuoAvatar(character: agent.character, mood: t.started != nil ? .working : .idle, size: 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                Text(t.started != nil ? "\(agent?.name ?? "Agent") is on it…" : [agent?.name, t.detail.isEmpty ? nil : t.detail].compactMap { $0 }.joined(separator: " · "))
                    .font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            if t.started != nil { ProgressView().controlSize(.small) }
            Text(t.due.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? "No due date")
                .font(Typo.caption).monospacedDigit().foregroundStyle(overdue ? Palette.roseInk : Palette.ink2)
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(overdue ? Palette.rose.opacity(0.6) : Palette.sidebar))
            Button { delete(t) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).frame(width: 22, height: 22)
                .help(t.started != nil ? "Stop and remove" : "Delete")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func delete(_ t: DuoTodo) {
        if t.started != nil, let a = duo.agent(t.agent) { app.duoSession(a).stop() }
        duo.todos.removeAll { $0.id == t.id }
        duo.saveTodos()
    }
}

// MARK: Sheets

/// "New Duo": a name, what it's specialised in, and its look.
private struct NewDuoSheet: View {
    @EnvironmentObject var app: CodeApp
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var brief = ""
    @State private var character: DuoCharacter = .kitty

    var body: some View {
        WorkspaceSheet(title: "New Duo", subtitle: "An agent that works on its own, on a computer of its own.",
                       confirm: "Start", canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty,
                       onCancel: { dismiss() }, onConfirm: {
                           app.newDuo(name: name.trimmingCharacters(in: .whitespaces), brief: brief, character: character)
                           dismiss()
                       }) {
            SheetField(label: "Name") { RoundedField(placeholder: "Pip", text: $name) }
            SheetField(label: "Describe it", hint: "What it should be specialised in. It reads this before every task.") {
                RoundedEditor(placeholder: "You are a…\nYour goal is to…\nRules: …", text: $brief, minHeight: 120)
            }
            SheetField(label: "Design") {
                HStack(spacing: 10) {
                    ForEach(DuoCharacter.allCases) { c in
                        Button { character = c } label: {
                            CharacterTile(selected: character == c) {
                                DuoAvatar(character: c, mood: character == c ? .working : .idle, size: 58)
                                Text(c.title).font(Typo.caption.weight(character == c ? .semibold : .medium)).foregroundStyle(character == c ? Palette.ink : Palette.ink2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(width: 560, height: 560)
    }
}

/// "To do": title, the task, a due date and the agent it's for.
private struct NewTodoSheet: View {
    @ObservedObject var duo: DuoModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var detail = ""
    @State private var hasDue = false
    @State private var due = Calendar.current.date(byAdding: .hour, value: 2, to: Date()) ?? Date()
    @State private var agent: UUID?

    var body: some View {
        WorkspaceSheet(title: "To do", subtitle: "The agent starts as soon as it's free and the engine is on, and reports back when it's done.",
                       confirm: "Add", canConfirm: !title.trimmingCharacters(in: .whitespaces).isEmpty && agent != nil,
                       onCancel: { dismiss() }, onConfirm: add) {
            SheetField(label: "Title") { RoundedField(placeholder: "Prepare Monday's client deck", text: $title) }
            SheetField(label: "Describe the task") {
                RoundedEditor(placeholder: "What to do, what to use, what done looks like…", text: $detail, minHeight: 100)
            }
            SheetField(label: "Due") {
                HStack(spacing: 10) {
                    Toggle("Due date", isOn: $hasDue).toggleStyle(.switch).controlSize(.small).labelsHidden()
                    if hasDue {
                        DatePicker("", selection: $due).labelsHidden().fixedSize()
                    } else {
                        Text("No due date").font(Typo.caption).foregroundStyle(Palette.ink3)
                    }
                }
            }
            SheetField(label: "Assigned to") {
                if duo.agents.isEmpty {
                    Text("Create an agent first.").font(Typo.caption).foregroundStyle(Palette.ink3)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                        ForEach(duo.agents) { a in
                            Button { agent = a.id } label: {
                                CharacterTile(selected: agent == a.id) {
                                    DuoAvatar(character: a.character, mood: agent == a.id ? .working : .idle, size: 44)
                                    Text(a.name).font(Typo.caption.weight(agent == a.id ? .semibold : .medium)).lineLimit(1)
                                        .foregroundStyle(agent == a.id ? Palette.ink : Palette.ink2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(width: 520, height: 600)
        .onAppear { agent = duo.selected ?? duo.agents.first?.id }
    }

    private func add() {
        guard let agent else { return }
        duo.todos.append(DuoTodo(title: title.trimmingCharacters(in: .whitespaces), detail: detail, due: hasDue ? due : nil, agent: agent))
        duo.saveTodos()
        dismiss()
    }
}

/// A character choice. The selected one keeps the plain surface (a coloured fill would swallow the character, whose
/// body is the same pastel) and is marked with a lilac ring and a check instead.
private struct CharacterTile<Content: View>: View {
    let selected: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 4) { content }
            .padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Palette.lilacStrong : Palette.hairline, lineWidth: selected ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(Palette.onPastel)
                        .frame(width: 18, height: 18).background(Circle().fill(Palette.lilacStrong))
                        .padding(6)
                }
            }
            .shadow(color: Palette.lilacStrong.opacity(selected ? 0.35 : 0), radius: 6, y: 1)
            .contentShape(Rectangle())
    }
}
