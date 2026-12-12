// Renders Asteral's app icon (Nova on a warm off-white squircle, per BRAND.md) into an .iconset.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
/// "code" adds an aqua </> badge for Asteral Code.
let variant = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "app"
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // macOS icon grid: 824/1024 tile, centered, with a soft drop shadow.
    let tileSize = s * 824 / 1024
    let tile = CGRect(x: (s - tileSize) / 2, y: (s - tileSize) / 2 + s * 0.01, width: tileSize, height: tileSize)
    let squircle = CGPath(roundedRect: tile, cornerWidth: tileSize * 0.225, cornerHeight: tileSize * 0.225, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: rgb(0x3A2F5E, 0.22))
    ctx.addPath(squircle); ctx.setFillColor(rgb(0xF4F1EA)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(squircle); ctx.setStrokeColor(rgb(0xE9E3D6)); ctx.setLineWidth(max(1, s * 0.004)); ctx.strokePath()

    // Nova, drawn in her 120-unit design space (y down), centered in the tile.
    ctx.saveGState()
    let k = tileSize / 120 * 0.86
    ctx.translateBy(x: s / 2, y: s / 2)
    ctx.scaleBy(x: k, y: -k)
    ctx.translateBy(x: -60, y: -58)
    // Soft lilac ground shadow.
    ctx.setFillColor(rgb(0xD6C8F4, 0.55))
    ctx.fillEllipse(in: CGRect(x: 30, y: 100, width: 60, height: 8))
    let pts: [(CGFloat, CGFloat)] = [(60, 18), (71, 46), (101, 47), (77, 65), (86, 94), (60, 77), (34, 94), (43, 65), (19, 47), (49, 46)]
    let star = CGMutablePath()
    star.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
    for p in pts.dropFirst() { star.addLine(to: CGPoint(x: p.0, y: p.1)) }
    star.closeSubpath()
    ctx.addPath(star)
    ctx.setFillColor(rgb(0xD6C8F4)); ctx.setStrokeColor(rgb(0xD6C8F4))
    ctx.setLineWidth(12); ctx.setLineJoin(.round)
    ctx.drawPath(using: .fillStroke)
    // Sparkle.
    let c = CGPoint(x: 60, y: 37), r: CGFloat = 4.5, w = r * 0.35
    let sp = CGMutablePath()
    sp.move(to: CGPoint(x: c.x, y: c.y - r))
    sp.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + w, y: c.y - w))
    sp.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + w, y: c.y + w))
    sp.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - w, y: c.y + w))
    sp.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - w, y: c.y - w))
    ctx.addPath(sp); ctx.setFillColor(rgb(0xF7E7AE)); ctx.fillPath()
    // Cheeks, eyes, mouth.
    ctx.setFillColor(rgb(0xF7E7AE))
    ctx.fillEllipse(in: CGRect(x: 39, y: 62, width: 8, height: 8)); ctx.fillEllipse(in: CGRect(x: 73, y: 62, width: 8, height: 8))
    ctx.setFillColor(rgb(0x3A2F5E))
    ctx.fillEllipse(in: CGRect(x: 47, y: 51.5, width: 8, height: 11)); ctx.fillEllipse(in: CGRect(x: 65, y: 51.5, width: 8, height: 11))
    ctx.setFillColor(rgb(0xFFFFFF, 0.9))
    ctx.fillEllipse(in: CGRect(x: 51.6, y: 53.6, width: 3, height: 3)); ctx.fillEllipse(in: CGRect(x: 69.6, y: 53.6, width: 3, height: 3))
    ctx.setFillColor(rgb(0x3A2F5E))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 57, y: 67, width: 6, height: 2.5), cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()
    if variant == "code" {
        // Aqua badge with a </> glyph, bottom-right of the tile.
        let b = tileSize * 0.34
        let badge = CGRect(x: tile.maxX - b - tileSize * 0.06, y: tile.minY + tileSize * 0.06, width: b, height: b)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.015, color: rgb(0x3A2F5E, 0.2))
        ctx.addPath(CGPath(roundedRect: badge, cornerWidth: b * 0.28, cornerHeight: b * 0.28, transform: nil))
        ctx.setFillColor(rgb(0xB9E4E8)); ctx.fillPath()
        ctx.restoreGState()
        ctx.setStrokeColor(rgb(0x1B4A50)); ctx.setLineWidth(b * 0.09); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        let cx = badge.midX, cy = badge.midY, w = b * 0.22, h = b * 0.2
        ctx.move(to: CGPoint(x: cx - w * 0.55, y: cy + h)); ctx.addLine(to: CGPoint(x: cx - w * 1.45, y: cy)); ctx.addLine(to: CGPoint(x: cx - w * 0.55, y: cy - h))
        ctx.move(to: CGPoint(x: cx + w * 0.55, y: cy + h)); ctx.addLine(to: CGPoint(x: cx + w * 1.45, y: cy)); ctx.addLine(to: CGPoint(x: cx + w * 0.55, y: cy - h))
        ctx.move(to: CGPoint(x: cx + w * 0.25, y: cy + h * 1.25)); ctx.addLine(to: CGPoint(x: cx - w * 0.25, y: cy - h * 1.25))
        ctx.strokePath()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
