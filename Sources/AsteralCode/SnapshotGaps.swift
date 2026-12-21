import AppKit
import AsteralBrand
import SwiftUI

extension CodeSnapshot {
    /// `--gaps`: the composer extras (rewind list and options, context meter and popover, queued messages, an
    /// ask_user card), Customize > Skills, and line comments in Changes.
    @MainActor
    static func gapsShots(app: CodeApp, out: URL, project: URL) -> Never {
        guard let s = app.current else { exit(1) }
        s.pendingPlan = nil
        s.record.items.removeAll { $0.kind == .plan }
        func render<V: View>(_ name: String, _ size: CGSize, _ view: V) {
            let host = NSHostingView(rootView: view.environmentObject(app).environmentObject(app.settings).environmentObject(app.engine)
                .background(Palette.canvas))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("gaps-\(name).png"))
            }
        }
        // Two messages, each with a checkpoint (the first with file changes after it).
        let first = s.record.items[0]
        var second = TranscriptItem(kind: .user, text: "Now print a farewell after the greeting")
        second.ended = Date()
        s.record.items += [second, TranscriptItem(kind: .assistant, text: "Added `print(\"bye\")` after `main()`. Want me to add a test for the output?")]
        var cp1 = Checkpoint(itemID: first.id, itemCount: 0, messageCount: 0, todos: [], prompt: first.text)
        cp1.files = [project.appendingPathComponent("hello.py").path: "def main():\n    print(\"helo world\")\n"]
        cp1.date = Date().addingTimeInterval(-900)
        let cp2 = Checkpoint(itemID: second.id, itemCount: s.record.items.count - 2, messageCount: 2, todos: [], prompt: second.text)
        s.record.checkpoints = [cp1, cp2]
        s.record.messages = [APIMessage(role: "user", content: first.text), APIMessage(role: "assistant", content: "Fixed."),
                             APIMessage(role: "user", content: second.text), APIMessage(role: "assistant", content: "Added.")]
        s.record.todos = []
        let size = CGSize(width: 760, height: 720)

        s.showRewind = true
        render("rewind-list", size, ConversationView(session: s))
        s.showRewind = false
        render("rewind-options", CGSize(width: 760, height: 380), RewindPicker(session: s, startPicked: cp1).padding(.vertical, 20))

        // The meter in the composer, and its popover on its own (popovers don't draw offscreen).
        s.suggestion = "Add a test for the output"
        render("composer-meter", size, ConversationView(session: s))
        s.suggestion = nil
        render("context-popover", CGSize(width: 330, height: 520), ContextPopover(session: s, data: s.contextBreakdown()).background(Palette.surface).padding(15))

        // Working, with two messages queued.
        s.running = true
        s.activity = .thinking
        s.enqueue("Also add a --name flag")
        s.enqueue("Then commit the changes")
        render("queued", size, ConversationView(session: s))

        // Nova asks a question.
        var ask = TranscriptItem(kind: .tool, toolName: "ask_user", title: "Question", detail: "Where should the farewell go?", status: .awaitingPermission)
        ask.text = "After the greeting, in main()\nAt the end of the script\nBehind a --bye flag"
        s.record.items.append(ask)
        s.pendingQuestion = .init(itemID: ask.id, question: ask.detail ?? "", options: ask.text.components(separatedBy: "\n"))
        s.queued = []
        render("ask-user", size, ConversationView(session: s))
        s.running = false
        s.activity = .idle

        // Customize > Skills.
        render("customize-skills", CGSize(width: 900, height: 760), ScrollView { SkillsSettings().padding(20) })

        // Line comments in Changes.
        let file = project.appendingPathComponent("hello.py").path
        s.record.originals = [file: .some("def main():\n    print(\"helo world\")\n\nmain()\n")]
        if let text = try? String(contentsOfFile: file, encoding: .utf8), let line = text.components(separatedBy: "\n").dropFirst().first {
            s.reviewComments = [.init(path: file, line: 2, code: line, text: "Use an f-string with the user's name here.")]
        }
        app.sidePane = .changes
        render("changes-comments", CGSize(width: 460, height: 520), SidePane(tab: .changes))
        exit(0)
    }
}
