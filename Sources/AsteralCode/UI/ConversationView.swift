import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

struct ConversationView: View {
    /// Set by Cowork when its task panel (with Progress) is showing.
    @Environment(\.coworkPanelOpen) private var coworkPanelOpen
    @ObservedObject var session: AgentSession
    /// Workspaces (Cowork, Duo) draw their own header and empty chat.
    var customHeader: AnyView? = nil
    var emptyState: AnyView? = nil
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    /// Whether the chat keeps scrolling to the newest output.
    @State private var follow = true
    @State private var userScrolling = false
    /// Cowork tasks: the step groups the user unfolded.
    @State private var openGroups: Set<UUID> = []

    /// When each finished prompt started and ended, keyed by the last item of its turn.
    private var turnFooters: [UUID: (Date, Date)] {
        var out: [UUID: (Date, Date)] = [:]
        let items = session.record.items
        var turn: (start: Date, end: Date?)?
        for (i, item) in items.enumerated() {
            if item.kind == .user { turn = (item.date, item.ended) }
            let lastOfTurn = i == items.count - 1 || items[i + 1].kind == .user
            if lastOfTurn, let t = turn, let end = t.end, !(session.running && i == items.count - 1) { out[item.id] = (t.start, end) }
        }
        return out
    }

    private var currentTurnStart: Date? { session.record.items.last { $0.kind == .user }?.date }

    var body: some View {
        VStack(spacing: 0) {
            if let customHeader { customHeader } else if let design = session.design { designHeader(design) } else { header }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if session.record.items.isEmpty {
                            if let emptyState { emptyState }
                            else if session.record.purpose == "code" { EmptySession(session: session) } else { DesignEmptyChat(session: session) }
                        }
                        let footers = turnFooters
                        if session.isCowork && session.record.cowork?.staged == true {
                            // Cowork tasks: each step's tool calls fold under one line.
                            let flow = session.record.cowork?.flow == true
                            let rows = CoworkSteps.rows(session.record.items, flow: flow)
                            // The checklist sits where the steps start (the latest run of them).
                            let firstStep = flow && !session.record.todos.isEmpty ? session.record.items.last { $0.kind == .notice && $0.text.hasPrefix("Step 1 of ") }?.id : nil
                            ForEach(rows) { row in
                                switch row {
                                case .item(let item):
                                    // The approved plan becomes the live Progress card.
                                    // (With the task panel open, Progress lives there only: the chat keeps the conversation.)
                                    if item.kind == .plan, item.status == .done, !flow, !session.record.todos.isEmpty, !coworkPanelOpen,
                                       item.id == session.record.items.last(where: { $0.kind == .plan })?.id {
                                        InlineProgressCard(plan: item, session: session).id(item.id)
                                    } else {
                                        ItemView(item: item, session: session).id(item.id)
                                    }
                                    if let f = footers[item.id] { TurnFooter(start: f.0, end: f.1) }
                                case .group(let g):
                                    if g.id == firstStep { InlineProgressCard(plan: nil, session: session) }
                                    // The step that's working is open; finished ones fold to their line (a click flips either).
                                    let live = session.running && row.id == rows.last?.id
                                    StepGroupView(group: g, session: session, live: live,
                                                  open: Binding(get: { openGroups.contains(g.id) != live },
                                                                set: { if $0 != live { openGroups.insert(g.id) } else { openGroups.remove(g.id) } }))
                                        .id(g.id)
                                    if let last = g.items.last, let f = footers[last.id] { TurnFooter(start: f.0, end: f.1) }
                                }
                            }
                        } else {
                            let rows = session.design != nil ? session.record.items.map(TranscriptRows.Row.item) : TranscriptRows.rows(session.record.items, view: settings.transcriptView)
                            ForEach(rows) { row in
                                switch row {
                                case .item(let item): ItemView(item: item, session: session).id(item.id)
                                case .fold(let id, let items):
                                    FoldedSteps(items: items, live: session.running && row.id == rows.last?.id) { ItemView(item: $0, session: session) }.id(id)
                                }
                                if let last = row.last, let f = footers[last.id] { TurnFooter(start: f.0, end: f.1) }
                            }
                        }
                        if session.running, let start = currentTurnStart { WorkingRow(session: session, start: start) }
                        // Back at the very end (the user scrolled down to it): follow again.
                        Color.clear.frame(height: 1)
                            .onScrollVisibilityChange(threshold: 0.01) { visible in if visible { follow = true } }
                            .id("end")
                    }
                    .frame(maxWidth: 820)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, session.design != nil ? 16 : 24).padding(.vertical, 18)
                }
                // Follow the newest output (thinking included) only while the view is at the bottom: scrolling up
                // stops following, and scrolling back down to the bottom picks it up again.
                .onScrollGeometryChange(for: CGFloat.self) { geo in geo.contentOffset.y } action: { old, new in
                    // Scrolling up by hand stops following. (Content growth never moves the offset up, and the
                    // estimated height of a long chat can shift, so only the user's own scrolling counts.)
                    if new < old - 1 && userScrolling { follow = false }
                }
                .onScrollPhaseChange { _, phase in userScrolling = phase == .interacting || phase == .decelerating || phase == .tracking }
                .onChange(of: session.record.items.count) { _, _ in
                    if session.record.items.last?.kind == .user { follow = true } // a new message always jumps to the end
                    if follow { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("end", anchor: .bottom) } }
                }
                .onChange(of: session.record.items.last?.text.utf8.count) { _, _ in if follow { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: session.record.items.last?.thinking.utf8.count) { _, _ in if follow { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: session.record.items.last?.output?.utf8.count) { _, _ in if follow { proxy.scrollTo("end", anchor: .bottom) } }
                .overlay(alignment: .bottom) {
                    if !follow {
                        Button {
                            follow = true
                            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("end", anchor: .bottom) }
                        } label: {
                            Label(session.running ? "Follow latest" : "Jump to latest", systemImage: "arrow.down")
                                .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(Capsule().fill(Palette.surface))
                                .overlay(Capsule().strokeBorder(Palette.hairline))
                                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                        .transition(.opacity)
                    }
                }
            }
            if let btw = session.btw { BtwCard(session: session, btw: btw) }
            if session.showRewind { RewindPicker(session: session) }
            if !session.queued.isEmpty { QueuedStrip(session: session) }
            // Cowork shows its steps in the Progress card instead.
            if !session.record.todos.isEmpty && !session.isCowork && !(app.panes.has(.plan) && app.current?.id == session.id) { TodoPanel(todos: session.record.todos, compact: session.design != nil) }
            Composer(session: session)
        }
        .environment(\.transcriptView, settings.transcriptView)
        // Web links in the chat open in Asteral Code's own browser (the Preview tab) while coding.
        .environment(\.openURL, OpenURLAction { url in
            MainActor.assumeIsolated {
                guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), app.area == .code, app.space == nil else { return .systemAction }
                NotificationCenter.default.post(name: .asteralOpenPreview, object: url.absoluteString)
                return .handled
            }
        })
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(session.record.title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1)
                .truncationMode(.tail).layoutPriority(1).frame(minWidth: 80, alignment: .leading)
            Spacer(minLength: 8)
            // (Mode, model and effort live in the message box.)
            if session.record.purpose == "code" { LockButton(project: session.record.project) }
            UndoTurnButtons(session: session)
            // (The context meter sits under the box, in the composer's bottom row.)
            if session.record.purpose == "code" { TranscriptMenu(); PanelButton() }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    /// Design: the one title for the whole workspace (the canvas toolbar beside it carries no second title), with
    /// the kind and design system under it, and the chat's quiet controls (undo, context, effort) at the end.
    private func designHeader(_ ctx: DesignContext) -> some View {
        HStack(spacing: 10) {
            Button { app.showDesignHome() } label: {
                Image(systemName: ctx.design.kind.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onPastel)
                    .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.lilac))
            }
            .buttonStyle(.plain).help("All designs")
            VStack(alignment: .leading, spacing: 1) {
                Text(ctx.design.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                Text([ctx.design.kind.title, ctx.system?.name].compactMap { $0 }.joined(separator: " · "))
                    .font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            UndoTurnButtons(session: session)
            ContextMeter(share: session.contextShare, tokens: session.record.promptTokens, context: engine.context, session: session)
        }
        .padding(.leading, 16).padding(.trailing, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }
}

struct ModeMenu: View {
    @Binding var mode: AgentMode
    var compact = false
    var body: some View {
        Menu {
            ForEach(AgentMode.allCases) { m in
                Button { mode = m } label: { Label("\(m.title): \(m.blurb)", systemImage: m.symbol) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbol)
                if !compact { Text(mode.short).font(Typo.label) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(mode == .auto ? Palette.roseInk : Palette.ink)
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(mode == .auto ? Palette.rose : (mode == .plan ? Palette.aqua : Palette.sidebar)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(mode.blurb)
    }
}

private struct ContextMeter: View {
    let share: Double
    let tokens: Int
    let context: Int
    @ObservedObject var session: AgentSession
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            ZStack {
                Circle().stroke(Palette.sidebar, lineWidth: 3.5)
                Circle().trim(from: 0, to: max(0.02, share)).stroke(share > 0.8 ? Palette.rose : Palette.lilacStrong,
                                                                       style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .help("Context: \(tokens.formatted()) of \(context.formatted()) tokens (\(Int(share * 100))%). Click for details.")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Context").font(Typo.label).foregroundStyle(Palette.ink)
                Text("\(tokens.formatted()) of \(context.formatted()) tokens (\(Int(share * 100))%). Type /compact to free space.")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Memory loaded").font(Typo.label).foregroundStyle(Palette.ink)
                if session.record.memoryFiles.isEmpty {
                    Text("No ASTERAL.md yet. Type /init to write one, or # followed by a note to start it.")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(session.record.memoryFiles, id: \.self) { path in
                        Button { NotificationCenter.default.post(name: .asteralOpenFile, object: path); open = false } label: {
                            Label(path.hasPrefix(CodePaths.data.path) ? "Your ASTERAL.md (all projects)" : session.relative(path),
                                  systemImage: "doc.text")
                                .font(Typo.caption).foregroundStyle(Palette.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("ASTERAL.md wins over AGENTS.md and CLAUDE.md. Subfolder files load when Nova first works there.")
                    .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).frame(width: 300)
        }
    }
}

/// A new code session: Nova, and the way back to recent work.
private struct EmptySession: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        let project = session.record.project
        let recent = app.shell.items.filter { $0.kind == .code && $0.folder == project && $0.ref != session.id && !$0.archived }.prefix(4)
        let others = settings.recentProjects.filter { $0 != project && FileManager.default.fileExists(atPath: $0) }.prefix(4)
        VStack(spacing: 14) {
            if settings.showNova { PetView(mood: novaMood(session, engine: engine), effort: session.displayEffort, size: 96,
                                                  waiting: session.pendingPermission != nil || session.pendingPause != nil || session.pendingPlan != nil) }
            Text("What are we building?").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("In \((project as NSString).lastPathComponent). Every change shows up in Changes for you to review.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 440)
            HStack(alignment: .top, spacing: 28) {
                if !recent.isEmpty {
                    list("Continue") { ForEach(Array(recent)) { i in row("bubble.left", i.title, shortAge(i.updated)) { app.open(i) } } }
                }
                if !others.isEmpty {
                    list("Other projects") {
                        ForEach(Array(others), id: \.self) { p in row("folder", (p as NSString).lastPathComponent, nil) { app.openInCode(p) } }
                    }
                }
            }
            .frame(maxWidth: 560).padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func list<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink3).padding(.leading, 8).padding(.bottom, 2)
            rows()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ symbol: String, _ title: String, _ detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Palette.ink3).frame(width: 16)
                Text(title).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 6)
                if let detail { Text(detail).font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Items

private struct ItemView: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession

    var body: some View {
        switch item.kind {
        case .user:
            UserBubble(item: item, session: session)
        case .assistant:
            AssistantView(item: item, live: session.running && session.record.items.last?.id == item.id)
        case .tool where item.toolName == "ask_user":
            AskUserCard(item: item, session: session)
        case .tool:
            ToolCard(item: item, session: session)
        case .plan:
            PlanCard(item: item, session: session)
        case .verify:
            VerifyCard(item: item)
        case .safety:
            SafetyCard(item: item, session: session)
        case .pins:
            EmptyView() // pinned requirements were removed; old cards no longer show
        case .notice:
            Text(LocalizedStringKey(item.text)).font(Typo.caption).foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
                .padding(.vertical, 2)
        }
    }
}

/// One step of a Cowork task, as in Claude's Cowork: a header line, then the step's actions as a thin timeline
/// (an icon per action, a line between them, a Result to open), then the step's closing words. A permission request
/// keeps its full card, so its buttons are there.
private struct StepGroupView: View {
    let group: CoworkSteps.Group
    @ObservedObject var session: AgentSession
    let live: Bool
    @Binding var open: Bool

    var body: some View {
        let final = group.items.last { $0.kind == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let shown = group.items.filter { $0.id != final?.id && !($0.kind == .assistant && $0.thinking.isEmpty && $0.text.isEmpty) }
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(group.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: live ? 1 : 3600)) { ctx in
                        Text(CoworkSteps.summary(group, end: live ? ctx.date : (group.items.last?.date ?? group.start)))
                            .font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).monospacedDigit()
                    }
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.ink3)
                    if live { ProgressView().controlSize(.mini).padding(.leading, 2) }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open && !shown.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                        if item.kind == .tool && item.status == .awaitingPermission {
                            ItemView(item: item, session: session).padding(.bottom, 10)
                        } else {
                            TimelineRow(item: item, live: live && item.id == session.record.items.last?.id, last: i == shown.count - 1)
                        }
                    }
                }
                .padding(.leading, 2)
            } else {
                // Folded: only what needs the user.
                ForEach(shown.filter { $0.kind == .tool && $0.status == .awaitingPermission }) { item in ItemView(item: item, session: session) }
            }
            MadeCards(items: group.items, session: session)
            if let final, !live || final.id == group.items.last?.id {
                AssistantView(item: final, live: live && final.id == session.record.items.last?.id)
            }
        }
    }
}

/// One action in a step's timeline: an icon in a circle on a thin line, what it did, and a Result to open.
private struct TimelineRow: View {
    let item: TranscriptItem
    let live: Bool
    let last: Bool
    @State private var opened: Bool?
    @Environment(\.transcriptView) private var transcript
    private var open: Bool { opened ?? (transcript == .verbose || transcript == .thinking && item.kind == .assistant) }

    private var symbol: String {
        if item.kind == .assistant { return "sparkle" }
        switch item.toolName ?? "" {
        case "find", "search_documents", "glob", "grep": return "magnifyingglass"
        case "read_document", "read_file": return "doc.text"
        case "write_document", "write_file": return "doc.badge.plus"
        case "edit_document", "edit_file": return "pencil"
        case "move_file": return "arrow.right"
        case "make_folder": return "folder.badge.plus"
        case "delete_file": return "trash"
        case "find_duplicates": return "doc.on.doc"
        case "todo_write": return "checklist"
        case "note": return "note.text"
        case "use_skill": return "book.closed"
        case "look_at": return "eye"
        case "exit_plan_mode": return "map"
        case "describe_video": return "film"
        case "web_search", "web_fetch", "fetch_url", "browser_open", "browser_read", "browser_act", "browser_screenshot": return "globe"
        case let t where t.hasPrefix("mcp__"): return "powerplug"
        default: return "wrench"
        }
    }

    private var title: String {
        if item.kind == .assistant {
            let first = item.text.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            return first.isEmpty ? (live ? "Thinking…" : "Thought process") : first.replacingOccurrences(of: "**", with: "")
        }
        return item.title ?? (item.toolName ?? "")
    }

    private var result: String? {
        if item.kind == .assistant { return item.thinking.isEmpty ? (item.text.contains("\n") ? item.text : nil) : item.thinking }
        let o = item.output?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return o.isEmpty && item.images == nil ? nil : o
    }

    private var failed: Bool { item.status == .failed || item.status == .denied }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(failed ? Palette.rose.opacity(0.5) : Palette.surface)
                    Circle().strokeBorder(Palette.hairline)
                    if item.status == .running || (item.kind == .assistant && live) {
                        ProgressView().controlSize(.mini).scaleEffect(0.7)
                    } else {
                        Image(systemName: symbol).font(.system(size: 9.5, weight: .medium)).foregroundStyle(failed ? Palette.roseInk : Palette.ink2)
                    }
                }
                .frame(width: 22, height: 22)
                if !last { Rectangle().fill(Palette.hairline).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 5) {
                // The whole line opens the result (no separate "Result" chip).
                Button { if result != nil { withAnimation(.snappy(duration: 0.12)) { opened = !open } } } label: {
                    HStack(spacing: 6) {
                        Text(title).font(Typo.body).foregroundStyle(item.kind == .assistant ? Palette.ink2 : Palette.ink).lineLimit(1)
                        if let d = item.detail, item.kind == .tool {
                            Text(d).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                        }
                        if item.added + item.removed > 0 {
                            Text("+\(item.added) −\(item.removed)").font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.ink3)
                        }
                        if result != nil {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.ink3)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                if open, let r = result {
                    VStack(alignment: .leading, spacing: 6) {
                        if !r.isEmpty {
                            Text(r).font(.system(size: 11.5, design: item.kind == .assistant ? .default : .monospaced))
                                .foregroundStyle(Palette.ink2).lineLimit(24).textSelection(.enabled)
                        }
                        if let imgs = item.images, !imgs.isEmpty { ScreenshotStrip(paths: imgs) }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
                }
            }
            .padding(.bottom, last ? 0 : 12)
        }
    }
}

/// After the plan is approved, the plan becomes a Progress card in the chat (as in Claude's Cowork): the steps with
/// numbered circles, done, current or next. "Plan" shows the approved text.
private struct InlineProgressCard: View {
    /// The approved plan, if there was one.
    let plan: TranscriptItem?
    @ObservedObject var session: AgentSession
    @State private var showPlan = false
    @State private var folded = false

    var body: some View {
        let todos = session.record.todos
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Progress").font(Typo.label).foregroundStyle(Palette.ink)
                Text("\(todos.filter { $0.status == "completed" }.count) of \(todos.count)").font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                Spacer()
                if plan != nil {
                    Button(showPlan ? "Hide plan" : "Plan") { withAnimation(.snappy(duration: 0.15)) { showPlan.toggle() } }
                        .buttonStyle(.plain).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                }
                Button { withAnimation(.snappy(duration: 0.15)) { folded.toggle() } } label: {
                    Image(systemName: folded ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.ink3)
                }
                .buttonStyle(.plain)
            }
            if !folded {
                ForEach(Array(todos.enumerated()), id: \.element.id) { i, t in
                    HStack(alignment: .top, spacing: 10) {
                        NumberDot(n: i + 1, state: t.status == "completed" ? .done : t.status == "in_progress" && session.running ? .current : .next)
                        Text(t.content).font(Typo.body).foregroundStyle(t.status == "completed" ? Palette.ink2 : Palette.ink)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 1)
                    }
                }
            }
            if showPlan, let plan {
                MarkdownView(text: plan.text).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
            }
        }
        .padding(14)
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A step number in a circle: checked when done, filled while it runs, outlined when it's next.
private struct NumberDot: View {
    enum State { case done, current, next }
    let n: Int
    let state: State
    var body: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(Palette.lilacStrong)
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.onPastel)
            case .current:
                Circle().fill(Palette.lilac)
                Circle().strokeBorder(Palette.lilacStrong, lineWidth: 1.5)
                Text("\(n)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.onPastel)
            case .next:
                Circle().strokeBorder(Palette.ink3, lineWidth: 1.2)
                Text("\(n)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink2)
            }
        }
        .frame(width: 20, height: 20)
    }
}

private struct AssistantView: View {
    let item: TranscriptItem
    let live: Bool
    /// Opened or closed by hand; nil follows the chat's view.
    @State private var thinkingOpen: Bool?
    @Environment(\.transcriptView) private var transcript
    @Environment(\.replyBubbles) private var bubbles
    private var showThinking: Bool { thinkingOpen ?? (transcript != .normal) }
    /// The pieces of text that arrived in the last moment (while streaming), for the fade-in.
    @State private var arrivals: [FadeChunk] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !item.thinking.isEmpty {
                Button { thinkingOpen = !showThinking } label: {
                    Label(live && item.text.isEmpty ? "Thinking…" : "Thought for \(item.thinking.split(separator: " ").count) words",
                          systemImage: showThinking ? "chevron.down" : "chevron.right")
                        .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                }
                .buttonStyle(.plain)
                if showThinking {
                    Text(item.thinking).font(Typo.caption).foregroundStyle(Palette.ink2).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
                }
            }
            if !item.text.isEmpty {
                if bubbles {
                    HStack(spacing: 0) {
                        MarkdownView(text: item.text, fade: arrivals)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.sidebar))
                        Spacer(minLength: 40)
                    }
                } else {
                    MarkdownView(text: item.text, fade: arrivals)
                }
            }
            if let stats = item.stats, !item.text.isEmpty {
                Text(stats).font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: item.text.count) { old, new in
            guard live, new > old else { return }
            let now = Date()
            // Keep only what's still fading; older text is settled.
            arrivals = arrivals.filter { now.timeIntervalSince($0.born) < 0.6 } + [FadeChunk(length: new - old, born: now)]
            // Once it has faded in, drop it, so the frame-by-frame redraw stops when the text stops arriving.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                arrivals = arrivals.filter { Date().timeIntervalSince($0.born) < 0.6 }
            }
        }
        // When the reply ends, the last words finish fading instead of popping in.
        .onChange(of: live) { _, isLive in
            if !isLive { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { arrivals = [] } }
        }
    }
}

/// Paragraphs with inline Markdown, headings, and fenced code blocks.
// MARK: Streaming fade-in

/// A piece of streamed text: how many characters, and when it arrived.
struct FadeChunk: Equatable {
    var length: Int
    var born: Date
}

/// Marks the characters that just arrived, so the renderer can fade them in.
struct FadeAttribute: TextAttribute {
    let born: Date
}

/// Draws text as usual, except pieces marked with FadeAttribute, which fade in over `duration`
/// from when they arrived, like Claude's streaming text.
struct FadeInRenderer: TextRenderer {
    var now: Date
    var duration: Double = 0.42

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let born = run[FadeAttribute.self]?.born else { ctx.draw(run); continue }
                let t = min(1, max(0, now.timeIntervalSince(born) / duration))
                let eased = 1 - pow(1 - t, 3)
                // Opacity only: a rise would put words still fading below the settled ones, and the line would wobble.
                var c = ctx
                c.opacity = eased
                c.draw(run)
            }
        }
    }
}

/// The fade-in renderer while something fades; plain drawing otherwise.
struct FadeRendering: ViewModifier {
    let now: Date?
    func body(content: Content) -> some View {
        // Selectable text is drawn another way and skips custom renderers, so selection waits until the text settles.
        if let now { content.textRenderer(FadeInRenderer(now: now)) } else { content.textSelection(.enabled) }
    }
}

struct MarkdownView: View {
    let text: String
    /// While a reply streams: the newest pieces at the end of `text`, which fade in.
    var fade: [FadeChunk] = []

    private enum Block: Hashable { case text(String), heading(String), code(String, String) }

    private var blocks: [Block] {
        var out: [Block] = []
        var buffer: [String] = []
        var code: [String]?
        var lang = ""
        func flush() { if !buffer.isEmpty { out.append(.text(buffer.joined(separator: "\n"))); buffer = [] } }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if let c = code { out.append(.code(lang, c.joined(separator: "\n"))); code = nil }
                else { flush(); code = []; lang = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "```", with: "") }
                continue
            }
            if code != nil { code!.append(line); continue }
            if line.hasPrefix("#") { flush(); out.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))); continue }
            buffer.append(line)
        }
        if let c = code { out.append(.code(lang, c.joined(separator: "\n"))) }
        flush()
        return out
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // One structure whether or not something fades (no view swap when the fade ends); the timeline only runs
        // while something is fading.
        let fading = !fade.isEmpty && !reduceMotion
        TimelineView(.animation(minimumInterval: nil, paused: !fading)) { ctx in content(now: fading ? ctx.date : nil) }
    }

    private func content(now: Date?) -> some View {
        let all = blocks
        let last = all.lastIndex { if case .code = $0 { return false }; return true }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, b in
                switch b {
                case .text(let t):
                    let attributed = (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
                    faded(attributed, now: i == last ? now : nil)
                        .font(Typo.body).foregroundStyle(Palette.ink).lineSpacing(3)
                        .modifier(FadeRendering(now: i == last ? now : nil))
                case .heading(let t):
                    faded(AttributedString(t), now: i == last ? now : nil)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                        .modifier(FadeRendering(now: i == last ? now : nil))
                        .padding(.top, 4)
                case .code(let lang, let c):
                    CodeBlock(language: lang, code: c)
                }
            }
        }
    }

    /// The text with its newest pieces marked to fade in (only the block being written, only while streaming).
    private func faded(_ s: AttributedString, now: Date?) -> Text {
        guard let now else { return Text(s) }
        let chars = s.characters.count
        var end = chars
        var parts: [(Int, Int, Date?)] = [] // start, end, born (nil: settled)
        for chunk in fade.reversed() {
            guard end > 0 else { break }
            let start = max(0, end - chunk.length)
            parts.insert((start, end, chunk.born), at: 0)
            end = start
        }
        if end > 0 { parts.insert((0, end, nil), at: 0) }
        var text = Text("")
        for (a, b, born) in parts where b > a {
            let lo = s.characters.index(s.startIndex, offsetBy: a), hi = s.characters.index(s.startIndex, offsetBy: b)
            let piece = Text(AttributedString(s[lo..<hi]))
            text = text + (born.map { piece.customAttribute(FadeAttribute(born: $0)) } ?? piece)
        }
        return text
    }
}

private struct CodeBlock: View {
    let language: String
    let code: String
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language).font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copied = true
                }
                .buttonStyle(PlainLinkStyle())
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Text(Highlighter.attributed(code, language: Highlighter.language(forExtension: language)))
                .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.bottom, 10)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
    }
}

private struct ToolCard: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var opened: Bool?
    @Environment(\.transcriptView) private var transcript
    private var expanded: Bool { opened ?? (transcript == .verbose) }

    private var icon: String {
        switch item.toolName {
        case "read_file": return "doc.text"
        case "edit_file": return "pencil"
        case "write_file": return "doc.badge.plus"
        case "list_dir": return "folder"
        case "glob": return "magnifyingglass"
        case "grep": return "text.magnifyingglass"
        case "bash": return "terminal"
        case "todo_write": return "checklist"
        case "task": return "person.2"
        case "job_output", "job_stop": return "server.rack"
        case "inspect_design": return "ruler"
        case "look_at_design", "look_at_motion": return "eye"
        case "inspect_motion": return "film"
        case "generate_image": return "photo"
        case "use_skill": return "book.closed"
        case "browser_open", "browser_read", "browser_act", "browser_screenshot": return "globe"
        default: return "wrench"
        }
    }

    /// Design chats keep tool steps as quiet one-line rows: the canvas is where the work shows.
    private var quiet: Bool { session.design != nil && item.status != .awaitingPermission }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if quiet { quietRow } else { card }
            MadeCards(items: [item], session: session)
        }
    }

    /// Design chats: files Nova wrote and the result of its checks show as small chips.
    private var chipKind: Int? {
        guard item.status == .done, let t = item.toolName else { return nil }
        if ["write_file", "edit_file"].contains(t), item.detail != nil { return 0 }
        if ["inspect_design", "look_at_design", "look_at_motion", "inspect_motion"].contains(t) { return 1 }
        return nil
    }

    private var checkPassed: Bool {
        let o = (item.output ?? "").lowercased()
        return o.hasPrefix("no ") || o.contains("no issues") || o.contains("no layout issues") || o.contains("looks good") || o.contains("0 issues")
    }

    @ViewBuilder private var quietRow: some View {
        if let kind = chipKind { chipRow(file: kind == 0) } else { lineRow }
    }

    private func chipRow(file: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { opened = !expanded } label: {
                HStack(spacing: 6) {
                    Image(systemName: file ? "doc.text" : checkPassed ? "checkmark.seal" : "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(file || !checkPassed ? Palette.ink2 : Color(nsColor: Highlighter.addedFg))
                    Text(file ? ((item.detail ?? "") as NSString).lastPathComponent : (item.title ?? "Check"))
                        .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    if file, item.added + item.removed > 0 {
                        Text("+\(item.added) −\(item.removed)").font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.ink3)
                    } else if !file, let o = item.output?.split(separator: "\n").first {
                        Text(String(o)).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 9).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(file ? (item.detail ?? "") : (item.output ?? ""))
            if expanded || item.images?.isEmpty == false { bodyContent.padding(.leading, 4) }
        }
        .contextMenu {
            if let path = item.detail, file { Button("Open \(path)") { app.openFile(session.workspace.resolve(path)) } }
        }
    }

    private var lineRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { opened = !expanded } label: {
                HStack(spacing: 8) {
                    Group {
                        if item.status == .running { ProgressView().controlSize(.mini) }
                        else { Image(systemName: item.status == .failed ? "exclamationmark.circle" : icon).font(.system(size: 11)) }
                    }
                    .foregroundStyle(item.status == .failed ? Palette.roseInk : Palette.ink3).frame(width: 14)
                    Text(item.title ?? "").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                    if let d = item.detail {
                        Text(d).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                    }
                    if item.added + item.removed > 0 {
                        Text("+\(item.added) −\(item.removed)").font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.ink3)
                    } else if let o = item.output, item.toolName != "bash", item.toolName != "task", o.count < 40 {
                        Text("· " + o).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if hasBody { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3) }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded || item.images?.isEmpty == false { bodyContent.padding(.leading, 22) }
        }
        .contextMenu {
            if let path = item.detail, ["read_file", "edit_file", "write_file"].contains(item.toolName ?? "") {
                Button("Open \(path)") { app.openFile(session.workspace.resolve(path)) }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { opened = !expanded } label: {
                HStack(spacing: 10) {
                    statusDot
                    Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Palette.ink2).frame(width: 16)
                    Text(item.title ?? "").font(Typo.label).foregroundStyle(Palette.ink)
                    if let d = item.detail {
                        Text(d).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink2).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if item.added + item.removed > 0 {
                        Text("+\(item.added)").font(Typo.caption.monospacedDigit()).foregroundStyle(Color(nsColor: Highlighter.addedFg))
                        Text("−\(item.removed)").font(Typo.caption.monospacedDigit()).foregroundStyle(Color(nsColor: Highlighter.removedFg))
                    } else if let o = item.output, item.toolName != "bash", item.toolName != "task", o.count < 40 {
                        Text(o).font(Typo.caption).foregroundStyle(Palette.ink3)
                    }
                    if hasBody { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 9)).foregroundStyle(Palette.ink3) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.status == .awaitingPermission, let p = session.pendingPermission, p.itemID == item.id {
                PermissionBar(pending: p, session: session, command: item.toolName == "bash" ? item.detail : nil)
            } else if expanded || (item.toolName == "task" && item.status == .running) || item.images?.isEmpty == false
                        || (item.diff != nil && (item.added + item.removed) <= 14 && item.toolName != "write_file") {
                bodyContent.padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(item.status == .awaitingPermission ? Palette.lilacStrong : Palette.hairline))
        .contextMenu {
            if let path = item.detail, ["read_file", "edit_file", "write_file"].contains(item.toolName ?? "") {
                Button("Open \(path)") { app.openFile(session.workspace.resolve(path)) }
            }
        }
    }

    private var hasBody: Bool {
        item.toolName == "task" || item.diff != nil || (item.output.map { $0.count >= 40 || item.toolName == "bash" } ?? false)
    }

    @ViewBuilder private var bodyContent: some View {
        if let images = item.images, !images.isEmpty { ScreenshotStrip(paths: images) }
        if item.toolName == "task" {
            if item.status == .running {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array((session.subagentLogs[item.id] ?? []).suffix(8).enumerated()), id: \.offset) { _, line in
                        Text("· " + line).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink2).lineLimit(1)
                    }
                }
            } else if let report = item.output {
                MarkdownView(text: report)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
            }
        } else if let diff = item.diff {
            DiffView(lines: diff, maxLines: expanded ? 400 : 40)
        } else if let o = item.output {
            ScrollView {
                Text(o).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(maxHeight: 260)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.sidebar))
        }
    }

    @ViewBuilder private var statusDot: some View {
        switch item.status ?? .pending {
        case .running: ProgressView().controlSize(.mini).frame(width: 10)
        case .done: Circle().fill(Palette.aqua).frame(width: 8, height: 8).overlay(Circle().strokeBorder(Palette.aquaInk.opacity(0.4)))
        case .failed: Circle().fill(Palette.rose).frame(width: 8, height: 8).overlay(Circle().strokeBorder(Palette.roseInk.opacity(0.5)))
        case .denied, .cancelled: Circle().strokeBorder(Palette.ink3, lineWidth: 1.5).frame(width: 8, height: 8)
        case .awaitingPermission: Circle().fill(Palette.butter).frame(width: 8, height: 8).overlay(Circle().strokeBorder(Palette.onPastel.opacity(0.3)))
        case .pending: Circle().fill(Palette.sidebar).frame(width: 8, height: 8)
        }
    }
}

private struct PermissionBar: View {
    let pending: AgentSession.PendingPermission
    @ObservedObject var session: AgentSession
    let command: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let command {
                Text(command).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Palette.sidebar))
            }
            HStack(spacing: 8) {
                if pending.once { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(Palette.roseInk) }
                Text(pending.reason).font(pending.once ? Typo.label : Typo.caption).foregroundStyle(pending.once ? Palette.ink : Palette.ink2)
                Spacer()
                Button("Deny") { session.answer(.deny) }.buttonStyle(SecondaryButtonStyle(height: 26)).keyboardShortcut(.escape, modifiers: [])
                // Leaving the sandbox or writing outside the project: once at a time, never for the whole session.
                if !pending.once { Button(pending.sessionLabel) { session.answer(.session) }.buttonStyle(SecondaryButtonStyle(height: 26)) }
                if pending.once {
                    // No Return shortcut: leaving the sandbox needs a deliberate click.
                    Button("Allow once") { session.answer(.once) }.buttonStyle(PrimaryButtonStyle(height: 26))
                } else {
                    Button("Allow") { session.answer(.once) }.buttonStyle(PrimaryButtonStyle(height: 26)).keyboardShortcut(.return, modifiers: [])
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
    }
}

private struct PlanCard: View {
    private var editedPlan: String? {
        let t = draftPlan.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == item.text ? nil : t
    }

    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @State private var feedback = ""
    @State private var editing = false
    @State private var draftPlan = ""
    /// An approved plan folds to one line so the work that follows is what you see; click to read it again.
    @State private var expanded = false

    /// "Plan approved · 3 steps", from the plan's numbered or bulleted lines.
    private var stepCount: Int {
        item.text.components(separatedBy: "\n").filter { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return t.range(of: #"^\d+[.)] "#, options: .regularExpression) != nil || t.hasPrefix("- ") || t.hasPrefix("* ")
        }.count
    }

    var body: some View {
        if item.status == .done && session.pendingPlan?.itemID != item.id && !expanded {
            Button { withAnimation(.snappy(duration: 0.15)) { expanded = true } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(Palette.lilacStrong)
                    Text("Plan approved").font(Typo.label).foregroundStyle(Palette.ink)
                    if stepCount > 0 { Text("· \(stepCount) step\(stepCount == 1 ? "" : "s")").font(Typo.caption).foregroundStyle(Palette.ink3) }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.ink3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the plan")
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Plan", systemImage: "map").font(Typo.title).foregroundStyle(Palette.ink)
                    .onTapGesture { if item.status == .done { withAnimation(.snappy(duration: 0.15)) { expanded = false } } }
                Spacer()
                switch item.status {
                case .done: StatusPill(text: "Approved", kind: .ready)
                case .denied: StatusPill(text: "Revising", kind: .neutral)
                default: StatusPill(text: "Waiting for approval", kind: .busy)
                }
            }
            if editing {
                TextEditor(text: $draftPlan)
                    .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(Palette.ink)
                    .scrollContentBackground(.hidden).padding(8).frame(minHeight: 180)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
            } else {
                MarkdownView(text: item.text)
            }
            if session.pendingPlan?.itemID == item.id {
                TextField("What should change? (optional)", text: $feedback, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body).padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
                HStack(spacing: 8) {
                    Button("Keep planning") { session.answerPlan(approve: false, feedback: feedback) }.buttonStyle(SecondaryButtonStyle(height: 28))
                    Button(editing ? "Done editing" : "Edit plan") {
                        if !editing { draftPlan = item.text }
                        editing.toggle()
                    }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
                    Spacer()
                    Button(session.isCowork ? "Approve, ask before each change" : "Approve, ask before edits") {
                        session.answerPlan(approve: true, mode: .ask, editedPlan: editedPlan)
                    }.buttonStyle(SecondaryButtonStyle(height: 28))
                    Button(session.isCowork ? "Approve and start" : "Approve and build") {
                        session.answerPlan(approve: true, mode: .acceptEdits, editedPlan: editedPlan)
                    }.buttonStyle(PrimaryButtonStyle(height: 28))
                    .help(session.isCowork ? "Changes go through without asking; deleting a file still asks. Every change can be undone." : "")
                }
            } else if let f = item.output, !f.isEmpty {
                Text("Your feedback: \(f)").font(Typo.caption).foregroundStyle(Palette.ink2)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.lilacStrong))
    }
}

private struct VerifyCard: View {
    let item: TranscriptItem
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal").foregroundStyle(Palette.ink2)
                    Text(item.title ?? "").font(Typo.label).foregroundStyle(Palette.ink)
                    Text(item.detail ?? "").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                    Spacer()
                    switch item.status {
                    case .running: ProgressView().controlSize(.mini)
                    case .done: StatusPill(text: "Passed", kind: .ready)
                    default: StatusPill(text: "Failed", kind: .error)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let images = item.images, !images.isEmpty { ScreenshotStrip(paths: images) }
            if expanded, let o = item.output, !o.isEmpty {
                ScrollView {
                    Text(o).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink2).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(maxHeight: 240)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.sidebar))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
    }
}

private struct TodoPanel: View {
    let todos: [TodoItem]
    /// Design chats: a compact checklist card (checkboxes, done items struck through).
    var compact = false
    @State private var collapsed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { collapsed.toggle() } label: {
                HStack {
                    Text("Progress").font(Typo.label).foregroundStyle(Palette.ink)
                    Text("\(todos.filter { $0.status == "completed" }.count) of \(todos.count)").font(Typo.caption).foregroundStyle(Palette.ink3)
                    Spacer()
                    Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(.system(size: 9)).foregroundStyle(Palette.ink3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !collapsed {
                ForEach(todos) { t in
                    if compact {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: t.status == "completed" ? "checkmark.square.fill" : t.status == "in_progress" ? "square.dashed" : "square")
                                .font(.system(size: 11))
                                .foregroundStyle(t.status == "completed" ? Palette.ink3 : t.status == "in_progress" ? Palette.lilacStrong : Palette.ink3)
                            Text(t.content).font(.system(size: 12, weight: t.status == "in_progress" ? .medium : .regular))
                                .foregroundStyle(t.status == "completed" ? Palette.ink3 : Palette.ink)
                                .strikethrough(t.status == "completed", color: Palette.ink3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: t.status == "completed" ? "checkmark.circle.fill" : t.status == "in_progress" ? "circle.dotted.circle" : "circle")
                                .foregroundStyle(t.status == "completed" ? Color(nsColor: Highlighter.addedFg) : t.status == "in_progress" ? Palette.lilacStrong : Palette.ink3)
                            Text(t.content).font(Typo.body).foregroundStyle(t.status == "completed" ? Palette.ink3 : Palette.ink)
                                .strikethrough(t.status == "completed", color: Palette.ink3)
                        }
                    }
                }
            }
        }
        .padding(compact ? 11 : 12)
        .frame(maxWidth: 820)
        .background(RoundedRectangle(cornerRadius: compact ? 12 : 10, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: compact ? 12 : 10, style: .continuous).strokeBorder(Palette.hairline))
        .padding(.horizontal, compact ? 14 : 24).padding(.bottom, 6)
    }
}

// MARK: Composer

private struct Composer: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var skills: [CoworkSkill] = []
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    private var draft: String {
        get { session.draft }
        nonmutating set { session.draft = newValue }
    }
    @State private var dropTargeted = false
    @State private var files: [String] = []
    @FocusState private var focused: Bool
    @State private var askSite = false
    @State private var siteText = ""
    @State private var lastEscape = Date.distantPast
    private var designFolder: URL? { session.design?.design.folder }

    private var mentionQuery: String? {
        guard let last = draft.split(separator: " ", omittingEmptySubsequences: false).last, last.hasPrefix("@") else { return nil }
        return String(last.dropFirst())
    }

    private var suggestions: [(String, String)] {
        if draft.hasPrefix("/"), !draft.contains(" ") {
            let commands = session.design != nil || session.isCowork ? [] : AgentSession.commands + session.customCommands()
            return Array((commands + AgentSession.skillCommands()).filter { $0.0.hasPrefix(draft) }.prefix(12))
        }
        if let q = mentionQuery {
            let lower = q.lowercased()
            let matches = files.filter { lower.isEmpty || $0.lowercased().contains(lower) }
                .sorted { a, b in
                    let an = (a as NSString).lastPathComponent.lowercased().hasPrefix(lower), bn = (b as NSString).lastPathComponent.lowercased().hasPrefix(lower)
                    return an != bn ? an : a.count < b.count
                }
            let codebase: [(String, String)] = "codebase".hasPrefix(lower) ? [("@codebase", "Attach the most relevant code from the whole project")] : []
            return codebase + matches.prefix(codebase.isEmpty ? 8 : 7).map { ("@" + $0, "") }
        }
        return []
    }

    var body: some View {
        VStack(spacing: 6) {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.0) { s in
                        Button { accept(s.0) } label: {
                            HStack {
                                Text(s.0).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.ink)
                                Text(s.1).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
            }
            ModelReminder(session: session)
            if let p = session.preparing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(p).font(Typo.caption).foregroundStyle(Palette.ink2)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 8) {
                if let p = session.pointed {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 10, weight: .semibold))
                        Text("\(p.name) · \(p.selection.label)").lineLimit(1).truncationMode(.middle)
                        Button { session.pointed = nil } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help("Stop pointing at it").accessibilityLabel("Stop pointing at it")
                    }
                    .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
                    .padding(.leading, 9).padding(.trailing, 4).frame(height: 24)
                    .background(Capsule().fill(Palette.lilac))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(p.selection.detail)
                }
                if !session.attachments.isEmpty || !session.designInputs.isEmpty { AttachmentStrip(session: session) }
                TextField(session.pointed != nil ? "What should change?" : session.suggestion.map { $0 + "   ⇥" } ?? (session.record.cowork?.flow == true ? "Reply, or ask for something else" : session.isCowork ? "What should I do?"
                          : session.isDuo ? "Ask \(session.record.duo?.name ?? "your agent") anything, or give it a task…"
                          : session.design != nil ? (session.record.items.isEmpty ? "Describe what to design…" : "Describe a change…")
                          : session.record.mode == .plan ? "Describe what to plan…" : "Describe a task, @ to mention files, / for commands"),
                          text: $session.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1...10)
                    .focused($focused)
                    .onSubmit {
                        if settings.sendWithCommandReturn { session.draft += "\n" } else { send() }
                    }
                    .shiftReturnAddsLine($session.draft)
                    // Tab or → takes the suggested prompt; Esc twice in an empty box opens the rewind list.
                    .onKeyPress(.tab) { takeSuggestion() ? .handled : .ignored }
                    .onKeyPress(.rightArrow) { takeSuggestion() ? .handled : .ignored }
                    .onKeyPress(.escape) {
                        guard draft.isEmpty, !session.record.checkpoints.isEmpty, !session.running, session.design == nil,
                              session.btw == nil, !session.showRewind else { return .ignored }
                        if Date().timeIntervalSince(lastEscape) < 0.6 { session.showRewind = true; lastEscape = .distantPast } else { lastEscape = Date() }
                        return .handled
                    }
                HStack(spacing: 8) {
                    addMenu
                    if session.record.purpose == "code" && designFolder == nil { ModeMenu(mode: $session.record.mode) }
                    // The keys, until they're known.
                    if designFolder == nil, session.running || session.suggestion != nil && draft.isEmpty || session.record.checkpoints.count < 3 {
                        Text(session.running ? (settings.sendWithCommandReturn ? "⌘⏎ queue" : "⏎ queue")
                             : session.suggestion != nil && draft.isEmpty ? "⇥ use suggestion"
                             : settings.sendWithCommandReturn ? "⌘⏎ send · ⏎ new line" : "⏎ send · ⇧⏎ new line")
                            .font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                    }
                    Spacer()
                    if designFolder == nil { ContextChip(session: session) }
                    DictationButton(text: $session.draft)
                    ModelPicker(effort: effortBinding, turnEffort: session.turnEffort, compact: designFolder != nil)
                    if session.running && !isBtw && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("Queue", action: send).buttonStyle(SecondaryButtonStyle(height: 26)).keyboardShortcut(.return, modifiers: .command)
                            .help("Send this when Nova finishes the current turn")
                    }
                    if session.running && isBtw {
                        Button("Ask", action: send).buttonStyle(PrimaryButtonStyle(height: 26)).keyboardShortcut(.return, modifiers: .command)
                            .disabled(draft.count <= 5 || engine.state != .ready)
                            .help("Ask on the side; Nova keeps working")
                    }
                    if session.running {
                        roundButton("stop.fill", on: true) { session.stop() }.keyboardShortcut(".", modifiers: .command).help("Stop (⌘.)")
                    } else {
                        let ready = !((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session.attachments.isEmpty && session.designInputs.isEmpty)
                                      || session.preparing != nil)
                        roundButton("arrow.up", on: ready, action: send).keyboardShortcut(.return, modifiers: .command).disabled(!ready).help("Send")
                    }
                }
            }
            .padding(designFolder != nil ? 10 : 12).padding(.top, designFolder != nil ? 3 : 0)
            .background(RoundedRectangle(cornerRadius: designFolder != nil ? 16 : 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: designFolder != nil ? 16 : 12, style: .continuous).strokeBorder(focused || dropTargeted ? Palette.lilacStrong : Palette.hairline))
            .shadow(color: .black.opacity(designFolder != nil ? 0.05 : 0), radius: 10, y: 3)
            .onDrop(of: [.image, .fileURL], isTargeted: $dropTargeted) { providers in
                if designFolder != nil { dropIntoDesign(providers); return true }
                // Files by URL go through the same path as the paperclip; dragged image data is saved as an image.
                let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                if fileProviders.isEmpty {
                    Attachments.load(providers) { paths in session.attachments += paths; warnIfBlind(images: !paths.isEmpty) }
                    return true
                }
                for p in fileProviders {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        Task { @MainActor in attachFiles([url]) }
                    }
                }
                return true
            }
            .onPasteCommand(of: [.image, .png, .tiff]) { providers in
                if designFolder != nil {
                    Attachments.load(providers) { paths in paths.forEach { addDesignFile(URL(fileURLWithPath: $0)) } }
                    return
                }
                guard engine.supportsImages else { return }
                Attachments.load(providers) { paths in session.attachments += paths }
            }
            .alert("Capture a website's look", isPresented: $askSite) {
                TextField("https://example.com", text: $siteText)
                Button("Capture") { captureSite() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Nova gets the site's real colors, fonts, type scale, radii and components, plus a screenshot, and designs in that style.")
            }
            // Code sessions: where the work happens, right under the box (folder · Local · branch).
            if session.record.purpose == "code" && !session.isCowork && session.design == nil { SessionPlaceBar(session: session) }
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, designFolder != nil ? 14 : 24).padding(.bottom, designFolder != nil ? 14 : 16).padding(.top, 6)
        .onAppear {
            focused = true
            let ws = session.workspace
            Task.detached { let f = ws.allFiles(limit: 20_000); await MainActor.run { files = f } }
        }
    }

    // MARK: The box's buttons

    private var effortBinding: Binding<Effort> {
        Binding(get: { Effort(rawValue: session.record.effort) ?? .auto },
                set: { session.record.effort = $0.rawValue; session.effortOverride = nil; session.save() })
    }

    private func roundButton(_ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: symbol == "stop.fill" ? 10 : 13, weight: .semibold)).foregroundStyle(Palette.onPastel)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? Palette.lilacStrong : Palette.selection))
        }
        .buttonStyle(.plain)
    }

    /// Everything that goes with a message, in one place: files, images, a website's look (Design) and skills.
    private var addMenu: some View {
        Menu {
            if designFolder != nil {
                Button { pick(images: true) } label: { Label("Images or mockups…", systemImage: "photo") }
                Button { pick(images: false) } label: { Label("Documents…", systemImage: "doc") }
                Button { siteText = ""; askSite = true } label: { Label("Capture a website's look…", systemImage: "globe") }
                DesignComposerSkills(session: session)
            } else {
                Button { pickFiles() } label: { Label("Add files or images…", systemImage: "paperclip") }
                Menu {
                    ForEach(skills) { s in Button { useSkill(s.name) } label: { Text(s.name); Text(s.description) } }
                    Divider()
                    Button("Manage skills…") { app.page = .customize }
                } label: { Label("Skills", systemImage: "book.closed") }
                if session.record.cowork?.flow == true {
                    Button { chooseFolder() } label: { Label("Work in a folder…", systemImage: "folder") }.disabled(session.running)
                }
                if session.isCowork {
                    WebMenu(level: session.webLevel, levels: session.record.cowork?.template == "chat" ? [.off, .search] : WebLevel.current) { l in
                        session.record.cowork?.web = l == .full; session.record.cowork?.search = l == .search; session.save()
                    }
                } else if session.record.purpose == "code" {
                    let root = session.record.project
                    WebMenu(level: session.webLevel, levels: session.locked ? WebLevel.current : [.full]) { l in if session.locked { settings.setWebLevel(root, l) } }
                }
                Button { app.page = .customize } label: { Label("Connectors…", systemImage: "powerplug") }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink2)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Add files, images and skills (or drop files here)")
        .onAppear { skills = CoworkSkills.enabled() }
    }

    /// A conversation can get a folder at any point.
    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use folder"
        if panel.runModal() == .OK, let u = panel.url { app.moveCowork(session, to: u) }
    }

    private func useSkill(_ name: String) {
        let rest = draft.hasPrefix("/") ? (draft.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? "") : draft
        session.draft = "/\(name) " + rest
        focused = true
    }

    // MARK: Design inputs

    private func pick(images: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = images ? DesignInputs.imageTypes.compactMap { UTType(filenameExtension: $0) }
            : DesignInputs.documentTypes.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(addDesignFile)
    }

    private func addDesignFile(_ url: URL) {
        guard let folder = designFolder else { return }
        guard DesignInputs.isSupported(url) else {
            session.preparing = nil
            session.notice("\(url.lastPathComponent) isn't a supported file. Attach images, Word, PowerPoint, Excel, PDF or text files.")
            return
        }
        if let item = DesignInputs.importFile(url, into: folder, canSee: engine.supportsImages) {
            session.designInputs.append(item)
            session.filesVersion += 1
        } else {
            session.notice("Couldn't read \(url.lastPathComponent).")
        }
    }

    private func dropIntoDesign(_ providers: [NSItemProvider]) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { addDesignFile(url) }
                }
            } else {
                Attachments.load([p]) { paths in paths.forEach { addDesignFile(URL(fileURLWithPath: $0)) } }
            }
        }
    }

    private func captureSite() {
        guard let folder = designFolder, let url = SiteCapture.normalize(siteText) else { return }
        session.preparing = "Capturing \(url.host ?? url.absoluteString)…"
        let canSee = engine.supportsImages
        Task {
            let item = await SiteCapture.capture(url, into: folder.appendingPathComponent("inputs"), root: folder, canSee: canSee)
            session.preparing = nil
            if let item { session.designInputs.append(item) } else { session.notice("Couldn't load \(url.absoluteString). Check the address and your connection.") }
        }
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        attachFiles(panel.urls)
    }

    /// Images go with the next message as images; a file of the Code project as an @mention (Nova reads it there);
    /// any other document as its text.
    private func attachFiles(_ urls: [URL]) {
        var images = false
        for u in urls {
            if ChatAttachments.isImage(u) {
                if let p = NSImage(contentsOf: u).flatMap(Attachments.save) { session.attachments.append(p); images = true }
            } else if session.record.purpose == "code", session.workspace.isInside(u), !session.workspace.relative(u).contains(" ") {
                let mention = "@" + session.workspace.relative(u)
                draft += (draft.isEmpty || draft.hasSuffix(" ") ? "" : " ") + mention + " "
            } else {
                // A conversation without a folder of the user's keeps a copy, so Nova can work on it.
                if session.record.cowork?.flow == true, session.workspace.root.path.hasPrefix(CoworkStore.folder.path) {
                    try? FileManager.default.copyItem(at: u, to: session.workspace.root.appendingPathComponent(u.lastPathComponent))
                }
                let (_, text) = ChatAttachments.prepare([u])
                session.attachContext(text)
                session.notice("Attached \(u.lastPathComponent): it goes with your next message.")
            }
        }
        warnIfBlind(images: images)
        focused = true
    }

    /// Images need Vision input in Asteral; say so instead of failing quietly.
    private func warnIfBlind(images: Bool) {
        if images, engine.state == .ready, !engine.supportsImages {
            session.notice("Vision input is off in Asteral, so Nova can't see images. Turn it on in Asteral's Settings.")
        }
    }

    private func accept(_ s: String) {
        if s.hasPrefix("/") { draft = s + " "; return }
        var parts = draft.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        parts[parts.count - 1] = s
        draft = parts.joined(separator: " ") + " "
    }

    private var isBtw: Bool { draft == "/btw" || draft.hasPrefix("/btw ") }

    /// Puts the suggested next prompt into the empty box.
    private func takeSuggestion() -> Bool {
        guard draft.isEmpty, let s = session.suggestion else { return false }
        draft = s
        return true
    }

    private func send() {
        // A side question can be asked while the agent works.
        if isBtw && draft.count > 5 && engine.state == .ready { session.send(draft); draft = ""; return }
        // "/design …" opens its own board, whatever this chat is doing.
        if session.design == nil, draft.hasPrefix("/design ") {
            let task = String(draft.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !task.isEmpty, app.startDesign(task) { draft = "" }
            return
        }
        // While Nova works, a message waits above the box and goes when the turn ends.
        if session.running, draft == "/context" { session.send(draft); draft = ""; return }
        if session.running {
            guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !session.attachments.isEmpty else { return }
            session.enqueue(draft, images: session.attachments)
            draft = ""
            session.attachments = []
            return
        }
        // With the engine off, sending starts it; the message goes when the model is loaded.
        guard !session.running else { return }
        if let first = suggestions.first, mentionQuery != nil || (draft.hasPrefix("/") && !draft.contains(" ") && first.0 != draft) {
            accept(first.0)
            return
        }
        var text = draft
        var images = session.attachments
        if !session.designInputs.isEmpty {
            let items = session.designInputs
            text = DesignInputs.message(text, items: items, session: session, canSee: engine.supportsImages)
            images += items.flatMap(\.visionImages)
            session.designInputs = []
        }
        draft = ""
        session.attachments = []
        session.send(text, images: images)
    }
}


/// Thumbnails of design screenshots; click opens the full image.
struct ScreenshotStrip: View {
    let paths: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(paths, id: \.self) { path in
                    if let img = NSImage(contentsOfFile: path) {
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                            Image(nsImage: img).resizable().scaledToFit().frame(height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.hairline))
                        }
                        .buttonStyle(.plain).help(URL(fileURLWithPath: path).lastPathComponent)
                    }
                }
            }
        }
    }
}

// MARK: Rewind and attachments

/// Duo's chat, like Dots': your messages in the agent's colour and its replies in soft bubbles.
private struct ChatTintKey: EnvironmentKey { static let defaultValue: Color? = nil }
private struct ReplyBubblesKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var chatTint: Color? { get { self[ChatTintKey.self] } set { self[ChatTintKey.self] = newValue } }
    var replyBubbles: Bool { get { self[ReplyBubblesKey.self] } set { self[ReplyBubblesKey.self] = newValue } }
}

private struct UserBubble: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @Environment(\.chatTint) private var tint
    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 6) {
                if let images = item.images, !images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(images, id: \.self) { path in
                            if let img = NSImage(contentsOfFile: path) {
                                Image(nsImage: img).resizable().scaledToFill().frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                if let d = item.detail, !d.isEmpty {
                    Label(d, systemImage: "sparkle").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                }
                if !item.text.isEmpty {
                    Text(item.text).font(Typo.body).foregroundStyle(Palette.onPastel).textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint ?? Palette.lilac))
                }
                // Rewind sits under every message: one click restores code and conversation; the menu has the rest.
                if let cp = session.checkpoint(for: item.id), !session.running {
                    RewindButton(session: session, checkpoint: cp)
                }
            }

        }
    }
}

/// One click: code and conversation go back to before this message. The chevron offers code-only or
/// conversation-only.
struct RewindButton: View {
    @ObservedObject var session: AgentSession
    let checkpoint: Checkpoint
    @State private var hover = false

    var body: some View {
        let files = session.filesChanged(since: checkpoint)
        let commands = session.record.checkpoints.drop { $0 != checkpoint }.flatMap { $0.shell ?? [] }.count
        HStack(spacing: 0) {
            Button { restore(code: true, conversation: true) } label: {
                Label("Rewind", systemImage: "arrow.uturn.backward").font(Typo.caption.weight(.medium))
                    .padding(.leading, 8).padding(.trailing, 6).frame(height: 20)
            }
            .buttonStyle(.plain)
            .help("Restore code and conversation to before this message"
                  + (files.isEmpty && commands == 0 ? "." : " (\(files.count + commands) change\(files.count + commands == 1 ? "" : "s") undone).")
                  + " " + AgentSession.rewindLimits)
            Menu {
                Button("Restore code and conversation") { restore(code: true, conversation: true) }
                Button("Restore conversation only") { restore(code: false, conversation: true) }
                Button("Restore code only") { restore(code: true, conversation: false) }
                Divider()
                Text(AgentSession.rewindLimits)
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 20)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .foregroundStyle(hover ? Palette.ink : Palette.ink3)
        .background(Capsule().fill(hover ? Palette.surface : .clear))
        .overlay(Capsule().strokeBorder(hover ? Palette.hairline : .clear))
        .onHover { hover = $0 }
    }

    private func restore(code: Bool, conversation: Bool) {
        if let prompt = session.rewind(to: checkpoint, code: code, conversation: conversation) {
            session.draft = prompt.hasPrefix("/") ? "" : prompt
        }
    }
}

private struct AttachmentStrip: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        HStack(spacing: 8) {
            ForEach(session.designInputs) { item in
                HStack(spacing: 6) {
                    if item.isImage, let img = NSImage(contentsOfFile: session.design.map { $0.design.folder.appendingPathComponent(item.path).path } ?? "") {
                        Image(nsImage: img).resizable().scaledToFill().frame(width: 26, height: 26).clipShape(RoundedRectangle(cornerRadius: 5))
                    } else {
                        Image(systemName: item.symbol).foregroundStyle(Palette.ink2).frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Palette.selection))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.name).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(item.kind == "Website look" ? "Website look" : item.detail).font(.system(size: 10)).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                    Button { session.designInputs.removeAll { $0.id == item.id } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.ink3)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6).padding(.vertical, 4).frame(maxWidth: 220, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.canvas))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairline))
            }
            ForEach(session.attachments, id: \.self) { path in
                ZStack(alignment: .topTrailing) {
                    if let img = NSImage(contentsOfFile: path) {
                        Image(nsImage: img).resizable().scaledToFill().frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    Button { session.attachments.removeAll { $0 == path } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.ink2)
                    }
                    .buttonStyle(.plain).offset(x: 5, y: -5)
                }
            }
            Spacer()
        }
    }
}

/// Images attached to messages are stored, downscaled, in data/code/attachments.
enum Attachments {
    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("attachments", isDirectory: true)) }

    static func save(_ image: NSImage) -> String? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        // Vision encoders work best around 1.5 MP; larger images only cost tokens.
        let maxSide = 1568.0
        let w = Double(rep.pixelsWide), h = Double(rep.pixelsHigh)
        let scale = min(1, maxSide / max(w, h))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        rep.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = out.representation(using: .png, properties: [:]) else { return nil }
        let url = folder.appendingPathComponent(UUID().uuidString + ".png")
        do { try png.write(to: url); return url.path } catch { return nil }
    }

    static func load(_ providers: [NSItemProvider], completion: @escaping ([String]) -> Void) {
        for p in providers {
            if p.canLoadObject(ofClass: NSImage.self) {
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage else { return }
                    DispatchQueue.main.async { if let path = save(img) { completion([path]) } }
                }
            } else if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let img = NSImage(contentsOf: url) else { return }
                    DispatchQueue.main.async { if let path = save(img) { completion([path]) } }
                }
            }
        }
    }
}


/// The workspace lock switch in the session header.
struct LockButton: View {
    let project: String
    @EnvironmentObject var settings: CodeSettings
    @State private var explain = false

    var body: some View {
        let on = settings.isLocked(project)
        Button { explain = true } label: {
            Image(systemName: on ? "lock.fill" : "lock.open")
            .foregroundStyle(on ? Palette.onPastel : Palette.ink2)
            .frame(width: 28, height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Palette.lilac : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.hairline))
        }
        .buttonStyle(.plain).fixedSize()
        .help(on ? "Locked: files and commands stay in this folder" : "Lock the agent to this folder")
        .popover(isPresented: $explain, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(get: { settings.isLocked(project) }, set: { settings.setLocked(project, $0) })) {
                    Text("Lock the agent to this folder").font(Typo.label)
                }
                .toggleStyle(.switch)
                Text("""
                Always, locked or not: every command runs in the macOS sandbox (writes only inside the folder, no credentials, \
                internet only through the allowlist), the project is checkpointed before each task, and leaving the sandbox \
                asks you once each time.
                When locked, for every session in \((project as NSString).lastPathComponent), additionally:
                • Files outside the folder can't be read or listed either, in any mode.
                • Commands can read only the folder and system tools, and reach only localhost (no internet at all).
                • iOS builds and leaving the sandbox are off.
                The web, Nova's browser and your connectors keep working. What Nova sends there leaves this Mac; turn Web \
                off in the + menu to stop it all.
                Package installs that need the internet won't work; the agent will tell you what's needed instead.
                """)
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(width: 340)
        }
    }
}


// MARK: Turn timing

enum Elapsed {
    /// 8 s, 2m 05s, 1h 04m.
    static func text(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }
}

/// Under a finished prompt: how long the agent worked on it and when it finished.
private struct TurnFooter: View {
    let start: Date
    let end: Date
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle").font(.system(size: 10.5))
            Text("Worked for \(Elapsed.text(end.timeIntervalSince(start))) · finished \(end.formatted(date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated, time: .shortened))")
        }
        .font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
        .help("Started \(start.formatted(date: .abbreviated, time: .standard)), finished \(end.formatted(date: .abbreviated, time: .standard))")
        .padding(.top, -4)
    }
}

/// While the agent works: what it's doing and a running clock.
private struct WorkingRow: View {
    @ObservedObject var session: AgentSession
    let start: Date
    @EnvironmentObject var engine: EngineConnection
    @ObservedObject private var line = EngineLine.shared
    /// The chat whose answer comes first, until this one's own starts to arrive.
    private var waiting: String? {
        guard let last = session.record.items.last, last.kind == .assistant, last.text.isEmpty, last.thinking.isEmpty else { return nil }
        return line.ahead(of: session.id)
    }
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = ctx.date.timeIntervalSince(start)
                let estimate = session.estimate(elapsed: elapsed)
                Text("\(waiting.map { "Waiting for “\($0)”" } ?? novaStatus(session, engine: engine).replacingOccurrences(of: "…", with: "")) · \(Elapsed.text(elapsed)) · \(estimate.text)")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                    .help(estimate.help)
            }
            Spacer(minLength: 0)
        }
        .help("Started \(start.formatted(date: .omitted, time: .standard))")
    }
}

// MARK: /btw

/// A side question's answer, above the composer. It isn't part of the conversation.
private struct BtwCard: View {
    @ObservedObject var session: AgentSession
    let btw: AgentSession.SideQuestion
    @State private var showThinking = false
    @State private var followUp = ""
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Side chat").font(.system(size: 10.5, weight: .bold, design: .rounded)).foregroundStyle(Palette.onPastel)
                    .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(Palette.lilac))
                if btw.earlier.isEmpty { Text(btw.question).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(2) }
                Spacer(minLength: 6)
                if btw.running {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Elapsed.text(ctx.date.timeIntervalSince(btw.started))).font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                    }
                } else if let end = btw.ended {
                    Text(Elapsed.text(end.timeIntervalSince(btw.started))).font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                }
                Button { session.dismissBtw() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Dismiss (Esc)")
                    .keyboardShortcut(.cancelAction)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(btw.earlier.enumerated()), id: \.offset) { _, e in
                            Text(e.question).font(Typo.label).foregroundStyle(Palette.ink)
                            MarkdownView(text: e.answer).padding(.bottom, 6)
                        }
                        if !btw.earlier.isEmpty { Text(btw.question).font(Typo.label).foregroundStyle(Palette.ink) }
                        if let error = btw.error {
                            Text("Couldn't answer: \(error)").font(Typo.body).foregroundStyle(Palette.roseInk)
                        } else if btw.answer.isEmpty {
                            Button { showThinking.toggle() } label: {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text(btw.thinking.isEmpty ? "Asking on the side…" : "Thinking…").font(Typo.caption).foregroundStyle(Palette.ink2)
                                }
                            }
                            .buttonStyle(.plain)
                            if showThinking && !btw.thinking.isEmpty {
                                Text(btw.thinking).font(Typo.caption).foregroundStyle(Palette.ink3).textSelection(.enabled)
                            }
                        } else {
                            MarkdownView(text: btw.answer)
                        }
                        Color.clear.frame(height: 1).id("btw-end")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 280)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: btw.answer) { _, _ in proxy.scrollTo("btw-end", anchor: .bottom) }
            }
            TextField("Ask a follow-up", text: $followUp)
                .textFieldStyle(.plain).font(Typo.body)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
                .disabled(btw.running || engine.state != .ready)
                .onSubmit {
                    let t = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { return }
                    followUp = ""
                    session.askBtw(t)
                }
            Text(session.running ? "Nova keeps working on your task · not added to the conversation" : "Not added to the conversation")
                .font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.lilacStrong.opacity(0.45)))
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 8)
    }
}

/// Auto effort for this message: shows the level in use and lets the user pick one for the next turn only.
/// Header: Undo last turn (code and conversation) and Redo, until the next message is sent.
private struct UndoTurnButtons: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        HStack(spacing: 8) {
            if session.redo != nil {
                Button { session.redoRewind() } label: { Image(systemName: "arrow.uturn.forward") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2)
                    .help("Redo: bring back what the rewind undid (⇧⌥⌘Z, until you send the next message)")
            }
            if !session.record.checkpoints.isEmpty {
                Button { if let p = session.undoLastTurn() { session.draft = p.hasPrefix("/") ? "" : p } } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.plain).foregroundStyle(session.running ? Palette.ink3 : Palette.ink2)
                .disabled(session.running)
                .help("Undo last turn: code and conversation go back to before your last message (⌥⌘Z). " + AgentSession.rewindLimits)
            }
        }
    }
}


private struct CoworkPanelOpenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Whether a Cowork task's side panel, which shows Progress, is open next to the conversation.
    var coworkPanelOpen: Bool {
        get { self[CoworkPanelOpenKey.self] }
        set { self[CoworkPanelOpenKey.self] = newValue }
    }
}


/// The line under a code session's box: the folder it works in (click to switch), that it runs on this Mac, and the git branch.
struct SessionPlaceBar: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @State private var branch: String?
    @State private var switching = false
    @State private var copyProblem: String?

    private var root: URL { session.workspace.root }

    private func toggleCopy() {
        switching = true; copyProblem = nil
        Task {
            do { try await app.setOwnCopy(session, session.record.worktree == nil) } catch { copyProblem = error.localizedDescription }
            switching = false
        }
    }

    var body: some View {
        HStack(spacing: 16) {
            Menu {
                ForEach(settings.recentProjects.filter { $0 != session.record.project }.prefix(8), id: \.self) { p in
                    Button((p as NSString).lastPathComponent) { app.open(project: URL(fileURLWithPath: p)) }
                }
                if settings.recentProjects.contains(where: { $0 != session.record.project }) { Divider() }
                Button("Choose a folder…") { app.chooseProject() }
            } label: {
                Label((session.record.project as NSString).lastPathComponent, systemImage: "folder")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Palette.ink2)
            .help("Working folder: \(root.path)")
            Label("Local", systemImage: "laptopcomputer").help("Runs on this Mac with the model Asteral serves")
            if let branch { Label(branch, systemImage: "arrow.triangle.branch").help("Git branch") }
            if branch != nil, session.record.items.isEmpty || session.record.worktree != nil {
                Button(action: toggleCopy) {
                    Label(session.record.worktree == nil ? "Own copy" : "In its own copy", systemImage: switching ? "hourglass" : session.record.worktree == nil ? "square.on.square.dashed" : "square.on.square")
                }
                .buttonStyle(.plain).disabled(switching || !session.record.items.isEmpty)
                .foregroundStyle(session.record.worktree == nil ? Palette.ink3 : Palette.ink)
                .help(session.record.worktree == nil
                      ? "Work in a separate copy of the project (a git worktree on its own branch), so another session can't get in the way. It starts from the last commit."
                      : "This session works in \(root.path). Bring its commits into the project from Changes.")
            }
            if let copyProblem { Text(copyProblem).foregroundStyle(Palette.roseInk).lineLimit(1).help(copyProblem) }
            Spacer()
        }
        .labelStyle(PlaceLabelStyle())
        .font(Typo.caption).foregroundStyle(Palette.ink2)
        .padding(.horizontal, 6).padding(.top, 2)
        .task(id: root.path) { branch = await Self.branch(at: root) }
    }

    static func branch(at root: URL) async -> String? {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", root.path, "rev-parse", "--abbrev-ref", "HEAD"]
            let out = Pipe()
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return nil }
            let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (s?.isEmpty ?? true) || s == "HEAD" ? nil : s
        }.value
    }
}

private struct PlaceLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.font(.system(size: 11)); configuration.title }
    }
}
