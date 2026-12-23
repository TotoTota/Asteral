import AsteralBrand
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Window restoration would write to ~/Library/Saved Application State; Asteral keeps no state outside its folder.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false, "ApplePersistenceIgnoreState": true])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    /// Closing the window keeps Asteral serving from the menu bar, like a local model server should.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct AsteralApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()

    init() {
        // Everything macOS writes for the app (caches, web data, cookies, window state) stays in the Asteral folder.
        Containment.enter(root: Paths.root)
        if CommandLine.arguments.contains("--self-test") { exit(SelfTest.run()) }
        Containment.cleanOutsideNowAndAtExit(names: ["app.asteral.Asteral", "Asteral"])
        // No window restoration; any state AppKit keeps goes to the contained home inside the Asteral folder.
        UserDefaults.standard.register(defaults: ["NSQuitAlwaysKeepsWindows": false])
        PreferenceHygiene.install()
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") { Snapshot.run(Array(CommandLine.arguments[(i + 1)...])) }
        if let i = CommandLine.arguments.firstIndex(of: "--gateway-only") { SelfTest.gatewayOnly(Array(CommandLine.arguments[(i + 1)...])) }
        if let i = CommandLine.arguments.firstIndex(of: "--print-launch") { SelfTest.printLaunch(Array(CommandLine.arguments[(i + 1)...])) }
    }

    var body: some Scene {
        Window("Asteral", id: "main") {
            RootView()
                .environmentObject(app)
                .environmentObject(app.settings)
                .onAppear { delegate.onTerminate = { [app] in MainActor.assumeIsolated { app.shutdown() } } }
                // Where the window was and how big, kept in data/ (macOS window restoration stays off).
                .rememberWindowFrame(in: Paths.data.appendingPathComponent("window-frame.json"))
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .restorationBehavior(.disabled)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Engine") {
                Button(app.engineRunning ? "Stop engine" : "Start engine") { app.toggle() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                ForEach(Effort.allCases.filter { !$0.isAuto || Catalog.model.supportsAuto }) { e in
                    Button("Effort: \(e.title)") { app.settings.effort = e }
                        .keyboardShortcut(KeyEquivalent(Character("\(e.stars)")), modifiers: [.command, .option])
                }
            }
        }

        MenuBarExtra {
            MenuBarPanel()
                .environmentObject(app)
                .environmentObject(app.settings)
        } label: {
            Image(nsImage: Nova.menuBarImage(active: app.engineRunning))
        }
        .menuBarExtraStyle(.window)
    }
}
