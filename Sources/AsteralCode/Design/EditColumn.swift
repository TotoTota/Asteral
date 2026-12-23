import AsteralBrand
import SwiftUI

/// The column beside the canvas while Select is on: the page's layers above, the properties of what's selected below
/// (with nothing selected: the controls for the whole frame).
struct EditColumn<Whole: View>: View {
    @ObservedObject var editor: CanvasEditor
    @ViewBuilder let whole: () -> Whole
    @State private var open: Set<String> = []
    @State private var hover: String?
    @State private var layersHeight: CGFloat = 230

    static var width: CGFloat { 276 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Layers").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 38)
            list.frame(height: layersHeight)
            Rectangle().fill(Palette.hairline).frame(height: 1)
                .overlay { Color.clear.frame(height: 9).contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { layersHeight = (layersHeight + $0.translation.height - lastDrag).clamped(to: 90...520); lastDrag = $0.translation.height }
                        .onEnded { _ in lastDrag = 0 })
                    .onHover { $0 ? NSCursor.resizeUpDown.push() : NSCursor.pop() } }
            if let pick = editor.pick { EditInspector(editor: editor, pick: pick, docked: true) } else { whole().frame(maxHeight: .infinity, alignment: .top) }
        }
        .frame(width: Self.width)
        .background(Palette.surface)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
        .onChange(of: editor.pick?.selector) { _, s in if let s { reveal(s) } }
        .onAppear { if let s = editor.pick?.selector { reveal(s) } }
    }

    @State private var lastDrag: CGFloat = 0

    /// Rows whose parents are all open. The first two levels start open on pages, slides start closed after the first.
    private var visible: [CanvasLayer] {
        var out: [CanvasLayer] = [], closed: Int?
        for l in editor.layers {
            if let c = closed { if l.depth > c { continue } else { closed = nil } }
            out.append(l)
            if l.more, !isOpen(l) { closed = l.depth }
        }
        return out
    }

    private func isOpen(_ l: CanvasLayer) -> Bool {
        // `open` holds the rows the user (or a selection) flipped from their starting state.
        let start = l.kind == "frame" ? l.frame == 1 : l.depth == 0 && editor.layers.count < 60
        return start != open.contains(l.selector)
    }

    private func reveal(_ selector: String) {
        for l in editor.layers where l.more && l.contains(selector) && !isOpen(l) { flip(l) }
    }

    private func flip(_ l: CanvasLayer) { if open.contains(l.selector) { open.remove(l.selector) } else { open.insert(l.selector) } }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(visible) { row($0).id($0.selector) }
                    if editor.layers.isEmpty { Text("Nothing on the page yet").font(Typo.caption).foregroundStyle(Palette.ink3).padding(8) }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .onChange(of: editor.pick?.selector) { _, s in if let s { DispatchQueue.main.async { proxy.scrollTo(s) } } }
        }
    }

    private func row(_ l: CanvasLayer) -> some View {
        let on = editor.pick?.selector == l.selector || editor.pick?.also.contains { $0.selector == l.selector } == true
        return HStack(spacing: 5) {
            Button { flip(l) } label: {
                Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .bold)).rotationEffect(.degrees(isOpen(l) ? 90 : 0))
                    .frame(width: 12, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Palette.ink3).opacity(l.more ? 1 : 0).disabled(!l.more)
            .accessibilityLabel(isOpen(l) ? "Close \(l.name)" : "Open \(l.name)")
            Image(systemName: l.symbol).font(.system(size: 10)).foregroundStyle(on ? Palette.onPastel : Palette.ink3).frame(width: 15)
            Text(l.name).font(Typo.caption).foregroundStyle(on ? Palette.onPastel : l.hidden ? Palette.ink3 : Palette.ink).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 2)
            if l.kind != "frame", hover == l.selector || l.hidden {
                Button { editor.toggleHidden(l) } label: { Image(systemName: l.hidden ? "eye.slash" : "eye").font(.system(size: 10)).frame(width: 18, height: 20).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(on ? Palette.onPastel : Palette.ink3).help(l.hidden ? "Show" : "Hide")
            }
        }
        .padding(.leading, CGFloat(min(l.depth, 8)) * 11).padding(.trailing, 4).frame(height: 23)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? Palette.lilac : hover == l.selector ? Palette.sidebar : .clear))
        .contentShape(Rectangle())
        .onHover { h in
            if h { hover = l.selector; editor.hover(l) } else if hover == l.selector { hover = nil; editor.hover(nil) }
        }
        .onTapGesture { editor.select(l, adding: NSEvent.modifierFlags.contains(.shift)) }
        .accessibilityElement(children: .contain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
