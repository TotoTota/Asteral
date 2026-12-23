import AsteralBrand
import SwiftUI

enum SidePaneTab: String, CaseIterable, Identifiable, Codable {
    case files, search, changes, problems, terminal, preview, simulator, plan, tasks
    /// The panes, in the View menu's order (Search and Problems are parts of Files).
    static let panes: [SidePaneTab] = [.changes, .files, .terminal, .preview, .plan, .tasks, .simulator]
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .files: return "doc.text"
        case .search: return "magnifyingglass"
        case .changes: return "plusminus"
        case .problems: return "exclamationmark.triangle"
        case .preview: return "globe"
        case .simulator: return "iphone"
        case .terminal: return "terminal"
        case .plan: return "checklist"
        case .tasks: return "square.stack.3d.up"
        }
    }
}

struct CodeRootView: View {
    @EnvironmentObject var app: CodeApp

    var body: some View {
        ShellView()
            .onAppear { app.startScheduler() }
    }
}

/// How wide a panel beside a chat may be: whatever was wanted or remembered, it never runs past the window.
enum PanelFit {
    /// The dragged line between them, at its widest.
    static let line: CGFloat = 2
    static func fits(total: CGFloat, chat: CGFloat, minimum: CGFloat) -> Bool { total >= chat + line + minimum }
    static func most(total: CGFloat, chat: CGFloat, minimum: CGFloat) -> CGFloat { max(minimum, total - chat - line) }
    static func width(_ wanted: CGFloat, total: CGFloat, chat: CGFloat, minimum: CGFloat) -> CGFloat {
        min(most(total: total, chat: chat, minimum: minimum), max(minimum, wanted))
    }
}

/// Code mode's screen: the session (or the welcome), with the side pane on the right.
struct CodeArea: View {
    @EnvironmentObject var app: CodeApp
    /// The width you dragged the side pane to (nil: its automatic width).
    @State private var stored = PaneWidths.load().code

    static let chatMinimum: CGFloat = 460

    /// The side pane's width: about 45% of the main area, 380–760, never leaving the chat under 460.
    static func paneWidth(total: CGFloat, columns: Int = 1) -> CGFloat {
        max(380, min(columns > 1 ? 1200 : 760, min(total * (columns > 1 ? 0.6 : 0.45), total - 460)))
    }

    var body: some View {
        GeometryReader { geo in
            let maxW = PanelFit.most(total: geo.size.width, chat: Self.chatMinimum, minimum: 320)
            let w = PanelFit.width(stored ?? Self.paneWidth(total: geo.size.width, columns: app.panes.columns.count), total: geo.size.width, chat: Self.chatMinimum, minimum: 320)
            HStack(spacing: 0) {
                codeMain(paneWidth: w, divider: ResizeDivider(
                    width: Binding(get: { w }, set: { stored = $0 }), range: 320...maxW,
                    onReset: { stored = nil; var p = PaneWidths.load(); p.code = nil; p.save() },
                    onEnd: { var p = PaneWidths.load(); p.code = stored; p.save() }), roomy: PanelFit.fits(total: geo.size.width, chat: Self.chatMinimum, minimum: 320))
            }
        }
    }

    @ViewBuilder private func codeMain(paneWidth: CGFloat, divider: ResizeDivider, roomy: Bool) -> some View {
        Group {
            if let session = app.current {
                ConversationView(session: session).id(session.id)
            } else {
                WelcomeView()
            }
        }
        .frame(minWidth: Self.chatMinimum, maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .clipped() // nothing in the chat may draw under the side pane
        // With another chat beside this one, the panes wait until there is room for them.
        if !app.panes.isEmpty, app.project != nil, roomy {
            divider
            PaneArea()
                .frame(width: paneWidth)
                .background(Palette.surface)
                .clipped()
        }
    }
}

/// Maps what the agent is doing onto Nova (the same companion as Asteral).
@MainActor
func novaMood(_ session: AgentSession?, engine: EngineConnection) -> NovaMood {
    guard engine.state == .ready else { return engine.state == .starting || engine.launching ? .waking : .napping }
    switch session?.activity ?? .idle {
    case .idle: return .ready
    case .thinking: return .thinking
    case .answering: return .answering(session?.decodeRate ?? 40)
    case .tool, .verifying: return .fetching(nil)
    case .compacting: return .tidying
    case .waiting: return .ready
    case .failed: return .error
    }
}

@MainActor
func novaStatus(_ session: AgentSession?, engine: EngineConnection) -> String {
    switch engine.state {
    case .offline: return engine.launching ? "Starting Asteral…" : "Engine is off"
    case .starting: return "Waking up…"
    case .ready: break
    }
    switch session?.activity ?? .idle {
    case .idle: return "Ready"
    case .thinking: return "Thinking…"
    case .answering: return "Writing…"
    case .tool(let name): return ToolVerbs.verb(name)
    case .verifying: return "Checking the project…"
    case .compacting: return "Tidying the context…"
    case .waiting: return "Waiting for you"
    case .failed: return "Something went wrong"
    }
}

private enum ToolVerbs {
    static func verb(_ name: String) -> String {
        switch name {
        case "read_file": return "Reading…"
        case "edit_file", "write_file": return "Editing…"
        case "grep", "glob", "list_dir": return "Searching…"
        case "bash": return "Running a command…"
        case "todo_write": return "Planning…"
        default: return "Working…"
        }
    }
}

private struct WelcomeView: View {
    @EnvironmentObject var app: CodeApp
    var body: some View {
        VStack(spacing: 14) {
            PetView(mood: .ready, size: 110)
            Text("Open a project to start").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("Asteral Code works inside a folder: it reads, edits and runs your code there, and shows every change for review.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Open folder…") { app.chooseProject() }.buttonStyle(PrimaryButtonStyle(height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gesture(WindowDragGesture())
    }
}
