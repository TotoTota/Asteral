import AsteralBrand
import AppKit
import SwiftUI

/// `Asteral --snapshot <out-dir>` renders every page offscreen to PNG (for docs and visual checks).
enum Snapshot {
    static func run(_ args: [String]) -> Never {
        let dir = URL(fileURLWithPath: args.first ?? ".")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        MainActor.assumeIsolated {
            let state = AppState()
            let dark = args.contains("--dark")
            RAMCard.startWithApps = args.contains("--apps")
            if args.contains("--demo") {
                state.phase = .ready
                state.servedContext = 135_168
                state.decodeRate = 64
                state.prefillRate = 410
                state.streamKind = .answering
                state.runningEngine = .llama
                state.compactions = [CompactionEvent(protocolName: "messages", beforeTokens: 118_204, afterTokens: 38_911,
                                                     summarizedItems: 84, reused: false)]
                state.lastPromptTokens = 41_220
                state.lastCachedTokens = 38_911
                state.tokensSaved = 48_300
                state.outputsPruned = 36
            }
            let only = args.firstIndex(of: "--only").flatMap { i in i + 1 < args.count ? Page(rawValue: args[i + 1]) : nil }
            for page in Page.allCases where only == nil || only == page {
                let view = RootView(page: page).environmentObject(state).environmentObject(state.settings)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 1080, height: args.contains("--tall") ? 2300 : 720)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(page == .launch ? 7 : 1.2))
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(page.rawValue)\(dark ? "-dark" : "").png"))
                print("wrote \(page.rawValue).png")
            }
        }
        exit(0)
    }
}
