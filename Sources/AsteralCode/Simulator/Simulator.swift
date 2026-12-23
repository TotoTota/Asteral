import AppKit
import Foundation

/// Finds Xcode without needing `xcode-select` to point at it (the Command Line Tools alone can't run simulators).
enum XcodeEnv {
    struct Install: Equatable {
        let app: URL
        var developerDir: URL { app.appendingPathComponent("Contents/Developer") }
        var simulatorApp: URL { developerDir.appendingPathComponent("Applications/Simulator.app") }
        let version: String
    }

    /// Tests can pretend there is no Xcode, or point at a fake one.
    nonisolated(unsafe) static var override: Install?? = nil

    static func find() -> Install? {
        if let o = override { return o }
        var candidates: [URL] = []
        // Whatever xcode-select points to, if it's inside an Xcode app.
        if let out = try? Workspace.run("/usr/bin/xcode-select", ["-p"], timeout: 5), out.status == 0 {
            let path = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let r = path.range(of: ".app/") ?? path.range(of: ".app", options: .backwards), path.hasSuffix(".app") || path[r.upperBound...].hasPrefix("Contents") {
                candidates.append(URL(fileURLWithPath: String(path[..<r.upperBound]).replacingOccurrences(of: ".app/", with: ".app")))
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in ["/Applications", home + "/Applications"] {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }.sorted()
            candidates += names.map { URL(fileURLWithPath: dir).appendingPathComponent($0) }
        }
        for app in candidates {
            let plist = app.appendingPathComponent("Contents/Info.plist")
            guard let data = FileManager.default.contents(atPath: plist.path),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  info["CFBundleIdentifier"] as? String == "com.apple.dt.Xcode",
                  FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Developer/usr/bin/simctl").path)
                    || FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Developer/usr/bin").path) else { continue }
            return Install(app: app, version: info["CFBundleShortVersionString"] as? String ?? "")
        }
        return nil
    }
}

/// Parsers for simctl and xcodebuild JSON, kept free of process calls so they can be tested without Xcode.
enum SimParse {
    struct Runtime: Equatable, Identifiable { let id: String; let name: String; let version: String; let platform: String }
    struct DeviceType: Equatable, Identifiable { let id: String; let name: String; let family: String }
    struct Device: Equatable, Identifiable { let id: String; let name: String; let state: String; let runtime: String; let typeID: String }

    static func list(_ json: Data) -> (runtimes: [Runtime], types: [DeviceType], devices: [Device]) {
        guard let d = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return ([], [], []) }
        let runtimes = (d["runtimes"] as? [[String: Any]] ?? []).compactMap { r -> Runtime? in
            guard r["isAvailable"] as? Bool != false, let id = r["identifier"] as? String else { return nil }
            let name = r["name"] as? String ?? id
            let platform = r["platform"] as? String ?? (name.hasPrefix("iOS") ? "iOS" : "")
            return Runtime(id: id, name: name, version: r["version"] as? String ?? "", platform: platform)
        }
        let types = (d["devicetypes"] as? [[String: Any]] ?? []).compactMap { t -> DeviceType? in
            guard let id = t["identifier"] as? String, let name = t["name"] as? String else { return nil }
            return DeviceType(id: id, name: name, family: t["productFamily"] as? String ?? (name.hasPrefix("iPad") ? "iPad" : name.hasPrefix("iPhone") ? "iPhone" : ""))
        }
        var devices: [Device] = []
        for (runtime, list) in d["devices"] as? [String: [[String: Any]]] ?? [:] {
            for x in list where x["isAvailable"] as? Bool != false {
                guard let udid = x["udid"] as? String else { continue }
                devices.append(Device(id: udid, name: x["name"] as? String ?? "Device", state: x["state"] as? String ?? "Shutdown",
                                      runtime: runtime, typeID: x["deviceTypeIdentifier"] as? String ?? ""))
            }
        }
        return (runtimes, types, devices.sorted { $0.name < $1.name })
    }

    /// The newest iOS runtime and a current iPhone to put on it.
    static func defaultDevice(runtimes: [Runtime], types: [DeviceType]) -> (Runtime, DeviceType)? {
        let ios = runtimes.filter { $0.platform == "iOS" }.sorted { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
        guard let runtime = ios.last else { return nil }
        let phones = types.filter { $0.family == "iPhone" }
        let preferred = phones.last { $0.name.hasSuffix(" Pro") && !$0.name.contains("Max") } ?? phones.last
        return preferred.map { (runtime, $0) }
    }

    static func schemes(_ json: Data) -> [String] {
        guard let d = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return [] }
        let container = (d["workspace"] ?? d["project"]) as? [String: Any]
        return container?["schemes"] as? [String] ?? []
    }

    /// The Xcode workspace or project at the top of the project (a workspace wins, CocoaPods-style).
    static func container(in root: URL) -> URL? {
        let fm = FileManager.default
        var found: [URL] = []
        func scan(_ dir: URL, depth: Int) {
            guard depth <= 2, let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for n in names.sorted() where !n.hasPrefix(".") && !["node_modules", "Pods", "build", "DerivedData", ".build", "Carthage"].contains(n) {
                let u = dir.appendingPathComponent(n)
                if n.hasSuffix(".xcworkspace") || n.hasSuffix(".xcodeproj") { found.append(u); continue }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue { scan(u, depth: depth + 1) }
            }
        }
        scan(root, depth: 0)
        let shallow = found.sorted { $0.pathComponents.count < $1.pathComponents.count }
        return shallow.first { $0.pathExtension == "xcworkspace" } ?? shallow.first
    }

    /// The app xcodebuild produced, and its bundle id.
    static func builtApp(in products: URL, scheme: String) -> (URL, String)? {
        let fm = FileManager.default
        let apps = ((try? fm.contentsOfDirectory(at: products, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "app" }
        let pick = apps.first { $0.deletingPathExtension().lastPathComponent == scheme }
            ?? apps.max { (a, b) in
                ((try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    < ((try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
        guard let app = pick, let data = fm.contents(atPath: app.appendingPathComponent("Info.plist").path),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String else { return nil }
        return (app, id)
    }

    /// Build errors from xcodebuild output, without the noise.
    static func errors(_ log: String) -> [String] {
        var seen = Set<String>()
        return log.split(separator: "\n").map(String.init).filter { $0.contains(" error: ") || $0.hasPrefix("error: ") || $0.contains("** BUILD FAILED **") }
            .filter { seen.insert($0).inserted }
    }
}

/// The iOS Simulator for the Simulator tab and the agent's ios_* tools. Devices live in Asteral's own device set
/// (data/code/simulators) and builds in data/code/ios-build, so nothing lands in ~/Library/Developer.
@MainActor
final class SimulatorModel: ObservableObject {
    enum State: Equatable { case checking, noXcode, noRuntime(XcodeEnv.Install), ready(XcodeEnv.Install) }

    static weak var shared: SimulatorModel?

    @Published var state: State = .checking
    @Published var runtimes: [SimParse.Runtime] = []
    @Published var deviceTypes: [SimParse.DeviceType] = []
    @Published var devices: [SimParse.Device] = []
    @Published var selected: String?
    @Published var screen: NSImage?
    @Published var busy: String?
    @Published var schemes: [String] = []
    @Published var scheme: String?
    @Published var container: URL?
    @Published var buildLog: [String] = []
    @Published var buildErrors: [String] = []
    @Published var appLog: [String] = []
    @Published var running: (bundleID: String, name: String)?
    @Published var dark = false
    /// A background check for Xcode or a runtime is in progress (the setup screen shows a spinner).
    @Published var checkingNow = false
    @Published var recording = false
    @Published var lastRecording: URL?
    var watching = false
    private var setupPoll: Task<Void, Never>?
    private var recorder: Process?

    private var project: URL?
    private var screenTask: Task<Void, Never>?
    private var logProcess: Process?

    static var deviceSet: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("simulators", isDirectory: true)) }
    static var buildRoot: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("ios-build", isDirectory: true)) }

    init() { SimulatorModel.shared = self }

    var install: XcodeEnv.Install? {
        switch state { case .ready(let i), .noRuntime(let i): return i; default: return nil }
    }
    var isReady: Bool { if case .ready = state { return true } else { return false } }
    var device: SimParse.Device? { devices.first { $0.id == selected } }
    var booted: Bool { device?.state == "Booted" }

    // MARK: Setup

    func refresh(project: URL?) {
        self.project = project
        Task { await check() }
    }

    /// Looks for Xcode and an iOS runtime; the setup screen moves on by itself when they appear.
    /// Snapshots show demo states; nothing is checked or run then.
    nonisolated(unsafe) static var frozen = false

    func check() async {
        guard !checkingNow, !Self.frozen else { return }
        checkingNow = true
        defer { checkingNow = false }
        let found = await Task.detached { XcodeEnv.find() }.value
        guard let found else { state = .noXcode; return }
        await reloadDevices(found)
        let hasIOS = runtimes.contains { $0.platform == "iOS" }
        let next: State = hasIOS ? .ready(found) : .noRuntime(found)
        if next != state { state = next }
        if hasIOS { await loadProject() }
    }

    /// While the setup screen is visible, check again every few seconds (installing Xcode takes a while).
    func startSetupPolling() {
        guard setupPoll == nil else { return }
        setupPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard let self, self.watching, !self.isReady else { break }
                await self.check()
            }
            self?.setupPoll = nil
        }
    }

    func stopSetupPolling() { setupPoll?.cancel(); setupPoll = nil }

    /// Opens Xcode's settings, where iOS simulator runtimes are added.
    func openXcodeComponents() {
        guard let install else { return }
        NSWorkspace.shared.open(install.app)
    }

    private func reloadDevices(_ install: XcodeEnv.Install? = nil) async {
        guard let install = install ?? self.install else { return }
        let (status, out) = await simctl(["list", "-j"], install: install)
        guard status == 0 else { return }
        let parsed = SimParse.list(Data(out.utf8))
        runtimes = parsed.runtimes
        deviceTypes = parsed.types
        devices = parsed.devices
        if selected == nil || !devices.contains(where: { $0.id == selected }) {
            selected = devices.first { $0.state == "Booted" }?.id ?? devices.first?.id
        }
    }

    private func loadProject() async {
        guard let project, let install else { container = nil; schemes = []; return }
        container = await Task.detached { SimParse.container(in: project) }.value
        guard let container else { schemes = []; return }
        let flag = container.pathExtension == "xcworkspace" ? "-workspace" : "-project"
        let out = await run("/usr/bin/xcrun", ["xcodebuild", "-list", "-json", flag, container.path], install: install, timeout: 120)
        schemes = SimParse.schemes(Data(out.1.utf8))
        if scheme == nil || !schemes.contains(scheme!) {
            scheme = schemes.first { $0 == container.deletingPathExtension().lastPathComponent } ?? schemes.first
        }
    }

    /// Creates the first device in Asteral's set: the newest iOS with a current iPhone.
    func ensureDevice() async -> SimParse.Device? {
        if let d = device { return d }
        guard let install, let (runtime, type) = SimParse.defaultDevice(runtimes: runtimes, types: deviceTypes) else { return nil }
        return await createDevice(type: type, runtime: runtime, install: install)
    }

    @discardableResult
    func createDevice(type: SimParse.DeviceType, runtime: SimParse.Runtime, install: XcodeEnv.Install? = nil) async -> SimParse.Device? {
        guard let install = install ?? self.install else { return nil }
        busy = "Creating \(type.name)…"
        defer { busy = nil }
        let (status, out) = await simctl(["create", type.name, type.id, runtime.id], install: install)
        guard status == 0 else { buildLog = ["Couldn't create the simulator: \(out)"]; return nil }
        selected = out.trimmingCharacters(in: .whitespacesAndNewlines)
        await reloadDevices(install)
        return device
    }

    func deleteDevice(_ id: String) async {
        guard install != nil else { return }
        _ = await simctl(["delete", id])
        await reloadDevices()
    }

    // MARK: Device

    func boot() async {
        guard let d = await ensureDevice() else { return }
        if d.state != "Booted" {
            busy = "Booting \(d.name)…"
            _ = await simctl(["boot", d.id])
            _ = await simctl(["bootstatus", d.id], timeout: 240)
            busy = nil
            await reloadDevices()
        }
        if watching { startScreen() }
    }

    func shutdown() async {
        guard let d = device else { return }
        stopScreen()
        stopLogs()
        _ = await simctl(["shutdown", d.id])
        running = nil
        screen = nil
        await reloadDevices()
    }

    func setAppearance(dark: Bool) async {
        guard let d = device, booted else { return }
        self.dark = dark
        _ = await simctl(["ui", d.id, "appearance", dark ? "dark" : "light"])
    }

    /// Restarts the running app (or launches the last one built).
    func relaunch() async {
        guard let d = device, booted, let app = running else { return }
        _ = await simctl(["launch", "--terminate-running-process", d.id, app.bundleID], timeout: 60)
        startLogs(process: app.name)
    }

    /// Screen recording to data/code/simulators/recordings; stop reveals the file.
    func toggleRecording() {
        if let r = recorder {
            r.interrupt()
            recorder = nil
            recording = false
            if let url = lastRecording {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            return
        }
        guard let install, let d = device, booted else { return }
        let dir = CodePaths.dir(Self.deviceSet.appendingPathComponent("recordings", isDirectory: true))
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let url = dir.appendingPathComponent("\(d.name) \(f.string(from: Date())).mov")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["simctl", "--set", Self.deviceSet.path, "io", d.id, "recordVideo", "--codec=h264", "--force", url.path]
        p.environment = Self.environment(install)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); recorder = p; recording = true; lastRecording = url } catch {}
    }

    func openURL(_ url: String) async {
        guard let d = device, booted else { return }
        _ = await simctl(["openurl", d.id, url])
    }

    func erase() async {
        guard let d = device else { return }
        await shutdown()
        _ = await simctl(["erase", d.id])
    }

    /// Simulator.app opened on Asteral's device set, for tapping and typing.
    func openInSimulator() {
        guard let install, let d = device else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", install.simulatorApp.path, "--args", "-DeviceSetPath", Self.deviceSet.path, "-CurrentDeviceUDID", d.id]
        try? p.run()
    }

    // MARK: Live screen

    func startScreen() {
        guard screenTask == nil, booted, !Self.frozen else { return }
        screenTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.watching, self.booted else { break }
                if let img = await self.screenshot() { self.screen = img }
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
            self?.screenTask = nil
        }
    }

    func stopScreen() { screenTask?.cancel(); screenTask = nil }

    func screenshot() async -> NSImage? {
        guard let d = device else { return nil }
        let file = CodePaths.dir(Self.deviceSet.appendingPathComponent("tmp", isDirectory: true)).appendingPathComponent("screen-\(d.id).png")
        let (status, _) = await simctl(["io", d.id, "screenshot", "--type=png", file.path], timeout: 20)
        guard status == 0, let data = FileManager.default.contents(atPath: file.path) else { return nil }
        try? FileManager.default.removeItem(at: file)
        return NSImage(data: data)
    }

    // MARK: Build & run

    /// Builds the scheme for the simulator, installs and launches it. Returns a report for the user or the agent.
    func buildAndRun(scheme requested: String? = nil) async -> (ok: Bool, report: String) {
        guard let install else { return (false, "Xcode isn't installed, so iOS apps can't be built here.") }
        if container == nil || schemes.isEmpty { await loadProject() }
        guard let container else { return (false, "This project has no .xcodeproj or .xcworkspace to build.") }
        guard let scheme = requested ?? scheme ?? schemes.first else { return (false, "No scheme found in \(container.lastPathComponent).") }
        guard let d = await ensureDevice() else { return (false, "No iOS simulator runtime is installed. Add one in Xcode → Settings → Components.") }
        self.scheme = scheme
        busy = "Building \(scheme)…"
        buildLog = []
        buildErrors = []
        defer { busy = nil }
        let derived = Self.buildRoot.appendingPathComponent(String(Journal.sha(Data(container.path.utf8)).prefix(16)), isDirectory: true)
        let flag = container.pathExtension == "xcworkspace" ? "-workspace" : "-project"
        let args = ["xcodebuild", flag, container.path, "-scheme", scheme, "-configuration", "Debug", "-sdk", "iphonesimulator",
                    "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", derived.path, "build"]
        let (status, log) = await run("/usr/bin/xcrun", args, install: install, timeout: 1800, stream: true)
        buildErrors = SimParse.errors(log)
        guard status == 0 else {
            let errs = buildErrors.isEmpty ? log.split(separator: "\n").suffix(30).joined(separator: "\n") : buildErrors.prefix(40).joined(separator: "\n")
            return (false, "Build failed for \(scheme):\n\(errs)")
        }
        guard let (app, bundleID) = SimParse.builtApp(in: derived.appendingPathComponent("Build/Products/Debug-iphonesimulator"), scheme: scheme) else {
            return (false, "The build succeeded but no .app was found (is \(scheme) an iOS app target?).")
        }
        if d.state != "Booted" { await boot() }
        busy = "Installing \(app.deletingPathExtension().lastPathComponent)…"
        let installed = await simctl(["install", d.id, app.path], timeout: 300)
        guard installed.0 == 0 else { return (false, "Couldn't install the app: \(installed.1)") }
        busy = "Launching…"
        let launched = await simctl(["launch", "--terminate-running-process", d.id, bundleID], timeout: 120)
        guard launched.0 == 0 else { return (false, "Installed, but the app didn't launch: \(launched.1)") }
        running = (bundleID, app.deletingPathExtension().lastPathComponent)
        startLogs(process: app.deletingPathExtension().lastPathComponent)
        if watching { startScreen() }
        let runtime = runtimes.first { $0.id == d.runtime }?.name ?? "iOS"
        return (true, "Built \(scheme) and launched \(bundleID) on \(d.name) (\(runtime)).")
    }

    // MARK: Logs

    func startLogs(process name: String) {
        stopLogs()
        appLog = []
        guard let install, let d = device else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["simctl", "--set", Self.deviceSet.path, "spawn", d.id, "log", "stream", "--style", "compact", "--level", "debug",
                       "--predicate", "process == \"\(name)\""]
        p.environment = Self.environment(install)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            guard !text.isEmpty else { h.readabilityHandler = nil; return } // ended: without this the handler spins
            let lines = text.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("Filtering the log data") }
            Task { @MainActor in
                guard let self else { return }
                self.appLog.append(contentsOf: lines)
                if self.appLog.count > 400 { self.appLog.removeFirst(self.appLog.count - 400) }
            }
        }
        try? p.run()
        logProcess = p
    }

    func stopLogs() { logProcess?.terminate(); logProcess = nil }

    // MARK: Processes

    static func environment(_ install: XcodeEnv.Install) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["DEVELOPER_DIR"] = install.developerDir.path
        return env
    }

    func simctl(_ args: [String], install: XcodeEnv.Install? = nil, timeout: TimeInterval = 120) async -> (Int32, String) {
        guard let install = install ?? self.install else { return (1, "Xcode isn't installed.") }
        return await run("/usr/bin/xcrun", ["simctl", "--set", Self.deviceSet.path] + args, install: install, timeout: timeout)
    }

    private func run(_ exe: String, _ args: [String], install: XcodeEnv.Install, timeout: TimeInterval, stream: Bool = false) async -> (Int32, String) {
        let env = Self.environment(install)
        let cwd = project
        if !stream {
            let out = await Task.detached { try? Workspace.run(exe, args, cwd: cwd, env: env, timeout: timeout) }.value
            return (out?.status ?? 1, out?.text ?? "")
        }
        // Builds stream their output into the tab as they go.
        return await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.environment = env
            if let cwd { p.currentDirectoryURL = cwd }
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            let collector = OutputCollector()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let data = h.availableData
                guard !data.isEmpty else { return }
                collector.append(data)
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
                Task { @MainActor in
                    guard let self else { return }
                    self.buildLog.append(contentsOf: lines)
                    if self.buildLog.count > 600 { self.buildLog.removeFirst(self.buildLog.count - 600) }
                }
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
                cont.resume(returning: (proc.terminationStatus, collector.text))
            }
            do { try p.run() } catch { cont.resume(returning: (127, error.localizedDescription)); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
    }
}
