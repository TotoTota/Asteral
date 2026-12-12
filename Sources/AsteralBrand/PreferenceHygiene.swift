import AppKit
import Foundation

/// Keeps the apps from leaving a preferences file in ~/Library/Preferences.
///
/// The apps store their settings as JSON inside the Asteral folder, but AppKit writes some state into the app's
/// macOS preferences by itself (the open and save panels remember their size and last folder). This clears that
/// domain at launch, whenever a panel closes, and at quit, so ~/Library/Preferences/<bundle id>.plist goes away.
public enum PreferenceHygiene {
    nonisolated(unsafe) private static var installed = false

    public static func install() {
        guard !installed, Bundle.main.bundleIdentifier != nil else { return }
        installed = true
        clear()
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            guard note.object is NSSavePanel else { return } // NSOpenPanel is a subclass
            // The panel saves its state as it closes; clear just after.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { clear() }
        }
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in clear() }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in clear() }
    }

    public static func clear() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let path = plistPath(id)
        let hasKeys = !(UserDefaults.standard.persistentDomain(forName: id) ?? [:]).isEmpty
        guard hasKeys || FileManager.default.fileExists(atPath: path) else { return }
        if hasKeys {
            UserDefaults.standard.removePersistentDomain(forName: id)
            CFPreferencesAppSynchronize(id as CFString)
        }
        // cfprefsd leaves an empty plist behind; once the domain is empty, the file can go too.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if (UserDefaults.standard.persistentDomain(forName: id) ?? [:]).isEmpty {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
    }

    private static func plistPath(_ id: String) -> String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(id).plist").path
    }
}
