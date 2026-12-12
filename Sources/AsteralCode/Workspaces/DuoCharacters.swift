import AsteralBrand
import SwiftUI

/// The looks a Duo agent can have: five small, original companions in Nova's pastel family.
enum DuoCharacter: String, CaseIterable, Codable, Identifiable {
    case kitty, cloud, bunny, robot, sprout
    var id: String { rawValue }

    var title: String {
        switch self {
        case .kitty: return "Kitty"
        case .cloud: return "Cloud"
        case .bunny: return "Bunny"
        case .robot: return "Robot"
        case .sprout: return "Sprout"
        }
    }

    /// The body colour, also used to tint the agent's rows and badges.
    var tint: Color {
        switch self {
        case .kitty: return Palette.lilac
        case .cloud: return Palette.aqua
        case .bunny: return Palette.rose
        case .robot: return Palette.butter
        case .sprout: return DuoCharacter.mint
        }
    }

    static let mint = Palette.hex(0xCFEBCB)
    static let leaf = Palette.hex(0x9FD39B)
}

/// What a Duo agent is doing, shown on its face.
enum DuoMood: Equatable { case idle, working, sleeping, waiting }

/// A Duo agent's character, drawn and animated like Nova (a 100 × 100 design space).
struct DuoAvatar: View {
    var character: DuoCharacter
    var mood: DuoMood = .idle
    var size: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || size < 30 && mood != .working)) { tl in
            Canvas { ctx, canvas in
                var c = ctx
                c.scaleBy(x: canvas.width / 100, y: canvas.height / 100)
                draw(c, t: reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text("\(character.title) character"))
    }

    private static let ink = Palette.onPastel
    private static let blush = Palette.hex(0xF19DB0, alpha: 0.55)

    private func draw(_ base: GraphicsContext, t: Double) {
        var ctx = base
        // Gentle bob; a quicker one while working; slow breathing while asleep.
        let bob: CGFloat
        switch mood {
        case .working: bob = CGFloat(-2.2 * (0.5 + 0.5 * sin(t * 2 * .pi / 0.9)))
        case .sleeping: bob = 0
        default: bob = CGFloat(-1.6 * (0.5 + 0.5 * sin(t * 2 * .pi / 2.8)))
        }
        let breathe: CGFloat = mood == .sleeping ? CGFloat(1 + 0.02 * sin(t * 2 * .pi / 4)) : 1
        ctx.translateBy(x: 50, y: 92 + bob)
        ctx.scaleBy(x: 1, y: breathe)
        ctx.translateBy(x: -50, y: -92)

        let face: CGPoint
        switch character {
        case .kitty: face = drawKitty(ctx)
        case .cloud: face = drawCloud(ctx)
        case .bunny: face = drawBunny(ctx)
        case .robot: face = drawRobot(ctx, t: t)
        case .sprout: face = drawSprout(ctx, t: t)
        }
        drawFace(ctx, at: face, t: t, screen: character == .robot)

        // Extras: a sparkle while working, a "z" while asleep, a dot while waiting for the user.
        switch mood {
        case .working:
            let a = 0.5 + 0.5 * sin(t * 2 * .pi / 0.8)
            ctx.opacity = a
            ctx.fill(sparkle(CGPoint(x: 84, y: 22), r: 6), with: .color(Palette.butter))
            ctx.opacity = 1
        case .sleeping:
            let p = (t.truncatingRemainder(dividingBy: 3)) / 3
            ctx.opacity = 1 - p
            ctx.draw(Text("z").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(Self.ink),
                     at: CGPoint(x: 80 + 4 * p, y: 26 - 12 * p))
            ctx.opacity = 1
        case .waiting:
            ctx.fill(Path(ellipseIn: CGRect(x: 78, y: 12, width: 12, height: 12)), with: .color(Palette.lilacStrong))
        case .idle: break
        }
    }

    // MARK: Bodies (each returns where the face goes)

    private func drawKitty(_ ctx: GraphicsContext) -> CGPoint {
        let color = DuoCharacter.kitty.tint
        for flip in [-1.0, 1.0] {
            var ear = Path()
            ear.move(to: CGPoint(x: 50 + flip * 14, y: 36))
            ear.addLine(to: CGPoint(x: 50 + flip * 30, y: 16))
            ear.addLine(to: CGPoint(x: 50 + flip * 34, y: 44))
            ear.closeSubpath()
            ctx.fill(ear, with: .color(color))
            ctx.stroke(ear, with: .color(color), style: StrokeStyle(lineWidth: 7, lineJoin: .round))
            var inner = Path()
            inner.move(to: CGPoint(x: 50 + flip * 20, y: 36))
            inner.addLine(to: CGPoint(x: 50 + flip * 29, y: 24))
            inner.addLine(to: CGPoint(x: 50 + flip * 30, y: 38))
            inner.closeSubpath()
            ctx.fill(inner, with: .color(Palette.rose))
        }
        ctx.fill(Path(roundedRect: CGRect(x: 14, y: 30, width: 72, height: 62), cornerRadius: 30), with: .color(color))
        // Whiskers.
        for side in [-1.0, 1.0] {
            for dy in [0.0, 6.0] {
                var w = Path()
                w.move(to: CGPoint(x: 50 + side * 24, y: 66 + dy))
                w.addLine(to: CGPoint(x: 50 + side * 34, y: 64 + dy * 1.4))
                ctx.stroke(w, with: .color(Self.ink.opacity(0.35)), lineWidth: 1.6)
            }
        }
        return CGPoint(x: 50, y: 60)
    }

    private func drawCloud(_ ctx: GraphicsContext) -> CGPoint {
        let color = DuoCharacter.cloud.tint
        let puffs: [CGRect] = [
            CGRect(x: 10, y: 44, width: 40, height: 40), CGRect(x: 50, y: 44, width: 40, height: 40),
            CGRect(x: 22, y: 26, width: 36, height: 36), CGRect(x: 42, y: 20, width: 38, height: 38),
        ]
        for p in puffs { ctx.fill(Path(ellipseIn: p), with: .color(color)) }
        ctx.fill(Path(roundedRect: CGRect(x: 18, y: 52, width: 64, height: 36), cornerRadius: 18), with: .color(color))
        ctx.fill(Path(ellipseIn: CGRect(x: 50, y: 26, width: 12, height: 8)), with: .color(.white.opacity(0.55)))
        return CGPoint(x: 50, y: 62)
    }

    private func drawBunny(_ ctx: GraphicsContext) -> CGPoint {
        let color = DuoCharacter.bunny.tint
        for (x, tilt) in [(34.0, -8.0), (66.0, 8.0)] {
            var ear = ctx
            ear.translateBy(x: x, y: 40)
            ear.rotate(by: .degrees(tilt))
            ear.fill(Path(roundedRect: CGRect(x: -9, y: -36, width: 18, height: 44), cornerRadius: 9), with: .color(color))
            ear.fill(Path(roundedRect: CGRect(x: -4.5, y: -30, width: 9, height: 30), cornerRadius: 4.5), with: .color(.white.opacity(0.55)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: 14, y: 32, width: 72, height: 62)), with: .color(color))
        return CGPoint(x: 50, y: 62)
    }

    private func drawRobot(_ ctx: GraphicsContext, t: Double) -> CGPoint {
        let color = DuoCharacter.robot.tint
        var stem = Path()
        stem.move(to: CGPoint(x: 50, y: 30))
        stem.addLine(to: CGPoint(x: 50, y: 16))
        ctx.stroke(stem, with: .color(Self.ink.opacity(0.6)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        let glow = mood == .working ? 0.6 + 0.4 * sin(t * 2 * .pi / 0.7) : 1
        ctx.fill(Path(ellipseIn: CGRect(x: 44, y: 8, width: 12, height: 12)), with: .color(Palette.lilacStrong.opacity(glow)))
        ctx.fill(Path(roundedRect: CGRect(x: 6, y: 50, width: 10, height: 22), cornerRadius: 5), with: .color(color))
        ctx.fill(Path(roundedRect: CGRect(x: 84, y: 50, width: 10, height: 22), cornerRadius: 5), with: .color(color))
        ctx.fill(Path(roundedRect: CGRect(x: 12, y: 28, width: 76, height: 64), cornerRadius: 20), with: .color(color))
        ctx.fill(Path(roundedRect: CGRect(x: 22, y: 40, width: 56, height: 38), cornerRadius: 12), with: .color(Self.ink))
        return CGPoint(x: 50, y: 59)
    }

    private func drawSprout(_ ctx: GraphicsContext, t: Double) -> CGPoint {
        let sway = mood == .sleeping ? 0 : 5 * sin(t * 2 * .pi / 3)
        var top = ctx
        top.translateBy(x: 50, y: 36)
        top.rotate(by: .degrees(sway))
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: 2))
        stem.addLine(to: CGPoint(x: 0, y: -12))
        top.stroke(stem, with: .color(DuoCharacter.leaf), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        for flip in [-1.0, 1.0] {
            var leaf = Path()
            leaf.move(to: CGPoint(x: 0, y: -12))
            leaf.addQuadCurve(to: CGPoint(x: flip * 22, y: -22), control: CGPoint(x: flip * 6, y: -30))
            leaf.addQuadCurve(to: CGPoint(x: 0, y: -12), control: CGPoint(x: flip * 18, y: -8))
            top.fill(leaf, with: .color(DuoCharacter.leaf))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: 14, y: 32, width: 72, height: 62)), with: .color(DuoCharacter.sprout.tint))
        return CGPoint(x: 50, y: 62)
    }

    // MARK: Face

    private func drawFace(_ ctx: GraphicsContext, at c: CGPoint, t: Double, screen: Bool) {
        let eye = screen ? Palette.aqua : Self.ink
        // Blink every few seconds.
        let blink = (t.truncatingRemainder(dividingBy: 4.2)) > 4.05
        let look: CGFloat = mood == .working ? CGFloat(3 * sin(t * 2 * .pi / 1.6)) : 0
        for dx in [-13.0, 13.0] {
            let x = c.x + dx + look, y = c.y - 4
            if mood == .sleeping || blink {
                var lid = Path()
                lid.move(to: CGPoint(x: x - 5, y: y))
                lid.addQuadCurve(to: CGPoint(x: x + 5, y: y), control: CGPoint(x: x, y: y + 4))
                ctx.stroke(lid, with: .color(eye), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            } else {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 6, width: 9, height: 12)), with: .color(eye))
                if !screen { ctx.fill(Path(ellipseIn: CGRect(x: x - 0.5, y: y - 4.5, width: 3.5, height: 3.5)), with: .color(.white)) }
            }
        }
        if !screen {
            for dx in [-22.0, 22.0] {
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + dx - 6, y: c.y + 3, width: 12, height: 7)), with: .color(Self.blush))
            }
        }
        var mouth = Path()
        if mood == .working {
            mouth.addEllipse(in: CGRect(x: c.x - 3, y: c.y + 5, width: 6, height: 5))
            ctx.fill(mouth, with: .color(eye))
        } else {
            mouth.move(to: CGPoint(x: c.x - 5, y: c.y + 6))
            mouth.addQuadCurve(to: CGPoint(x: c.x, y: c.y + 7), control: CGPoint(x: c.x - 2.5, y: c.y + 10))
            mouth.addQuadCurve(to: CGPoint(x: c.x + 5, y: c.y + 6), control: CGPoint(x: c.x + 2.5, y: c.y + 10))
            ctx.stroke(mouth, with: .color(eye), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    private func sparkle(_ p: CGPoint, r: CGFloat) -> Path {
        var s = Path()
        s.move(to: CGPoint(x: p.x, y: p.y - r))
        s.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + r * 0.2, y: p.y - r * 0.2))
        s.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x + r * 0.2, y: p.y + r * 0.2))
        s.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - r * 0.2, y: p.y + r * 0.2))
        s.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x - r * 0.2, y: p.y - r * 0.2))
        return s
    }
}
