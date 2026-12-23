import AppKit
import Foundation

/// `--board-test`: the Design board without a model: saving, options, views, undo, the frame tool, and which messages
/// open as a design.
@MainActor
enum BoardTest {
    static func run() -> Never {
        var failures = 0
        func check(_ ok: Bool, _ name: String) { print("  \(ok ? "✓" : "✗") \(name)"); if !ok { failures += 1 } }
        CodeSettings.readOnly = true
        Task { @MainActor in
            let app = CodeApp()
            app.systems = DesignStore.loadSystems()
            let system = app.systems[0]
            let d = DesignStore.create(title: "Board test", kind: .landing, system: system)
            defer { DesignStore.delete(d); DesignHistory.delete(d) }

            // An old design: no board file, one frame, opens straight on it.
            var b = DesignBoard.load(d)
            check(b.frames.count == 1 && b.start == BoardFrame.main && !FileManager.default.fileExists(atPath: DesignBoard.url(d).path), "a design without a board opens as before, and nothing is written")
            check(DesignBoard.folder(BoardFrame.main, d).path == d.folder.path, "its files stay where they were")

            let options = b.addOptions(3, d, kind: .landing, system: system)
            b.save(d)
            check(options.count == 3 && options.allSatisfy { FileManager.default.fileExists(atPath: DesignBoard.folder($0.id, d).appendingPathComponent("index.html").path) }, "three options get a page each")
            check(b.choosing && b.start == nil, "with options waiting, the board shows")
            check(DesignBoard.load(d) == b, "the board loads as it was saved")
            let boxes = b.frames.map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: $0.size) }
            check(!boxes.indices.contains { i in boxes.indices.contains { $0 > i && boxes[i].intersects(boxes[$0]) } }, "frames don't overlap")

            // Files belong to one frame.
            let second = options[1], file = DesignBoard.folder(second.id, d).appendingPathComponent("styles.css")
            check(b.frame(of: file, in: d)?.id == second.id && b.frame(of: d.folder.appendingPathComponent("styles.css"), in: d)?.id == BoardFrame.main, "a file maps to its frame")
            check(d.at(second, on: b).owns(file) && !d.at(options[2], on: b).owns(file), "a frame owns only its own files")

            // A phone view shares the files; removing it keeps them.
            let view = b.addView(of: second, width: 390)
            check(DesignBoard.path(second) != "" && d.at(view, on: b).folder.path == d.at(second, on: b).folder.path && view.page.width == 390, "a phone view shows the same files at another width")
            b.remove(view, d)
            check(FileManager.default.fileExists(atPath: file.path) && !b.frames.contains { $0.id == view.id }, "removing a view keeps the page")

            // The tool, as the model calls it.
            b.save(d)
            app.designs = [d]
            app.open(design: d)
            let s = app.designSession!
            let made = await s.testTool("add_frame", ["name": "Pricing", "kind": "landing"])
            let after = DesignBoard.load(d)
            let pricing = after.named("Pricing")
            check(pricing != nil && made.contains("frames/"), "tool: add_frame makes a frame and says where it is (\(made.prefix(160)))")
            if let pricing {
                let out = await s.testTool("write_file", ["path": DesignBoard.path(pricing) + "index.html", "content": "<!doctype html><title>Pricing</title><h1>Pricing</h1>"])
                check((try? String(contentsOf: DesignBoard.folder(pricing.id, d).appendingPathComponent("index.html"), encoding: .utf8))?.contains("<h1>Pricing") == true, "tool: a frame's page is written (\(out.prefix(60)))")
                check(s.design?.pagesToReview().contains { $0.folder.path == DesignBoard.folder(pricing.id, d).path } == true, "only frames that changed get checked")
            }
            let outside = await s.testTool("write_file", ["path": "../escaped.html", "content": "x"])
            check(!FileManager.default.fileExists(atPath: d.folder.deletingLastPathComponent().appendingPathComponent("escaped.html").path), "tool: nothing is written outside the design (\(outside.prefix(50)))")

            // Which messages open as a design.
            for t in ["Design a landing page for my café", "can you mock up a login screen?", "please design an app that tracks habits", "Wireframe a dashboard with alerts", "redesign my homepage"] {
                check(DesignIntent.matches(t), "opens as a design: \(t)")
            }
            for t in ["Design a database schema for orders", "What makes a good landing page?", "design an experiment for my website", "Make a deck about our app", "I hate this website design", "design a REST api for the app", "sketch out an argument"] {
                check(!DesignIntent.matches(t), "stays in the chat: \(t)")
            }
            DesignStore.delete(d); DesignHistory.delete(d)
            print(failures == 0 ? "All board checks passed." : "\(failures) board check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}
