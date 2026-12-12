import AppKit
import AsteralBrand
import SwiftUI

/// The Simulator tab: one iPhone that walks through setup (Xcode, then an iOS simulator) and then shows the
/// running app, with controls underneath.
struct SimulatorTab: View {
    @ObservedObject var session: AgentSession
    @ObservedObject var model: SimulatorModel
    @EnvironmentObject var engine: EngineConnection
    @State private var showConsole = false
    @State private var console: Console = .build
    @State private var urlText = ""
    @State private var askURL = false

    enum Console: String { case build, logs }

    var body: some View {
        VStack(spacing: 0) {
            if model.isReady { topBar; Divider().overlay(Palette.hairline) }
            ZStack {
                Palette.sidebar
                VStack(spacing: 14) {
                    PhoneFrame(island: model.isReady && model.booted) { screenContent }
                    if model.isReady { controlBar }
                }
                .padding(.horizontal, 20).padding(.vertical, 18)
            }
            if model.isReady && showConsole { consoleView }
        }
        .onAppear {
            model.watching = true
            Task { await model.check() }
            model.startSetupPolling()
            if model.booted { model.startScreen() }
        }
        .onDisappear { model.watching = false; model.stopScreen(); model.stopSetupPolling() }
        .onChange(of: model.isReady) { _, ready in if !ready { model.startSetupPolling() } }
        .onChange(of: model.buildErrors) { _, errors in if !errors.isEmpty { console = .build; showConsole = true } }
        .onChange(of: session.workspace.root) { _, root in model.refresh(project: root) }
        .alert("Open a URL in the simulator", isPresented: $askURL) {
            TextField("https:// or myapp://", text: $urlText)
            Button("Open") { Task { await model.openURL(urlText) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Inside the phone

    @ViewBuilder private var screenContent: some View {
        switch model.state {
        case .checking, .noXcode, .noRuntime: SetupScreen(model: model)
        case .ready:
            if let screen = model.screen, model.booted {
                Image(nsImage: screen).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
                    .contentShape(Rectangle())
                    .onTapGesture { model.openInSimulator() }
                    .help("Click to tap and type in Simulator")
            } else {
                VStack(spacing: 10) {
                    if let busy = model.busy {
                        ProgressView().controlSize(.small).tint(.white)
                        Text(busy).font(Typo.caption).foregroundStyle(.white.opacity(0.8))
                    } else {
                        Image(systemName: "power").font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                        Text(model.booted ? "Starting…" : model.device == nil ? "Click to create and boot an iPhone" : "Click to boot \(model.device!.name)")
                            .font(Typo.caption).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
                .contentShape(Rectangle())
                .onTapGesture { if model.busy == nil { Task { await model.boot() } } }
            }
        }
    }

    // MARK: Bars

    private var topBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(model.devices) { d in
                    Button { model.selected = d.id } label: {
                        Text("\(d.name) · \(model.runtimes.first { $0.id == d.runtime }?.name ?? "")\(d.state == "Booted" ? " · running" : "")")
                    }
                }
                if !model.devices.isEmpty { Divider() }
                Menu("New simulator") {
                    let ios = model.runtimes.filter { $0.platform == "iOS" }.sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
                    ForEach(model.deviceTypes.filter { $0.family == "iPhone" || $0.family == "iPad" }.reversed()) { t in
                        if let r = ios.first { Button(t.name) { Task { await model.createDevice(type: t, runtime: r) } } }
                    }
                }
                if let d = model.device {
                    Divider()
                    Button("Erase content and settings", role: .destructive) { Task { await model.erase() } }
                    Button("Delete \(d.name)", role: .destructive) { Task { await model.deleteDevice(d.id) } }
                }
            } label: {
                Label(model.device?.name ?? "iPhone", systemImage: "iphone").font(Typo.label)
            }
            .menuStyle(.button).buttonStyle(.plain).fixedSize()
            Button { Task { model.booted ? await model.shutdown() : await model.boot() } } label: {
                Image(systemName: model.booted ? "stop.fill" : "power")
            }
            .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(model.booted ? "Shut down" : "Boot").disabled(model.busy != nil)
            Spacer(minLength: 4)
            if model.schemes.count > 1 {
                Picker("", selection: Binding(get: { model.scheme ?? "" }, set: { model.scheme = $0 })) {
                    ForEach(model.schemes, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(maxWidth: 140)
            }
            Button {
                Task {
                    let r = await model.buildAndRun()
                    if !r.ok { session.notice("iOS build: " + r.report.prefix(600)) }
                }
            } label: { Label(model.busy?.hasPrefix("Building") == true ? "Building…" : "Build & Run", systemImage: "play.fill") }
                .buttonStyle(PrimaryButtonStyle(height: 26)).fixedSize()
                .disabled(model.container == nil || model.busy != nil)
                .help(model.container.map { "Build \($0.lastPathComponent) for the simulator and launch it" } ?? "No .xcodeproj or .xcworkspace in this project")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// The controls under the phone.
    private var controlBar: some View {
        HStack(spacing: 2) {
            barButton("arrow.clockwise", "Relaunch the app", enabled: model.running != nil && model.booted) { Task { await model.relaunch() } }
            barButton("house", "Open in Simulator to use Home, gestures and the keyboard", enabled: model.device != nil) { model.openInSimulator() }
            barDivider
            barButton("camera", engine.supportsImages ? "Attach the screen to your next message" : "Turn on Vision input in Asteral to send screenshots to Nova",
                      enabled: model.booted && engine.supportsImages) {
                Task { if let img = await model.screenshot(), let path = Attachments.save(img) { session.attachments.append(path) } }
            }
            barButton(model.recording ? "stop.circle.fill" : "record.circle", model.recording ? "Stop recording (shows the file)" : "Record the screen",
                      enabled: model.booted || model.recording, tint: model.recording ? Palette.roseInk : nil) { model.toggleRecording() }
            barDivider
            barButton("circle.lefthalf.filled", model.dark ? "Light appearance" : "Dark appearance", enabled: model.booted) {
                Task { await model.setAppearance(dark: !model.dark) }
            }
            barButton("link", "Open a URL", enabled: model.booted) { askURL = true }
            barDivider
            barButton("terminal", showConsole ? "Hide build output and log" : "Show build output and log", enabled: true,
                      tint: showConsole ? Palette.lilacStrong : nil) { showConsole.toggle() }
        }
        .padding(.horizontal, 8).frame(height: 36)
        .background(Capsule().fill(Palette.surface))
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }

    private var barDivider: some View { Rectangle().fill(Palette.hairline).frame(width: 1, height: 16).padding(.horizontal, 4) }

    private func barButton(_ symbol: String, _ help: String, enabled: Bool, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(tint ?? Palette.ink2).opacity(enabled ? 1 : 0.35).disabled(!enabled).help(help)
    }

    // MARK: Console

    private var consoleView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Picker("", selection: $console) {
                    Text(model.buildErrors.isEmpty ? "Build" : "Build · \(model.buildErrors.count) errors").tag(Console.build)
                    Text("App log").tag(Console.logs)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if model.container == nil { Text("No Xcode project in this folder").font(Typo.caption).foregroundStyle(Palette.ink3) }
                Spacer()
                let lines = consoleLines
                if !lines.isEmpty {
                    Button("Send to agent") {
                        let what = console == .build ? (model.buildErrors.isEmpty ? "The iOS build output" : "The iOS build failed with these errors") : "The iOS app's recent log"
                        session.send("\(what):\n```\n\(lines.joined(separator: "\n").trimmedMiddle(8000))\n```\nLook into it and fix the cause.")
                    }
                    .buttonStyle(SecondaryButtonStyle(height: 22)).disabled(session.running)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(consoleLines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(line.contains("error:") ? Palette.roseInk : Palette.ink2)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if consoleLines.isEmpty {
                        Text(console == .build ? "Build output appears here." : (model.running == nil ? "Run the app to see its log." : "Waiting for \(model.running!.name) to log…"))
                            .font(Typo.caption).foregroundStyle(Palette.ink3)
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
            .frame(height: 150)
        }
        .background(Palette.canvas)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var consoleLines: [String] {
        console == .build ? (model.buildErrors.isEmpty ? Array(model.buildLog.suffix(200)) : model.buildErrors) : Array(model.appLog.suffix(200))
    }
}

/// Setup inside the phone: install Xcode, then an iOS simulator. It moves on by itself as each step finishes.
private struct SetupScreen: View {
    @ObservedObject var model: SimulatorModel

    private enum Status { case current, done, locked }

    var body: some View {
        let hasXcode: Bool = { if case .noXcode = model.state { return false }; if case .checking = model.state { return false }; return true }()
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("Set up the iOS simulator").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
                Text("Progress updates automatically as each step finishes.").font(Typo.caption).foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 34).padding(.horizontal, 14)
            VStack(spacing: 8) {
                step("Install Xcode",
                     hasXcode ? "Xcode \(model.install?.version ?? "") is installed." : "Free from the Mac App Store.",
                     hasXcode ? .done : .current)
                step("Install Simulator",
                     !hasXcode ? "Available once Xcode is installed." : "In Xcode, open Settings → Components and get iOS.",
                     hasXcode ? .current : .locked)
            }
            .padding(.horizontal, 14).padding(.top, 18)
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(hasXcode ? "Waiting for an iOS simulator…" : "Checking for Xcode…").font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            .padding(.top, 14)
            Spacer(minLength: 12)
            Text("Xcode is a trademark of Apple Inc., registered in the U.S. and other countries.")
                .font(.system(size: 9)).foregroundStyle(Palette.ink3).multilineTextAlignment(.center).padding(.horizontal, 14)
            Button {
                if hasXcode { model.openXcodeComponents() }
                else { NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/id497799835")!) }
            } label: {
                Text(hasXcode ? "Open Xcode" : "Open Mac App Store").font(Typo.label).foregroundStyle(Palette.onPastel)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.lilac))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
    }

    private func step(_ title: String, _ detail: String, _ status: Status) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                switch status {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.lilacStrong)
                case .current: Image(systemName: "circle").foregroundStyle(Palette.ink)
                case .locked: Image(systemName: "circle").foregroundStyle(Palette.ink3.opacity(0.5))
                }
            }
            .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.label).foregroundStyle(status == .locked ? Palette.ink3 : Palette.ink)
                Text(detail).font(Typo.caption).foregroundStyle(status == .locked ? Palette.ink3.opacity(0.8) : Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(status == .current ? Palette.selection : Palette.canvas.opacity(status == .locked ? 0.6 : 1)))
    }
}

/// A modern iPhone: titanium edge, black bezel, side buttons and (when an app runs) the Dynamic Island.
struct PhoneFrame<Content: View>: View {
    var island: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let h = min(geo.size.height, geo.size.width * 2.08)
            let w = h / 2.08
            let r = w * 0.18
            ZStack {
                // Side buttons sit just outside the body.
                Group {
                    sideButton(height: h * 0.04).offset(x: -w / 2 - 1.5, y: -h * 0.27)
                    sideButton(height: h * 0.07).offset(x: -w / 2 - 1.5, y: -h * 0.19)
                    sideButton(height: h * 0.07).offset(x: -w / 2 - 1.5, y: -h * 0.10)
                    sideButton(height: h * 0.11).offset(x: w / 2 + 1.5, y: -h * 0.16)
                }
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.36), Color(white: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing))
                RoundedRectangle(cornerRadius: r - 2, style: .continuous).fill(Color.black).padding(2.5)
                content()
                    .clipShape(RoundedRectangle(cornerRadius: r - w * 0.04, style: .continuous))
                    .padding(w * 0.04)
                if island {
                    Capsule().fill(Color.black).frame(width: w * 0.3, height: w * 0.085).offset(y: -h / 2 + w * 0.085)
                }
            }
            .frame(width: w, height: h)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sideButton(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5).fill(Color(white: 0.45)).frame(width: 4, height: height)
    }
}
