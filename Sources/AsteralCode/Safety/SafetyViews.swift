import AppKit
import AsteralBrand
import SwiftUI

/// A safety card in the conversation: the harness's own report of what a task changed, an undo record, or a pause
/// waiting for the user.
struct SafetyCard: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @State private var expanded = false
    @State private var hint = ""

    private var isLatestReport: Bool {
        session.record.items.last(where: { $0.kind == .safety && $0.safety != nil })?.id == item.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pause = session.pendingPause, pause.itemID == item.id {
                pauseBody(pause)
            } else if let r = item.safety, r.undoOf != nil {
                undoBody(r)
            } else if let r = item.safety {
                reportBody(r)
            } else {
                resolvedPause
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(session.pendingPause?.itemID == item.id ? Palette.butter : Palette.hairline,
                                                                  lineWidth: session.pendingPause?.itemID == item.id ? 2 : 1))
    }

    // MARK: Pause

    @ViewBuilder private func pauseBody(_ p: AgentSession.PendingPause) -> some View {
        Label(p.title, systemImage: "hand.raised.fill").font(Typo.label).foregroundStyle(Palette.ink)
        Text(LocalizedStringKey(p.detail)).font(Typo.caption).foregroundStyle(Palette.ink2).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        if p.allowsHint {
            HStack(spacing: 6) {
                TextField("A hint for Nova (what to try, what to ignore)…", text: $hint, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body).lineLimit(1...4)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Palette.sidebar))
                    .onSubmit { session.answerPause(true, hint: hint) }
                Button("Send hint") { session.answerPause(true, hint: hint) }.buttonStyle(PrimaryButtonStyle(height: 26))
                    .disabled(hint.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        HStack {
            Text("Paused: Nova waits for you.").font(Typo.caption).foregroundStyle(Palette.ink3)
            Spacer()
            Button(p.stopLabel) { session.answerPause(false) }.buttonStyle(SecondaryButtonStyle(height: 26)).keyboardShortcut(.escape, modifiers: [])
            if p.allowsHint {
                Button(p.continueLabel) { session.answerPause(true) }.buttonStyle(SecondaryButtonStyle(height: 26))
            } else {
                Button(p.continueLabel) { session.answerPause(true) }.buttonStyle(PrimaryButtonStyle(height: 26))
            }
        }
    }

    @ViewBuilder private var resolvedPause: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised").foregroundStyle(Palette.ink3)
            Text(item.title ?? "Paused").font(Typo.label).foregroundStyle(Palette.ink)
            Spacer()
            StatusPill(text: item.status == .done ? "You continued" : "Stopped", kind: .neutral)
        }
        if let o = item.output, expanded {
            Text(LocalizedStringKey(o)).font(Typo.caption).foregroundStyle(Palette.ink2).textSelection(.enabled)
        }
        Button(expanded ? "Hide details" : "Details") { expanded.toggle() }.buttonStyle(PlainLinkStyle())
    }

    // MARK: Undo record

    @ViewBuilder private func undoBody(_ r: ChangeReport) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(Palette.aquaInk)
            Text(item.title ?? "Undone").font(Typo.label).foregroundStyle(Palette.ink)
            Spacer()
        }
        if let o = item.output { Text(o).font(Typo.caption).foregroundStyle(Palette.ink2) }
        if r.checkpointID != nil {
            Button("Return to before this undo") { session.undoTask(r) }
                .buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
        }
    }

    // MARK: Report

    @ViewBuilder private func reportBody(_ r: ChangeReport) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist").foregroundStyle(Palette.ink2)
            Text("What changed").font(Typo.label).foregroundStyle(Palette.ink)
            Text(r.summary).font(Typo.caption).foregroundStyle(Palette.ink2)
            Spacer()
            if !r.deleted.isEmpty || !r.modified.isEmpty || !r.moved.isEmpty || !r.created.isEmpty {
                Button(expanded ? "Hide files" : "Show files") { expanded.toggle() }.buttonStyle(PlainLinkStyle())
            }
        }
        if !r.unrecoverable.isEmpty {
            warn("Not in the checkpoint (cloud-only or very large), so these can't be undone: " + list(r.unrecoverable), Palette.rose)
        }
        if !r.sensitive.isEmpty {
            warn("Runs later outside the sandbox (in your terminal, editor or git); check before using: " + list(r.sensitive), Palette.butter)
        }
        if !r.escapes.isEmpty {
            warn("You allowed \(r.escapes.count) command\(r.escapes.count == 1 ? "" : "s") outside the sandbox; their effects outside the project aren't tracked: " + r.escapes.map { "`\($0.prefix(60))`" }.joined(separator: ", "), Palette.butter)
        }
        if r.outsideAttempts > 0 {
            Text("Refused \(r.outsideAttempts) attempt\(r.outsideAttempts == 1 ? "" : "s") to reach outside the project, protected data or the sandbox (details in the safety journal).")
                .font(Typo.caption).foregroundStyle(Palette.ink2)
        }
        if !r.blockedHosts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Network blocked by the allowlist:").font(Typo.caption).foregroundStyle(Palette.ink2)
                ForEach(r.blockedHosts.prefix(8), id: \.self) { host in
                    HStack {
                        Text(host).font(Typo.mono).foregroundStyle(Palette.ink)
                        Spacer()
                        Button("Allow for this session") { session.allowHost(host) }.buttonStyle(PlainLinkStyle())
                    }
                }
            }
        }
        if expanded {
            VStack(alignment: .leading, spacing: 6) {
                group("Deleted", r.deleted, Palette.roseInk)
                group("Overwritten", r.modified, Palette.ink)
                group("Moved", r.moved.map { "\($0.from) → \($0.to)" }, Palette.ink)
                group("New", r.created, Palette.aquaInk)
                if r.truncated { Text("Long lists are cut here; the full report is in the checkpoint folder.").font(Typo.caption).foregroundStyle(Palette.ink3) }
                if !r.excluded.isEmpty {
                    Text("Not tracked (dependency and build folders): " + r.excluded.prefix(6).joined(separator: ", ") + (r.excluded.count > 6 ? "…" : ""))
                        .font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
        }
        HStack(spacing: 8) {
            Text("Measured by Asteral against the checkpoint taken before the task, not reported by the model.")
                .font(Typo.caption).foregroundStyle(Palette.ink3)
            Spacer()
            if isLatestReport, session.canUndoLastChange {
                Button("Undo last change") { session.undoLastChange() }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
            }
            if r.checkpointID != nil, r.total > 0 {
                Button("Undo task") { confirm("Undo this task?", "The project goes back to how it was before this task. What the task created goes to Asteral's trash, and you can return with the card the undo leaves.") { session.undoTask(r) } }
                    .buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
            }
            if isLatestReport, session.hasSessionCheckpoint {
                Button("Undo session") { confirm("Undo the whole session?", "The project goes back to how it was before this session's first task. Nothing is deleted: newer files go to Asteral's trash, and you can return with the card the undo leaves.") { session.undoSession() } }
                    .buttonStyle(SecondaryButtonStyle(height: 24)).disabled(session.running)
            }
        }
    }

    private func list(_ items: [String]) -> String {
        items.prefix(6).joined(separator: ", ") + (items.count > 6 ? " and \(items.count - 6) more" : "")
    }

    private func warn(_ text: String, _ color: Color) -> some View {
        Text(LocalizedStringKey(text)).font(Typo.caption).foregroundStyle(Palette.onPastel)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.7)))
    }

    @ViewBuilder private func group(_ title: String, _ items: [String], _ color: Color) -> some View {
        if !items.isEmpty {
            Text("\(title) (\(items.count))").font(Typo.label).foregroundStyle(Palette.ink2)
            ForEach(Array(items.prefix(60).enumerated()), id: \.offset) { _, f in
                Text(f).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(color).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            if items.count > 60 { Text("… \(items.count - 60) more").font(Typo.caption).foregroundStyle(Palette.ink3) }
        }
    }

    private func confirm(_ title: String, _ text: String, _ action: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "Undo")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { action() }
    }
}

/// Settings → Safety.
struct SafetySettings: View {
    @EnvironmentObject var settings: CodeSettings
    @State private var newHost = ""
    @State private var journalCheck: String?
    @State private var storeSize: String = "…"
    @State private var installStatus: String?
    @State private var installing = false
    @State private var refresh = 0

    var body: some View {
        Form {
            Section {
                LabeledContent("Sandbox") {
                    Text(Sandbox.available ? "macOS sandbox active for every command" : "sandbox-exec missing: commands won't run")
                        .foregroundStyle(Sandbox.available ? Palette.ink : Palette.roseInk)
                }
                LabeledContent("Checkpoints") { Text("Before every task, outside the agent's reach") }
            } header: { Text("Always on") } footer: {
                note("Commands, background jobs, checks, sub-agents and MCP servers run in a per-session macOS sandbox: writes only inside the project, credential stores and Asteral's own data unreadable, internet only through the allowlist below. The file tools never follow symlinks, back up what they overwrite, never replace on move, and delete into Asteral's trash. Leaving the sandbox or writing outside the project always asks you, once, in every mode. Unattended runs (Duo to-dos, scheduled tasks) never ask: they stop instead.")
            }
            Section {
                Toggle("Filter tool calls with Hugging Face SafeAgents (block mode)", isOn: $settings.safeAgents)
                Picker("Block at severity", selection: $settings.safeAgentsSeverity) {
                    Text("High (recommended)").tag("high")
                    Text("Critical only").tag("critical")
                }
                .disabled(!settings.safeAgents)
                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        Text(SafeAgentsGate.installed ? "Installed (\(String(SafeAgentsGate.commit.prefix(7))))" : "Not installed")
                            .foregroundStyle(SafeAgentsGate.installed || !settings.safeAgents ? Palette.ink : Palette.roseInk)
                        if !SafeAgentsGate.installed {
                            Button(installing ? "Installing…" : "Install") { installSafeAgents() }
                                .buttonStyle(SecondaryButtonStyle(height: 22)).disabled(installing)
                        }
                    }
                    .id(refresh)
                }
                if let installStatus { Text(installStatus).font(Typo.caption).foregroundStyle(Palette.ink2) }
            } header: { Text("SafeAgents") } footer: {
                note("A proxy between Nova and the model that checks every tool call before Asteral sees it, with Asteral's rules (scripts/safeagents/asteral_rules.py, also carried inside the app). Install downloads a pinned uv and SafeAgents into data/tools/safeagents, nothing outside the folder. credentials, exfiltration, disabling protections, writes outside the project and publishing are blocked; ordinary deletes are logged. It's a filter, not a sandbox. While it's on and not running, the agent doesn't start. Its call journal is in data/code/safety/safeagents.")
            }
            Section {
                ForEach(settings.networkAllow, id: \.self) { h in
                    HStack {
                        Text(h).font(Typo.mono)
                        Spacer()
                        Button("Remove") { settings.networkAllow.removeAll { $0 == h } }.buttonStyle(PlainLinkStyle())
                    }
                }
                HStack {
                    TextField("Add a host (example.com also allows its subdomains)", text: $newHost).textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add).buttonStyle(SecondaryButtonStyle(height: 24)).disabled(newHost.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("Network allowlist") } footer: {
                note("Always allowed: " + NetGate.defaultAllow.joined(separator: ", ") + ". Everything else is refused (locked workspaces get no internet at all). Refused hosts show on the task's report with an 'Allow for this session' button.")
            }
            Section {
                Stepper("Pause when one step deletes \(settings.massDeleteLimit) or more files", value: $settings.massDeleteLimit, in: 1...10_000, step: settings.massDeleteLimit < 50 ? 5 : 50)
                Stepper("…or changes \(settings.massChangeLimit) or more", value: $settings.massChangeLimit, in: 10...100_000, step: settings.massChangeLimit < 500 ? 50 : 500)
                Toggle("Pause when Nova repeats itself or makes no progress", isOn: $settings.loopDetection)
                Toggle("Notice when Nova's reasoning goes in circles and get it unstuck", isOn: $settings.reasoningLoopCheck)
                Stepper(settings.maxSteps == 0 ? "Step limit per message: off" : "Step limit per message: \(settings.maxSteps)", value: $settings.maxSteps, in: 0...1000, step: 10)
            } header: { Text("Pauses") } footer: {
                note("There is no cap on output length. Runaway loops are caught by noticing repeated identical calls or a long run with nothing new tried and nothing changed; Nova then pauses and asks you. Reasoning that goes in circles (the same sentences or word sequences over and over) is stopped and retried: first with a short thinking limit, then restarted with a summary, Medium effort and a repetition penalty, then you're asked (act now, give a hint, or stop). The step limit is optional and off by default.")
            }
            Section {
                Stepper(settings.checkpointDays == 0 ? "Keep task checkpoints: forever" : "Keep task checkpoints: \(settings.checkpointDays) days", value: $settings.checkpointDays, in: 0...365)
                LabeledContent("Safety data") { Text(storeSize) }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([SafetyStore.root]) }.buttonStyle(SecondaryButtonStyle(height: 24))
                    Button("Verify journal") { journalCheck = Journal.verify() ?? "Intact: every entry's hash chain checks out." }.buttonStyle(SecondaryButtonStyle(height: 24))
                    Button("Empty trash and backups…", role: .destructive) { emptyTrash() }.buttonStyle(SecondaryButtonStyle(height: 24))
                }
                if let journalCheck { Text(journalCheck).font(Typo.caption).foregroundStyle(Palette.ink2) }
            } header: { Text("Recovery") } footer: {
                note("Everything is in data/code/safety inside the Asteral folder: journal (append-only, hash-chained), trash, backups, checkpoints. Only you can empty the trash and backups; the agent has no tool for it and its sandbox can't reach the folder. See SECURITY.md for how to recover by hand.")
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .task {
            let s = await Task.detached { SafetyStore.size(of: SafetyStore.root) }.value
            storeSize = ByteCountFormatter.string(fromByteCount: s, countStyle: .file)
        }
    }

    /// Pinned uv and SafeAgents into data/tools/safeagents (about 150 MB with its private Python).
    private func installSafeAgents() {
        installing = true
        installStatus = "Starting…"
        Task {
            do { try await SafeAgentsGate.install { installStatus = $0 }; installStatus = "Installed." }
            catch { installStatus = error.localizedDescription }
            installing = false
            refresh += 1
        }
    }

    private func add() {
        let h = newHost.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !h.isEmpty, !settings.networkAllow.contains(h) else { return }
        settings.networkAllow.append(h)
        Journal.shared.log("user.network_allow", ["host": h])
        newHost = ""
    }

    private func emptyTrash() {
        let a = NSAlert()
        a.messageText = "Empty Asteral's trash and backups?"
        a.informativeText = "Files the agent deleted and the backups of files it overwrote are removed for good. Checkpoints and the journal are kept."
        a.alertStyle = .critical
        a.addButton(withTitle: "Empty")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { SafetyStore.emptyTrash() }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
    }
}

/// At launch: an undo the app was in the middle of when it stopped.
enum SafetyRecovery {
    @MainActor
    static func checkInterrupted() {
        for intent in Checkpoints.pendingIntents() {
            let a = NSAlert()
            a.messageText = "An undo was interrupted"
            a.informativeText = "Asteral stopped while putting \((intent.project as NSString).lastPathComponent) back (started \(intent.started.formatted(date: .abbreviated, time: .shortened))). Some files may be restored and others not yet. Finish the undo, or return the folder to how it was just before it."
            a.addButton(withTitle: "Finish the undo")
            a.addButton(withTitle: "Return to before the undo")
            a.addButton(withTitle: "Decide later")
            let r = a.runModal()
            guard r != .alertThirdButtonReturn else { continue }
            do { try Checkpoints.resolve(intent, finish: r == .alertFirstButtonReturn) } catch {
                let e = NSAlert(); e.messageText = "Couldn't resolve it"; e.informativeText = error.localizedDescription; e.runModal()
            }
        }
    }
}
