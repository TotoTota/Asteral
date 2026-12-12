import AsteralBrand
import AppKit
import SwiftUI

struct LaunchPage: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    @State private var snippetFor: Harness?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Open a coding agent already connected to Asteral, with the model, context window and compaction limits set. Launch never writes to the agents' own config files; Setup shows what to paste for the others.")
                    .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)

                Card {
                    HStack(spacing: 10) {
                        Image(systemName: "folder").foregroundStyle(Palette.ink2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start agents in").font(Typo.caption).foregroundStyle(Palette.ink2)
                            Text(abbreviate(settings.harnessFolder)).font(Typo.mono).foregroundStyle(Palette.ink)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button("Choose folder") { chooseFolder() }.buttonStyle(SecondaryButtonStyle())
                    }
                }

                section("Coding agents", Harnesses.all.filter { $0.group == "Coding agents" })
                section("Editors and apps", Harnesses.all.filter { $0.group == "Editors and apps" })
            }
            .padding(24)
        }
        .onAppear { if !app.harnessesScanned { app.scanHarnesses() } }
        .sheet(item: $snippetFor) { h in SnippetSheet(harness: h, text: Harnesses.snippet(for: h, ctx: app.harnessContext)) }
    }

    private func section(_ title: String, _ items: [Harness]) -> some View {
        Card(title, accessory: title == "Coding agents" ? AnyView(
            Button("Rescan") { app.scanHarnesses() }.buttonStyle(PlainLinkStyle())
        ) : nil) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, h in
                    if i > 0 { Divider().overlay(Palette.hairline) }
                    HarnessRow(harness: h, path: h.binary.flatMap { app.harnessPaths[$0] }, scanned: app.harnessesScanned,
                               ready: app.isReady, launch: { app.launch(h) }, setup: { snippetFor = h })
                }
            }
        }
    }

    private func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: settings.harnessFolder)
        panel.prompt = "Use folder"
        if panel.runModal() == .OK, let url = panel.url { settings.harnessFolder = url.path }
    }
}

private struct HarnessRow: View {
    let harness: Harness
    let path: String?
    let scanned: Bool
    let ready: Bool
    let launch: () -> Void
    let setup: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            HarnessIcon(harness: harness, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(harness.name).font(Typo.label).foregroundStyle(Palette.ink)
                    Text(harness.speaks).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
                Text(harness.tagline).font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            Spacer(minLength: 8)
            status
            if harness.mode == .app {
                Button("Open") { if let u = Harnesses.appURL(harness) { NSWorkspace.shared.open(u) } }
                    .buttonStyle(SecondaryButtonStyle()).disabled(Harnesses.appURL(harness) == nil)
            } else if harness.mode == .unsupported {
                Button("Why not", action: setup).buttonStyle(SecondaryButtonStyle())
            } else {
                Button("Setup", action: setup).buttonStyle(SecondaryButtonStyle())
            }
            if harness.mode == .snippet, !harness.install.isEmpty, path == nil, scanned {
                Button(copied ? "Copied" : "Copy install command") { Harnesses.copy(harness.install); copied = true }
                    .buttonStyle(SecondaryButtonStyle()).help(harness.install)
            }
            if harness.mode == .launch {
                if path != nil {
                    Button("Launch", action: launch)
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!ready)
                        .help(ready ? "Opens Terminal with \(harness.name) connected to Asteral" : "Start the engine first")
                } else if scanned {
                    Button(copied ? "Copied" : "Copy install command") { Harnesses.copy(harness.install); copied = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .help(harness.install)
                }
            }
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private var status: some View {
        if harness.mode == .unsupported {
            StatusPill(text: "Can't connect", kind: .neutral)
        } else if harness.mode == .app {
            StatusPill(text: Harnesses.appURL(harness) != nil ? "Built in" : "Not built", kind: Harnesses.appURL(harness) != nil ? .ready : .neutral)
        } else if harness.mode == .snippet, harness.binary != nil || !harness.apps.isEmpty {
            if path != nil || Harnesses.appURL(harness) != nil { StatusPill(text: "Installed", kind: .ready) }
        } else if harness.mode == .launch {
            if path != nil { StatusPill(text: "Installed", kind: .ready) }
            else if scanned { StatusPill(text: "Not installed", kind: .neutral) }
            else { ProgressView().controlSize(.small) }
        }
    }
}

private struct SnippetSheet: View {
    let harness: Harness
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(harness.mode == .unsupported ? "\(harness.name) and Asteral" : "Connect \(harness.name)").font(Typo.title).foregroundStyle(Palette.ink)
            ScrollView {
                Text(text).font(Typo.mono).foregroundStyle(Palette.ink).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.sidebar))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.hairline))
            HStack {
                Text("The engine must be running for clients to connect.").font(Typo.caption).foregroundStyle(Palette.ink2)
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(copied ? "Copied" : "Copy") { Harnesses.copy(text); copied = true }.buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(22)
        .frame(width: 600, height: 420)
        .background(Palette.canvas)
    }
}


/// A harness's real app icon when the app is installed, otherwise a brand-coloured initial.
struct HarnessIcon: View {
    let harness: Harness
    var size: CGFloat = 34

    var body: some View {
        if let url = Harnesses.appURL(harness) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(Palette.hex(harness.tint))
                Text(harness.monogram).font(.system(size: size * (harness.monogram.count > 1 ? 0.34 : 0.46), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}
