import AsteralBrand
import SwiftUI

/// Streams the gateway's live numbers (/asteral/metrics/stream), reconnecting when the gateway comes back.
@MainActor
final class MetricsFeed: ObservableObject {
    @Published var snapshot = MetricsSnapshot()
    @Published var connected = false
    private var task: Task<Void, Never>?
    /// Snapshots show demo numbers instead of a live feed.
    nonisolated(unsafe) static var demo: MetricsSnapshot?

    func start(_ engine: EngineConnection) {
        if let demo = Self.demo { snapshot = demo; connected = true; return }
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                // The live numbers come from Asteral's gateway.
                if engine.external {
                    self?.connected = false
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    continue
                }
                var request = engine.authorized(engine.base.appendingPathComponent("asteral/metrics/stream"))
                request.timeoutInterval = 3600
                if let (bytes, _) = try? await URLSession.shared.bytes(for: request) {
                    self?.connected = true
                    do {
                        for try await line in bytes.lines where line.hasPrefix("data: ") {
                            if let s = try? JSONDecoder().decode(MetricsSnapshot.self, from: Data(line.dropFirst(6).utf8)) { self?.snapshot = s }
                        }
                    } catch {}
                }
                self?.connected = false
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() { task?.cancel(); task = nil }
}

/// Library → Dashboard (⌥⌘8): the engine and gateway live, plus the agent in the current session.
struct DashboardPage: View {
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @StateObject private var feed = MetricsFeed()

    var body: some View {
        VStack(spacing: 0) {
            LibraryHeader(title: "Dashboard", subtitle: feed.connected ? "Live from Asteral's gateway" : "Waiting for Asteral's gateway…") { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    EngineDashboard(feed.snapshot)
                    if let s = app.current { AgentPanel(session: s, context: engine.context) }
                }
                .padding(20)
            }
        }
        .onAppear { feed.start(engine) }
        .onDisappear { feed.stop() }
    }
}

private struct AgentPanel: View {
    @ObservedObject var session: AgentSession
    let context: Int

    var body: some View {
        let tools = session.record.items.filter { $0.kind == .tool }
        let failures = tools.filter { $0.status == .failed }.count
        DashPanel("Agent · \(session.record.title)") {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let start = session.record.items.last { $0.kind == .user }?.date
                        Text(session.running && start != nil ? "Working · \(Elapsed.text(ctx.date.timeIntervalSince(start!)))" : "Idle")
                            .font(Typo.label).foregroundStyle(Palette.ink)
                    }
                    if let e = session.turnEffort { Text("Effort this turn: \(e.title)").font(Typo.caption).foregroundStyle(Palette.ink2) }
                    MeterRow(title: "Context used", fraction: context > 0 ? Double(session.record.promptTokens) / Double(context) : nil,
                             figure: "\(session.record.promptTokens.formatted()) of \(context.formatted())")
                        .frame(width: 260)
                    Text("Verify: \(session.verifyStats.fixRounds) fix rounds · \(session.verifyStats.quickFailures) quick-check failures · \(session.verifyStats.repeats) repeats")
                        .font(Typo.caption).foregroundStyle(Palette.ink2)
                    Text("\(tools.count) tool calls · \(failures) failed").font(Typo.caption).foregroundStyle(Palette.ink2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recent tool calls").font(Typo.caption).foregroundStyle(Palette.ink2)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                        ForEach(tools.suffix(8)) { t in
                            GridRow {
                                Text(t.title ?? t.toolName ?? "tool").font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(t.durationMs.map { $0 >= 1000 ? String(format: "%.1f s", $0 / 1000) : String(format: "%.0f ms", $0) } ?? "…")
                                    .font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                                Label(t.status == .failed ? "failed" : t.status == .denied ? "denied" : "ok",
                                      systemImage: t.status == .failed ? "xmark.circle" : t.status == .denied ? "hand.raised" : "checkmark.circle")
                                    .font(Typo.caption).foregroundStyle(t.status == .failed ? Palette.roseInk : Palette.ink2)
                            }
                        }
                    }
                    if tools.isEmpty { Text("None yet").font(Typo.caption).foregroundStyle(Palette.ink3) }
                }
                Spacer(minLength: 0)
            }
        }
    }
}
