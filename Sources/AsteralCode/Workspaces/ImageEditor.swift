import AppKit
import AsteralBrand
import SwiftUI

/// The brush editor: paint over the part to change (+ adds to the selection, − removes), pick the brush size,
/// then say what to change there. Only the painted part is redrawn.
struct ImageEditSheet: View {
    let item: ImagineItem
    let onApply: (Data, String) -> Void
    @Environment(\.dismiss) private var dismiss

    struct Stroke: Equatable {
        var points: [CGPoint] // 0–1 in the image
        var radius: CGFloat   // fraction of the image width
        var erase: Bool
    }

    @State private var strokes: [Stroke] = []
    @State private var brush: Double = 0.04
    @State private var erasing = false
    @State private var instruction = ""
    @State private var hover: CGPoint?
    @FocusState private var focused: Bool

    private var image: NSImage? { item.image.flatMap { NSImage(contentsOf: ImagineStore.image($0)) } }
    private var hasSelection: Bool { strokes.contains { !$0.erase } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Edit image").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Palette.ink2)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20).frame(height: 50)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }

            canvas.padding(20)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text("Brush size").font(Typo.label).foregroundStyle(Palette.ink)
                    Slider(value: $brush, in: 0.01...0.15)
                    tool("plus", active: !erasing, help: "Add to the selection") { erasing = false }
                    tool("minus", active: erasing, help: "Remove from the selection") { erasing = true }
                    Button { _ = strokes.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).disabled(strokes.isEmpty).help("Undo stroke")
                        .keyboardShortcut("z", modifiers: .command)
                }
                if hasSelection {
                    Button { strokes.removeAll() } label: {
                        Label("selection", systemImage: "xmark").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.onPastel)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(Capsule().fill(Palette.lilac))
                    }
                    .buttonStyle(.plain).help("Clear the selection")
                    HStack(spacing: 10) {
                        TextField("Type what to change", text: $instruction)
                            .textFieldStyle(.plain).font(Typo.body).focused($focused)
                            .onSubmit(apply)
                        Button("Change it", action: apply).buttonStyle(PrimaryButtonStyle(height: 28))
                            .disabled(instruction.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                    .onAppear { focused = true }
                } else {
                    Text("Paint over the part you want to change.").font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
        }
        .frame(width: 720, height: 760)
        .background(Palette.canvas)
    }

    private func tool(_ symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                .foregroundStyle(active ? Palette.onPastel : Palette.ink2)
                .frame(width: 28, height: 28)
                .background(Circle().fill(active ? Palette.lilac : Palette.surface))
                .overlay(Circle().strokeBorder(Palette.hairline))
        }
        .buttonStyle(.plain).help(help)
    }

    private var canvas: some View {
        GeometryReader { geo in
            let rect = fit(geo.size)
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }
                // The selection, lilac and see-through; erasing cuts it away.
                Canvas { ctx, _ in
                    ctx.drawLayer { layer in
                        for s in strokes {
                            let path = strokePath(s, in: rect)
                            if s.erase { layer.blendMode = .clear } else { layer.blendMode = .normal }
                            layer.stroke(path, with: .color(Palette.lilacStrong), style: StrokeStyle(lineWidth: s.radius * rect.width * 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .opacity(0.6)
                .allowsHitTesting(false)
                if let hover {
                    Circle().strokeBorder(Palette.onPastel.opacity(0.8), lineWidth: 1.5)
                        .frame(width: brush * rect.width * 2, height: brush * rect.width * 2)
                        .position(hover).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let p = CGPoint(x: (v.location.x - rect.minX) / rect.width, y: (v.location.y - rect.minY) / rect.height)
                hover = v.location
                if v.translation == .zero || strokes.isEmpty || v.startLocation != lastStart {
                    strokes.append(Stroke(points: [p], radius: brush, erase: erasing))
                    lastStart = v.startLocation
                } else {
                    strokes[strokes.count - 1].points.append(p)
                }
            }.onEnded { _ in lastStart = nil })
            .onContinuousHover { phase in
                if case .active(let p) = phase { hover = p } else { hover = nil }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.selection.opacity(0.4)))
    }

    @State private var lastStart: CGPoint?

    private func fit(_ size: CGSize) -> CGRect {
        let w = CGFloat(max(item.width, 1)), h = CGFloat(max(item.height, 1))
        let s = min(size.width / w, size.height / h)
        return CGRect(x: (size.width - w * s) / 2, y: (size.height - h * s) / 2, width: w * s, height: h * s)
    }

    private func strokePath(_ s: Stroke, in rect: CGRect) -> Path {
        var p = Path()
        let pts = s.points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
        guard let first = pts.first else { return p }
        p.move(to: first)
        if pts.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }
        for q in pts.dropFirst() { p.addLine(to: q) }
        return p
    }

    /// The mask at the image's own size: white where to redraw, black elsewhere.
    private func mask() -> Data? {
        let w = max(item.width, 1), h = max(item.height, 1)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for s in strokes {
            ctx.setStrokeColor(gray: s.erase ? 0 : 1, alpha: 1)
            ctx.setLineWidth(s.radius * CGFloat(w) * 2)
            // CoreGraphics' origin is bottom-left.
            let pts = s.points.map { CGPoint(x: $0.x * CGFloat(w), y: (1 - $0.y) * CGFloat(h)) }
            guard let first = pts.first else { continue }
            ctx.move(to: first)
            if pts.count == 1 { ctx.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }
            for q in pts.dropFirst() { ctx.addLine(to: q) }
            ctx.strokePath()
        }
        guard let cg = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    private func apply() {
        let text = instruction.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, hasSelection, let m = mask() else { return }
        onApply(m, text)
        dismiss()
    }
}
