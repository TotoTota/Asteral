import AppKit
import AsteralBrand
import SwiftUI

// Two chats at once: one beside the other in the main window, or in a window of its own. A chat is only ever in one
// place, so its message box and its questions to you are too.

extension CodeApp {
    /// The live session behind a sidebar item, read from disk when it isn't open yet.
    func session(for item: ShellItem) -> AgentSession? {
        guard item.kind != .design else { return nil }
        return session(id: item.ref)
    }
    func session(id: UUID) -> AgentSession? {
        if let s = liveSession(id: id) { return s }
        return SessionStore.read(id).map { liveSession($0) }
    }

    /// Takes a chat off the main window's own screen, so it can show elsewhere.
    private func leaveScreen(_ id: UUID) {
        if beside?.id == id { beside = nil }
        if coworkCurrent?.id == id { coworkCurrent = nil }
        if current?.id == id {
            if let next = sessions.first(where: { $0.id != id && !windowed.contains($0.id) }) { select(next.id) } else { newSession() }
        }
    }

    func openBeside(_ item: ShellItem) {
        guard let s = session(for: item) else { return }
        // The one on screen moves over, and the main side shows something else.
        leaveScreen(s.id)
        windowed.remove(s.id)
        closeWindow?(s.id)
        page = nil
        if mode == .design { switchMode(item.kind == .code ? .code : .cowork) }
        beside = s
    }

    func openInWindow(_ s: AgentSession) {
        leaveScreen(s.id)
        windowed.insert(s.id)
        showWindow?(s.id)
    }

    /// Trades places: the chat beside takes the main side.
    func swapBeside() {
        guard let b = beside else { return }
        let main = page == nil ? modeSession : nil
        beside = nil
        if let item = shell.items.first(where: { $0.ref == b.id }) { open(item) }
        if let main, main.design == nil, main.id != b.id { beside = main }
    }

    func rename(_ item: ShellItem, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if item.kind == .design {
            guard let i = designs.firstIndex(where: { $0.id == item.ref }) else { return }
            designs[i].title = t
            DesignStore.save(designs[i])
            if openDesign?.id == item.ref { openDesign?.title = t }
        } else if let s = liveSession(id: item.ref) {
            s.record.title = t; s.record.named = true
            SessionStore.save(s.record) // not `save()`: a new name doesn't move a chat to the top
        } else if var r = SessionStore.read(item.ref) {
            r.title = t; r.named = true
            SessionStore.save(r)
            if let i = sessions.firstIndex(where: { $0.id == r.id }) { sessions[i] = r }
        }
        shell.reload(self)
    }
}

/// The chat beside the main one.
struct BesideView: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp

    var body: some View {
        ConversationView(session: session, customHeader: AnyView(header)).id(session.id)
            .background(Palette.canvas)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(session.record.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                if session.record.purpose == "code" {
                    Text((session.record.project as NSString).lastPathComponent).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 6)
            if session.record.purpose == "code" { LockButton(project: session.record.project) }
            button("arrow.left.arrow.right", "Swap the two chats") { app.swapBeside() }
            button("macwindow.on.rectangle", "Move to its own window") { app.openInWindow(session) }
            button("xmark", "Close (the chat stays in the sidebar)") { app.beside = nil }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    private func button(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11.5, weight: .medium)).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(help).accessibilityLabel(help)
    }
}

/// A chat in a window of its own.
struct ChatWindow: View {
    let id: UUID?
    @EnvironmentObject var app: CodeApp
    @State private var session: AgentSession?

    var body: some View {
        Group {
            if let session { ChatWindowBody(session: session) } else {
                PaneEmpty(symbol: "bubble.left", title: "This chat is gone", text: "It was deleted. You can close this window.")
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .background(Palette.canvas)
        .tint(Palette.lilacStrong)
        .onAppear {
            guard let id, session == nil else { return }
            session = app.session(id: id)
            app.windowed.insert(id)
        }
        .onDisappear { if let id { app.windowed.remove(id) } }
    }
}

private struct ChatWindowBody: View {
    @ObservedObject var session: AgentSession
    var body: some View {
        ConversationView(session: session, customHeader: AnyView(
            HStack {
                Text(session.record.title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer()
                if session.record.purpose == "code" { LockButton(project: session.record.project) }
            }
            .padding(.leading, 84).padding(.trailing, 16).frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            .contentShape(Rectangle()).gesture(WindowDragGesture())
        ))
        .ignoresSafeArea()
        .navigationTitle(session.record.title)
    }
}

/// Which chats Recents lists.
enum RecentsFilter: String, CaseIterable, Identifiable {
    case all, active, cowork, code, design, archived
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All chats"
        case .active: return "Working or waiting for you"
        case .cowork: return "Cowork"
        case .code: return "Code"
        case .design: return "Designs"
        case .archived: return "Archived"
        }
    }

    @MainActor func shows(_ i: ShellItem, _ app: CodeApp) -> Bool {
        switch self {
        case .all: return i.project == nil
        case .active: return i.queued || i.unseen || (app.liveSession(id: i.ref).map { $0.running || $0.needsYou } ?? false)
        case .cowork: return i.kind == .cowork
        case .code: return i.kind == .code
        case .design: return i.kind == .design
        case .archived: return i.archived
        }
    }
}

extension AgentSession {
    /// It stopped for an answer from you.
    var needsYou: Bool { pendingPlan != nil || pendingPermission != nil || pendingPause != nil || pendingQuestion != nil }
}
