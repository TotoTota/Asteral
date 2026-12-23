import AppKit
import SwiftUI

/// What Nova is doing, mapped 1:1 from real engine events (see BRAND.md).
public enum NovaMood: Equatable {
    case napping
    case fetching(Double?)
    case waking
    case ready
    case thinking
    case answering(Double) // tokens per second
    case tidying
    case error
}

/// Nova, Asteral's companion: a soft lilac star whose face and motion follow the engine.
public struct Nova: View {
    var mood: NovaMood
    var effort: Effort = .medium
    var size: CGFloat = 120

    public init(mood: NovaMood, effort: Effort = .medium, size: CGFloat = 120) {
        self.mood = mood; self.effort = effort; self.size = size
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hopStart: Date?

    private static let margin: CGFloat = 0.15
    private static let ink = Palette.onPastel
    private static let lilac = Palette.lilac
    private static let butter = Palette.butter
    private static let aqua = Palette.aqua

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            Canvas { ctx, canvas in
                var ctx = ctx
                ctx.translateBy(x: size * Self.margin, y: size * Self.margin)
                draw(ctx, scale: size / 120, t: reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate, now: tl.date)
            }
        }
        // A canvas cuts off what leaves it: room around the star for hops, tilts and the z's, without taking space.
        .frame(width: size * (1 + 2 * Self.margin), height: size * (1 + 2 * Self.margin))
        .padding(-size * Self.margin)
        .frame(width: size, height: size)
        .onChange(of: effort) { _, _ in hopStart = Date() }
        .accessibilityElement()
        .accessibilityLabel(Text("Nova"))
        .accessibilityValue(Text(Self.status(for: mood)))
    }

    public static func status(for mood: NovaMood) -> String {
        switch mood {
        case .napping: return "Napping"
        case .fetching(let p): return p.map { "Fetching the model · \(Int($0 * 100))%" } ?? "Fetching the model"
        case .waking: return "Waking up…"
        case .ready: return "Ready"
        case .thinking: return "Thinking…"
        case .answering(let r): return r > 0 ? "Answering · \(Int(r)) tok/s" : "Answering"
        case .tidying: return "Tidying the context…"
        case .error: return "Something went wrong"
        }
    }

    // MARK: Drawing (in a 120 × 120 design space)

    private func draw(_ base: GraphicsContext, scale: CGFloat, t: Double, now: Date) {
        var ctx = base
        ctx.scaleBy(x: scale, y: scale)

        // Extras behind/around the body.
        if case .fetching(let p) = mood { drawRing(ctx, progress: p, t: t) }

        // Body transform.
        var dy: CGFloat = 0
        var sx: CGFloat = 1, sy: CGFloat = 1
        var tilt: Double = 0
        switch mood {
        case .napping, .waking:
            let period = mood == .napping ? 4.0 : 1.5
            let b = sin(t * 2 * .pi / period)
            sx = 1 + 0.02 * b; sy = 1 - 0.015 * b
        case .ready, .thinking:
            dy = mood == .thinking ? 0 : CGFloat(-2.5 * (0.5 + 0.5 * sin(t * 2 * .pi / 2.6)))
        case .answering(let rate):
            let period = max(0.7, 2.0 - min(rate, 90) / 90 * 1.2)
            dy = CGFloat(-3 * (0.5 + 0.5 * sin(t * 2 * .pi / period)))
        case .fetching:
            tilt = 4 * sin(t * 1.6)
        case .tidying:
            let p = (t.truncatingRemainder(dividingBy: 1.2)) / 1.2
            let s = sin(p * 2 * .pi)
            sx = 1 + 0.12 * CGFloat(s); sy = 1 - 0.12 * CGFloat(s)
        case .error:
            tilt = -8
        }
        if let hop = hopStart {
            let h = now.timeIntervalSince(hop)
            if h < 0.4 { dy -= CGFloat(8 * sin(.pi * h / 0.4)) }
        }

        var body = ctx
        body.translateBy(x: 60, y: 96 + dy)
        body.scaleBy(x: sx, y: sy)
        body.rotate(by: .degrees(tilt))
        body.translateBy(x: -60, y: -96)

        // Star.
        let star = Self.starPath
        body.fill(star, with: .color(Self.lilac))
        body.stroke(star, with: .color(Self.lilac), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
        // Sparkle.
        body.fill(Self.sparkle(at: CGPoint(x: 60, y: 37), r: 4.5), with: .color(Self.butter))

        drawFace(body, t: t)

        // Extras above.
        switch mood {
        case .napping: drawZ(ctx, t: t)
        case .thinking: drawDots(ctx, t: t)
        case .fetching: drawBundle(body)
        default: break
        }
    }

    private func drawFace(_ ctx: GraphicsContext, t: Double) {
        let ink = GraphicsContext.Shading.color(Self.ink)
        let eyes = [CGPoint(x: 51, y: 57), CGPoint(x: 69, y: 57)]

        // Cheeks.
        for c in [CGPoint(x: 43, y: 66), CGPoint(x: 77, y: 66)] {
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(Self.butter))
        }

        switch mood {
        case .napping:
            for e in eyes { ctx.stroke(Self.closedEye(e), with: ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round)) }
        case .error:
            for e in eyes {
                var p = Path()
                p.move(to: CGPoint(x: e.x - 3.5, y: e.y - 3.5)); p.addLine(to: CGPoint(x: e.x + 3.5, y: e.y + 3.5))
                p.move(to: CGPoint(x: e.x + 3.5, y: e.y - 3.5)); p.addLine(to: CGPoint(x: e.x - 3.5, y: e.y + 3.5))
                ctx.stroke(p, with: ink, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
        default:
            var ry: CGFloat = 5.5, rx: CGFloat = 4, lift: CGFloat = 0
            if mood == .thinking { lift = -3 }
            if mood == .waking { ry *= CGFloat(0.35 + 0.65 * (0.5 + 0.5 * sin(t * 2 * .pi / 1.5))) }
            switch effort {
            case .low: ry *= 0.6; lift += 1
            case .medium, .auto: break
            case .xhigh: rx *= 1.15; ry *= 1.15
            }
            // Blink every ~4 s.
            let phase = t.truncatingRemainder(dividingBy: 4.2)
            if phase > 4.05 && mood != .waking { ry = 0.6 }
            for e in eyes {
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - rx, y: e.y + lift - ry, width: rx * 2, height: ry * 2)), with: ink)
                // Catch-light: keeps her friendly at every size.
                if ry > 2.5 {
                    let h = rx * 0.38
                    ctx.fill(Path(ellipseIn: CGRect(x: e.x + rx * 0.15, y: e.y + lift - ry * 0.62, width: h * 2, height: h * 2)),
                             with: .color(.white.opacity(0.9)))
                }
            }
            if effort == .xhigh {
                // Focused: short, level brows sitting low over the eyes.
                var brows = Path()
                brows.move(to: CGPoint(x: 47.5, y: 47.5)); brows.addLine(to: CGPoint(x: 54.5, y: 47))
                brows.move(to: CGPoint(x: 72.5, y: 47.5)); brows.addLine(to: CGPoint(x: 65.5, y: 47))
                ctx.stroke(brows, with: ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
        }

        // Mouth.
        if case .answering(let rate) = mood {
            let speed = 6 + min(rate, 90) / 90 * 8
            let open = CGFloat(1.2 + 2.2 * abs(sin(t * speed)))
            ctx.fill(Path(ellipseIn: CGRect(x: 56.5, y: 68.5 - open / 2, width: 7, height: open + 1)), with: ink)
        } else if mood == .error {
            var m = Path()
            m.move(to: CGPoint(x: 56, y: 70)); m.addQuadCurve(to: CGPoint(x: 64, y: 70), control: CGPoint(x: 60, y: 66))
            ctx.stroke(m, with: ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        } else {
            ctx.fill(Path(roundedRect: CGRect(x: 57, y: 67, width: 6, height: 2.5), cornerRadius: 1.25), with: ink)
        }
    }

    private func drawZ(_ ctx: GraphicsContext, t: Double) {
        for i in 0..<2 {
            let p = ((t + Double(i) * 1.2).truncatingRemainder(dividingBy: 2.4)) / 2.4
            var c = ctx
            c.opacity = p < 0.3 ? p / 0.3 : 1 - (p - 0.3) / 0.7
            let text = Text("z").font(.system(size: 13 - CGFloat(i) * 2, weight: .semibold, design: .rounded)).foregroundColor(Self.ink)
            c.draw(text, at: CGPoint(x: 92 + p * 10, y: 34 - p * 20))
        }
    }

    private func drawDots(_ ctx: GraphicsContext, t: Double) {
        for i in 0..<3 {
            var c = ctx
            c.opacity = 0.3 + 0.7 * (0.5 + 0.5 * sin(t * 6 - Double(i) * 0.9))
            let x = 90 + CGFloat(i) * 9
            c.fill(Path(ellipseIn: CGRect(x: x - 3, y: 19, width: 6, height: 6)), with: .color(Self.ink))
        }
    }

    private func drawRing(_ ctx: GraphicsContext, progress: Double?, t: Double) {
        var track = Path()
        track.addArc(center: CGPoint(x: 60, y: 60), radius: 55, startAngle: .zero, endAngle: .degrees(360), clockwise: false)
        ctx.stroke(track, with: .color(Self.butter.opacity(0.35)), lineWidth: 4)
        var arc = Path()
        if let progress {
            arc.addArc(center: CGPoint(x: 60, y: 60), radius: 55, startAngle: .degrees(-90),
                       endAngle: .degrees(-90 + 360 * max(0.01, progress)), clockwise: false)
        } else {
            let start = t * 200
            arc.addArc(center: CGPoint(x: 60, y: 60), radius: 55, startAngle: .degrees(start), endAngle: .degrees(start + 90), clockwise: false)
        }
        ctx.stroke(arc, with: .color(Self.butter), style: StrokeStyle(lineWidth: 4, lineCap: .round))
    }

    private func drawBundle(_ ctx: GraphicsContext) {
        let r = CGRect(x: 78, y: 74, width: 20, height: 16)
        ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(Self.aqua))
        var band = Path()
        band.move(to: CGPoint(x: r.minX, y: r.midY - 2)); band.addLine(to: CGPoint(x: r.maxX, y: r.midY - 2))
        ctx.stroke(band, with: .color(Self.ink), lineWidth: 1.5)
    }

    // MARK: Shapes

    static let starPath: Path = {
        let pts: [(CGFloat, CGFloat)] = [(60, 18), (71, 46), (101, 47), (77, 65), (86, 94), (60, 77), (34, 94), (43, 65), (19, 47), (49, 46)]
        var p = Path()
        p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        p.closeSubpath()
        return p
    }()

    static func sparkle(at c: CGPoint, r: CGFloat) -> Path {
        var p = Path()
        let w = r * 0.35
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + w, y: c.y - w))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + w, y: c.y + w))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - w, y: c.y + w))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - w, y: c.y - w))
        return p
    }

    static func closedEye(_ e: CGPoint) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: e.x - 4, y: e.y + 1))
        p.addQuadCurve(to: CGPoint(x: e.x + 4, y: e.y + 1), control: CGPoint(x: e.x, y: e.y + 4))
        return p
    }

    /// Monochrome template image for the menu bar: an outline star with eyes; filled while the engine runs.
    public static func menuBarImage(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let s = rect.width / 120
            cg.scaleBy(x: s, y: s)
            let path = CGMutablePath()
            path.addPath(starPath.cgPath)
            cg.setLineJoin(.round)
            cg.setStrokeColor(NSColor.black.cgColor)
            cg.setFillColor(NSColor.black.cgColor)
            cg.addPath(path)
            if active {
                cg.setLineWidth(12)
                cg.drawPath(using: .fillStroke)
                cg.setBlendMode(.clear)
            } else {
                cg.setLineWidth(10)
                cg.strokePath()
            }
            for x in [51.0, 69.0] { cg.fillEllipse(in: CGRect(x: x - 5, y: 50, width: 10, height: 14)) }
            return true
        }
        image.isTemplate = true
        return image
    }
}
