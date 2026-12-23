import AsteralBrand
import SwiftUI

/// This Mac's memory, live: what's locked (macOS and GPU memory), what apps hold, what's compressed, cached and
/// free, and whether the engine's plan fits in what's free now (advice only: a start counts on other apps being closed).
struct RAMCard: View {
    @EnvironmentObject var app: AppState
    /// Hovering Apps (in the bar or the legend) shows which apps use the most; clicking keeps the list open.
    @State private var hoveringApps = false
    @State private var pinnedApps = RAMCard.startWithApps
    /// Snapshots (`--apps`) render the list open.
    static var startWithApps = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            if let ram = RAMStats.read() {
                content(ram)
            } else {
                Card("Memory on this Mac") {
                    Text("macOS didn't report memory use.").font(Typo.body).foregroundStyle(Palette.ink2)
                }
            }
        }
    }

    private struct Part: Identifiable {
        let id: String
        let label: String
        let bytes: Double
        let color: Color
        let help: String
    }

    /// What the running engine added to Locked since it started (nil when it isn't running or started before
    /// Asteral opened). Locked is the whole Mac's: macOS keeps a few GB locked of its own.
    private func engineLocked(_ r: RAMStats) -> Double? {
        guard app.engine.isRunning, let before = app.wiredBeforeStart else { return nil }
        return min(r.wired, max(0, r.wired - before))
    }

    private func parts(_ r: RAMStats) -> [Part] {
        var locked: [Part]
        if let engine = engineLocked(r) {
            locked = [Part(id: "engine", label: "Engine", bytes: engine, color: Palette.rose,
                           help: "What Locked grew by since the engine started: its GPU memory (model, KV cache, compute, vision) and anything other apps locked meanwhile."),
                      Part(id: "wired", label: "macOS locked", bytes: r.wired - engine, color: Palette.rose.opacity(0.45),
                           help: "Memory macOS (and other apps' GPU use) kept locked before the engine started. It isn't the engine's.")]
        } else {
            locked = [Part(id: "wired", label: "Locked", bytes: r.wired, color: Palette.rose,
                           help: "macOS itself and GPU memory, which can't be compressed or swapped. A running engine's model and KV cache are here.")]
        }
        return locked + [
         Part(id: "apps", label: "Apps in use", bytes: r.appsActive, color: Palette.lilacStrong,
              help: "App memory in active use. The engine doesn't count on getting it."),
         Part(id: "idle", label: "Apps idle", bytes: r.appsIdle, color: Palette.lilac,
              help: "App memory not used lately. macOS compresses it or moves it to disk to make room, so it counts as available."),
         Part(id: "compressed", label: "Compressed", bytes: r.compressed, color: Palette.butter,
              help: "App data macOS already compressed. It can move it to disk to make room, so it counts as available."),
         Part(id: "cached", label: "Cached files", bytes: r.cached, color: Palette.aqua,
              help: "Copies of files (such as the model) that macOS drops first when memory is needed. Counts as available."),
         Part(id: "free", label: "Free", bytes: r.free, color: Palette.sidebar,
              help: "Not used at all.")]
    }

    @ViewBuilder private func content(_ r: RAMStats) -> some View {
        let running = app.engine.isRunning
        let plan = app.startPlan
        // What has to fit in "available": the engine (GPU memory and its own RAM) and a small headroom. macOS's own
        // share is already outside "available", so it isn't added again here.
        let need = plan.engineBytes + MemoryPlanner.startHeadroomBytes
        let shortfall = MemoryPlanner.freeMemoryShortfall(plan, availableBytes: r.available, totalBytes: r.total)
        let fits = shortfall == nil
        Card("Memory on this Mac", accessory: AnyView(pressurePill(r.pressure))) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(MemoryPlanner.formatGiB(r.available)).font(Typo.number(26)).foregroundStyle(Palette.ink).monospacedDigit()
                Text("available of \(MemoryPlanner.formatGiB(r.total))").font(Typo.body).foregroundStyle(Palette.ink2)
                Spacer()
                if r.swapUsed > 0 {
                    Text("Swap \(MemoryPlanner.formatGiB(r.swapUsed))").font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                        .help("App memory macOS moved to the disk.")
                }
            }
            bar(r, marker: running ? nil : need)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 6) {
                if !running {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).strokeBorder(Palette.ink2, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 9, height: 9)
                        Text("Engine needs \(MemoryPlanner.formatGiB(plan.engineBytes)) + \(MemoryPlanner.formatGiB(MemoryPlanner.startHeadroomBytes)) headroom").font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                    }
                }
                ForEach(parts(r)) { p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 9, height: 9)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Palette.hairline))
                        Text("\(p.label) \(MemoryPlanner.formatGiB(p.bytes))").font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit().lineLimit(1)
                        if p.id == "apps" {
                            Image(systemName: showApps ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
                        }
                    }
                    .help(p.id == "apps" || p.id == "idle" ? "" : p.help)
                    .modifier(AppsHover(active: p.id == "apps" || p.id == "idle", onHover: { setHover(trigger: $0) }, pinned: $pinnedApps))
                }
            }
            if showApps {
                TopApps()
                    .onHover { inside in setHover(list: inside) }
                    .onTapGesture { pinnedApps.toggle() }
            }
            Divider().overlay(Palette.hairline)
            if running {
                // Activity Monitor leaves out most of the engine's GPU memory, so its real use is how much Locked grew.
                let grown = app.wiredBeforeStart.map { max(0, r.wired - $0) }
                let actual = grown.map { "Locked grew by \(MemoryPlanner.formatGiB($0)) since it started" } ?? "it was started before Asteral opened"
                let started = app.runningPlan ?? plan
                let ram = started.hostBytes > 0.05 * MemoryPlanner.gib ? " + \(MemoryPlanner.formatGiB(started.hostBytes)) of RAM" : ""
                Label("The engine is running: \(actual); \(started.measured ? "measured" : "planned") \(MemoryPlanner.formatGiB(started.usedBytes)) of GPU memory\(ram) when it started.",
                      systemImage: "cpu")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: fits ? "checkmark.circle" : "exclamationmark.triangle")
                        .foregroundStyle(fits ? Palette.aquaInk : Palette.roseInk)
                    let pushed = max(0, need - r.free - r.cached)
                    let left = r.total - plan.engineBytes
                    let streamed = plan.streamedLayers > 0 ? ", including \(MemoryPlanner.formatGiB(plan.streamedBytes)) of experts streamed from the SSD" : ""
                    let mapped = plan.mappedBytes > 0 ? " \(MemoryPlanner.formatGiB(plan.mappedBytes)) of weights stay memory-mapped from the disk\(streamed) and aren't counted." : ""
                    let verdict: String = {
                        switch shortfall {
                        case nil:
                            return pushed > 0 ? "Fits: macOS will compress or move \(MemoryPlanner.formatGiB(pushed)) of idle app memory to disk to make room." : "Fits in free memory and caches."
                        case .exceedsMac:
                            return "Too large for this Mac: macOS needs at least \(MemoryPlanner.formatGiB(MemoryPlanner.systemReserveBytes)). Lower the context."
                        case .notAvailableNow:
                            return "It can start, but the Mac may slow down: closing apps to free \(MemoryPlanner.formatGiB(need - r.available)) more avoids that."
                        }
                    }()
                    Text("To start: \(MemoryPlanner.formatTokens(plan.contextTokens)) needs \(MemoryPlanner.formatGiB(plan.engineBytes)) + \(MemoryPlanner.formatGiB(MemoryPlanner.startHeadroomBytes)) headroom = \(MemoryPlanner.formatGiB(need)) of the \(MemoryPlanner.formatGiB(r.available)) available; macOS keeps \(MemoryPlanner.formatGiB(left)) of \(MemoryPlanner.formatGiB(r.total)).\(mapped) " + verdict)
                        .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// The memory bar; the marker shows how much the engine needs, measured from the start of what's available.
    private func bar(_ r: RAMStats, marker: Double?) -> some View {
        let used = r.wired + r.appsActive
        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Palette.sidebar)
                HStack(spacing: 2) {
                    ForEach(parts(r).filter { $0.id != "free" }) { p in
                        RoundedRectangle(cornerRadius: 3).fill(p.color)
                            .frame(width: max(2, w * p.bytes / r.total - 2))
                            .help(p.id == "apps" || p.id == "idle" ? "" : p.help)
                            .modifier(AppsHover(active: p.id == "apps" || p.id == "idle", onHover: { setHover(trigger: $0) }, pinned: $pinnedApps))
                    }
                }
                if let need = marker {
                    // What the engine would take (with the start headroom), laid over what's available now.
                    let fits = used + need <= r.total
                    let x = w * used / r.total
                    let width = min(w - x, w * need / r.total)
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(fits ? Palette.aquaInk : Palette.roseInk, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .background(RoundedRectangle(cornerRadius: 3).fill((fits ? Palette.aquaInk : Palette.roseInk).opacity(0.12)))
                        .frame(width: max(4, width), height: 18)
                        .offset(x: x)
                        .help("What the engine would need if it started now, with 1 GB of headroom. It has to fit in everything right of Apps in use (macOS and the apps you're using are already left of it).")
                    if !fits {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                            .foregroundStyle(Palette.roseInk).offset(x: w - 14)
                    }
                }
            }
        }
        .frame(height: 18)
    }

    private var showApps: Bool { hoveringApps || pinnedApps }
    @State private var overTrigger = false
    @State private var overList = false

    /// The list stays open while the pointer is on Apps or on the list itself (so it can be scrolled and read),
    /// and closes a moment after it leaves both.
    private func setHover(trigger: Bool? = nil, list: Bool? = nil) {
        if let trigger { overTrigger = trigger }
        if let list { overList = list }
        if overTrigger || overList {
            withAnimation(.easeOut(duration: 0.15)) { hoveringApps = true }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if !overTrigger && !overList { withAnimation(.easeOut(duration: 0.15)) { hoveringApps = false } }
            }
        }
    }

    private func pressurePill(_ level: Int) -> some View {
        switch level {
        case 4: return StatusPill(text: "Pressure critical", kind: .error)
        case 2: return StatusPill(text: "Pressure warning", kind: .busy)
        default: return StatusPill(text: "Pressure normal", kind: .ready)
        }
    }
}


/// Hover shows the app list; a click keeps it open until the next click.
private struct AppsHover: ViewModifier {
    let active: Bool
    let onHover: (Bool) -> Void
    @Binding var pinned: Bool

    func body(content: Content) -> some View {
        if active {
            content
                .contentShape(Rectangle())
                .onHover(perform: onHover)
                .onTapGesture { pinned.toggle() }
        } else {
            content
        }
    }
}

/// The apps using the most memory, helpers counted under their app, read again every 2 seconds while shown.
private struct TopApps: View {
    @State private var entries: [AppMemory.Entry] = AppMemory.top(8)
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let largest = entries.first?.bytes ?? 1
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Using the most memory").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Text("Click to keep open").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            if entries.isEmpty {
                Text("Reading…").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            ForEach(entries) { e in
                HStack(spacing: 10) {
                    Text(e.name).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                        .frame(width: 190, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 2).fill(e.name.hasPrefix("Asteral") ? Palette.lilac : Palette.lilacStrong)
                            .frame(width: max(2, geo.size.width * e.bytes / largest))
                    }
                    .frame(height: 7)
                    Text(MemoryPlanner.formatGiB(e.bytes)).font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
                        .frame(width: 58, alignment: .trailing)
                    Text(e.processes > 1 ? "\(e.processes) processes" : "1 process").font(Typo.caption).foregroundStyle(Palette.ink3)
                        .frame(width: 78, alignment: .leading)
                }
            }
            Text("The footprint Activity Monitor shows, with helper processes counted under their app. It includes each app's compressed memory, so the total can be more than Apps in use and idle together. System processes macOS keeps private aren't listed.")
                .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.sidebar))
        .transition(.opacity)
        .onReceive(timer) { _ in Task { await refresh() } }
    }

    private func refresh() async {
        let list = await Task.detached(priority: .utility) { AppMemory.top(8) }.value
        entries = list
    }
}
