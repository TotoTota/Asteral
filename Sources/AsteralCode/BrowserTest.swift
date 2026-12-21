import AppKit
import Foundation
import WebKit

/// `--browser-test <outdir>`: Nova's browser tools (open, read, type, select, click, back, the password and card-number
/// refusals) and the annotate overlay (pick an element, draw, collect, screenshot) against a local test page served
/// on 127.0.0.1 by a short-lived python3 http.server. Writes annotate.png to outdir.
enum BrowserTest {
    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let out = URL(fileURLWithPath: args.first ?? ".build/tmp/browser-test").standardizedFileURL
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let site = out.appendingPathComponent("site", isDirectory: true)
        try? FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        try? """
        <!doctype html><html><head><title>Test shop</title><style>body{font:16px -apple-system;margin:40px} .hero{padding:24px;background:#eee}</style></head>
        <body><section class="hero"><h1 class="title">Test shop</h1><p>Small sails for small boats.</p></section>
        <form onsubmit="event.preventDefault();document.getElementById('status').textContent='Sent '+document.getElementById('name').value">
        <label>Name <input id="name" placeholder="Your name"></label>
        <input type="password" placeholder="Password">
        <select id="size"><option>Small</option><option>Medium</option><option>Large</option></select>
        </form>
        <button onclick="document.getElementById('status').textContent='Added: '+document.getElementById('name').value+' '+document.getElementById('size').value">Add to cart</button>
        <p id="status">Nothing yet</p><a href="page2.html">Next page</a></body></html>
        """.write(to: site.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try? "<!doctype html><title>Second</title><h2>Second page</h2>".write(to: site.appendingPathComponent("page2.html"), atomically: true, encoding: .utf8)

        let port = 8765
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-I", "-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", site.path]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try? server.run()

        let model = PreviewModel(registerShared: false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        model.webView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        window.contentView = model.webView

        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
        func ref(_ text: String, _ pattern: String) -> Int? {
            guard let re = try? NSRegularExpression(pattern: #"\[(\d+)\] "# + pattern),
                  let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range(at: 1), in: text) else { return nil }
            return Int(text[r])
        }
        let sid = UUID()
        func tool(_ name: String, _ a: [String: Any]) async -> (String, Bool) {
            do { let r = try await AgentBrowser.run(name, a, model: model, canSee: false, session: sid); return (r.text, true) }
            catch { return (error.localizedDescription, false) }
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000) // the server starts
            print("Nova's browser")
            let (page, ok) = await tool("browser_open", ["url": "http://127.0.0.1:\(port)/index.html"])
            check(ok && page.contains("Test shop") && page.contains("Small sails"), "open: reads the page's title and text")
            let name = ref(page, "text field “Name"), size = ref(page, "dropdown"), add = ref(page, "button “Add to cart"), pw = ref(page, "password field")
            check(name != nil && size != nil && add != nil && pw != nil && page.contains("(password: the user fills this in)"),
                  "open: numbers the field, dropdown, button and password field (refs \(name ?? 0), \(size ?? 0), \(add ?? 0), \(pw ?? 0))")
            let (_, typed) = await tool("browser_act", ["action": "type", "ref": name ?? 0, "text": "Ada"])
            let (_, chose) = await tool("browser_act", ["action": "select", "ref": size ?? 0, "text": "large"])
            let (after, clicked) = await tool("browser_act", ["action": "click", "ref": add ?? 0])
            check(typed && chose && clicked && after.contains("Added: Ada Large"), "act: types, chooses an option and clicks (the page updates)")
            let (pwText, pwOK) = await tool("browser_act", ["action": "type", "ref": pw ?? 0, "text": "hunter2"])
            check(!pwOK && pwText.contains("password"), "act: refuses to type into a password field")
            let (cardText, cardOK) = await tool("browser_act", ["action": "type", "ref": name ?? 0, "text": "4242 4242 4242 4242"])
            check(!cardOK && cardText.contains("card number") && !AgentBrowser.looksSecret("Ada Lovelace") && AgentBrowser.looksSecret("4242-4242-4242-4242"),
                  "act: refuses card numbers")
            let (sent, sentOK) = await tool("browser_act", ["action": "type", "ref": name ?? 0, "text": "Bo", "submit": true])
            check(sentOK && sent.contains("Sent Bo"), "act: type with submit sends the form")
            let (p2, linkOK) = await tool("browser_act", ["action": "click", "ref": ref(sent, "link “Next page") ?? 0])
            check(linkOK && p2.contains("Second page"), "act: a link click waits for the new page")
            let (back, backOK) = await tool("browser_act", ["action": "back"])
            check(backOK && back.contains("Test shop"), "act: back returns to the shop")
            let (found, _) = await tool("browser_read", ["find": "sails"])
            check(found.contains("Small sails") && !found.contains("Nothing yet"), "read: find returns only the matching part")
            let (stale, staleOK) = await tool("browser_act", ["action": "click", "ref": 999])
            check(!staleOK && stale.contains("Read the page again"), "act: an unknown ref asks to read again")
            let (_, noPage) = await tool("browser_open", ["url": "ftp://example.com"])
            check(!noPage, "open: only web addresses")

            print("Annotate")
            let a = model.annotator
            a.start()
            try? await Task.sleep(nanoseconds: 300_000_000)
            let pickJS = """
            (() => { const cap = document.getElementById('__asteral_annot').children[1];
              const r = document.querySelector('h1').getBoundingClientRect();
              const ev = (t, x, y) => cap.dispatchEvent(new MouseEvent(t, {clientX: x, clientY: y, button: 0, bubbles: true}));
              ev('mousemove', r.left + 5, r.top + 5); ev('mousedown', r.left + 5, r.top + 5); return 'ok' })()
            """
            _ = try? await model.webView.evaluateJavaScript(pickJS)
            // Hover the paragraph with ⌥ held: its selector label and the gap to the picked heading show.
            _ = try? await model.webView.evaluateJavaScript("""
            (() => { const cap = document.getElementById('__asteral_annot').children[1];
              const r = document.querySelector('p').getBoundingClientRect();
              cap.dispatchEvent(new MouseEvent('mousemove', {clientX: r.left + 20, clientY: r.top + 5, altKey: true, bubbles: true})); return 'ok' })()
            """)
            let lines = (try? await model.webView.evaluateJavaScript("document.getElementById('__asteral_annot').children[4].children.length")) as? Int ?? 0
            check(lines >= 2, "annotate: ⌥ over another element shows the measured gap (\(lines / 2) line(s))")
            if let img: NSImage = await withCheckedContinuation({ c in model.webView.takeSnapshot(with: nil) { i, _ in c.resume(returning: i) } }),
               let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("measure.png"))
            }
            a.setTool(.pen)
            let penJS = """
            (() => { const cap = document.getElementById('__asteral_annot').children[1];
              const ev = (t, x, y) => (t === 'mouseup' ? window : cap).dispatchEvent(new MouseEvent(t, {clientX: x, clientY: y, button: 0, bubbles: true}));
              ev('mousedown', 300, 300); ev('mousemove', 360, 320); ev('mousemove', 420, 380); ev('mouseup', 420, 380); return 'ok' })()
            """
            _ = try? await model.webView.evaluateJavaScript(penJS)
            try? await Task.sleep(nanoseconds: 200_000_000)
            check(a.marks == 2, "annotate: picking an element and a pen stroke make 2 marks (\(a.marks))")
            let shot = await a.collect(page: "http://127.0.0.1:\(port)/index.html")
            check(shot?.text.contains("1. Element `") == true && shot?.text.contains("h1") == true && shot?.text.contains("“Test shop”") == true
                  && shot?.text.contains("A drawing around") == true, "annotate: the message lists the element (selector, text) and the drawing")
            if let img = shot?.image, let data = FileManager.default.contents(atPath: img) {
                try? data.write(to: out.appendingPathComponent("annotate.png"))
                check(data.count > 1000, "annotate: a screenshot with the marks is attached")
            } else { check(false, "annotate: a screenshot with the marks is attached") }
            let gone = (try? await model.webView.evaluateJavaScript("document.getElementById('__asteral_annot') === null")) as? Bool
            check(!a.active && gone == true, "annotate: sending leaves annotate mode and removes the overlay")
            check(PageAnnotator.describe([], page: "x").isEmpty, "annotate: nothing marked, nothing added")

            // Design → Draw: the same tools on the design canvas (its own scripts and handlers are loaded too).
            print("Design canvas: Draw")
            let canvas = CanvasModel()
            canvas.webView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            window.contentView = canvas.webView
            canvas.webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/index.html")!))
            for _ in 0..<60 where !canvas.loaded { try? await Task.sleep(nanoseconds: 100_000_000) }
            let d = canvas.annotator
            d.start()
            try? await Task.sleep(nanoseconds: 300_000_000)
            _ = try? await canvas.webView.evaluateJavaScript(pickJS)
            d.setTool(.box)
            _ = try? await canvas.webView.evaluateJavaScript("""
            (() => { const cap = document.getElementById('__asteral_annot').children[1];
              const ev = (t, x, y) => (t === 'mouseup' ? window : cap).dispatchEvent(new MouseEvent(t, {clientX: x, clientY: y, button: 0, bubbles: true}));
              ev('mousedown', 40, 200); ev('mousemove', 300, 320); ev('mouseup', 300, 320); return 'ok' })()
            """)
            try? await Task.sleep(nanoseconds: 200_000_000)
            check(canvas.loaded && d.marks == 2, "draw: a pin and a box on the design canvas (\(d.marks) marks)")
            let drawn = await d.collect(page: "Tidewater landing page")
            check(drawn?.text.contains("h1") == true && drawn?.text.contains("Tidewater landing page") == true && !d.active,
                  "draw: Send describes the marks for Nova and leaves Draw")
            if let img = drawn?.image, let data = FileManager.default.contents(atPath: img) {
                try? data.write(to: out.appendingPathComponent("draw.png"))
            }

            server.terminate()
            print(failures == 0 ? "All browser checks passed." : "\(failures) browser check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
        exit(0)
    }
}
