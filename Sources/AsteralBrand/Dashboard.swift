import Charts
import SwiftUI

/// Chart colors: one brand hue for every single-series chart (validated ≥ 3:1 against the light and dark
/// surfaces), and a sequential ramp of the same hue for ordered levels (effort Low → XHigh).
public enum ChartPalette {
    public static let mark = Palette.dynamic(0x7B61C9, 0xB9A6F2)
    public static let track = Palette.dynamic(0xEDE7F8, 0x2E2840)
    public static let ramp = [Palette.dynamic(0xCDBEF3, 0x4A3D74), Palette.dynamic(0x9C84E2, 0x7A64C4), Palette.dynamic(0x5F45AD, 0xC2B1F5)]
}

/// A headline number with a sparkline of its recent values and a hover readout.
public struct StatTile: View {
    let title: String
    let value: String
    let unit: String
    let points: [(Double, Double)]
    let help: String
    @State private var hover: (Double, Double)?

    public init(title: String, value: String, unit: String, points: [(Double, Double)], help: String) {
        self.title = title; self.value = value; self.unit = unit; self.points = points; self.help = help
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typo.caption).foregroundStyle(Palette.ink2)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(hover.map { format($0.1) } ?? value).font(Typo.number(24)).foregroundStyle(Palette.ink).monospacedDigit()
                Text(unit).font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            Chart {
                ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                    LineMark(x: .value("Request", p.0), y: .value(title, p.1))
                        .foregroundStyle(ChartPalette.mark).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                if let h = hover {
                    RuleMark(x: .value("Request", h.0)).foregroundStyle(Palette.ink3.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Request", h.0), y: .value(title, h.1)).foregroundStyle(ChartPalette.mark).symbolSize(64)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(height: 34)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let loc) = phase, let plot = proxy.plotFrame,
                                  let x: Double = proxy.value(atX: loc.x - geo[plot].origin.x) else { hover = nil; return }
                            hover = points.min { abs($0.0 - x) < abs($1.0 - x) }
                        }
                }
            }
            .accessibilityLabel("\(title): latest \(value) \(unit), \(points.count) recent requests")
            if points.isEmpty { Text("No requests yet").font(.system(size: 10.5)).foregroundStyle(Palette.ink3) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
        .help(help)
    }

    private func format(_ v: Double) -> String { v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v) }
}

/// A ratio against a limit: name, a bar on a same-hue track, and the figure.
public struct MeterRow: View {
    let title: String
    let fraction: Double?
    let figure: String
    var warn = false
    public init(title: String, fraction: Double?, figure: String, warn: Bool = false) {
        self.title = title; self.fraction = fraction; self.figure = figure; self.warn = warn
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize()
                    Spacer(minLength: 8)
                    if warn { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Palette.roseInk) }
                    Text(figure).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit().fixedSize()
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Typo.caption).foregroundStyle(Palette.ink2)
                    HStack(spacing: 4) {
                        if warn { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Palette.roseInk) }
                        Text(figure).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(ChartPalette.track)
                    RoundedRectangle(cornerRadius: 3).fill(ChartPalette.mark).frame(width: max(fraction == nil ? 0 : 4, g.size.width * min(1, fraction ?? 0)))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Counts per name (requests per harness): bars aligned, one hue, the figure at the end.
public struct BarList: View {
    let items: [(String, Int)]
    var colors: [Color]? = nil
    public init(items: [(String, Int)], colors: [Color]? = nil) { self.items = items; self.colors = colors }
    public var body: some View {
        let top = max(1, items.map(\.1).max() ?? 1)
        VStack(alignment: .leading, spacing: 6) {
            if items.isEmpty { Text("Nothing yet").font(Typo.caption).foregroundStyle(Palette.ink3) }
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                HStack(spacing: 8) {
                    Text(item.0).font(Typo.caption).foregroundStyle(Palette.ink).frame(width: 96, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 3).fill(colors?[i] ?? ChartPalette.mark)
                            .frame(width: max(4, g.size.width * Double(item.1) / Double(top)))
                    }
                    .frame(height: 8)
                    Text("\(item.1)").font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                .help("\(item.0): \(item.1)")
            }
        }
    }
}

/// A titled panel of the dashboard.
public struct DashPanel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    public init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Typo.label).foregroundStyle(Palette.ink)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// The engine and gateway dashboard, from one metrics snapshot. Asteral's Overview and Asteral Code's Dashboard
/// both show it.
public struct EngineDashboard: View {
    let s: MetricsSnapshot
    public init(_ s: MetricsSnapshot) { self.s = s }

    private func series(_ f: (MetricsSnapshot.Sample) -> Double?) -> [(Double, Double)] {
        s.samples.enumerated().compactMap { i, x in f(x).map { (Double(i), $0) } }
    }
    private func bytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .memory) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .top)], spacing: 12) {
                StatTile(title: "Generation", value: s.latest?.decodeTPS.map { String(format: "%.0f", $0) } ?? "–", unit: "tok/s",
                         points: series(\.decodeTPS), help: "Tokens per second while answering, per request")
                StatTile(title: "Prompt", value: s.latest?.prefillTPS.map { String(format: "%.0f", $0) } ?? "–", unit: "tok/s",
                         points: series(\.prefillTPS), help: "Tokens per second while reading the prompt, per request")
                StatTile(title: "Time to first token", value: s.latest?.ttftMs.map { $0 >= 1000 ? String(format: "%.1f", $0 / 1000) : String(format: "%.0f", $0) } ?? "–",
                         unit: (s.latest?.ttftMs ?? 0) >= 1000 ? "s" : "ms", points: series { $0.ttftMs.map { $0 / 1000 } },
                         help: "Seconds from the request to the first thinking or answer token")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                DashPanel("Engine") {
                    MeterRow(title: "Prefix cache hits (last 20 requests)", fraction: s.cacheHitRate,
                             figure: s.cacheHitRate.map { "\(Int($0 * 100))%" } ?? "–")
                    MeterRow(title: "Memory against the cap", fraction: s.memoryBytes.map { Double($0) / Double(max(1, s.memoryCapBytes)) },
                             figure: s.memoryBytes.map { "\(bytes($0)) of \(bytes(s.memoryCapBytes))" } ?? "engine off",
                             warn: (s.memoryBytes ?? 0) > s.memoryCapBytes && s.memoryCapBytes > 0)
                    row("KV cache on disk", bytes(s.kvDiskBytes) + (s.kvRestores + s.kvSaves > 0 ? " · \(s.kvSaves) saved, \(s.kvRestores) restored" : ""))
                    row("Queue", s.waitingForImage ? "\(s.inFlight) waiting for an image" : "\(s.inFlight) in flight")
                    row("Image pauses", s.imagePauses == 0 ? "none" : "\(s.imagePauses), \(Int(s.imagePauseSeconds)) s in total")
                }
                DashPanel("Gateway") {
                    row("Tokens saved by cleaning and pruning", s.tokensSaved.formatted() + (s.outputsPruned > 0 ? " · \(s.outputsPruned) outputs pruned" : ""))
                    row("Tool calls", "\(s.toolCallsValid + s.toolCallsRepaired) valid · \(s.toolCallsRepaired) repaired · \(s.toolCallsFailed) failed")
                    if let c = s.compactions.last {
                        row("Last compaction", "\(c.before.formatted()) → \(c.after.formatted()) tokens (\(s.compactions.count) in all)")
                    } else { row("Compactions", "none yet") }
                    Text("Effort chosen by Auto").font(Typo.caption).foregroundStyle(Palette.ink2).padding(.top, 2)
                    BarList(items: ["low", "medium", "xhigh"].map { ($0 == "xhigh" ? "XHigh" : $0.capitalized, s.effortChosen[$0] ?? 0) },
                            colors: ChartPalette.ramp)
                }
                DashPanel("Requests by harness") {
                    BarList(items: s.requestsPerHarness.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, $0.value) })
                    Text("\(s.requests) in all").font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
                }
            }
        }
    }

    /// Label and value on one line when there's room, value under the label when there isn't.
    private func row(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize()
                Spacer(minLength: 8)
                Text(value).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit().fixedSize()
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.caption).foregroundStyle(Palette.ink2)
                Text(value).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
