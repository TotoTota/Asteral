import AppKit
import PDFKit
import WebKit

/// Renders a design offscreen: screenshots for the agent's self-check, the inspection report, and exports.
@MainActor
final class DesignRenderer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    private let window: NSWindow
    private var loaded: CheckedContinuation<Void, Never>?
    private(set) var consoleErrors: [String] = []

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900), configuration: config)
        window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1440, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        // Exports and self-checks always render the design's light appearance, whatever the Mac is set to.
        webView.appearance = NSAppearance(named: .aqua)
        window.appearance = NSAppearance(named: .aqua)
        super.init()
        let controller = config.userContentController
        controller.addUserScript(WKUserScript(source: PreviewModel.consoleHook, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.add(WeakHandler(self), name: "asteralConsole")
        // Prototypes that call the model get a fixed answer here, so captures stay fast and repeatable.
        controller.addScriptMessageHandler(DesignAIBridge(stub: "This is where the model's answer appears."), contentWorld: .page, name: "asteralAI")
        webView.navigationDelegate = self
        window.contentView = webView
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        let body = message.body as? [String: Any] ?? [:]
        if body["level"] as? String == "error", let t = body["text"] as? String { consoleErrors.append(String(t.prefix(300))) }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.loaded?.resume(); self.loaded = nil }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.loaded?.resume(); self.loaded = nil }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.loaded?.resume(); self.loaded = nil }
    }

    private var loads = 0

    /// Loads the design at a viewport size; `fragment` selects runtime modes (capture=N).
    func load(_ design: DesignProject, width: CGFloat, height: CGFloat, fragment: String? = nil) async {
        resize(width, height)
        consoleErrors.removeAll()
        var s = design.entry.absoluteString + "?r=\(UUID().uuidString.prefix(6))"
        if let fragment { s += "#" + fragment }
        guard let url = URL(string: s) else { return }
        // Linked CSS/JS would otherwise come from WebKit's memory cache and miss the agent's latest edits.
        await webView.configuration.websiteDataStore.removeData(ofTypes: [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache], modifiedSince: .distantPast)
        loads += 1
        let this = loads
        loaded?.resume() // a load this one replaces
        loaded = nil
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loaded = c
            webView.loadFileURL(url, allowingReadAccessTo: design.folder)
            // Never hang on a page that doesn't finish.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.loads == this else { return } // an old load's timer must not end a newer one
                self.loaded?.resume(); self.loaded = nil
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000) // fonts, layout, first animation frame
    }

    func resize(_ w: CGFloat, _ h: CGFloat) {
        window.setContentSize(NSSize(width: w, height: h))
        webView.frame = NSRect(x: 0, y: 0, width: w, height: h)
    }

    func eval(_ js: String) async -> Any? { try? await webView.evaluateJavaScript(js) }

    func frameCount(_ design: DesignProject) async -> Int {
        guard let sel = design.kind.frameSelector else { return 1 }
        await load(design, width: 1440, height: 900)
        return (await eval("document.querySelectorAll('\(sel)').length") as? Int) ?? 0
    }

    func snapshot() async -> NSImage? {
        let config = WKSnapshotConfiguration()
        config.rect = webView.bounds
        return try? await webView.takeSnapshot(configuration: config)
    }

    /// Full-resolution images: one per frame, or the page at desktop (and optionally mobile) width.
    func images(_ design: DesignProject, frames only: [Int]? = nil, includeMobile: Bool = false) async -> [(String, NSImage)] {
        var out: [(String, NSImage)] = []
        if design.kind.frameSelector != nil {
            let count = await frameCount(design)
            let (w, h) = design.kind.frameSize
            for i in 0..<count where only == nil || only!.contains(i + 1) {
                await load(design, width: CGFloat(w), height: CGFloat(h), fragment: "capture=\(i)")
                // Frames can declare their own size (social posts).
                let size = await eval("(() => { const el = document.querySelectorAll('\(design.kind.frameSelector!)')[\(i)]; const r = el.getBoundingClientRect(); return [r.width, r.height] })()") as? [Double]
                if let size, size.count == 2, size[0] > 0, (Int(size[0]) != w || Int(size[1]) != h) {
                    resize(size[0], size[1])
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
                if let img = await snapshot() { out.append(("\(design.kind == .slides ? "slide" : design.kind == .onepager ? "page" : "frame")-\(i + 1)", img)) }
            }
        } else {
            for (label, width) in [("desktop", 1440.0)] + (includeMobile ? [("mobile", 390.0)] : []) {
                await load(design, width: width, height: 900)
                let height = (await eval("Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)") as? Double) ?? 900
                resize(width, min(max(height, 400), 5000))
                try? await Task.sleep(nanoseconds: 200_000_000)
                if let img = await snapshot() { out.append((label, img)) }
            }
        }
        return out
    }

    /// Screenshots for the model: saved (downscaled) inside the design folder, returned as file paths.
    func screenshotsForModel(_ design: DesignProject, frames: [Int]?) async -> [String] {
        let dir = CodePaths.dir(design.folder.appendingPathComponent(".asteral/screens", isDirectory: true))
        var paths: [String] = []
        for (label, img) in await images(design, frames: frames, includeMobile: design.kind == .prototype || design.kind == .landing).prefix(8) {
            guard let path = Attachments.save(img) else { continue }
            let dest = dir.appendingPathComponent("\(label).png")
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.moveItem(atPath: path, toPath: dest.path)
            paths.append(dest.path)
        }
        return paths
    }

    /// The runtime's layout report plus console errors, as text for the model.
    func inspect(_ design: DesignProject) async -> String {
        let (w, h) = design.kind.frameSize
        // Wide enough that the canvas shows frames at full size.
        await load(design, width: CGFloat(design.kind.frameSelector != nil ? w + 60 : 1440), height: CGFloat(h))
        let json = (await eval("typeof __asteralInspect === 'function' ? __asteralInspect() : null") as? String) ?? ""
        var lines: [String] = []
        if let data = json.data(using: .utf8), let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if design.kind.frameSelector != nil { lines.append("Frames: \(r["frames"] as? Int ?? 0)") }
            func list(_ key: String, _ title: String, _ fmt: ([String: Any]) -> String) {
                let items = r[key] as? [[String: Any]] ?? []
                if !items.isEmpty { lines.append("\(title):\n" + items.map { "- " + fmt($0) }.joined(separator: "\n")) }
            }
            list("overflow", "Overflow or clipping") { "frame \($0["frame"] ?? "?"): \($0["element"] ?? "") (\($0["by"] ?? ""))" }
            list("contrast", "Low contrast text") { "frame \($0["frame"] ?? "?"): \($0["element"] ?? "") ratio \($0["ratio"] ?? "")" }
            list("smallText", "Text too small") { "frame \($0["frame"] ?? "?"): \($0["element"] ?? "") \($0["size"] ?? "")" }
            if let broken = r["brokenImages"] as? [String], !broken.isEmpty { lines.append("Broken images: " + broken.joined(separator: ", ")) }
            if r["horizontalScroll"] as? Bool == true { lines.append("The page scrolls horizontally at 1440 wide (something is too wide).") }
            if let empty = r["empty"] as? [Any], !empty.isEmpty { lines.append("Empty frames: \(empty.map { "\($0)" }.joined(separator: ", "))") }
        } else {
            lines.append("The runtime didn't load: check that index.html still links asteral-runtime.js.")
        }
        if !consoleErrors.isEmpty { lines.append("Console errors:\n" + consoleErrors.prefix(10).map { "- " + $0 }.joined(separator: "\n")) }
        if design.kind == .prototype || design.kind == .landing {
            await load(design, width: 390, height: 844)
            if (await eval("document.documentElement.scrollWidth > window.innerWidth + 2") as? Bool) == true {
                lines.append("At 390 wide (mobile) the page scrolls horizontally: make the layout responsive.")
            }
        }
        let issues = lines.filter { !$0.hasPrefix("Frames:") }
        return issues.isEmpty ? (lines + ["No layout issues found."]).joined(separator: "\n") : lines.joined(separator: "\n")
    }

    // MARK: PowerPoint

    /// Per frame: the design with its text hidden (as a PNG) and the text boxes to lay over it.
    func pptxFrames(_ design: DesignProject) async -> [PPTXExport.Frame] {
        guard let selector = design.kind.frameSelector else { return [] }
        let count = await frameCount(design)
        let (w, h) = design.kind.frameSize
        var out: [PPTXExport.Frame] = []
        for i in 0..<count {
            await load(design, width: CGFloat(w), height: CGFloat(h), fragment: "capture=\(i)")
            var size = CGSize(width: w, height: h)
            if let s = await eval("(() => { const r = document.querySelectorAll('\(selector)')[\(i)].getBoundingClientRect(); return [r.width, r.height] })()") as? [Double],
               s.count == 2, s[0] > 0, Int(s[0]) != w || Int(s[1]) != h {
                size = CGSize(width: s[0], height: s[1])
                resize(s[0], s[1])
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            let json = await eval(Self.textBoxesJS(selector: selector, index: i)) as? String ?? "[]"
            let boxes = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let img = await snapshot(), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            out.append(PPTXExport.Frame(png: png, size: size, boxes: boxes))
        }
        return out
    }

    /// Finds every run of text in frame `index` (grouped by its nearest block), then hides the text so the
    /// snapshot keeps only backgrounds, shapes and images. SVG artwork keeps its colors.
    static func textBoxesJS(selector: String, index: Int) -> String {
        #"""
        (() => {
          const root = document.querySelectorAll('\#(selector)')[\#(index)];
          if (!root) return '[]';
          const rb = root.getBoundingClientRect();
          const scale = rb.width / (root.offsetWidth || rb.width || 1);
          const inline = el => { const d = getComputedStyle(el).display; return d === 'inline' || d === 'contents'; };
          const blockOf = node => { let e = node.nodeType === 1 ? node.parentElement : node.parentElement; while (e && e !== root && inline(e)) e = e.parentElement; return e || root; };
          const groups = new Map(), order = [];
          const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
          let n;
          while ((n = walker.nextNode())) {
            if (n.nodeType === 1) {
              if (n.tagName === 'BR') { const b = blockOf(n); if (groups.has(b)) groups.get(b).runs.push({ br: true }); }
              continue;
            }
            const p = n.parentElement;
            if (!p || p.closest('svg, script, style, noscript, textarea, select')) continue;
            const b = blockOf(n);
            if (!n.textContent.trim()) { if (groups.has(b)) groups.get(b).runs.push({ text: ' ' }); continue; }
            const cs = getComputedStyle(p);
            if (cs.visibility === 'hidden' || +cs.opacity === 0) continue;
            const range = document.createRange(); range.selectNodeContents(n);
            const rects = Array.from(range.getClientRects()).filter(r => r.width > 0 && r.height > 0);
            if (!rects.length) continue;
            if (!groups.has(b)) { groups.set(b, { runs: [], rects: [] }); order.push(b); }
            const g = groups.get(b);
            let text = n.textContent.replace(/\s+/g, ' ');
            if (cs.textTransform === 'uppercase') text = text.toUpperCase(); else if (cs.textTransform === 'lowercase') text = text.toLowerCase();
            else if (cs.textTransform === 'capitalize') text = text.replace(/\b\w/g, c => c.toUpperCase());
            g.runs.push({ text, size: parseFloat(cs.fontSize), bold: (+cs.fontWeight || 400) >= 600, italic: cs.fontStyle === 'italic',
              color: cs.webkitTextFillColor && !/rgba\(0, 0, 0, 0\)/.test(cs.webkitTextFillColor) ? cs.webkitTextFillColor : cs.color,
              font: cs.fontFamily, spacing: parseFloat(cs.letterSpacing) || 0, underline: (cs.textDecorationLine || '').includes('underline') });
            g.rects.push(...rects);
          }
          const rotated = el => { for (let e = el; e && e !== root; e = e.parentElement) { const m = (getComputedStyle(e).transform || '').match(/matrix\(([^)]+)\)/); if (m) { const v = m[1].split(',').map(Number); if (Math.abs(v[1]) > 0.01 || Math.abs(v[2]) > 0.01) return true; } } return false; };
          const out = [];
          root.querySelectorAll('svg').forEach(s => s.style.setProperty('color', getComputedStyle(s).color, 'important'));
          for (const b of order) {
            const g = groups.get(b);
            if (rotated(b)) continue;
            const left = Math.min(...g.rects.map(r => r.left)), top = Math.min(...g.rects.map(r => r.top));
            const right = Math.max(...g.rects.map(r => r.right)), bottom = Math.max(...g.rects.map(r => r.bottom));
            const lines = new Set(g.rects.map(r => Math.round(r.top / 6)));
            const cs = getComputedStyle(b), bb = b.getBoundingClientRect();
            const pl = (parseFloat(cs.paddingLeft) || 0) + (parseFloat(cs.borderLeftWidth) || 0), pr = (parseFloat(cs.paddingRight) || 0) + (parseFloat(cs.borderRightWidth) || 0);
            const lh = cs.lineHeight === 'normal' ? null : parseFloat(cs.lineHeight);
            out.push({ x: (left - rb.left) / scale, y: (top - rb.top) / scale, w: (right - left) / scale, h: (bottom - top) / scale,
              blockX: (bb.left + pl - rb.left) / scale, blockW: Math.max(right - left, bb.width - pl - pr) / scale, multi: lines.size > 1,
              align: cs.textAlign === 'start' ? 'left' : cs.textAlign, lineHeight: lh, runs: g.runs });
            b.style.setProperty('--asteral-c', cs.color);
            b.classList.add('asteral-pptx-text');
          }
          const st = document.createElement('style');
          st.textContent = '.asteral-pptx-text, .asteral-pptx-text *:not(svg):not(svg *) { color: transparent !important; -webkit-text-fill-color: transparent !important; text-shadow: none !important; text-decoration-color: transparent !important; caret-color: transparent !important; }' +
            ' .asteral-pptx-text::marker, .asteral-pptx-text::before, .asteral-pptx-text::after { color: var(--asteral-c) !important; -webkit-text-fill-color: var(--asteral-c) !important; }';
          document.head.appendChild(st);
          return JSON.stringify(out);
        })()
        """#
    }

    // MARK: Handoff

    /// The first heading (or line of text) of every frame, for the handoff spec.
    func frameTitles(_ design: DesignProject) async -> [String] {
        await load(design, width: 1440, height: 900)
        let sel = design.kind.frameSelector ?? "body"
        let js = "JSON.stringify(Array.from(document.querySelectorAll('\(sel)')).map(f => { const h = f.querySelector('h1,h2,h3'); return ((h || f).innerText || '').trim().split('\\n')[0].slice(0, 90); }))"
        let json = await eval(js) as? String ?? "[]"
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String] ?? []
    }

    /// How many frames have a heading (h1–h3), out of how many frames.
    func framesWithHeadings(_ design: DesignProject) async -> (Int, Int) {
        await load(design, width: 1440, height: 900)
        let sel = design.kind.frameSelector ?? "body"
        let r = await eval("(() => { const f = Array.from(document.querySelectorAll('\(sel)')); return [f.filter(x => x.querySelector('h1,h2,h3')).length, f.length] })()") as? [Int] ?? [0, 0]
        return r.count == 2 ? (r[0], r[1]) : (0, 0)
    }

    // MARK: Exports

    func pdf(_ design: DesignProject) async -> Data? {
        let doc = PDFDocument()
        if let selector = design.kind.frameSelector {
            _ = selector
            let count = await frameCount(design)
            let (w, h) = design.kind.frameSize
            for i in 0..<count {
                await load(design, width: CGFloat(w), height: CGFloat(h), fragment: "capture=\(i)")
                let config = WKPDFConfiguration()
                config.rect = webView.bounds
                if let data = try? await webView.pdf(configuration: config), let page = PDFDocument(data: data)?.page(at: 0) {
                    doc.insert(page, at: doc.pageCount)
                }
            }
        } else {
            await load(design, width: 1440, height: 900)
            let height = (await eval("document.documentElement.scrollHeight") as? Double) ?? 900
            resize(1440, min(height, 14_000))
            let config = WKPDFConfiguration()
            config.rect = webView.bounds
            if let data = try? await webView.pdf(configuration: config) { return data }
        }
        return doc.pageCount > 0 ? doc.dataRepresentation() : nil
    }

    func exportPNGs(_ design: DesignProject, to folder: URL) async -> Int {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var n = 0
        for (label, img) in await images(design, includeMobile: design.kind == .prototype || design.kind == .landing) {
            guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appendingPathComponent("\(design.title.safeFileName)-\(label).png"))
            n += 1
        }
        return n
    }

    /// One self-contained HTML file: stylesheets, scripts and local images inlined.
    static func standaloneHTML(_ design: DesignProject) -> String {
        var html = (try? String(contentsOf: design.entry, encoding: .utf8)) ?? ""
        let folder = design.folder
        func read(_ rel: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(rel), encoding: .utf8) }
        let link = try! NSRegularExpression(pattern: #"<link[^>]+href="([^"]+\.css)"[^>]*>"#)
        for m in link.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let r = Range(m.range, in: html), let h = Range(m.range(at: 1), in: html), let css = read(String(html[h])) else { continue }
            html.replaceSubrange(r, with: (html[h].hasSuffix("edits.css") ? "<style data-asteral-edits>\n" : "<style>\n") + "\(css)\n</style>")
        }
        // The runtime adds tweaks.css at load; inline it at the end of <head> so slider values survive the export.
        if let tweaks = read("tweaks.css"), let r = html.range(of: "</head>") {
            html.replaceSubrange(r, with: "<style>\n\(tweaks)\n</style>\n</head>")
        }
        // The canvas's style edits, when the page lost its link to them.
        if !html.contains("data-asteral-edits"), let edits = read("edits.css"), let r = html.range(of: "</head>") {
            html.replaceSubrange(r, with: "<style data-asteral-edits>\n\(edits)\n</style>\n</head>")
        }
        let script = try! NSRegularExpression(pattern: #"<script[^>]+src="([^"]+\.js)"[^>]*>\s*</script>"#)
        for m in script.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let r = Range(m.range, in: html), let s = Range(m.range(at: 1), in: html), let js = read(String(html[s])) else { continue }
            html.replaceSubrange(r, with: "<script>\n\(js)\n</script>")
        }
        let img = try! NSRegularExpression(pattern: #"(src|href)="((?!https?:|data:|#)[^"]+\.(png|jpe?g|gif|svg|webp))""#)
        for m in img.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            guard let r = Range(m.range(at: 2), in: html), let e = Range(m.range(at: 3), in: html),
                  let data = FileManager.default.contents(atPath: folder.appendingPathComponent(String(html[r])).path) else { continue }
            let ext = String(html[e]).lowercased()
            let mime = ext == "svg" ? "image/svg+xml" : ext == "jpg" || ext == "jpeg" ? "image/jpeg" : "image/\(ext)"
            html.replaceSubrange(r, with: "data:\(mime);base64,\(data.base64EncodedString())")
        }
        return html
    }

    /// The design folder as a zip (without Asteral's working files).
    static func zip(_ design: DesignProject, to dest: URL) -> Bool {
        let stagingRoot = CodePaths.data.appendingPathComponent("exports-tmp", isDirectory: true)
        let own = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let staging = CodePaths.dir(own.appendingPathComponent(design.title.safeFileName, isDirectory: true))
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: design.folder.path)) ?? [] where !name.hasPrefix(".") && name != "design.json" {
            try? fm.removeItem(at: staging.appendingPathComponent(name))
            try? fm.copyItem(at: design.folder.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }
        defer { try? fm.removeItem(at: own) }
        let tmp = dest.deletingLastPathComponent().appendingPathComponent(".asteral-\(UUID().uuidString.prefix(8)).zip")
        defer { try? fm.removeItem(at: tmp) }
        guard (try? Workspace.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", staging.path, tmp.path], timeout: 60))?.status == 0 else { return false }
        return rename(tmp.path, dest.path) == 0
    }
}

extension String {
    var safeFileName: String {
        let s = components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "design" : String(s.prefix(80))
    }
}
