import AppKit
import AsteralBrand
import Carbon.HIToolbox
import SwiftUI

/// A shortcut that works in every app: a key and its modifiers.
struct HotKey: Equatable {
    var key: Int
    /// Carbon's modifier flags.
    var modifiers: Int

    /// ⌥Space is Claude's, ⌃Space and ⌃⌥Space switch keyboards.
    static let standard = HotKey(key: kVK_Space, modifiers: optionKey | shiftKey)

    init(key: Int, modifiers: Int) { self.key = key; self.modifiers = modifiers }
    init?(_ v: [Int]?) { guard let v, v.count == 2 else { return nil }; self.init(key: v[0], modifiers: v[1]) }
    var stored: [Int] { [key, modifiers] }

    /// Needs ⌘, ⌥ or ⌃, or it would swallow ordinary typing.
    init?(_ e: NSEvent) {
        var m = 0
        if e.modifierFlags.contains(.command) { m |= cmdKey }
        if e.modifierFlags.contains(.option) { m |= optionKey }
        if e.modifierFlags.contains(.control) { m |= controlKey }
        guard m != 0 else { return nil }
        if e.modifierFlags.contains(.shift) { m |= shiftKey }
        self.init(key: Int(e.keyCode), modifiers: m)
    }

    var title: String {
        var s = ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + Self.name(key)
    }

    private static func name(_ key: Int) -> String {
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                     kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let n = named[key] { return n }
        // The character on the current keyboard.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(key)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0, chars = [UniChar](repeating: 0, count: 4), n = 0
        let ok = data.withUnsafeBytes { b in
            UCKeyTranslate(b.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(key), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        return ok == noErr && n > 0 ? String(utf16CodeUnits: chars, count: n).uppercased() : "Key \(key)"
    }
}

/// Quick entry: a small box over whatever you're doing. What you type there starts a conversation in Cowork.
@MainActor
final class QuickEntry: ObservableObject {
    static let shared = QuickEntry()
    @Published var text = ""
    /// Why the shortcut doesn't work, for Settings.
    @Published private(set) var problem: String?
    private weak var app: CodeApp?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: NSPanel?
    private var observer: Any?

    func attach(_ app: CodeApp) { self.app = app; update() }

    /// Registers the shortcut from Settings (or lets go of it).
    func update() {
        guard let app else { return }
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        problem = nil
        guard app.settings.quickEntry else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { QuickEntry.shared.toggle() } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let k = app.settings.quickKey
        let status = RegisterEventHotKey(UInt32(k.key), UInt32(k.modifiers), EventHotKeyID(signature: 0x4153_5451, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { problem = "\(k.title) is taken by another app. Choose another shortcut." }
    }

    func toggle() { if panel?.isVisible == true { close() } else { show() } }

    func show() {
        guard let app else { return }
        if panel == nil {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .modalPanel
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: QuickEntryView(model: self).environmentObject(app).environmentObject(app.engine).environmentObject(app.settings))
            // A click elsewhere puts it away; what was typed is still there next time.
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
                MainActor.assumeIsolated { QuickEntry.shared.close() }
            }
            panel = p
        }
        guard let p = panel else { return }
        let mouse = NSEvent.mouseLocation
        if let v = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: v.midX - p.frame.width / 2, y: v.minY + v.height * 0.68))
        }
        p.makeKeyAndOrderFront(nil)
    }

    func close() {
        Dictation.active?.cancel() // the microphone never stays on behind a closed panel
        panel?.orderOut(nil)
    }

    func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let app, !t.isEmpty else { return }
        text = ""
        close()
        app.ask(t)
    }

    private final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }
}

extension CodeApp {
    /// Starts a conversation from outside the main window and brings it to the front.
    func ask(_ text: String) {
        switchMode(.cowork)
        let e = Effort(rawValue: settings.defaultEffort) ?? .auto
        let s = startConversation(text, folder: nil, web: .search, ask: .auto, effort: (e.isAuto && !engine.autoEffort ? Effort.xhigh : e).rawValue)
        shell.reload(self)
        focus(s)
    }
}

struct QuickEntryView: View {
    @ObservedObject var model: QuickEntry
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Ask Nova anything", text: $model.text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(Palette.ink).lineLimit(1...3)
                .focused($focused).onSubmit { model.submit() }
                .shiftReturnAddsLine($model.text)
            HStack(spacing: 8) {
                Text("⏎ start · esc close").font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                DictationButton(text: $model.text)
                Button { model.submit() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.onPastel).frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(model.text.isEmpty ? Palette.selection : Palette.lilacStrong))
                }
                .buttonStyle(.plain).disabled(model.text.isEmpty).accessibilityLabel("Start")
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
        .padding(20)
        .frame(width: 620)
        .onExitCommand { model.close() }
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in focused = true }
    }
}

/// Records a new shortcut: click, then press the keys.
struct HotKeyRecorder: View {
    @EnvironmentObject var settings: CodeSettings
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press the keys…" : settings.quickKey.title) { recording ? stop() : start() }
            .help("Click, then press a shortcut with ⌘, ⌥ or ⌃. Esc keeps the current one.")
            .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape { stop(); return nil }
            if let k = HotKey(e) { settings.quickKey = k; stop(); QuickEntry.shared.update() }
            return nil
        }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}
