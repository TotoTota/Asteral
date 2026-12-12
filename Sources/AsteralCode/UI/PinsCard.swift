import AsteralBrand
import SwiftUI

/// The requirements Asteral pinned from your messages: kept in front of the agent, enforced where possible, and checked
/// by a fresh reviewer at the end. The latest card is live and editable; older ones show the list as it was.
struct PinsCard: View {
    let item: TranscriptItem
    @ObservedObject var session: AgentSession
    @State private var adding = ""

    private var isLatest: Bool { session.record.items.last(where: { $0.kind == .pins })?.id == item.id }
    private var pins: [Requirement] { isLatest ? session.record.pinned : (item.pins ?? []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "pin.fill").foregroundStyle(Palette.ink2)
                Text("Pinned requirements").font(Typo.label).foregroundStyle(Palette.ink)
                Text(isLatest ? "kept in front of the agent and checked at the end" : "earlier list")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
            }
            if pins.isEmpty {
                Text("None now.").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            ForEach(pins) { r in row(r) }
            if isLatest {
                HStack(spacing: 6) {
                    TextField("Add a requirement…", text: $adding)
                        .textFieldStyle(.plain).font(Typo.caption)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.sidebar))
                        .onSubmit(add)
                    Button("Pin", action: add).buttonStyle(SecondaryButtonStyle(height: 22))
                        .disabled(adding.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
    }

    private func row(_ r: Requirement) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: r.symbol).font(.system(size: 11)).foregroundStyle(r.enforced ? Palette.aquaInk : Palette.ink3)
                .frame(width: 14).help(r.kindLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.text).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if let note = r.note, r.status != nil {
                    Text(note).font(Typo.caption).foregroundStyle(r.status == "fail" ? Palette.roseInk : Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if r.enforced {
                    Text(r.kindLabel + ((r.paths ?? []).isEmpty ? "" : ": " + (r.paths ?? []).joined(separator: ", ")))
                        .font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            Spacer(minLength: 6)
            switch r.status {
            case "pass": StatusPill(text: "Met", kind: .ready)
            case "fail": StatusPill(text: "Not met", kind: .error)
            default: EmptyView()
            }
            if isLatest {
                Button { session.removePin(r.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Unpin")
            }
        }
    }

    private func add() {
        session.addPin(adding)
        adding = ""
    }
}
