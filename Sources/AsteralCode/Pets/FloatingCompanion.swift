import AppKit
import AsteralBrand
import SwiftUI

/// What the floating companion shows: one state for all open sessions, the most urgent first.
@MainActor
final class CompanionModel: ObservableObject {
    @Published var mood: NovaMood = .napping
    @Published var waiting = false
    @Published var line = ""
    @Published var detail: String?
    /// Something needs you or just finished: the bubble stands out until you look.
    @Published var attention = false
    weak var target: AgentSession?
}

/// A pet that floats above every app, on every Space and over full-screen apps, so you can see what the agent is
/// doing while you're elsewhere: thinking, working, needs you, done, error, engine off. Drag it anywhere, resize it,
/// click it to jump to the session, right-click for size and hide. Settings → General → Companion.
@MainActor
final class FloatingCompanion {
    static let shared = FloatingCompanion()

    private var panel: NSPanel?
    private var hosting: NSHostingView<AnyView>?
    let model = CompanionModel()
    private weak var app: CodeApp?
    private var timer: Timer?
    private var wasRunning: [UUID: Bool] = [:]
    private var finished: (title: String, session: AgentSession?, at: Date)?
    private var lastSize: CGSize = .zero

    private static var positionFile: URL { PetStore.folder.appendingPathComponent("floating.json") }

    func attach(_ app: CodeApp) {
        guard self.app == nil else { return }
        self.app = app
        // Start once the app has finished launching.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            self?.tick()
        }
    }

    // MARK: State

    private func tick() {
        guard let app else { return }
        let settings = app.settings
        let sessions = app.liveSessions
        let engine = app.engine
        // A session that stopped running since the last look has finished a task.
        for s in sessions {
            let was = wasRunning[s.id] ?? false
            if was, !s.running {
                let failed: Bool = { if case .failed = s.activity { return true }; return false }()
                if !failed { finished = (s.record.title, s, Date()) }
            }
            wasRunning[s.id] = s.running
        }
        // Back in the app: "Done" has been seen (it stays 8 s if it finished while you were here).
        if let f = finished, NSApp.isActive, Date().timeIntervalSince(f.at) > 8 { finished = nil }

        let needs = sessions.filter { $0.pendingPermission != nil || $0.pendingPause != nil || $0.pendingPlan != nil }
        let failed = sessions.filter { if case .failed = $0.activity { return true }; return false }
        let running = sessions.filter(\.running)
        let m = model
        m.waiting = false
        m.attention = false
        if let s = needs.first {
            m.mood = .ready; m.waiting = true; m.attention = true
            m.line = needs.count > 1 ? "\(needs.count) sessions need you" : (s.pendingPause?.title ?? (s.pendingPlan != nil ? "Plan ready for you" : "Needs your OK"))
            m.detail = s.record.title; m.target = s
        } else if let s = running.first(where: { if case .thinking = $0.activity { return false }; return true }) ?? running.first {
            m.mood = novaMood(s, engine: engine)
            m.line = novaStatus(s, engine: engine) + (running.count > 1 ? " · \(running.count) sessions" : "")
            m.detail = s.record.title; m.target = s
        } else if let s = failed.first {
            m.mood = .error; m.line = "Something went wrong"; m.detail = s.record.title; m.target = s
        } else if let f = finished {
            m.mood = .ready; m.line = "Done"; m.detail = f.title; m.target = f.session; m.attention = true
        } else if engine.state != .ready {
            m.mood = engine.state == .starting || engine.launching ? .waking : .napping
            m.line = novaStatus(nil, engine: engine); m.detail = nil; m.target = nil
        } else {
            m.mood = .ready; m.line = "Ready"; m.detail = nil; m.target = nil
        }

        let show = settings.floatingCompanion && !(settings.floatingOnlyInBackground && NSApp.isActive)
        if show { present(settings) } else { panel?.orderOut(nil) }
    }

    // MARK: Window

    private func present(_ settings: CodeSettings) {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 120, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = true
            p.isReleasedWhenClosed = false
            p.animationBehavior = .none
            let h = FirstClickHostingView(rootView: AnyView(FloatingCompanionView(model: model, settings: settings, controller: self)))
            h.sizingOptions = []
            p.contentView = h
            hosting = h
            panel = p
            p.setFrameOrigin(savedOrigin() ?? defaultOrigin(for: p))
        }
        if lastSize == .zero, let h = hosting { fit(h.fittingSize) }
        if panel?.isVisible == false { panel?.orderFrontRegardless() }
    }

    /// Fits the window to the pet and its bubble, called the moment their size changes: a smaller window would cut them off.
    func fit(_ size: CGSize) {
        guard let p = panel, size != lastSize, size.width > 0 else { return }
        lastSize = size
        var frame = p.frame
        frame.size = size
        p.setFrame(clamped(frame), display: true)
    }

    private func clamped(_ f: NSRect) -> NSRect {
        let screen = NSScreen.screens.first { $0.frame.intersects(f) } ?? NSScreen.main
        guard let v = screen?.visibleFrame else { return f }
        var r = f
        // The empty margin may leave the screen, so the pet itself can sit at the edge.
        let m = FloatingCompanionView.margin - 6
        r.origin.x = min(max(r.origin.x, v.minX - m), v.maxX - r.width + m)
        r.origin.y = min(max(r.origin.y, v.minY - m), v.maxY - r.height + m)
        return r
    }

    private func defaultOrigin(for p: NSPanel) -> NSPoint {
        let v = NSScreen.main?.visibleFrame ?? .zero
        return NSPoint(x: v.maxX - 260, y: v.minY + 24)
    }

    private func savedOrigin() -> NSPoint? {
        guard let d = try? Data(contentsOf: Self.positionFile),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Double], let x = o["x"], let y = o["y"] else { return nil }
        let pt = NSPoint(x: x, y: y)
        // Only if that spot is still on a screen (a display may have been unplugged).
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -20, dy: -20).contains(pt) } ? pt : nil
    }

    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

    func drag(ended: Bool) {
        guard let p = panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil { dragStart = (mouse, p.frame.origin) }
        guard let start = dragStart else { return }
        p.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x, y: start.origin.y + mouse.y - start.mouse.y))
        if ended {
            dragStart = nil
            p.setFrame(clamped(p.frame), display: true)
            let o = ["x": Double(p.frame.origin.x), "y": Double(p.frame.origin.y)]
            if let d = try? JSONSerialization.data(withJSONObject: o) { try? d.write(to: Self.positionFile, options: .atomic) }
        }
    }

    func resetPosition() {
        try? FileManager.default.removeItem(at: Self.positionFile)
        if let p = panel { p.setFrameOrigin(defaultOrigin(for: p)) }
    }

    func open() {
        finished = nil
        app?.focus(model.target)
    }

    func hide() { app?.settings.floatingCompanion = false }

    func setSize(_ s: Double) {
        app?.settings.floatingSize = s
    }
}

extension FloatingCompanion {
    /// The companion in one of its states (tests and pictures).
    static func sample(_ i: Int, settings: CodeSettings) -> FloatingCompanionView {
        let m = CompanionModel()
        (m.mood, m.line, m.detail) = [(.ready, "Done", "Fix the greeting typo"), (.thinking, "Thinking…", "A chat with a much longer name than the bubble can hold"), (.napping, "Engine is off", nil), (.error, "Something went wrong", "Login fix")][i]
        m.attention = i == 0
        return FloatingCompanionView(model: m, settings: settings, controller: FloatingCompanion())
    }
}

/// Lets the first click on the (inactive) floating window act at once, instead of only focusing it.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FloatingCompanionView: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var settings: CodeSettings
    let controller: FloatingCompanion
    @State private var dragging = false
    /// Room for the bubble's shadow and the pet's moves; the window ends here.
    static let margin: CGFloat = 24

    var body: some View {
        HStack(spacing: 6) {
            PetView(mood: model.mood, size: settings.floatingSize, waiting: model.waiting)
            if settings.floatingStatus { bubble }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in dragging = true; controller.drag(ended: false) }
            .onEnded { _ in controller.drag(ended: true); dragging = false })
        .onTapGesture { controller.open() }
        .contextMenu {
            Button("Open Asteral Code") { controller.open() }
            Menu("Size") {
                ForEach([("Small", 44.0), ("Medium", 64.0), ("Large", 96.0), ("Extra large", 140.0)], id: \.1) { name, value in
                    Button(name + (abs(settings.floatingSize - value) < 1 ? " ✓" : "")) { controller.setSize(value) }
                }
            }
            Toggle("Show what it's doing", isOn: $settings.floatingStatus)
            Toggle("Only while Asteral Code is in the background", isOn: $settings.floatingOnlyInBackground)
            Divider()
            Button("Hide the floating companion") { controller.hide() }
        }
        .padding(Self.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { controller.fit($0) }
        .help(model.detail.map { "\(model.line): \($0) · click to open" } ?? "Click to open Asteral Code · right-click for options")
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.line).font(.system(size: 12, weight: .semibold)).foregroundStyle(model.attention ? Palette.onPastel : Palette.ink)
                .lineLimit(1)
            if let d = model.detail {
                Text(d).font(.system(size: 10.5)).foregroundStyle(model.attention ? Palette.onPastel.opacity(0.75) : Palette.ink2).lineLimit(1)
            }
        }
        .frame(maxWidth: 200, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(model.attention ? (model.waiting ? Palette.butter : Palette.aqua) : Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
