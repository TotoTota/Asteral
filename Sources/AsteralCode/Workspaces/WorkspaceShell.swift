import AsteralBrand
import SwiftUI

/// The workspaces under Code | Design in the sidebar. Picking one hands the rest of the sidebar and the main area
/// over to it; Code (in the switch, or the selected workspace again) brings the sessions back.
enum WorkspaceKind: String, CaseIterable, Identifiable {
    case cowork, duo, imagine
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cowork: return "Cowork"
        case .duo: return "Duo"
        case .imagine: return "Imagine"
        }
    }

    /// The sidebar title ("based on the workflow title").
    var heading: String { "Asteral " + title }

    var symbol: String {
        switch self {
        case .cowork: return "sparkles.rectangle.stack"
        case .duo: return "person.2"
        case .imagine: return "photo.badge.plus"
        }
    }

    var blurb: String {
        switch self {
        case .cowork: return "Work chats on your documents, decks, spreadsheets and connected tools"
        case .duo: return "Autonomous agents with a computer of their own and a to-do list"
        case .imagine: return "Generate images and GIFs, and edit them with a brush"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .cowork: return "k"
        case .duo: return "j"
        case .imagine: return "i"
        }
    }
}

enum CoworkPage: String { case connectors, artifacts }

extension CodeApp {
    /// Opens a workspace: Cowork is a mode, Duo and Imagine are pages; nil goes back to Code.
    func enter(_ kind: WorkspaceKind?) {
        switch kind {
        case .cowork?: switchMode(.cowork)
        case .duo?: page = .duo
        case .imagine?: imagine.reload(); page = .imagine
        case nil: switchMode(.code)
        }
    }
}

// MARK: Sidebar pieces

/// A section caption with an optional + on the right ("Sessions +", "Work +", "Agents +").
struct SidebarSectionHeader: View {
    let title: String
    var addHelp = ""
    var onAdd: (() -> Void)?

    var body: some View {
        HStack {
            Text(title).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink3)
            Spacer()
            if let onAdd {
                Button(action: onAdd) { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(addHelp)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 4)
    }
}

/// A list row in a workspace's sidebar: leading icon or avatar, title, a subtitle, and a short age on the right.
struct SidebarListRow<Leading: View>: View {
    let title: String
    var subtitle: String?
    var trailing: String?
    var selected: Bool
    var busy = false
    var dot = false
    let action: () -> Void
    @ViewBuilder var leading: Leading
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                leading
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(selected ? Typo.label : Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                    if let subtitle { Text(subtitle).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if busy { ProgressView().controlSize(.mini) }
                if dot { Circle().fill(Palette.lilacStrong).frame(width: 7, height: 7) }
                if let trailing { Text(trailing).font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Palette.selection : (hovered ? Palette.selection.opacity(0.45) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// A page row at the bottom of a workspace's sidebar (Connectors, Artifacts, To do, Images).
struct SidebarPageRow: View {
    let symbol: String
    let title: String
    var count: Int?
    var selected: Bool
    var help = ""
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(selected ? Palette.ink : Palette.ink2).frame(width: 18)
                Text(title).font(selected ? Typo.label : Typo.body).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                if let count, count > 0 { Text("\(count)").font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Palette.selection : (hovered ? Palette.selection.opacity(0.45) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}

/// Nova and the engine's state at the foot of every sidebar.
struct NovaFooter: View {
    var session: AgentSession?
    /// Replaces the session's status (Imagine: "Drawing…").
    var status: String?
    var mood: NovaMood?
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    @Environment(\.novaFooterHidden) private var hidden

    var body: some View {
        if !hidden { footer }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if settings.showNova {
                PetView(mood: mood ?? novaMood(session, engine: engine), effort: session?.displayEffort ?? .medium, size: 34,
                        waiting: session?.pendingPermission != nil || session?.pendingPause != nil)
            }
            VStack(alignment: .leading, spacing: 1) {
                PetName().font(Typo.label).foregroundStyle(Palette.ink)
                Text(engine.state == .ready ? (status ?? novaStatus(session, engine: engine)) : novaStatus(nil, engine: engine))
                    .font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 0)
            if engine.state == .offline && !engine.launching {
                Button(engine.external ? "Retry" : "Start") { engine.startAsteral() }.buttonStyle(PrimaryButtonStyle(height: 24))
                    .help("Start the engine in Asteral")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }
}

/// "3m", "16m", "2h", "3d": how long ago, for the right edge of sidebar rows.
func shortAge(_ date: Date, now: Date = Date()) -> String {
    let s = max(0, now.timeIntervalSince(date))
    if s < 60 { return "now" }
    if s < 3600 { return "\(Int(s / 60))m" }
    if s < 86_400 { return "\(Int(s / 3600))h" }
    if s < 7 * 86_400 { return "\(Int(s / 86_400))d" }
    return "\(Int(s / (7 * 86_400)))w"
}

/// A chat header shared by the workspaces: a leading mark, the title, a live status from the companion, and
/// icon buttons on the right.
struct WorkspaceChatHeader<Leading: View, Trailing: View>: View {
    let title: String
    var status: String?
    var working = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                if let status {
                    Text(status).font(Typo.caption).foregroundStyle(working ? Palette.ink2 : Palette.ink3).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }
}

/// A round icon button for chat headers; lilac while its panel is open.
struct HeaderIconButton: View {
    let symbol: String
    var active = false
    var help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13))
                .foregroundStyle(active ? Palette.onPastel : Palette.ink2)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? Palette.lilac : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A labelled field block for the workspace sheets (rounded, on the surface colour).
struct SheetField<Content: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.label).foregroundStyle(Palette.ink)
            content
            if let hint { Text(hint).font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A rounded text box used in the sheets (single line).
struct RoundedField: View {
    let placeholder: String
    @Binding var text: String
    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink)
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A rounded multi-line text box with a placeholder.
struct RoundedEditor: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 90
    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(Typo.body).foregroundStyle(Palette.ink)
                .scrollContentBackground(.hidden)
                .padding(6)
            if text.isEmpty {
                Text(placeholder).font(Typo.body).foregroundStyle(Palette.ink3)
                    .padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
            }
        }
        .frame(minHeight: minHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A sheet frame shared by the workspaces: a scrolling body and Cancel / confirm pinned below it.
struct WorkspaceSheet<Content: View>: View {
    let title: String
    var subtitle: String?
    let confirm: String
    var canConfirm = true
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(Typo.title).foregroundStyle(Palette.ink)
                        if let subtitle { Text(subtitle).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
                    }
                    content
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Keep the scroll bar clear of the sheet's rounded top corner and the footer line.
            .contentMargins(.top, 18, for: .scrollIndicators)
            .contentMargins(.bottom, 8, for: .scrollIndicators)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(SecondaryButtonStyle(height: 30)).keyboardShortcut(.cancelAction)
                Button(confirm, action: onConfirm).buttonStyle(PrimaryButtonStyle(height: 30)).disabled(!canConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
        .background(Palette.canvas)
    }
}
