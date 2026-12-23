import AsteralBrand
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case overview, chat, launch, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Overview"
        case .chat: return "Chat"
        case .launch: return "Launch"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .chat: return "bubble.left.and.bubble.right"
        case .launch: return "paperplane"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    @State private var page: Page

    init(page: Page = .overview) { _page = State(initialValue: page) }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(page: $page)
                .frame(width: 212)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            VStack(spacing: 0) {
                PageHeader(title: page.title)
                Group {
                    switch page {
                    case .overview: OverviewPage()
                    case .chat: ChatPage()
                    case .launch: LaunchPage()
                    case .settings: SettingsPage()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Palette.canvas)
        }
        // The window has no title bar: the sidebar runs full height under the traffic lights.
        .ignoresSafeArea()
        .navigationTitle(page.title)
        .tint(Palette.lilacStrong)
        .frame(minWidth: 940, minHeight: 620)
    }
}

/// Title row of the content column: page title on the left, effort and engine control on the right.
/// It replaces the system toolbar (whose glass capsules would box our controls) and drags the window.
private struct PageHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(Typo.title).foregroundStyle(Palette.ink)
            Spacer(minLength: 16)
            EngineControls()
        }
        .padding(.horizontal, 24)
        .frame(height: PageHeader.height)
        .background(Palette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    static let height: CGFloat = 52
}

/// Brand sidebar: warm neutral column, lilac-tinted selection, Nova in the footer.
private struct Sidebar: View {
    @Binding var page: Page
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    @State private var hovered: Page?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Traffic lights sit in this strip.
            Color.clear.frame(height: PageHeader.height - 8)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            Text("Asteral")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 12)
            ForEach(Page.allCases) { p in
                Button { page = p } label: {
                    HStack(spacing: 10) {
                        Image(systemName: p.symbol).font(.system(size: 13, weight: .medium)).frame(width: 18)
                            .foregroundStyle(page == p ? Palette.ink : Palette.ink2)
                        Text(p.title).font(page == p ? Typo.label : Typo.body)
                            .foregroundStyle(Palette.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(page == p ? Palette.selection : (hovered == p ? Palette.selection.opacity(0.45) : .clear)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? p : (hovered == p ? nil : hovered) }
                .keyboardShortcut(KeyEquivalent(Character("\(Page.allCases.firstIndex(of: p)! + 1)")), modifiers: .command)
            }
            Spacer()
            footer
        }
        .padding(.horizontal, 10)
        .background(Palette.sidebar)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if settings.showNova {
                Nova(mood: app.novaMood, effort: app.displayEffort, size: 34)
            } else {
                Circle().fill(dotColor).frame(width: 8, height: 8).padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(settings.showNova ? "Nova" : "Engine").font(Typo.label).foregroundStyle(Palette.ink)
                Text(app.statusLine).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.horizontal, -10) }
    }

    private var dotColor: Color {
        switch app.novaMood {
        case .ready, .thinking, .answering, .tidying: return Palette.aqua
        case .error: return Palette.rose
        case .napping: return Palette.ink3
        default: return Palette.butter
        }
    }
}

/// Effort and engine control, in the header of every page. Both controls share one height.
struct EngineControls: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    static let height: CGFloat = 28

    var body: some View {
        HStack(spacing: 10) {
            EffortControl(effort: $settings.effort, showsDescription: false, height: Self.height, allowsAuto: Catalog.model.supportsAuto)
                .frame(width: 228)
                .help("Reasoning effort")
            engineButton
        }
    }

    @ViewBuilder private var engineButton: some View {
        switch (app.phase, app.activity) {
        case (_, .transfer):
            Button(app.isDownloading ? "Pause download" : "Stop") { app.cancelPreparation() }.buttonStyle(SecondaryButtonStyle(height: Self.height))
        case (.ready, _), (.starting, _):
            Button("Stop engine") { app.rest() }.buttonStyle(SecondaryButtonStyle(height: Self.height))
        default:
            Button(app.modelOnDisk ? "Start engine" : "Download and start") { app.ignite() }
                .buttonStyle(PrimaryButtonStyle(height: Self.height))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(app.activity != .idle)
        }
    }
}

struct MenuBarPanel: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Nova(mood: app.novaMood, effort: app.displayEffort, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Asteral").font(Typo.title).foregroundStyle(Palette.ink)
                    Text(app.statusLine).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                }
                Spacer()
            }
            EffortControl(effort: $settings.effort, showsDescription: false, allowsAuto: Catalog.model.supportsAuto)
            if app.isReady {
                HStack {
                    Text("\(settings.gatewayBase)/v1").font(Typo.mono).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer()
                    Button("Copy") { Harnesses.copy(settings.gatewayBase + "/v1") }.buttonStyle(SecondaryButtonStyle())
                }
            }
            HStack {
                if app.engineRunning {
                    Button("Stop engine") { app.rest() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Start engine") { app.ignite() }.buttonStyle(PrimaryButtonStyle())
                }
                Spacer()
                Button("Open Asteral") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(PlainLinkStyle())
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(PlainLinkStyle())
            }
        }
        .padding(16)
        .frame(width: 300)
        .background(Palette.canvas)
    }
}
