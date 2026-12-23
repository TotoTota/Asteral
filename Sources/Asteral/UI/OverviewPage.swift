import AsteralBrand
import SwiftUI

struct OverviewPage: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let notice = app.notice { Banner(text: notice, dismiss: { app.notice = nil }) }
                if let error = app.gatewayError { Banner(text: error, kind: .error, dismiss: { app.gatewayError = nil }) }
                if case .failed(let message) = app.phase { Banner(text: message, kind: .error, action: ("Try again", { app.ignite() })) }
                if app.needsRestart {
                    Banner(text: "Model, context, memory or vision changed. Restart the engine to apply.", action: ("Restart", { app.restart() }))
                }

                HStack(alignment: .top, spacing: 16) {
                    HeroCard().frame(width: 250)
                    VStack(spacing: 16) {
                        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                            GridRow {
                                Stat(label: "Decode", value: app.decodeRate.map { String(format: "%.0f", $0) } ?? "—", unit: "tok/s")
                                Stat(label: "Prefill", value: app.prefillRate.map { String(format: "%.0f", $0) } ?? "—", unit: "tok/s")
                            }
                            GridRow {
                                Stat(label: "Context", value: MemoryPlanner.formatTokens(app.servedContext ?? settings.contextTokens), unit: "tokens")
                                Stat(label: "Memory plan", value: String(format: "%.1f", app.plan.usedBytes / MemoryPlanner.gib), unit: "GB")
                            }
                        }
                        EndpointCard()
                    }
                }

                LiveCard()
                EffortCard()
                ContextCard()
                RAMCard()
                ActivityCard()
            }
            .padding(24)
        }
        .scrollIndicators(.automatic)
    }
}

private struct HeroCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 12) {
            if settings.showNova {
                Nova(mood: app.novaMood, effort: app.displayEffort, size: 132)
                    .padding(.top, 4)
            } else {
                Image(systemName: "sparkle").font(.system(size: 54, weight: .light)).foregroundStyle(Palette.lilacStrong)
                    .frame(height: 132)
            }
            VStack(spacing: 4) {
                Text(app.statusLine).font(Typo.title).foregroundStyle(Palette.ink).multilineTextAlignment(.center)
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).lineLimit(2)
            }
            if settings.modelChoice.spec.splashSupported {
                Menu {
                    Picker("Engine", selection: $settings.engineChoice) {
                        ForEach(EngineChoice.allCases) { c in
                            Text(c == .auto ? "Auto (\(app.engineKind(for: c).title))" : c.title).tag(c)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Engine: \(settings.engineChoice == .auto ? "Auto · " : "")\(app.engineKind.title)", systemImage: "cpu")
                        .font(Typo.caption)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .tint(Palette.ink2)
                .disabled(app.isBusy)
                .help("Which engine runs the model. Takes effect when the engine restarts.")
            }
            if case .transfer(_, let r, let t, let rate) = app.activity, t > 0 {
                VStack(spacing: 4) {
                    ProgressView(value: Double(r), total: Double(t)).tint(Palette.lilacStrong)
                    Text("\(formatBytes(r)) of \(formatBytes(t))\(rate > 0 ? " · \(formatBytes(Int64(rate)))/s" : "")")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }

    private var subtitle: String {
        switch app.phase {
        case .stopped where !app.modelOnDisk:
            return "\(ModelBrand.of(settings.modelChoice.rawValue).title) · \(Catalog.displayName) \(Catalog.variant) · \(formatBytes(app.downloadSizeRemaining)) to download"
        case .starting:
            return app.logTail.last.map { String($0.prefix(90)) } ?? "Loading the model into memory"
        case .ready:
            return "\(ModelBrand.of(settings.modelChoice.rawValue).title) · \(Catalog.displayName) \(Catalog.variant)" + (app.runningEngine.map { " on \($0.title)" } ?? "")
        default:
            return "\(ModelBrand.of(settings.modelChoice.rawValue).title) · \(Catalog.displayName) \(Catalog.variant)"
        }
    }
}

private struct EndpointCard: View {
    @EnvironmentObject var app: AppState
    @State private var copied: String?

    var body: some View {
        let base = app.settings.gatewayBase
        Card("Local endpoint", accessory: AnyView(
            StatusPill(text: app.isReady ? "Live" : "Offline", kind: app.isReady ? .ready : .neutral)
        )) {
            VStack(spacing: 0) {
                row("OpenAI", "\(base)/v1")
                Divider().overlay(Palette.hairline)
                row("Anthropic", base)
                Divider().overlay(Palette.hairline)
                row("Model", Catalog.servedName, note: "Key: \(app.settings.clientKey)")
            }
        }
    }

    private func row(_ label: String, _ value: String, note: String? = nil) -> some View {
        HStack(spacing: 12) {
            Text(label).font(Typo.label).foregroundStyle(Palette.ink2).frame(width: 74, alignment: .leading)
            Text(value).font(Typo.mono).foregroundStyle(Palette.ink).textSelection(.enabled).lineLimit(1)
            if let note { Text(note).font(Typo.caption).foregroundStyle(Palette.ink3) }
            Spacer(minLength: 8)
            Button(copied == value ? "Copied" : "Copy") {
                Harnesses.copy(value)
                copied = value
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { if copied == value { copied = nil } }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(.vertical, 8)
    }
}

private struct EffortCard: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var app: AppState

    var body: some View {
        Card("Reasoning effort", accessory: AnyView(
            Toggle("Apply to all harnesses", isOn: $settings.enforceEffort)
                .toggleStyle(.switch).controlSize(.mini).font(Typo.caption).foregroundStyle(Palette.ink2)
                .tint(Palette.lilacStrong)
                .help("Every request uses this effort, whatever the client asks for. Requests that turn thinking off stay off.")
        )) {
            HStack(spacing: 12) {
                Text(settings.effort.title)
                    .font(Typo.label).foregroundStyle(Palette.onPastel)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Palette.lilac))
                Text(settings.effort.blurb + (settings.capThinking && settings.effort.thinkingBudget != nil
                     ? ", thinking capped at \(MemoryPlanner.formatTokens(settings.effort.thinkingBudget!)) tokens." : "."))
                    .font(Typo.body).foregroundStyle(Palette.ink2)
                Spacer()
                Text("Change it in the header").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            if settings.effort.isAuto, !Catalog.model.supportsAuto {
                Text("Auto is off for \(Catalog.displayName): it runs every task at XHigh (0.9). Pick Low or Medium in the header to use less.")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            } else if settings.effort.isAuto {
                HStack(spacing: 8) {
                    if let d = app.effortDecisions.first {
                        Text("Last turn: \(d.decision.level.title)").font(Typo.label).foregroundStyle(Palette.ink)
                        Text(d.decision.reason).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                    } else {
                        Text("Auto decides once per user turn and keeps that level through the turn's tool calls.")
                            .font(Typo.caption).foregroundStyle(Palette.ink3)
                    }
                    Spacer(minLength: 8)
                    Text("Next turn:").font(Typo.caption).foregroundStyle(Palette.ink3)
                    ForEach(Effort.levels) { e in
                        Button(e.title) { app.nextTurnOverride = app.nextTurnOverride == e ? nil : e }
                            .buttonStyle(.plain).font(Typo.caption.weight(.medium))
                            .padding(.horizontal, 8).frame(height: 22)
                            .foregroundStyle(app.nextTurnOverride == e ? Palette.onPastel : Palette.ink2)
                            .background(Capsule().fill(app.nextTurnOverride == e ? Palette.lilac : Palette.sidebar))
                            .help("Use \(e.title) for the next user turn only, then go back to Auto")
                    }
                }
            }
        }
    }
}

private struct ContextCard: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    /// Up to the model's own maximum (Qwen 256K; Inkling 2 Mini 1M, from its GGUF). The memory plan still decides what fits.
    private var presets: [Int] {
        Catalog.nativeContext > 262_144 ? [32_768, 65_536, 135_168, 262_144, 524_288, 1_048_576].filter { $0 <= Catalog.nativeContext }
            : [32_768, 65_536, 98_304, 135_168, 196_608, 262_144].filter { $0 <= Catalog.nativeContext }
    }

    var body: some View {
        let plan = app.plan
        Card("Context and memory", accessory: AnyView(fitPill(plan))) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(MemoryPlanner.formatTokens(settings.contextTokens)).font(Typo.number(26)).foregroundStyle(Palette.ink)
                Text("tokens").font(Typo.body).foregroundStyle(Palette.ink2)
                Spacer()
                Text("\(MemoryPlanner.formatGiB(plan.usedBytes)) of \(MemoryPlanner.formatGiB(plan.budgetBytes))")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
            }
            Slider(value: Binding(get: { Double(settings.contextTokens) },
                                  set: { settings.contextTokens = Int($0 / 4096) * 4096 }),
                   in: 16_384...Double(max(32_768, Catalog.nativeContext)))
                .tint(Palette.lilacStrong)
            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { p in
                    let on = settings.contextTokens == p
                    Button(MemoryPlanner.formatTokens(p)) { settings.contextTokens = p }
                        .buttonStyle(.plain)
                        .font(Typo.caption.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .foregroundStyle(on ? Palette.onPastel : Palette.ink2)
                        .background(Capsule().fill(on ? Palette.lilac : Palette.sidebar))
                }
                Spacer()
                Button("Largest that fits: \(MemoryPlanner.formatTokens(plan.maxContext))") {
                    settings.contextTokens = max(16_384, plan.maxContext / 4096 * 4096)
                }
                .buttonStyle(PlainLinkStyle())
            }
            Toggle(isOn: $settings.autoContext) {
                Text("Auto context: if this much doesn't fit when the engine starts, use the largest context that does")
                    .font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            .toggleStyle(.checkbox)
            MemoryBar(plan: plan, ceilingBytes: settings.memoryCeilingGB * MemoryPlanner.gib)
            if let s = app.engine.isRunning ? app.streamingNow : (plan.streamedLayers > 0 ? plan : nil) {
                Label(MemoryBar.streamingNote(s), systemImage: "internaldrive")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if settings.autoContext, !app.engine.isRunning, !plan.fits || app.freeMemoryBlocker() != nil {
                Label(autoContextNote(plan), systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            } else if let blocker = app.freeMemoryBlocker(), !app.engine.isRunning {
                Label(blocker, systemImage: "exclamationmark.triangle")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if let note = app.visionNote {
                Label(note, systemImage: "photo").font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            if app.gpuBelowCeiling, !app.engine.isRunning {
                HStack(spacing: 10) {
                    Text("macOS gives the GPU \(MemoryPlanner.formatGiB(Double(app.hardware.gpuBudgetBytes))) of your \(MemoryPlanner.formatGiB(settings.memoryCeilingGB * MemoryPlanner.gib)) ceiling. \(app.needsGPULimitRaise ? "This setup needs more." : "Optional:") Raise it to the full ceiling with your Mac password (resets on restart).")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Raise GPU limit") { app.openGPULimitHelper() }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    /// What Auto context will do at the next start, estimated from the current measurement (the start confirms it).
    private func autoContextNote(_ plan: MemoryPlan) -> String {
        var estimate = plan.maxContext
        estimate = min(estimate, MemoryPlanner.freeMemoryPlan(plan, availableBytes: MemoryPlanner.plannedAvailableBytes, vision: app.visionOn).maxContext)
        let context = min(settings.contextTokens, estimate) / 4096 * 4096
        guard context >= 16_384 else {
            return "Not even 16K of context fits under your memory ceiling and this Mac's GPU limit\(settings.vision ? ". Turn off Vision input or choose a smaller model." : ". Choose a smaller model.")"
        }
        return "\(MemoryPlanner.formatTokens(settings.contextTokens)) doesn't fit under your memory ceiling and this Mac's GPU limit, so Auto context will start with about \(MemoryPlanner.formatTokens(context))\(Catalog.activeLlamaDraft != nil ? " (or the full context without the draft model, if that fits)" : "")."
    }

    private func fitPill(_ plan: MemoryPlan) -> some View {
        if plan.fits { return StatusPill(text: plan.streamedLayers > 0 ? "Fits · streaming experts" : "Fits GPU limit", kind: .ready) }
        if app.needsGPULimitRaise { return StatusPill(text: "Needs more GPU memory", kind: .busy) }
        return StatusPill(text: "Too large", kind: .error)
    }
}

struct MemoryBar: View {
    let plan: MemoryPlan
    /// The memory ceiling, the whole width of the bar; the GPU's share of it is marked when macOS gives less.
    let ceilingBytes: Double
    /// Up to here the Mac keeps a margin (`MemoryPlanner.comfortableBytes`): a dashed mark, not a limit.
    private var comfortableBytes: Double { MemoryPlanner.comfortableBytes(limit: plan.budgetBytes) }

    private var limitText: String {
        let limit = plan.budgetBytes < ceilingBytes - 0.05 * MemoryPlanner.gib
            ? "│ GPU limit \(MemoryPlanner.formatGiB(plan.budgetBytes)) · Ceiling \(MemoryPlanner.formatGiB(ceilingBytes))"
            : "│ Ceiling \(MemoryPlanner.formatGiB(ceilingBytes))"
        return "┆ Comfortable \(MemoryPlanner.formatGiB(comfortableBytes)) · " + limit
    }

    /// With llama.cpp some weights stay in system RAM, not GPU memory (Inkling's BF16 token embedding), so the
    /// bar's Weights is less than the file; the legend says how much more there is.
    static func hostNote(_ s: MemoryPlan.Slice, plan: MemoryPlan) -> String {
        let host = plan.engine == .llama ? Catalog.model.llamaHostWeightBytes : 0
        return s.id == "weights" && host > 0 ? " (+\(MemoryPlanner.formatGiB(host)) in RAM)" : ""
    }

    /// What expert streaming does with this plan, for the Overview.
    static func streamingNote(_ p: MemoryPlan) -> String {
        let layers = Catalog.model.streamLayers
        if Catalog.model.streamsDenseFFN {
            return "Running the feed-forward weights of \(p.streamedLayers) of \(layers) layers (\(MemoryPlanner.formatGiB(p.streamedBytes))) on the CPU from RAM so the model fits under the GPU limit. Answers are slower the more layers move; Raise GPU limit or closing apps lets fewer move."
        }
        return "Streaming the experts of \(p.streamedLayers) of \(layers) layers (\(MemoryPlanner.formatGiB(p.streamedBytes))) from the SSD so the model fits: they stay in the model file, macOS keeps what it can in RAM, and the CPU runs them. Answers are slower the more layers stream; closing apps lets fewer stream."
    }

    static func weightsHelp(plan: MemoryPlan) -> String {
        let file = Double(Catalog.model.target.size)
        var t = "The model file is \(String(format: "%.1f", file / 1e9)) GB (\(MemoryPlanner.formatGiB(file)) in the 1,024-based units this bar uses)."
        if plan.engine == .llama, Catalog.model.llamaHostWeightBytes > 0 {
            t += " \(MemoryPlanner.formatGiB(Catalog.model.llamaHostWeightBytes)) of it, the token embedding, stays in system RAM; the bar counts what the GPU holds."
        }
        return t
    }

    static func color(_ id: String) -> Color {
        switch id {
        case "weights": return Palette.lilac
        case "draft": return Palette.butter
        case "state": return Palette.ink3.opacity(0.45)
        case "vision": return Palette.rose
        default: return Palette.aqua
        }
    }

    var body: some View {
        let scale = max(ceilingBytes, plan.budgetBytes, plan.usedBytes)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Palette.sidebar)
                    HStack(spacing: 2) {
                        ForEach(plan.slices) { s in
                            RoundedRectangle(cornerRadius: 3).fill(Self.color(s.id))
                                .frame(width: max(2, geo.size.width * s.bytes / scale - 2))
                        }
                    }
                    Path { p in p.move(to: CGPoint(x: 1, y: 0)); p.addLine(to: CGPoint(x: 1, y: 16)) }
                        .stroke(Palette.ink2, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        .frame(width: 2, height: 16)
                        .offset(x: geo.size.width * comfortableBytes / scale - 1)
                    Rectangle().fill(Palette.ink2).frame(width: 1.5, height: 16)
                        .offset(x: geo.size.width * plan.budgetBytes / scale - 1)
                }
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                ForEach(plan.slices) { s in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(s.id)).frame(width: 9, height: 9)
                        Text("\(s.label) \(MemoryPlanner.formatGiB(s.bytes))" + Self.hostNote(s, plan: plan)).font(Typo.caption).foregroundStyle(Palette.ink2)
                            .help(s.id == "weights" ? Self.weightsHelp(plan: plan) : "")
                    }
                }
            }
            Text(limitText).font(Typo.caption).foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .help("Comfortable is 1 GB below the limit, so there is room to spare. Asteral can still use everything up to the limit.")
        }
    }
}

private struct ActivityCard: View {
    @EnvironmentObject var app: AppState
    @State private var showLog = false

    var body: some View {
        Card("Activity", accessory: AnyView(
            Button(showLog ? "Hide engine log" : "Show engine log") { showLog.toggle() }.buttonStyle(PlainLinkStyle())
        )) {
            if let p = app.lastPromptTokens {
                Label("Last prompt \(p.formatted()) tokens" + (app.lastCachedTokens.map { ", \($0.formatted()) from cache" } ?? ""),
                      systemImage: "text.alignleft")
                    .font(Typo.body).foregroundStyle(Palette.ink)
            }
            if app.compactions.isEmpty {
                Text(app.settings.compactionEnabled
                     ? "Auto-compaction is on. When a session reaches \(Int(app.settings.compactTrigger * 100))% of the window, Nova folds older turns into a summary."
                     : "Auto-compaction is off.")
                    .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(app.effortDecisions.prefix(3)) { e in
                HStack(spacing: 8) {
                    Image(systemName: "dial.medium").foregroundStyle(Palette.ink2)
                    Text("Effort \(e.decision.level.title)").font(Typo.body).foregroundStyle(Palette.ink)
                    Text("\(e.decision.source.rawValue) · \(e.decision.reason)").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                    Spacer()
                    Text(e.date, style: .time).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            ForEach(app.compactions.prefix(5)) { e in
                HStack(spacing: 8) {
                    Image(systemName: e.reused ? "arrow.triangle.2.circlepath" : "rectangle.compress.vertical")
                        .foregroundStyle(Palette.ink2)
                    Text("\(e.reused ? "Reused summary" : "Compacted") \(e.beforeTokens.formatted()) → \(e.afterTokens.formatted()) tokens")
                        .font(Typo.body).foregroundStyle(Palette.ink)
                    Text("\(e.summarizedItems) turns").font(Typo.caption).foregroundStyle(Palette.ink3)
                    Spacer()
                    Text(e.date, style: .time).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            if showLog {
                ScrollView {
                    Text(app.engine.recentLog.suffix(150).joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                .frame(height: 180)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
            }
        }
    }
}

/// The live dashboard: the same numbers the gateway publishes at /asteral/metrics, twice a second.
private struct LiveCard: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                Text("Also at \(app.settings.gatewayBase)/asteral/metrics").font(Typo.caption).foregroundStyle(Palette.ink3).textSelection(.enabled)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                EngineDashboard(app.gateway.liveSnapshot())
            }
        }
    }
}
