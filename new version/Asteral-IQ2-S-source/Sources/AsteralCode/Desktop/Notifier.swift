import AppKit
import UserNotifications

/// macOS notifications for work that finished, stopped or needs an answer while you're in another app. Clicking one
/// opens that chat. Only the chat's name and what happened are shown, never what was written.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private weak var app: CodeApp?

    enum Event: Equatable {
        case finished(seconds: TimeInterval), failed, needsYou(String)
        var text: String {
            switch self {
            case .finished(let s): return s < 1 ? "Done." : "Done in \(Elapsed.text(s))."
            case .failed: return "Stopped because something went wrong."
            case .needsYou(let what): return "Needs you: \(what)"
            }
        }
    }

    func attach(_ app: CodeApp) {
        self.app = app
        UNUserNotificationCenter.current().delegate = self
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        }
    }

    static func wanted(_ e: Event, _ s: CodeSettings) -> Bool {
        switch e {
        case .needsYou: return s.notifyNeedsYou
        case .finished, .failed: return s.notifyDone
        }
    }

    func tell(_ e: Event, _ session: AgentSession) {
        // Not attached in test and snapshot runs.
        guard let app, !NSApp.isActive, Self.wanted(e, app.settings) else { return }
        let c = UNMutableNotificationContent()
        c.title = session.record.title == "New session" ? "Asteral Code" : session.record.title
        c.body = e.text
        if case .needsYou = e { c.sound = .default }
        let r = UNNotificationRequest(identifier: session.id.uuidString, content: c, trigger: nil)
        // macOS asks once, the first time there's something to say.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            if ok { UNUserNotificationCenter.current().add(r) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let id = UUID(uuidString: response.notification.request.identifier)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let id, let app = Notifier.shared.app {
                    app.focus(nil)
                    if let s = app.liveSession(id: id), s.isDuo { app.page = .duo }
                    else if let item = app.shell.items.first(where: { $0.ref == id }) { app.open(item) }
                    else { app.focus(app.liveSession(id: id)) }
                }
            }
            done()
        }
    }
}
