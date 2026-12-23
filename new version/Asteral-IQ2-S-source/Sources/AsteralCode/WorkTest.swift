import AppKit
import Foundation
import SwiftUI

/// `--work-test <folder>`: panes, transcript views, and git (own copies, commits, push, pull requests, merges) on real
/// repositories made in the folder, with a local remote and a stand-in for `gh`. No model.
@MainActor
enum WorkTest {
    static func run(_ args: [String]) -> Never {
        var failures = 0
        func check(_ ok: Bool, _ name: String) { print("  \(ok ? "✓" : "✗") \(name)"); if !ok { failures += 1 } }
        let dir = URL(fileURLWithPath: args.first ?? NSTemporaryDirectory()).standardizedFileURL
        let fm = FileManager.default
        func sh(_ c: String, _ cwd: URL) -> String {
            let env = Shell.environment.merging(["GIT_CONFIG_GLOBAL": dir.appendingPathComponent("gitconfig").path, "GIT_CONFIG_NOSYSTEM": "1"]) { $1 }
            return (try? Workspace.run("/bin/sh", ["-c", c], cwd: cwd, env: env, timeout: 30).text) ?? ""
        }
        func write(_ s: String, _ u: URL) { try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? s.write(to: u, atomically: true, encoding: .utf8) }
        func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
        func fails(_ name: String, _ word: String = "", _ f: () throws -> Void) {
            do { try f(); check(false, name) } catch { check(word.isEmpty || error.localizedDescription.contains(word), "\(name) (\(error.localizedDescription.prefix(90)))") }
        }

        // Panes.
        var l = PaneLayout()
        l.open(.changes); l.open(.terminal); l.open(.preview); l.open(.files); l.open(.files)
        check(l.columns.map { $0.slots.map(\.tab) } == [[.changes, .terminal], [.preview, .files]], "panes: four open in two columns, none twice")
        l.move(.terminal, to: .leading, of: .preview)
        check(l.columns.map { $0.slots.map(\.tab) } == [[.changes], [.terminal], [.preview, .files]], "panes: one dragged to another's side gets its own column")
        l.move(.changes, to: .bottom, of: .files)
        check(l.columns.map { $0.slots.map(\.tab) } == [[.terminal], [.preview, .files, .changes]], "panes: one dragged below another joins its column")
        l.move(.files, to: .top, of: .files)
        check(l.tabs.count == 4, "panes: dropping one on itself changes nothing")
        let before = l
        l.resize(slot: 0, in: 1, by: 0.1); l.resize(column: 0, by: 5)
        check(l.columns[1].slots[0].share > before.columns[1].slots[0].share && l.columns[1].share > 0 && l.columns.map(\.share).reduce(0, +) == before.columns.map(\.share).reduce(0, +), "panes: resizing moves one line and can't push a pane out")
        var one = PaneLayout()
        one.show(.changes, insteadOf: nil); one.show(.terminal, insteadOf: .changes)
        check(one.tabs == [.terminal], "side panel: choosing a tab changes what it shows, it doesn't add a second one")
        one.move(.files, to: .bottom, of: .terminal); one.show(.files, insteadOf: .terminal)
        check(one.columns.map { $0.slots.map(\.tab) } == [[.files, .terminal]] && one.next == .changes, "side panel: split in two, a tab open in the other part trades places")
        check(stride(from: 500.0, through: 2600, by: 7).allSatisfy { total in
            [300.0, 600, 5000].allSatisfy { wanted in
                [(460.0, 320.0), (420, 380), (420, 300)].allSatisfy { chat, least in
                    !PanelFit.fits(total: total, chat: chat, minimum: least) || chat + PanelFit.line + PanelFit.width(wanted, total: total, chat: chat, minimum: least) <= total
                }
            }
        }, "side panel: never wider than the window has room for, whatever width was remembered")
        for t in l.tabs { l.close(t) }
        check(l.isEmpty, "panes: closing the last one leaves none")
        l.open(.plan); l.save("/x/project"); 
        check(PaneLayout.load("/x/project") == l && PaneLayout.load("/x/other").isEmpty, "panes: the layout is kept per project")
        PaneLayout().save("/x/project")

        // What a chat shows.
        func tool(_ n: String, _ d: String? = nil, _ s: TranscriptItem.Status = .done) -> TranscriptItem { TranscriptItem(kind: .tool, toolName: n, title: n, detail: d, status: s) }
        let items = [TranscriptItem(kind: .user, text: "hi"), TranscriptItem(kind: .assistant, thinking: "hm"), tool("read_file", "a.swift · 1–80"), tool("read_file", "a.swift · 81–200"), tool("read_file", "b.swift"),
                     tool("grep", "x"), tool("glob", "y"), tool("edit_file", "a.swift"), tool("read_file", "c.swift"), tool("read_file", "d", .failed), TranscriptItem(kind: .assistant, text: "Done")]
        let rows = TranscriptRows.rows(items, view: .normal)
        if rows.count == 6, case .fold(_, let f) = rows[1] {
            check(TranscriptRows.summary(f) == "Read 2 files, searched twice", "chat: reading and searching fold into one line (\(TranscriptRows.summary(f)))")
        } else { check(false, "chat: reading and searching fold into one line (\(rows.count) rows)") }
        check(rows.contains { if case .item(let i) = $0 { return i.status == .failed }; return false }, "chat: a step that failed is never folded away")
        check(TranscriptRows.rows(items, view: .verbose).count == items.count, "chat: every step shows when asked")
        check(TranscriptRows.rows(items, view: .thinking).contains { if case .item(let i) = $0 { return i.thinking == "hm" }; return false }, "chat: thinking keeps its place when shown")
        let line = EngineLine.shared, a = UUID(), b = UUID()
        line.enter(a, title: "Login fix"); line.enter(b, title: "Docs")
        check(line.ahead(of: b) == "Login fix" && line.ahead(of: a) == nil, "queue: the second chat says what it waits for")
        line.leave(a); check(line.ahead(of: b) == nil, "queue: and stops when that's done"); line.leave(b)

        // The sidebar: archive, rename, filters, a chat beside.
        if args.contains("--shell") {
            CodeSettings.readOnly = true
            let app = CodeApp(), home = dir.appendingPathComponent("home")
            try? fm.createDirectory(at: home, withIntermediateDirectories: true)
            var recs: [SessionRecord] = []
            for (i, t) in ["One", "Two", "Three"].enumerated() {
                var r = SessionRecord(title: t, project: home.path); r.updated = Date().addingTimeInterval(-Double(i) * 60)
                r.items = [TranscriptItem(kind: .user, text: t)]
                SessionStore.save(r); recs.append(r)
            }
            app.project = home; app.reloadSessions(); app.select(recs[0].id); app.space = nil; app.shell.reload(app)
            func item(_ i: Int) -> ShellItem { app.shell.items.first { $0.ref == recs[i].id }! }
            app.shell.togglePin(item(1).id); app.shell.archive(item(1).id, true); app.shell.reload(app)
            check(item(1).archived && !app.shell.isPinned(item(1).id) && !app.shell.tasks(in: home.path).contains { $0.ref == recs[1].id }, "archive: out of its project and the pins")
            check(RecentsFilter.archived.shows(item(1), app) && !RecentsFilter.archived.shows(item(0), app) && RecentsFilter.code.shows(item(0), app), "filter: archived and code")
            check(ShellIndexCheck.archivedAfterRestart(item(1).id), "archive: kept after a restart")
            app.shell.archive(item(1).id, false); app.shell.reload(app)
            check(!item(1).archived, "archive: and taken out again")
            let was = SessionStore.read(recs[2].id)!.updated
            app.rename(item(2), to: "  Third time  ")
            check(item(2).title == "Third time" && SessionStore.read(recs[2].id)?.named == true && SessionStore.read(recs[2].id)?.updated == was, "rename: a closed chat, without moving it up")
            app.rename(item(0), to: "First"); check(app.current?.record.title == "First" && app.current?.record.named == true, "rename: the open chat")
            app.rename(item(0), to: "   "); check(item(0).title == "First", "rename: an empty name changes nothing")
            app.openBeside(item(1))
            check(app.beside?.id == recs[1].id && app.current?.id == recs[0].id, "beside: a second chat next to the first")
            app.swapBeside()
            check(app.beside?.id == recs[0].id && app.current?.id == recs[1].id, "beside: the two trade places")
            app.openBeside(item(1))
            check(app.beside?.id == recs[1].id && app.current?.id != recs[1].id, "beside: a chat is never in both places")
            app.openInWindow(app.beside!)
            check(app.beside == nil && app.windowed.contains(recs[1].id), "window: a chat leaves the main window for its own")
            var shown: UUID?
            app.showWindow = { shown = $0 }
            app.open(item(1)); check(shown == recs[1].id && app.current?.id != recs[1].id, "window: opening it again brings its window forward")
            // The floating companion: nothing it draws may reach its window's edge, or it looks cut off.
            for i in 0..<4 {
                let h = NSHostingView(rootView: FloatingCompanion.sample(i, settings: app.settings))
                h.frame = NSRect(origin: .zero, size: h.fittingSize)
                let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.isOpaque = false; w.backgroundColor = .clear; w.contentView = h
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                guard let b = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { check(false, "companion: drawn"); continue }
                h.cacheDisplay(in: h.bounds, to: b)
                var edge = 0.0, inside = 0.0
                for x in 0..<b.pixelsWide { for y in 0..<b.pixelsHigh {
                    let a = Double(b.colorAt(x: x, y: y)?.alphaComponent ?? 0)
                    if x < 2 || y < 2 || x >= b.pixelsWide - 2 || y >= b.pixelsHigh - 2 { edge = max(edge, a) } else { inside = max(inside, a) }
                } }
                check(edge < 0.01 && inside > 0.9, "companion: not cut off by its window (state \(i), edge \(edge))")
            }

            // Notifications, the shortcut, dictation's text.
            check(Notifier.Event.needsYou("a question").text == "Needs you: a question" && Notifier.Event.finished(seconds: 0).text == "Done.", "notifications: say what happened")
            app.settings.notifyDone = false
            check(!Notifier.wanted(.failed, app.settings) && Notifier.wanted(.needsYou("x"), app.settings), "notifications: each kind can be off")
            check(HotKey.standard.title == "⌥⇧Space" && HotKey(HotKey.standard.stored) == .standard && HotKey([1]) == nil, "quick entry: the shortcut is shown and kept")
            check(Dictation.clean(" Fix the login.\n[MUSIC]\n(silence)\nThen test it.\n") == "Fix the login. Then test it.", "dictation: noise marks are left out")

            check(EngineConnection.gaveUp(hasReason: true, quiet: 3) && !EngineConnection.gaveUp(hasReason: false, quiet: 3) && EngineConnection.gaveUp(hasReason: false, quiet: 21),
                  "engine off: waiting ends when Asteral says no, or goes quiet")

            // A message sent while the engine is off, where it can't be started: nothing is lost.
            if app.engine.base.port != 7777 {
                app.newSession()
                let s = app.current!
                s.send("Fix the header")
                check(s.running && s.record.items.contains { $0.kind == .user }, "engine off: the message shows at once")
                s.enqueue("And the footer", images: [])
                let until = Date().addingTimeInterval(8)
                while s.running, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                check(!s.running && s.draft.hasPrefix("Fix the header") && !s.record.items.contains { $0.kind == .user } && s.record.messages.isEmpty && s.record.checkpoints.isEmpty,
                      "engine off: it goes back into the box when the engine can't start")
                check(s.record.items.last?.kind == .notice, "engine off: and says why (\(s.record.items.last?.text ?? ""))")
                check(s.queued.map(\.text) == ["And the footer"] || s.draft.contains("And the footer"), "engine off: what was queued is kept too")
            } else { check(false, "engine off: needs a test port") }

            // The terminal pane keeps its shell when it's closed or moved.
            func host(_ session: AgentSession) -> NSWindow {
                let h = NSHostingView(rootView: TerminalTab(session: session).frame(width: 600, height: 300))
                h.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
                let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = h
                return w
            }
            func wait(_ s: Double, _ done: () -> Bool) { let u = Date().addingTimeInterval(s); while !done(), Date() < u { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
            let term = app.current!, folder = term.workspace.root, one = folder.appendingPathComponent("t1.txt"), two = folder.appendingPathComponent("t2.txt")
            var w1 = host(term)
            wait(1) { false }
            TerminalView.type("MARK=kept42; echo $$ $MARK > t1.txt\n", folder.path)
            wait(8) { read(one).contains("kept42") }
            check(read(one).contains("kept42"), "terminal: runs what's typed, in the project")
            w1.contentView = nil
            wait(0.3) { false }
            w1 = host(term)
            wait(0.5) { false }
            TerminalView.type("echo $$ $MARK > t2.txt\n", folder.path)
            wait(8) { read(two).contains("kept42") }
            check(!read(two).isEmpty && read(two) == read(one), "terminal: the same shell after its pane closed and opened")
            TerminalView.endAll()
            w1.contentView = nil

            app.delete(item(1)); check(!app.windowed.contains(recs[1].id) && SessionStore.read(recs[1].id) == nil, "delete: takes its window along")
        }

        // Git.
        write("[user]\n\tname = Test\n\temail = test@example.com\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n", dir.appendingPathComponent("gitconfig"))
        let origin = dir.appendingPathComponent("origin.git"), p = dir.appendingPathComponent("project")
        try? fm.createDirectory(at: p, withIntermediateDirectories: true)
        check(GitWork.state(p) == nil || GitWork.state(p)?.top != p.path, "git: a plain folder isn't a repository")
        _ = sh("git init -q --bare '\(origin.path)'; git init -q; git config user.name Test; git config user.email test@example.com; git config commit.gpgsign false; git remote add origin '\(origin.path)'", p)
        fails("git: no copy before the first commit", "first commit") { _ = try GitWork.addWorktree(project: p, name: "x") }
        write("one\ntwo\nthree\n", p.appendingPathComponent("a.txt")); write("b\n", p.appendingPathComponent("b.txt"))
        _ = sh("git add -A && git commit -qm first && git push -q -u origin main", p)
        Thread.sleep(forTimeInterval: 1.1)
        let since = Date()

        do {
            let one = try GitWork.addWorktree(project: p, name: "Fix the login"), two = try GitWork.addWorktree(project: p, name: "Fix the login")
            check(one.branch == "asteral/fix-the-login" && two.branch == "asteral/fix-the-login-2" && one.base == "main", "copy: two sessions get their own folder and branch")
            let r1 = URL(fileURLWithPath: one.path), r2 = URL(fileURLWithPath: two.path)
            write("ONE\ntwo\nthree\n", r1.appendingPathComponent("a.txt")); write("one\ntwo\nTHREE\n", r2.appendingPathComponent("a.txt"))
            check(read(p.appendingPathComponent("a.txt")) == "one\ntwo\nthree\n" && read(r2.appendingPathComponent("a.txt")).hasPrefix("one"), "copy: both change the same file without touching each other or the project")
            check(GitWork.state(p)?.files.isEmpty == true, "copy: the project's git status stays clean")
            check(GitWork.leftovers(one).files == 1, "copy: unsaved work is noticed before deleting")
            fails("copy: one with uncommitted work isn't removed", "aren't committed") { try GitWork.removeWorktree(one, project: p) }

            // A copy's .git file that points somewhere else is ignored.
            let evil = dir.appendingPathComponent("evil")
            _ = sh("git init -q '\(evil.path)'", dir)
            write("#!/bin/sh\ntouch '\(dir.path)/pwned'\n", evil.appendingPathComponent(".git/hooks/pre-commit"))
            _ = sh("chmod +x '\(evil.path)/.git/hooks/pre-commit'", dir)

            write("secret\n", r1.appendingPathComponent("notes.txt"))
            var s = GitWork.state(r1)!
            check(Set(s.files.map(\.path)) == ["a.txt", "notes.txt"] && s.main == SafetyStore.canonical(p.path) || s.main == p.path, "commit: lists what changed")
            let id = try GitWork.commit(s, files: ["a.txt"], message: "Shout the first line")
            s = GitWork.state(r1)!
            check(!id.isEmpty && s.files.map(\.path) == ["notes.txt"] && GitWork.ahead(p, one.branch, of: "main") == 1, "commit: only the chosen file goes in (\(id))")
            let good = read(r1.appendingPathComponent(".git"))
            write("gitdir: \(evil.path)/.git\n", r1.appendingPathComponent(".git"))
            var forged = s; forged.files = [.init(path: "notes.txt", status: "??")]
            _ = try? GitWork.commit(forged, files: ["notes.txt"], message: "Forged")
            check(!fm.fileExists(atPath: dir.appendingPathComponent("pwned").path), "commit: a copy can't point git at another repository's hooks")
            write(good, r1.appendingPathComponent(".git"))

            try GitWork.merge(one, project: p)
            check(read(p.appendingPathComponent("a.txt")).hasPrefix("ONE"), "merge: a copy's commits reach the project")
            _ = try GitWork.commit(GitWork.state(r2)!, files: ["a.txt"], message: "Shout the last line")
            // Far enough apart or not, git decides; make a real conflict.
            write("uno\ntwo\nTHREE\n", r2.appendingPathComponent("a.txt"))
            _ = try GitWork.commit(GitWork.state(r2)!, files: ["a.txt"], message: "Other first line")
            fails("merge: a conflict changes nothing", "same lines") { try GitWork.merge(two, project: p) }
            check(GitWork.state(p)?.files.isEmpty == true && read(p.appendingPathComponent("a.txt")).hasPrefix("ONE"), "merge: and the project is as it was")
            try GitWork.removeWorktree(one, project: p, force: true); try GitWork.removeWorktree(two, project: p)
            check(!fm.fileExists(atPath: one.path) && !fm.fileExists(atPath: two.path), "copy: removed when asked")
            check(sh("git branch --list 'asteral/*'", p).contains("asteral/fix-the-login-2"), "copy: a branch with work of its own stays")
            fails("copy: only a session's copy can be removed") { try GitWork.removeWorktree(Worktree(path: p.path, branch: "main", base: "main"), project: p, force: true) }

            // Hooks run on commit, but inside the sandbox.
            write("#!/bin/sh\necho ran > hook-ran.txt\necho x > '\(dir.path)/outside.txt'\nexit 0\n", p.appendingPathComponent(".git/hooks/pre-commit"))
            _ = sh("chmod +x .git/hooks/pre-commit", p)
            write("b2\n", p.appendingPathComponent("b.txt"))
            _ = try GitWork.commit(GitWork.state(p)!, files: ["b.txt"], message: "Update b")
            check(fm.fileExists(atPath: p.appendingPathComponent("hook-ran.txt").path) && !fm.fileExists(atPath: dir.appendingPathComponent("outside.txt").path), "commit: the project's hook runs, and can't write outside the project")
            try? fm.removeItem(at: p.appendingPathComponent(".git/hooks/pre-commit"))
            try? fm.removeItem(at: p.appendingPathComponent("b.txt"))
            write("x\n", p.appendingPathComponent("odd *[name].txt"))
            _ = try GitWork.commit(GitWork.state(p)!, files: ["b.txt", "odd *[name].txt"], message: "Delete b, add an odd name")
            check(sh("git ls-files", p).contains("odd") && !sh("git ls-files", p).contains("b.txt"), "commit: deleted files and odd names")

            s = GitWork.state(p)!
            check(s.unpushed > 0 && s.remote == "origin", "push: counts what the remote doesn't have (\(s.unpushed))")
            fails("push: refused for a repository made during the session", "your own terminal") { try GitWork.push(s, since: Date.distantPast) }
            try GitWork.push(s, since: since)
            check(GitWork.state(p)?.unpushed == 0 && sh("git --git-dir='\(origin.path)' log -1 --format=%s main", dir).contains("Delete b"), "push: arrives at the remote")

            // Pull requests, with a stand-in gh.
            let gh = dir.appendingPathComponent("gh")
            write("""
            #!/bin/sh
            echo "$@" >> '\(dir.path)/gh.log'
            case "$1 $2" in
            "repo view") echo '{"name":"x"}';;
            "pr create") echo 'https://github.com/o/r/pull/7';;
            "pr view") echo '{"number":7,"url":"https://github.com/o/r/pull/7","state":"OPEN","statusCheckRollup":[{"conclusion":"SUCCESS"},{"conclusion":"","status":"IN_PROGRESS"},{"state":"SUCCESS"}]}';;
            esac
            """, gh)
            _ = sh("chmod +x gh", dir)
            GitWork.ghPath = gh.path
            check(GitWork.ghReady(s, since: since), "pull request: offered when gh knows the repository")
            check(try GitWork.openPullRequest(s, title: "A \"title\"; rm -rf x", body: "", base: "main") == "https://github.com/o/r/pull/7", "pull request: opened, and its address is read")
            check(read(dir.appendingPathComponent("gh.log")).contains("A \"title\"; rm -rf x"), "pull request: the title goes over as one plain text")
            let pr = GitWork.pullRequest(s)
            check(pr?.number == 7 && pr?.checks == "1 check running", "pull request: its checks are read")
        } catch { check(false, "git: \(error.localizedDescription)") }
        print(failures == 0 ? "All work checks passed." : "\(failures) work check(s) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}

/// Reads the sidebar's file the way a new launch does.
@MainActor
private enum ShellIndexCheck {
    static func archivedAfterRestart(_ id: String) -> Bool {
        let d = (try? JSONSerialization.jsonObject(with: Data(contentsOf: CodePaths.data.appendingPathComponent("projects.json")))) as? [String: Any]
        return (d?["archived"] as? [String])?.contains(id) == true
    }
}
