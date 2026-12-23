import AsteralBrand
import SwiftUI

/// The model and effort button in every message box ("Novel 1.5 XHigh ⌄"), and the panel it opens.
struct ModelPicker: View {
    @Binding var effort: Effort
    /// The level Auto picked for the latest turn, shown as "Auto · Medium".
    var turnEffort: Effort?
    var compact = false
    @EnvironmentObject var engine: EngineConnection
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { ModelPickerLabel(effort: effort, turnEffort: turnEffort, compact: compact, active: open) }
            .buttonStyle(.plain)
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .help("Model and effort (⇧⌘I)")
            .popover(isPresented: $open, arrowEdge: .top) {
                ModelPanel(effort: $effort) { open = false }.padding(6).frame(width: 292)
            }
    }
}

struct ModelPickerLabel: View {
    let effort: Effort
    var turnEffort: Effort?
    var compact = false
    var active = false
    @EnvironmentObject var engine: EngineConnection

    var body: some View {
        let shown = effort.isAuto && !engine.autoEffort ? Effort.xhigh : effort
        HStack(spacing: 5) {
            if engine.switchingTo != nil || engine.state == .starting { ProgressView().controlSize(.mini) }
            Text(compact ? engine.brand.name : engine.brand.title).foregroundStyle(Palette.ink)
            Text(shown.isAuto ? turnEffort.map { "Auto · \($0.title)" } ?? "Auto" : shown.title).foregroundStyle(Palette.ink3)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
        }
        .font(Typo.caption.weight(.medium)).lineLimit(1).fixedSize()
        .padding(.horizontal, 8).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(active ? Palette.selection : .clear))
        .contentShape(Rectangle())
    }
}

/// The models by name and purpose, then the effort. Only one model fits in memory, so picking another restarts the
/// engine; the panel says so, and a switch waits for the work that's running.
struct ModelPanel: View {
    @Binding var effort: Effort
    /// Extra rows of the box that shows the panel (Cowork's "Faster steps").
    var extra: AnyView?
    var close: () -> Void
    @EnvironmentObject var engine: EngineConnection
    @State private var more: Bool

    init(effort: Binding<Effort>, extra: AnyView? = nil, more: Bool = false, close: @escaping () -> Void) {
        _effort = effort; self.extra = extra; self.close = close; _more = State(initialValue: more)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ModelBrand.all.filter { !$0.more }) { ModelRow(brand: $0, close: close) }
            if more || engine.brand.more {
                ForEach(ModelBrand.all.filter(\.more)) { ModelRow(brand: $0, close: close) }
            } else {
                MenuRow(symbol: "ellipsis", title: "More models") { more = true }
            }
            line
            HStack {
                Text("Effort").font(Typo.body).foregroundStyle(Palette.ink)
                Spacer()
                Text(shownEffort.blurb).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.top, 4)
            HStack(spacing: 2) {
                ForEach(Effort.allCases.filter { !$0.isAuto || engine.autoEffort }) { e in
                    Button { effort = e } label: {
                        Text(e.title).font(Typo.caption.weight(.medium))
                            .foregroundStyle(shownEffort == e ? Palette.onPastel : Palette.ink2)
                            .frame(maxWidth: .infinity).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(shownEffort == e ? Palette.lilac : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(e.blurb)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
            .padding(.horizontal, 8).padding(.vertical, 6)
            if let extra { line; extra }
            Text(engine.pendingModel != nil ? "The switch waits until the current work is done."
                 : "One model fits in memory at a time. Switching restarts the engine.")
                .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6)
        }
    }

    private var shownEffort: Effort { effort.isAuto && !engine.autoEffort ? .xhigh : effort }
    private var line: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6) }
}

private struct ModelRow: View {
    let brand: ModelBrand
    let close: () -> Void
    @EnvironmentObject var engine: EngineConnection
    @State private var hovered = false

    var body: some View {
        let current = engine.modelID == brand.id
        let coming = engine.switchingTo == brand.id || engine.pendingModel == brand.id
        Button {
            close()
            if !current || engine.pendingModel != nil { engine.requestModel(brand.id) }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(brand.title).font(Typo.body.weight(.medium)).foregroundStyle(Palette.ink)
                    Text(hovered ? brand.model + (engine.onDisk(brand) ? "" : " · not downloaded") : brand.tagline)
                        .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                }
                Spacer(minLength: 8)
                if coming { ProgressView().controlSize(.mini) }
                else if !engine.onDisk(brand) { Image(systemName: "arrow.down.circle").font(.system(size: 12)).foregroundStyle(Palette.ink3) }
                if current && !coming {
                    if engine.state == .ready {
                        Text("Loaded").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.aquaInk)
                            .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(Palette.aqua))
                    }
                    Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.ink2)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovered ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(engine.onDisk(brand) ? "\(brand.fullTitle) runs on \(brand.model)" : "\(brand.fullTitle) runs on \(brand.model). Asteral downloads it first.")
    }
}

/// Above the box when a chat was last used with another model than the one that's loaded: it offers, never switches.
struct ModelReminder: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var engine: EngineConnection
    @State private var dismissed = false

    var body: some View {
        if let id = session.record.model, id != engine.modelID, !dismissed, !session.running, engine.pendingModel == nil {
            HStack(spacing: 8) {
                Text("This chat last used \(ModelBrand.of(id).title). \(engine.brand.title) is loaded now.")
                    .font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2)
                Spacer(minLength: 6)
                Button("Switch back") { engine.requestModel(id) }.buttonStyle(.plain).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                Button { dismissed = true } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Keep \(engine.brand.title)")
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.sidebar))
        }
    }
}
