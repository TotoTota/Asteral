import AppKit
import AsteralBrand
import SwiftUI

/// Under the Changes list: commit, push and a pull request, each only when you click it.
struct GitBar: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var state: GitWork.State?
    @State private var toMerge = 0
    @State private var github = false
    @State private var pr: GitWork.PullRequest?
    @State private var form: Form?
    @State private var message = ""
    @State private var details = ""
    @State private var chosen: Set<String> = []
    @State private var busy: String?
    @State private var problem: String?
    @State private var done: String?
    @State private var confirmMerge = false
    enum Form { case commit, pull }

    private var root: URL { session.workspace.root }
    /// The files this session changed, as git lists them.
    private var mine: Set<String> {
        guard let top = state?.top else { return [] }
        let base = SafetyStore.canonical(top) + "/"
        return Set(session.changes.map { SafetyStore.canonical($0.path) }.filter { $0.hasPrefix(base) }.map { String($0.dropFirst(base.count)) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let s = state {
                if form == .commit { commitForm(s) } else if form == .pull { pullForm(s) } else { summary(s) }
                if let problem { Text(problem).font(Typo.caption).foregroundStyle(Palette.roseInk).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if let done { Text(done).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(state == nil ? 0 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.sidebar)
        .overlay(alignment: .top) { if state != nil { Rectangle().fill(Palette.hairline).frame(height: 1) } }
        .task(id: "\(session.filesVersion)|\(session.running)|\(root.path)") { await refresh() }
        // The checks of an open pull request, while this pane is showing.
        .task(id: "\(pr?.number ?? 0)|\(pr?.running ?? 0)") {
            guard let p = pr, p.running > 0, let s = state else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { return }
                pr = await Task.detached { GitWork.pullRequest(s) }.value ?? pr
            }
        }
        .confirmationDialog("Bring this session's work into “\(session.record.worktree?.base ?? "")”?", isPresented: $confirmMerge) {
            Button("Bring into project") { mergeWork() }
        } message: { Text("Its \(toMerge) commit\(toMerge == 1 ? "" : "s") join the project's branch on this Mac. Nothing is pushed.") }
    }

    private func summary(_ s: GitWork.State) -> some View {
        HStack(spacing: 8) {
            Label(s.branch.isEmpty ? "No branch" : s.branch, systemImage: "arrow.triangle.branch").font(Typo.caption).foregroundStyle(Palette.ink2)
                .lineLimit(1).truncationMode(.middle).help("Git branch")
            if let pr {
                Button { if let u = URL(string: pr.url) { NSWorkspace.shared.open(u) } } label: {
                    Text("Pull request \(pr.number)\(pr.checks.isEmpty ? "" : " · \(pr.checks)")").font(Typo.caption.weight(.medium))
                        .foregroundStyle(pr.failed > 0 ? Palette.roseInk : Palette.onPastel)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Capsule().fill(pr.failed > 0 ? Palette.rose : pr.running > 0 ? Palette.butter : Palette.aqua))
                }
                .buttonStyle(.plain).help("Open it in your browser")
            }
            Spacer(minLength: 6)
            if let busy { ProgressView().controlSize(.mini); Text(busy).font(Typo.caption).foregroundStyle(Palette.ink2) } else {
                if toMerge > 0 { Button("Bring into project…") { confirmMerge = true }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running || !s.files.isEmpty)
                    .help(s.files.isEmpty ? "Merge this session's commits into the project's branch" : "Commit the changes first") }
                if s.remote != nil, s.unpushed > 0 { Button("Push \(s.unpushed)") { push(s) }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running).help("Send \(s.unpushed) commit\(s.unpushed == 1 ? "" : "s") to \(s.remote ?? "the remote")") }
                if github, pr == nil, s.unpushed == 0, !["main", "master", ""].contains(s.branch) {
                    Button("Pull request…") { message = session.record.title; details = ""; form = .pull; clear() }.buttonStyle(SecondaryButtonStyle(height: 24))
                }
                if !s.files.isEmpty {
                    Button("Commit…") {
                        let m = mine.intersection(s.files.map(\.path))
                        chosen = m.isEmpty ? Set(s.files.map(\.path)) : m
                        message = session.record.title == "New session" ? "" : session.record.title
                        form = .commit; clear()
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 24)).disabled(session.running)
                    .help(session.running ? "Wait until Nova is done" : "Choose files and write a message")
                }
            }
        }
        .frame(minHeight: 24)
    }

    private func commitForm(_ s: GitWork.State) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("What changed?", text: $message, axis: .vertical).textFieldStyle(.plain).font(Typo.body).lineLimit(1...5)
                Button("Suggest") { suggest(s) }.buttonStyle(SecondaryButtonStyle(height: 22)).disabled(busy != nil || chosen.isEmpty || app.engine.state != .ready)
                    .help("Nova writes the message from the changes")
            }
            .padding(9).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(s.files) { f in
                        Toggle(isOn: Binding(get: { chosen.contains(f.path) }, set: { if $0 { chosen.insert(f.path) } else { chosen.remove(f.path) } })) {
                            HStack(spacing: 6) {
                                Text(f.path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                                Text(f.status == "??" || f.status == "A" ? "new" : f.status.contains("D") ? "deleted" : "").font(Typo.caption).foregroundStyle(Palette.ink3)
                                if !mine.contains(f.path) { Text("not from this session").font(Typo.caption).foregroundStyle(Palette.ink3) }
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 130).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                if let busy { ProgressView().controlSize(.mini); Text(busy).font(Typo.caption).foregroundStyle(Palette.ink2) }
                Button("Cancel") { form = nil; clear() }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(busy != nil)
                Button("Commit \(chosen.count) file\(chosen.count == 1 ? "" : "s")") { commit(s) }.buttonStyle(PrimaryButtonStyle(height: 24))
                    .disabled(busy != nil || chosen.isEmpty || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func pullForm(_ s: GitWork.State) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Title", text: $message).textFieldStyle(.roundedBorder)
            TextField("Description (optional)", text: $details, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
            HStack(spacing: 8) {
                Text("Others who can see the repository will see it.").font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                if let busy { ProgressView().controlSize(.mini); Text(busy).font(Typo.caption).foregroundStyle(Palette.ink2) }
                Button("Cancel") { form = nil; clear() }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(busy != nil)
                Button("Open pull request") {
                    let title = message, body = details, base = session.record.worktree?.base
                    run("Opening…") { _ = try GitWork.openPullRequest(s, title: title, body: body, base: base); return nil }
                }
                .buttonStyle(PrimaryButtonStyle(height: 24)).disabled(busy != nil || message.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: Actions

    private func clear() { problem = nil; done = nil }

    private func refresh() async {
        let root = self.root, w = session.record.worktree, since = session.record.created
        let s = await Task.detached { GitWork.state(root) }.value
        guard !Task.isCancelled else { return }
        state = s
        toMerge = s == nil || w == nil ? 0 : await Task.detached { GitWork.ahead(root, w!.branch, of: w!.base) }.value
        guard let s, s.remote != nil, GitWork.gh != nil else { return }
        let (ready, found) = await Task.detached { () -> (Bool, GitWork.PullRequest?) in
            let r = GitWork.ghReady(s, since: since)
            return (r, r ? GitWork.pullRequest(s) : nil)
        }.value
        guard !Task.isCancelled else { return }
        github = ready; pr = found
    }

    /// Runs one git step off the main thread; the returned text is shown.
    private func run(_ label: String, _ work: @escaping @Sendable () throws -> String?) {
        clear()
        busy = label
        Task {
            let r = await Task.detached { Result { try work() } }.value
            busy = nil
            switch r {
            case .success(let note): done = note; form = nil; session.filesVersion += 1
            case .failure(let e): problem = e.localizedDescription
            }
            await refresh()
        }
    }

    private func commit(_ s: GitWork.State) {
        let files = Array(chosen).sorted(), text = message
        run("Committing…") { "Committed \(files.count) file\(files.count == 1 ? "" : "s") as \(try GitWork.commit(s, files: files, message: text))." }
    }
    private func push(_ s: GitWork.State) {
        let since = session.record.created
        run("Pushing…") { try GitWork.push(s, since: since) ?? "Pushed to \(s.remote ?? "the remote")." }
    }
    private func mergeWork() {
        guard let w = session.record.worktree else { return }
        let project = URL(fileURLWithPath: session.record.project)
        run("Bringing it over…") { try GitWork.merge(w, project: project); return "This session's work is in the project now." }
    }
    private func suggest(_ s: GitWork.State) {
        let files = Array(chosen).sorted(), top = URL(fileURLWithPath: s.top)
        clear(); busy = "Writing…"
        Task {
            let diff = await Task.detached { GitWork.diff(top, files: files) }.value
            if let t = await session.commitMessage(files: files, diff: diff) { message = t } else { problem = "Nova couldn't write a message just now." }
            busy = nil
        }
    }
}

extension CodeApp {
    /// Gives a session that hasn't started its own copy of the project (or takes it back).
    func setOwnCopy(_ s: AgentSession, _ on: Bool) async throws {
        guard s.record.items.isEmpty, !s.running, s.record.purpose == "code", (s.record.worktree != nil) != on else { return }
        let project = URL(fileURLWithPath: s.record.project)
        var r = s.record
        if on {
            let words = s.draft.split(separator: " ").prefix(5).joined(separator: " ")
            r.worktree = try await Task.detached { try GitWork.addWorktree(project: project, name: words) }.value
        } else if let w = r.worktree {
            try await Task.detached { try GitWork.removeWorktree(w, project: project) }.value
            r.worktree = nil
        }
        r.systemPrompt = nil; r.systemKey = nil
        SessionStore.save(r)
        let draft = s.draft, attachments = s.attachments
        let wasBeside = beside?.id == r.id, wasCurrent = current?.id == r.id
        forget(r.id)
        if let i = sessions.firstIndex(where: { $0.id == r.id }) { sessions[i] = r }
        let n = liveSession(r)
        n.draft = draft
        n.attachments = attachments
        if wasBeside { beside = n } else if wasCurrent { select(r.id); openFiles = []; activeFile = nil }
    }

    /// Before a session goes: its copy goes too. When it holds work the project doesn't have, you decide. False: keep the session.
    func removeCopy(_ r: SessionRecord) -> Bool {
        guard let w = r.worktree, FileManager.default.fileExists(atPath: w.path) else { return true }
        let left = GitWork.leftovers(w), project = URL(fileURLWithPath: r.project)
        if left.files > 0 || left.commits > 0 {
            let a = NSAlert()
            a.messageText = "This session's copy has work your project doesn't have"
            let parts = [left.files > 0 ? "\(left.files) file\(left.files == 1 ? "" : "s") not committed" : nil, left.commits > 0 ? "\(left.commits) commit\(left.commits == 1 ? "" : "s") on “\(w.branch)”" : nil].compactMap { $0 }
            a.informativeText = parts.joined(separator: " and ") + ". Uncommitted files are gone for good if you delete the copy; commits stay on their branch."
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Delete the chat, keep the copy")
            a.addButton(withTitle: "Delete both").hasDestructiveAction = true
            switch a.runModal() {
            case .alertSecondButtonReturn: return true
            case .alertThirdButtonReturn: break
            default: return false
            }
        }
        TerminalView.end(w.path)
        do { try GitWork.removeWorktree(w, project: project, force: left.files > 0) } catch {
            let a = NSAlert(); a.messageText = "The copy couldn't be removed"; a.informativeText = "\(error.localizedDescription)\nIt's in \(w.path)."; a.runModal()
        }
        return true
    }
}
