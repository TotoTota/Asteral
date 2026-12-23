import AsteralBrand
import SwiftUI

/// The first launch: pick a model, let Asteral fetch and load it, say hello.
struct WelcomeSheet: View {
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    @State private var pick = ""
    @State private var started = false
    @State private var hello = "Hi Nova! What can you do for me?"

    var body: some View {
        VStack(spacing: 16) {
            PetView(mood: engine.state == .ready ? .ready : started ? .waking : .napping, size: 84)
            if started || engine.state == .ready { second } else { first }
        }
        .padding(28).frame(width: 520)
        .background(Palette.canvas)
        .onAppear { if pick.isEmpty { pick = engine.modelID } }
    }

    @ViewBuilder private var first: some View {
        Text("Welcome to Asteral Code").font(Typo.largeTitle).foregroundStyle(Palette.ink)
        Text("Nova works on this Mac, with models that run here. Your files and chats stay with you.")
            .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
        VStack(spacing: 6) {
            ForEach(ModelBrand.all.filter { !$0.more }) { b in
                Button { pick = b.id } label: {
                    HStack(spacing: 10) {
                        Image(systemName: pick == b.id ? "largecircle.fill.circle" : "circle").foregroundStyle(pick == b.id ? Palette.lilacStrong : Palette.ink3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.title).font(Typo.label).foregroundStyle(Palette.ink)
                            Text(b.tagline).font(Typo.caption).foregroundStyle(Palette.ink3)
                        }
                        Spacer()
                        Text(engine.onDisk(b) ? "On this Mac" : "Up to \(b.gigabytes) GB to download").font(Typo.caption).foregroundStyle(Palette.ink2)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(pick == b.id ? Palette.selection : Palette.surface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(pick == b.id ? .isSelected : [])
            }
        }
        if ProcessInfo.processInfo.physicalMemory < 24_000_000_000 {
            Text("These models are made for Macs with 24 GB of memory or more. Asteral checks the memory first and won't start one that doesn't fit.")
                .font(Typo.caption).foregroundStyle(Palette.roseInk).multilineTextAlignment(.center)
        }
        if CodePaths.asteralApp == nil {
            Text("Asteral isn't here yet. Put it in the same folder as Asteral Code, then open this again.").font(Typo.caption).foregroundStyle(Palette.roseInk)
        }
        HStack {
            Button("Not now") { close() }.buttonStyle(SecondaryButtonStyle(height: 30))
            Spacer()
            Button(engine.onDisk(ModelBrand.of(pick)) ? "Start \(ModelBrand.of(pick).name)" : "Download and start") { go() }
                .buttonStyle(PrimaryButtonStyle(height: 30)).keyboardShortcut(.defaultAction).disabled(CodePaths.asteralApp == nil)
        }
    }

    @ViewBuilder private var second: some View {
        if engine.state == .ready {
            Text("\(engine.brand.title) is ready").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            TextField("Say hello", text: $hello).textFieldStyle(.roundedBorder).onSubmit(say)
            HStack {
                Button("Look around first") { close() }.buttonStyle(SecondaryButtonStyle(height: 30))
                Spacer()
                Button("Say hello", action: say).buttonStyle(PrimaryButtonStyle(height: 30)).disabled(hello.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else if let note = engine.note, !engine.launching {
            Text("Not started yet").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text(note).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
            HStack {
                Button("Choose another model") { started = false }.buttonStyle(SecondaryButtonStyle(height: 30))
                Spacer()
                Button("Try again") { go() }.buttonStyle(PrimaryButtonStyle(height: 30))
            }
        } else {
            Text("Getting \(ModelBrand.of(pick).title) ready").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            if let p = engine.progress {
                ProgressView(value: p.fraction).tint(Palette.lilacStrong)
                Text(p.text).font(Typo.caption).foregroundStyle(Palette.ink2).monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
                Text("Loading the model into memory.").font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            HStack {
                Text("You can close this. It carries on in Asteral.").font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                Button("Close") { close() }.buttonStyle(SecondaryButtonStyle(height: 30))
            }
        }
    }

    private func go() {
        started = true
        let id = pick
        Task {
            if id != engine.modelID { await engine.switchModel(to: id) }
            engine.startAsteral()
        }
    }
    private func say() { close(); app.ask(hello) }
    private func close() { settings.welcomed = true; engine.wantsWelcome = false }
}
