import AppKit
import SwiftUI

/// Remembers where a window was and how big it was, in a JSON file inside the Asteral folder.
///
/// The apps turn off macOS window restoration and clear their UserDefaults (see `PreferenceHygiene`), so neither
/// `frameAutosaveName` nor saved application state would survive a relaunch. This keeps the frame itself: it saves
/// on every move or resize (after a short pause), on close and at quit, and puts the window back when it opens,
/// pulled onto a screen that is there now (after a display was unplugged, say) and no bigger than that screen.
public enum WindowMemory {
    public struct Saved: Codable, Equatable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        /// The window was in full screen; `x`…`height` are its frame from before.
        public var fullScreen: Bool?

        public init(_ r: NSRect, fullScreen: Bool = false) {
            x = r.origin.x; y = r.origin.y; width = r.size.width; height = r.size.height
            self.fullScreen = fullScreen ? true : nil
        }

        public var rect: NSRect { NSRect(x: x, y: y, width: width, height: height) }
    }

    public static func load(_ file: URL) -> Saved? {
        guard let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: data),
              [s.x, s.y, s.width, s.height].allSatisfy(\.isFinite), s.width >= 100, s.height >= 100 else { return nil }
        return s
    }

    public static func save(_ s: Saved, to file: URL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(s).write(to: file, options: .atomic)
    }

    /// `frame` moved onto the screen it overlaps most (the first screen when it overlaps none), no bigger than that
    /// screen's visible area, no smaller than `minSize`, and entirely inside it.
    public static func fit(_ frame: NSRect, into visible: [NSRect], minSize: NSSize = .zero) -> NSRect {
        guard let first = visible.first else { return frame }
        let area = { (r: NSRect) in r.isNull ? 0 : r.width * r.height }
        let screen = visible.max { area($0.intersection(frame)) < area($1.intersection(frame)) }
            .flatMap { area($0.intersection(frame)) > 0 ? $0 : nil } ?? first
        var r = frame
        r.size.width = min(max(r.width, minSize.width), screen.width)
        r.size.height = min(max(r.height, minSize.height), screen.height)
        r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        return r
    }
}

public extension View {
    /// Puts this view's window back where it was last time and keeps track of it in `file` from then on.
    func rememberWindowFrame(in file: URL) -> some View {
        background(WindowFrameAccessor(file: file).frame(width: 0, height: 0))
    }
}

private struct WindowFrameAccessor: NSViewRepresentable {
    let file: URL
    func makeNSView(context: Context) -> WindowFrameView { WindowFrameView(file: file) }
    func updateNSView(_ v: WindowFrameView, context: Context) {}
}

/// Finds its window once it is in one, restores the saved frame, then saves every change.
@MainActor
private final class WindowFrameView: NSView {
    let file: URL
    private weak var tracked: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?
    /// The last frame outside full screen: what gets saved while the window is in full screen.
    private var normalFrame: NSRect?
    private var ready = false

    init(file: URL) {
        self.file = file
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window !== tracked else { return }
        stop()
        tracked = window
        // SwiftUI sizes and places the window after it first appears; restore once that has happened.
        DispatchQueue.main.async { [weak self] in self?.restore(window) }
    }

    private func restore(_ window: NSWindow) {
        guard window === tracked else { return }
        let saved = WindowMemory.load(file)
        if let saved {
            let screens = NSScreen.screens.map(\.visibleFrame)
            window.setFrame(WindowMemory.fit(saved.rect, into: screens, minSize: window.minSize), display: true)
        }
        normalFrame = window.styleMask.contains(.fullScreen) ? nil : window.frame
        ready = true
        observe(window)
        if saved?.fullScreen == true, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    private func observe(_ window: NSWindow) {
        let center = NotificationCenter.default
        let changed: [Notification.Name] = [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                                            NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification]
        for name in changed {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            })
        }
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow(); self?.stop() }
        })
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        })
    }

    private func changed() {
        guard ready, let w = tracked else { return }
        if !w.styleMask.contains(.fullScreen), !w.isMiniaturized { normalFrame = w.frame }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow() {
        pending?.cancel(); pending = nil
        guard ready, let w = tracked else { return }
        let full = w.styleMask.contains(.fullScreen)
        guard let frame = full ? normalFrame : (w.isMiniaturized ? normalFrame : w.frame) else { return }
        WindowMemory.save(.init(frame, fullScreen: full), to: file)
    }

    private func stop() {
        pending?.cancel(); pending = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        tracked = nil
        ready = false
    }

    isolated deinit { stop() }
}
