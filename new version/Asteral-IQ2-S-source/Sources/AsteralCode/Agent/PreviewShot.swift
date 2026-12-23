import AppKit
import WebKit

/// preview_screenshot: renders a page offscreen (so the user's Preview tab doesn't move) at desktop or phone width
/// and captures the viewport, the full page or one element. Images are downscaled to about 1024 px on the long edge.
/// Without vision, the page's text and an accessibility outline stand in for the image.
@MainActor
final class PreviewShot: NSObject, WKNavigationDelegate {
    struct Result {
        var image: NSImage?
        var text: String
        var outline: String
        var url: String
        var note: String
    }

    private let webView: WKWebView
    private let window: NSWindow
    private var loaded: CheckedContinuation<Void, Never>?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1280, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        webView.navigationDelegate = self
        window.contentView = webView
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.loaded?.resume(); self.loaded = nil } }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.loaded?.resume(); self.loaded = nil } }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.loaded?.resume(); self.loaded = nil }
    }

    /// The JavaScript that lists the page's structure: landmarks, headings, links, buttons and form fields.
    static let outlineJS = """
    (() => {
      const out = []; const seen = new Set();
      const name = el => (el.getAttribute('aria-label') || el.labels?.[0]?.innerText || el.getAttribute('alt') || el.getAttribute('placeholder') || el.innerText || el.value || '').trim().replace(/\\s+/g, ' ').slice(0, 80);
      const walk = (el, depth) => {
        for (const c of el.children) {
          const tag = c.tagName.toLowerCase(); const role = c.getAttribute('role');
          const style = getComputedStyle(c); if (style.display === 'none' || style.visibility === 'hidden') continue;
          let line = null;
          if (/^h[1-6]$/.test(tag)) line = tag + ': ' + name(c);
          else if (['header','nav','main','footer','aside','section','form','dialog'].includes(tag) || role) line = (role || tag) + (c.getAttribute('aria-label') ? ' "' + c.getAttribute('aria-label') + '"' : '');
          else if (tag === 'a') line = 'link: ' + name(c) + (c.getAttribute('href') ? ' → ' + c.getAttribute('href').slice(0, 60) : '');
          else if (tag === 'button') line = 'button: ' + name(c);
          else if (['input','select','textarea'].includes(tag)) line = (c.type || tag) + ' field: ' + name(c);
          else if (tag === 'img') line = 'image: ' + (c.getAttribute('alt') || '(no alt text)');
          if (line && !seen.has(c)) { seen.add(c); out.push('  '.repeat(depth) + '- ' + line); }
          if (out.length < 400) walk(c, line ? depth + 1 : depth);
        }
      };
      walk(document.body, 0);
      return out.join('\\n');
    })()
    """

    func capture(url: URL, width: CGFloat, height: CGFloat, phone: Bool, mode: String, selector: String?) async -> Result {
        window.setContentSize(NSSize(width: width, height: height))
        webView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        webView.customUserAgent = phone ? PreviewModel.mobileAgent : PreviewModel.desktopAgent
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loaded = c
            if url.isFileURL { webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) } else { webView.load(URLRequest(url: url)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.loaded?.resume(); self?.loaded = nil }
        }
        try? await Task.sleep(nanoseconds: 500_000_000) // fonts, layout, first animation frame
        var note = ""
        let config = WKSnapshotConfiguration()
        switch mode {
        case "full":
            let h = (try? await webView.evaluateJavaScript("Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)") as? Double) ?? Double(height)
            let full = min(max(Double(height), h), 8000)
            if h > 8000 { note = "The page is \(Int(h)) px tall; the capture stops at 8000 px." }
            window.setContentSize(NSSize(width: width, height: full))
            webView.frame = NSRect(x: 0, y: 0, width: width, height: full)
            try? await Task.sleep(nanoseconds: 300_000_000)
            config.rect = webView.bounds
        case "element":
            let sel = (selector ?? "body").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            let js = "(() => { const e = document.querySelector('\(sel)'); if (!e) return null; e.scrollIntoView({block: 'center'}); const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; })()"
            if let r = try? await webView.evaluateJavaScript(js) as? [Double], r.count == 4, r[2] > 0, r[3] > 0 {
                config.rect = CGRect(x: r[0] - 8, y: r[1] - 8, width: r[2] + 16, height: r[3] + 16).intersection(webView.bounds)
            } else {
                note = "No element matches `\(selector ?? "")`; this is the viewport instead."
                config.rect = webView.bounds
            }
        default:
            config.rect = webView.bounds
        }
        let image = try? await webView.takeSnapshot(configuration: config)
        let text = (try? await webView.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String) ?? ""
        let outline = (try? await webView.evaluateJavaScript(Self.outlineJS) as? String) ?? ""
        webView.loadHTMLString("", baseURL: nil)
        return Result(image: image.map { Self.downscale($0, longEdge: 1024) }, text: text, outline: outline, url: url.absoluteString, note: note)
    }

    /// About 1024 px on the long edge: plenty to read a layout, a fraction of the tokens of a full-size capture.
    static func downscale(_ image: NSImage, longEdge: CGFloat) -> NSImage {
        guard let rep = image.representations.first else { return image }
        let w = CGFloat(rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width)), h = CGFloat(rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height))
        let scale = min(1, longEdge / max(w, h))
        let size = NSSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let result = NSImage(size: size)
        result.addRepresentation(out)
        return result
    }
}
