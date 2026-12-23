import AsteralBrand
import SwiftUI

// The composer's extras, as in Claude Code: the context meter under the box, messages queued while Nova works,
// the /rewind list, and ask_user question cards. Logic in Agent/SessionExtras.swift.

// MARK: Context meter

/// A small ring and "34% context" in the composer's bottom row; the popover splits the context by part.
struct ContextChip: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var engine: EngineConnection
    @State private var open = false
    @State private var data: ContextBreakdown?

    var body: some View {
        let share = session.contextShare
        Button {
            data = session.contextBreakdown()
            open.toggle()
        } label: {
            HStack(spacing: 5) {
                ContextRing(share: share).frame(width: 13, height: 13)
                Text(engine.context > 0 ? "\(Int((share * 100).rounded()))% context" : "Context")
                    .font(Typo.caption).foregroundStyle(share > 0.8 ? Palette.roseInk : Palette.ink3).monospacedDigit()
            }
            .padding(.horizontal, 6).frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Context: \(session.record.promptTokens.formatted()) of \(engine.context.formatted()) tokens. Click for what fills it.")
        .popover(isPresented: $open, arrowEdge: .top) {
            if let data { ContextPopover(session: session, data: data, close: { open = false }) }
        }
    }
}

struct ContextRing: View {
    let share: Double
    var body: some View {
        ZStack {
            Circle().stroke(Palette.sidebar, lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.03, share))
                .stroke(share > 0.8 ? Palette.roseInk : Palette.ink2, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

struct ContextPopover: View {
    @ObservedObject var session: AgentSession
    let data: ContextBreakdown
    var close: () -> Void = {}

    static let colors: [Color] = [Palette.ink3, Palette.butter, Palette.aqua, Palette.lilacStrong, Palette.lilac, Palette.rose]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Context").font(Typo.label).foregroundStyle(Palette.ink)
                Text(data.window > 0
                     ? "\(data.used.formatted()) of \(data.window.formatted()) tokens (\(Int((data.share * 100).rounded()))%)\(data.measured ? "" : ", estimated")"
                     : "About \(data.used.formatted()) tokens")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
            }
            // One bar, each part in its colour, the rest free.
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(Array(data.parts.enumerated()), id: \.element.id) { i, p in
                        if p.tokens > 0 {
                            Rectangle().fill(Self.colors[i % Self.colors.count])
                                .frame(width: max(2, geo.size.width * CGFloat(p.tokens) / CGFloat(max(data.window, data.used, 1))))
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 8)
            .background(Palette.sidebar)
            .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(data.parts.enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 8) {
                        Circle().fill(Self.colors[i % Self.colors.count]).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.name).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                            Text(p.detail).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Text(p.tokens.formatted()).font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                    }
                }
                if data.window > 0 {
                    HStack(spacing: 8) {
                        Circle().strokeBorder(Palette.hairline).frame(width: 7, height: 7)
                        Text("Free").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        Text(data.free.formatted()).font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("Memory loaded").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                if session.record.memoryFiles.isEmpty {
                    Text("No ASTERAL.md yet. Type /init to write one, or # and a note to start it.")
                        .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(session.record.memoryFiles, id: \.self) { path in
                        Button { NotificationCenter.default.post(name: .asteralOpenFile, object: path); close() } label: {
                            Label(path.hasPrefix(CodePaths.data.path) ? "Your ASTERAL.md (all projects)" : session.relative(path), systemImage: "doc.text")
                                .font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Compact") { close(); session.send("/compact") }
                    .buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running || session.record.messages.count <= 2)
                    .help("Summarize the conversation to free space")
                if !session.record.checkpoints.isEmpty {
                    Button("Rewind…") { close(); session.showRewind = true }
                        .buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
                        .help("Go back to an earlier message, or summarize from there")
                }
                Spacer()
            }
        }
        .padding(14).frame(width: 300)
    }
}

// MARK: Queue

/// Messages typed while Nova works, above the box; each goes when the turn before it ends.
struct QueuedStrip: View {
    @ObservedObject var session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(session.queued.enumerated()), id: \.element.id) { i, q in
                HStack(spacing: 8) {
                    Image(systemName: "clock").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3)
                    Text(i == 0 ? "Queued" : "Then").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                    Text(q.text.isEmpty ? "\(q.images.count) image\(q.images.count == 1 ? "" : "s")" : q.text)
                        .font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                    if !q.images.isEmpty && !q.text.isEmpty {
                        Image(systemName: "photo").font(.system(size: 10)).foregroundStyle(Palette.ink3)
                    }
                    Spacer(minLength: 6)
                    Button {
                        session.unqueue(q.id)
                        session.draft = session.draft.isEmpty ? q.text : q.text + "\n\n" + session.draft
                        session.attachments += q.images
                    } label: { Image(systemName: "pencil").font(.system(size: 10.5, weight: .medium)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Edit: back into the box")
                    Button { session.unqueue(q.id) } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Remove from the queue")
                }
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            }
            Text("Sent when Nova finishes \(session.queued.count == 1 ? "this turn" : "each turn") · Stop puts \(session.queued.count == 1 ? "it" : "them") back in the box")
                .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).padding(.leading, 2)
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 8)
    }
}

// MARK: Rewind

/// /rewind (or Esc Esc in an empty box): the session's earlier messages, newest first; pick one, then what to restore.
struct RewindPicker: View {
    @ObservedObject var session: AgentSession
    /// Opens on this message's options (snapshots).
    var startPicked: Checkpoint? = nil
    @State private var picked: Checkpoint?
    @State private var hover: UUID?
    @State private var highlight = 0
    @FocusState private var focused: Bool

    private var points: [Checkpoint] { session.record.checkpoints.reversed() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if picked != nil {
                    Button { picked = nil } label: { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Back to the list")
                }
                Text("Rewind").font(Typo.label).foregroundStyle(Palette.ink)
                Text(picked == nil ? "Go back to before one of your messages" : "What should go back?")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer(minLength: 6)
                Button { session.showRewind = false } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Close (Esc)")
                    .keyboardShortcut(.cancelAction)
            }
            if let cp = picked { options(cp) } else { list }
            if session.running {
                Text("Nova is working. Stop it first to rewind.").font(.system(size: 10.5)).foregroundStyle(Palette.roseInk)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 8)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.return) { choose(); return .handled }
        .onAppear { focused = true; highlight = 0; if let startPicked { picked = startPicked } }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(points.enumerated()), id: \.element.id) { i, cp in
                    let files = session.filesChanged(since: cp).count
                    let commands = session.record.checkpoints.drop { $0 != cp }.flatMap { $0.shell ?? [] }.count
                    Button { picked = cp; highlight = 0 } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.uturn.backward").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3).frame(width: 14)
                            Text(cp.prompt.isEmpty ? "(image)" : cp.prompt.replacingOccurrences(of: "\n", with: " "))
                                .font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 8)
                            if files + commands > 0 {
                                Text("\(files + commands) change\(files + commands == 1 ? "" : "s") after").font(Typo.caption).foregroundStyle(Palette.ink3)
                            }
                            Text(cp.date.formatted(date: Calendar.current.isDateInToday(cp.date) ? .omitted : .abbreviated, time: .shortened))
                                .font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                        }
                        .padding(.horizontal, 8).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(hover == cp.id || highlight == i ? Palette.selection : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hover = $0 ? cp.id : (hover == cp.id ? nil : hover) }
                }
            }
        }
        .frame(maxHeight: 220)
        .fixedSize(horizontal: false, vertical: true)
    }

    private struct Option: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let symbol: String
        let enabled: Bool
    }

    private func optionList(_ cp: Checkpoint) -> [Option] {
        let files = session.filesChanged(since: cp).count
        let commands = session.record.checkpoints.drop { $0 != cp }.flatMap { $0.shell ?? [] }.count
        let changes = files + commands
        let later = session.record.messages.count - min(cp.messageCount, session.record.messages.count)
        let idle = !session.running
        return [
            Option(id: 0, title: "Restore code and conversation", detail: changes > 0 ? "Undo \(changes) change\(changes == 1 ? "" : "s") and go back to before this message" : "Go back to before this message",
                   symbol: "arrow.uturn.backward.circle", enabled: idle),
            Option(id: 1, title: "Restore conversation", detail: "The chat goes back; files stay as they are now", symbol: "text.bubble", enabled: idle),
            Option(id: 2, title: "Restore code", detail: changes > 0 ? "Files go back; the chat stays" : "No file changes since this message",
                   symbol: "doc.badge.arrow.up", enabled: idle && changes > 0),
            Option(id: 3, title: "Summarize from here", detail: later > 1 ? "This message and what follows become one summary, to free context" : "Nothing to summarize yet",
                   symbol: "text.append", enabled: idle && later > 1),
            Option(id: 4, title: "Never mind", detail: "Keep everything as it is", symbol: "xmark.circle", enabled: true),
        ]
    }

    @ViewBuilder private func options(_ cp: Checkpoint) -> some View {
        Text(cp.prompt.isEmpty ? "(image)" : cp.prompt).font(Typo.body).foregroundStyle(Palette.ink2).lineLimit(2)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
        VStack(spacing: 2) {
            ForEach(optionList(cp)) { o in
                Button { run(o.id, cp) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: o.symbol).font(.system(size: 12)).foregroundStyle(o.enabled ? Palette.ink2 : Palette.ink3).frame(width: 16)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(o.title).font(Typo.label).foregroundStyle(o.enabled ? Palette.ink : Palette.ink3)
                            Text(o.detail).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(highlight == o.id && o.enabled ? Palette.selection : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!o.enabled)
                .onHover { if $0 { highlight = o.id } }
            }
        }
        Text(AgentSession.rewindLimits).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
    }

    private func move(_ d: Int) {
        let count = picked.map { optionList($0).count } ?? points.count
        guard count > 0 else { return }
        highlight = (highlight + d + count) % count
    }

    private func choose() {
        if let cp = picked {
            let o = optionList(cp)
            if o.indices.contains(highlight), o[highlight].enabled { run(highlight, cp) }
        } else if points.indices.contains(highlight) {
            picked = points[highlight]
            highlight = 0
        }
    }

    private func run(_ option: Int, _ cp: Checkpoint) {
        session.showRewind = false
        switch option {
        case 0, 1, 2:
            if let prompt = session.rewind(to: cp, code: option != 1, conversation: option != 2) {
                session.draft = prompt.hasPrefix("/") ? "" : prompt
            }
        case 3: session.summarize(from: cp)
        default: break
        }
    }
}

// MARK: ask_user

/// Nova's question with its choices; the answer goes back to Nova as the tool's result.
struct AskUserCard: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @State private var custom = ""
    @State private var hover: Int?

    private var options: [String] { item.text.split(separator: "\n").map(String.init) }
    private var live: Bool { item.status == .awaitingPermission && session.pendingQuestion?.itemID == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "questionmark.bubble").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.onPastel)
                    .frame(width: 22, height: 22).background(Circle().fill(Palette.lilac))
                Text(live ? "Nova asks" : "Nova asked").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                Spacer(minLength: 0)
                if !live, item.status == .denied { Text("Skipped").font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            Text(item.detail ?? "").font(Typo.body.weight(.medium)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            if live {
                VStack(spacing: 4) {
                    ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                        Button { session.answerQuestion(o) } label: {
                            HStack(spacing: 10) {
                                Text("\(i + 1)").font(.system(size: 10.5, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink2)
                                    .frame(width: 20, height: 20).background(RoundedRectangle(cornerRadius: 5).fill(Palette.sidebar))
                                Text(o).font(Typo.body).foregroundStyle(Palette.ink).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hover == i ? Palette.selection : Palette.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hover = $0 ? i : (hover == i ? nil : hover) }
                    }
                }
                HStack(spacing: 8) {
                    TextField("Or type your own answer…", text: $custom)
                        .textFieldStyle(.plain).font(Typo.body)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                        .onSubmit { if !custom.trimmingCharacters(in: .whitespaces).isEmpty { session.answerQuestion(custom) } }
                    Button("Answer") { session.answerQuestion(custom) }
                        .buttonStyle(PrimaryButtonStyle(height: 28)).disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Skip") { session.answerQuestion(nil) }.buttonStyle(PlainLinkStyle())
                        .help("Nova goes on with its best guess")
                }
            } else if item.status == .done, let answer = item.output, !answer.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).padding(.top, 2)
                    Text(answer).font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(live ? Palette.lilacStrong.opacity(0.6) : Palette.hairline))
        .frame(maxWidth: 620, alignment: .leading)
    }
}

// MARK: Diff comments

/// Under a hunk in the Changes view: its line comments, and the box for a new one.
struct HunkComments: View {
    let comments: [AgentSession.ReviewComment]
    @Binding var editing: DiffLine?
    let add: (DiffLine, String) -> Void
    let remove: (UUID) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(comments) { c in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "text.bubble").font(.system(size: 10.5)).foregroundStyle(Palette.ink2).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.line.map { "Line \($0)" } ?? "Comment").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3)
                        Text(c.text).font(Typo.caption).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button { remove(c.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Delete this comment")
                }
            }
            if let line = editing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Comment on line \(line.newLine ?? line.oldLine ?? 0)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3)
                    TextField("What should Nova change here?", text: $text, axis: .vertical)
                        .textFieldStyle(.plain).font(Typo.caption).lineLimit(1...5)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Palette.lilacStrong : Palette.hairline))
                        .focused($focused)
                        .onSubmit(save)
                    HStack {
                        Spacer()
                        Button("Cancel") { editing = nil; text = "" }.buttonStyle(SecondaryButtonStyle(height: 22)).keyboardShortcut(.cancelAction)
                        Button("Add comment", action: save).buttonStyle(PrimaryButtonStyle(height: 22))
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, comments.isEmpty && editing == nil ? 0 : 8)
    }

    private func save() {
        guard let line = editing, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        add(line, text.trimmingCharacters(in: .whitespacesAndNewlines))
        text = ""
        editing = nil
    }
}

/// Above the Changes list once there are comments: send them all to Nova in one message.
struct ReviewCommentsBar: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        let n = session.reviewComments.count
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").font(.system(size: 11)).foregroundStyle(Palette.onPastel)
            Text("\(n) comment\(n == 1 ? "" : "s")").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
            Spacer()
            Button("Clear") { session.reviewComments.removeAll() }.buttonStyle(PlainLinkStyle())
            Button(session.running ? "Queue for Nova" : "Send \(n == 1 ? "comment" : "\(n) comments") to Nova") { session.sendReviewComments() }
                .buttonStyle(PrimaryButtonStyle(height: 24))
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .help(session.running ? "Sent when Nova finishes its turn (⇧⌘⏎)" : "One message with every comment (⇧⌘⏎)")
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Palette.lilac.opacity(0.45))
    }
}
