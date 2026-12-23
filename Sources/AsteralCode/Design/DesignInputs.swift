import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// Something the user gave a design: an image, a document converted to Markdown, or a captured website.
struct DesignInput: Identifiable, Equatable {
    var id = UUID()
    /// What the user picked ("Brief.docx", "stripe.com").
    var name: String
    /// "Word document", "Image", "Website look"…
    var kind: String
    /// Path inside the design (or system) folder the agent should read or use.
    var path: String
    /// "1,240 words", "12 slides, 4 images"…
    var detail: String
    /// Downscaled copies for the model when vision is on.
    var visionImages: [String] = []
    var isImage: Bool { kind == "Image" }
    var symbol: String {
        switch kind {
        case "Image": return "photo"
        case "Website look": return "globe"
        case "PowerPoint deck": return "rectangle.on.rectangle"
        case "Excel workbook": return "tablecells"
        case "PDF": return "doc.richtext"
        default: return "doc.text"
        }
    }
}

/// Converts what the user attaches into files the design agent can read: images go to assets/ (usable in the
/// design), documents become Markdown in inputs/. Everything stays inside the design's folder.
@MainActor
enum DesignInputs {
    static let imageTypes = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "svg", "bmp"]
    static let documentTypes = ["docx", "pptx", "xlsx", "pdf", "txt", "md", "markdown", "csv", "json", "html", "htm", "rtf"]
    static var allowedTypes: [UTType] { (imageTypes + documentTypes).compactMap { UTType(filenameExtension: $0) } }

    static func isSupported(_ url: URL) -> Bool { (imageTypes + documentTypes).contains(url.pathExtension.lowercased()) }

    /// Imports one file into `folder` (a design or design-system folder).
    static func importFile(_ url: URL, into folder: URL, canSee: Bool) -> DesignInput? {
        let ext = url.pathExtension.lowercased()
        let base = url.deletingPathExtension().lastPathComponent.safeFileName.replacingOccurrences(of: " ", with: "-")
        if imageTypes.contains(ext) { return importImage(url, into: folder, base: base, canSee: canSee) }
        let tmp = CodePaths.data.appendingPathComponent("imports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: CodePaths.data.appendingPathComponent("imports-tmp")) }
        var markdown: String
        var kind: String
        var detail: String
        switch ext {
        case "docx":
            guard unzip(url, to: tmp) else { return nil }
            markdown = OOXML.docx(tmp)
            let media = copyMedia(tmp.appendingPathComponent("word/media"), into: folder, base: base)
            kind = "Word document"
            detail = "\(markdown.split { $0.isWhitespace }.count) words" + (media.isEmpty ? "" : ", \(media.count) image\(media.count == 1 ? "" : "s")")
            if !media.isEmpty { markdown += "\n\n## Images in the document\n" + media.map { "- `\($0)`" }.joined(separator: "\n") }
        case "pptx":
            guard unzip(url, to: tmp) else { return nil }
            let (md, slides) = OOXML.pptx(tmp)
            markdown = md
            let media = copyMedia(tmp.appendingPathComponent("ppt/media"), into: folder, base: base)
            kind = "PowerPoint deck"
            detail = "\(slides) slide\(slides == 1 ? "" : "s")" + (media.isEmpty ? "" : ", \(media.count) image\(media.count == 1 ? "" : "s")")
            if !media.isEmpty { markdown += "\n\n## Images in the deck\n" + media.map { "- `\($0)`" }.joined(separator: "\n") }
        case "xlsx":
            guard unzip(url, to: tmp) else { return nil }
            let (md, sheets) = OOXML.xlsx(tmp)
            markdown = md
            kind = "Excel workbook"
            detail = "\(sheets) sheet\(sheets == 1 ? "" : "s")"
        case "pdf":
            guard let doc = PDFDocument(url: url) else { return nil }
            markdown = (0..<min(doc.pageCount, 60)).compactMap { i in
                doc.page(at: i)?.string.map { "## Page \(i + 1)\n\n" + $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            }.joined(separator: "\n\n")
            kind = "PDF"
            detail = "\(doc.pageCount) page\(doc.pageCount == 1 ? "" : "s")"
        case "rtf":
            guard let s = try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string else { return nil }
            markdown = s
            kind = "Document"
            detail = "\(s.split { $0.isWhitespace }.count) words"
        default:
            guard let data = FileManager.default.contents(atPath: url.path) else { return nil }
            markdown = String(decoding: data.prefix(400_000), as: UTF8.self)
            if ext == "csv" { markdown = "```csv\n" + markdown + "\n```" }
            if ext == "json" { markdown = "```json\n" + markdown + "\n```" }
            if ext == "html" || ext == "htm" { markdown = "```html\n" + markdown + "\n```" }
            kind = ext == "csv" ? "CSV data" : "Text"
            detail = "\(markdown.split { $0.isWhitespace }.count) words"
        }
        if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { markdown = "(No text could be extracted.)" }
        let dir = CodePaths.dir(folder.appendingPathComponent("inputs", isDirectory: true))
        let dest = unique(dir.appendingPathComponent("\(base).md"))
        let text = "# \(url.lastPathComponent)\n\n_\(kind), converted to Markdown by Asteral._\n\n" + markdown.trimmedMiddle(120_000)
        guard (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return nil }
        return DesignInput(name: url.lastPathComponent, kind: kind, path: relative(dest, folder), detail: detail)
    }

    private static func importImage(_ url: URL, into folder: URL, base: String, canSee: Bool) -> DesignInput? {
        let ext = url.pathExtension.lowercased()
        let assets = CodePaths.dir(folder.appendingPathComponent("assets", isDirectory: true))
        let dest: URL
        // Formats browsers show as-is are copied; others become PNG.
        if ["png", "jpg", "jpeg", "gif", "webp", "svg"].contains(ext) {
            dest = unique(assets.appendingPathComponent("\(base).\(ext)"))
            guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return nil }
        } else {
            guard let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return nil }
            dest = unique(assets.appendingPathComponent("\(base).png"))
            guard (try? png.write(to: dest)) != nil else { return nil }
        }
        var detail = "image"
        if let rep = NSImageRep(contentsOf: dest), rep.pixelsWide > 0 { detail = "\(rep.pixelsWide)×\(rep.pixelsHigh)" }
        let vision = canSee ? (NSImage(contentsOf: dest).flatMap(Attachments.save).map { [$0] } ?? []) : []
        return DesignInput(name: url.lastPathComponent, kind: "Image", path: relative(dest, folder), detail: detail, visionImages: vision)
    }

    /// The user's message with attachments: the note goes to the model, the names to the transcript.
    static func message(_ prompt: String, items: [DesignInput], session: AgentSession, canSee: Bool) -> String {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !items.isEmpty else { return p }
        session.attachContext(note(items, canSee: canSee))
        return (p.isEmpty ? "Design this from the attached material." : p) + "\n\nAttached: " + items.map(\.name).joined(separator: ", ")
    }

    /// The note that goes before the user's message, so the agent knows what arrived and where.
    static func note(_ items: [DesignInput], canSee: Bool) -> String {
        var lines = ["The user attached these (already saved in your folder):"]
        for i in items {
            switch i.kind {
            case "Image":
                lines.append("- `\(i.path)`: image \"\(i.name)\" (\(i.detail)). " + (canSee
                    ? "It is shown below. If it's a mockup or reference, match its layout and style; if it's a logo, photo or illustration, use the file in the design."
                    : "You can't see images (vision is off in Asteral); use the file by name where the user asks."))
            case "Website look":
                lines.append("- `\(i.path)`: the visual language captured from \(i.name) (colors, fonts, type scale, components). Read it and match that look unless the user says otherwise."
                    + (canSee ? " A screenshot of the site is shown below." : ""))
            default:
                lines.append("- `\(i.path)`: \(i.kind) \"\(i.name)\" (\(i.detail)), converted to Markdown. Read it before designing and use its real content.")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Helpers

    static func unzip(_ archive: URL, to dest: URL) -> Bool {
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        return (try? Workspace.run("/usr/bin/ditto", ["-x", "-k", archive.path, dest.path], timeout: 60))?.status == 0
    }

    private static func copyMedia(_ dir: URL, into folder: URL, base: String) -> [String] {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .filter { ["png", "jpg", "jpeg", "gif", "svg", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
        guard !files.isEmpty else { return [] }
        let target = CodePaths.dir(folder.appendingPathComponent("assets/\(base)", isDirectory: true))
        return files.prefix(60).compactMap { name in
            let dest = target.appendingPathComponent(name)
            try? fm.removeItem(at: dest)
            guard (try? fm.copyItem(at: dir.appendingPathComponent(name), to: dest)) != nil else { return nil }
            return relative(dest, folder)
        }
    }

    static func unique(_ url: URL) -> URL {
        let dir = url.deletingLastPathComponent(), stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var candidate = url
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)-\(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidate
    }

    static func relative(_ url: URL, _ root: URL) -> String {
        let r = root.standardizedFileURL.path, p = url.standardizedFileURL.path
        return p.hasPrefix(r + "/") ? String(p.dropFirst(r.count + 1)) : p
    }
}

// MARK: Office Open XML (docx, pptx, xlsx) to Markdown

/// A flat list of XML events, so each format can walk them with a little state.
final class XMLEvents: NSObject, XMLParserDelegate {
    enum Event { case start(String, [String: String]), end(String), text(String) }
    var events: [Event] = []

    static func parse(_ url: URL) -> [Event] {
        guard let parser = XMLParser(contentsOf: url) else { return [] }
        let d = XMLEvents()
        parser.delegate = d
        parser.parse()
        return d.events
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        events.append(.start(name, attributes))
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { events.append(.end(name)) }
    func parser(_ parser: XMLParser, foundCharacters string: String) { events.append(.text(string)) }
}

enum OOXML {
    private static func table(_ rows: [[String]]) -> String {
        let rows = rows.filter { $0.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        guard let width = rows.map(\.count).max(), width > 0 else { return "" }
        let cell = { (s: String) in s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
        var out = rows.enumerated().map { i, r -> String in
            let padded = r + Array(repeating: "", count: width - r.count)
            return "| " + padded.map(cell).joined(separator: " | ") + " |"
        }
        out.insert("|" + Array(repeating: " --- |", count: width).joined(), at: min(1, out.count))
        return out.joined(separator: "\n")
    }

    /// Word: headings, paragraphs, list items and tables.
    static func docx(_ root: URL) -> String {
        var out: [String] = []
        var para = "", style = "", list = false, inText = false
        var size = 0, bold = false, runBold = false
        var depth = 0
        var rows: [[String]] = [], row: [String] = [], cell = ""
        for e in XMLEvents.parse(root.appendingPathComponent("word/document.xml")) {
            switch e {
            case .start("w:p", _): para = ""; style = ""; list = false; size = 0; bold = true
            case .start("w:pStyle", let a): style = a["w:val"] ?? ""
            case .start("w:r", _): runBold = false
            case .start("w:b", let a): runBold = a["w:val"].map { $0 != "0" && $0 != "false" } ?? true
            case .start("w:sz", let a): size = max(size, Int(a["w:val"] ?? "") ?? 0)
            case .end("w:r"): if !runBold { bold = false }
            case .start("w:numPr", _): list = true
            case .start("w:t", _): inText = true
            case .end("w:t"): inText = false
            case .start("w:tab", _): para += "\t"
            case .start("w:br", _): para += "\n"
            case .text(let t) where inText: para += t
            case .end("w:p"):
                let text = para.trimmingCharacters(in: .whitespacesAndNewlines)
                if depth > 0 { if !text.isEmpty { cell += (cell.isEmpty ? "" : " ") + text }; continue }
                guard !text.isEmpty else { continue }
                let lower = style.lowercased()
                let bullet = text.first.map { "•◦▪‣–·".contains($0) } ?? false
                if lower == "title" { out.append("# " + text) }
                else if lower.hasPrefix("heading"), let n = Int(lower.dropFirst(7).prefix(1)) { out.append(String(repeating: "#", count: min(6, n + 1)) + " " + text) }
                else if bullet { out.append("- " + text.dropFirst().trimmingCharacters(in: .whitespaces)) }
                else if list || lower.contains("list") { out.append("- " + text) }
                // Documents without heading styles: large bold lines read as headings (sizes are in half-points).
                else if lower.isEmpty, bold, size >= 32, text.count < 120 { out.append((size >= 44 ? "# " : "## ") + text) }
                else { out.append(text) }
            case .start("w:tbl", _): if depth == 0 { rows = [] }; depth += 1
            case .start("w:tr", _): if depth == 1 { row = [] }
            case .start("w:tc", _): if depth == 1 { cell = "" }
            case .end("w:tc"): if depth == 1 { row.append(cell) }
            case .end("w:tr"): if depth == 1 { rows.append(row) }
            case .end("w:tbl"):
                depth -= 1
                if depth == 0 { out.append(table(rows)) }
            default: break
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// PowerPoint: per slide, the title, text and tables, then the speaker notes.
    static func pptx(_ root: URL) -> (String, Int) {
        let slidesDir = root.appendingPathComponent("ppt/slides")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: slidesDir.path)) ?? [])
            .filter { $0.hasPrefix("slide") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var out: [String] = []
        for (i, name) in files.enumerated() {
            var lines = slideText(slidesDir.appendingPathComponent(name), notes: false)
            let title = lines.first { $0.hasPrefix("### ") }.map { String($0.dropFirst(4)) }
            lines.removeAll { $0 == "### " + (title ?? "\u{0}") }
            out.append("## Slide \(i + 1)" + (title.map { ": " + $0 } ?? ""))
            if !lines.isEmpty { out.append(lines.joined(separator: "\n")) }
            // Speaker notes, through the slide's relationships.
            let rels = (try? String(contentsOf: slidesDir.appendingPathComponent("_rels/\(name).rels"), encoding: .utf8)) ?? ""
            if let r = rels.range(of: #"notesSlides/notesSlide\d+\.xml"#, options: .regularExpression) {
                let notes = slideText(root.appendingPathComponent("ppt/" + rels[r]), notes: true).map { $0.replacingOccurrences(of: "- ", with: "", options: .anchored) }
                if !notes.isEmpty { out.append("Speaker notes: " + notes.joined(separator: " ")) }
            }
        }
        return (out.joined(separator: "\n\n"), files.count)
    }

    private static func slideText(_ url: URL, notes: Bool) -> [String] {
        var lines: [String] = []
        var isTitle = false, skip = false, inText = false
        var para = ""
        var depth = 0
        var rows: [[String]] = [], row: [String] = [], cell = ""
        for e in XMLEvents.parse(url) {
            switch e {
            case .start("p:sp", _): isTitle = false; skip = false
            case .start("p:ph", let a):
                let type = a["type"] ?? ""
                isTitle = !notes && (type == "title" || type == "ctrTitle")
                skip = ["sldNum", "sldImg", "dt", "ftr", "hdr"].contains(type)
            case .start("a:p", _): para = ""
            case .start("a:t", _): inText = true
            case .end("a:t"): inText = false
            case .start("a:br", _): para += " "
            case .text(let t) where inText: para += t
            case .end("a:p"):
                let text = para.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !skip else { continue }
                if depth > 0 { cell += (cell.isEmpty ? "" : " ") + text }
                else { lines.append(isTitle ? "### " + text : "- " + text) }
            case .start("a:tbl", _): depth += 1; rows = []
            case .start("a:tr", _): row = []
            case .start("a:tc", _): cell = ""
            case .end("a:tc"): row.append(cell)
            case .end("a:tr"): rows.append(row)
            case .end("a:tbl"): depth -= 1; lines.append(table(rows))
            default: break
            }
        }
        return lines
    }

    /// Excel: each sheet as a Markdown table (first 100 rows, 20 columns).
    static func xlsx(_ root: URL) -> (String, Int) {
        let sheets = workbook(root, maxRows: 100, maxColumns: 20)
        let out = sheets.map { s -> String in
            let maxCol = s.cells.values.flatMap(\.keys).max() ?? -1
            let rows = s.cells.keys.sorted().map { r in (0...max(0, maxCol)).map { s.cells[r]?[$0] ?? "" } }
            return "## Sheet: \(s.name)\n\n" + (rows.isEmpty ? "(empty)" : table(rows))
        }
        return (out.joined(separator: "\n\n"), sheets.count)
    }

    /// The cells of each sheet, by row number (from 1) and column (from 0).
    static func workbook(_ root: URL, maxRows: Int, maxColumns: Int) -> [(name: String, cells: [Int: [Int: String]])] {
        var shared: [String] = []
        var cur = "", inSI = false, inT = false
        for e in XMLEvents.parse(root.appendingPathComponent("xl/sharedStrings.xml")) {
            switch e {
            case .start("si", _): inSI = true; cur = ""
            case .start("t", _): inT = true
            case .end("t"): inT = false
            case .start("rPh", _): inT = false
            case .text(let t) where inSI && inT: cur += t
            case .end("si"): inSI = false; shared.append(cur)
            default: break
            }
        }
        let relsText = (try? String(contentsOf: root.appendingPathComponent("xl/_rels/workbook.xml.rels"), encoding: .utf8)) ?? ""
        var targets: [String: String] = [:]
        let rel = try! NSRegularExpression(pattern: #"<Relationship\b[^>]*>"#)
        for m in rel.matches(in: relsText, range: NSRange(relsText.startIndex..., in: relsText)) {
            let tag = String(relsText[Range(m.range, in: relsText)!])
            func attr(_ n: String) -> String? {
                guard let r = tag.range(of: n + #"="([^"]*)""#, options: .regularExpression) else { return nil }
                return String(tag[r].dropFirst(n.count + 2).dropLast())
            }
            if let id = attr("Id"), let t = attr("Target") { targets[id] = t }
        }
        var sheets: [(String, String)] = []
        for e in XMLEvents.parse(root.appendingPathComponent("xl/workbook.xml")) {
            if case .start("sheet", let a) = e, let name = a["name"], let id = a["r:id"], let t = targets[id] {
                sheets.append((name, t.hasPrefix("/") ? String(t.dropFirst()) : "xl/" + t))
            }
        }
        var out: [(name: String, cells: [Int: [Int: String]])] = []
        for (name, path) in sheets {
            var grid: [Int: [Int: String]] = [:]
            var ref = "", type = "", value = "", inV = false, formula = "", inF = false
            for e in XMLEvents.parse(root.appendingPathComponent(path)) {
                switch e {
                case .start("c", let a): ref = a["r"] ?? ""; type = a["t"] ?? ""; value = ""; formula = ""
                case .start("v", _), .start("t", _): inV = true
                case .end("v"), .end("t"): inV = false
                case .start("f", _): inF = true
                case .end("f"): inF = false
                case .text(let t) where inF: formula += t
                case .text(let t) where inV: value += t
                case .end("c"):
                    let letters = ref.prefix { $0.isLetter }.uppercased()
                    guard let rowN = Int(ref.dropFirst(letters.count)), rowN <= maxRows else { continue }
                    let col = letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
                    guard col >= 0, col < maxColumns else { continue }
                    var v = value
                    if type == "s", let i = Int(value), i < shared.count { v = shared[i] }
                    if type == "b" { v = value == "1" ? "TRUE" : "FALSE" }
                    // A formula not calculated yet (a workbook Asteral wrote) shows as the formula.
                    if v.isEmpty, !formula.isEmpty { v = "=" + formula }
                    grid[rowN, default: [:]][col] = v
                default: break
                }
            }
            out.append((name, grid))
        }
        return out
    }
}

// MARK: Website look

/// Loads a website offscreen (no cookies or cache kept) and records its visual language: colors, fonts,
/// type scale, radii, shadows, components and structure, plus a screenshot.
@MainActor
final class SiteCapture: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let window: NSWindow
    private var done: CheckedContinuation<Bool, Never>?

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900), configuration: config)
        webView.appearance = NSAppearance(named: .aqua)
        window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 1440, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in self.finish(true) } }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish(false) } }
    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { Task { @MainActor in self.finish(false) } }
    private func finish(_ ok: Bool) { done?.resume(returning: ok); done = nil }

    /// "stripe.com" → https://stripe.com
    static func normalize(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let scheme = url.scheme, ["http", "https", "file"].contains(scheme) else { return nil }
        return url
    }

    /// Writes `<dir>/<host>-look.md` and `<dir>/<host>.png`; returns the input, or nil when the page didn't load.
    static func capture(_ url: URL, into dir: URL, root: URL, canSee: Bool) async -> DesignInput? {
        let c = SiteCapture()
        defer { c.window.close() }
        let ok: Bool = await withCheckedContinuation { cont in
            c.done = cont
            if url.isFileURL { c.webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
            else { c.webView.load(URLRequest(url: url, timeoutInterval: 25)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak c] in c?.finish(c?.webView.url != nil) }
        }
        guard ok else { return nil }
        try? await Task.sleep(nanoseconds: 1_500_000_000) // web fonts, late styles, hero images
        guard let json = try? await c.webView.evaluateJavaScript(extractJS) as? String,
              let data = json.data(using: .utf8), let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let host = (url.host ?? url.deletingPathExtension().lastPathComponent).replacingOccurrences(of: "www.", with: "")
        let base = host.safeFileName.replacingOccurrences(of: " ", with: "-")
        let target = CodePaths.dir(dir)
        // A screenshot of the top of the page.
        let height = min(max((r["height"] as? Double) ?? 900, 600), 1800)
        c.window.setContentSize(NSSize(width: 1440, height: height))
        c.webView.frame = NSRect(x: 0, y: 0, width: 1440, height: height)
        try? await Task.sleep(nanoseconds: 300_000_000)
        let shotURL = DesignInputs.unique(target.appendingPathComponent("\(base).png"))
        var vision: [String] = []
        if let img = try? await c.webView.takeSnapshot(configuration: nil), let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: shotURL)
            if canSee, let p = Attachments.save(img) { vision = [p] }
        }
        let md = markdown(r, url: url, screenshot: FileManager.default.fileExists(atPath: shotURL.path) ? DesignInputs.relative(shotURL, root) : nil)
        let dest = DesignInputs.unique(target.appendingPathComponent("\(base)-look.md"))
        guard (try? md.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return nil }
        return DesignInput(name: host, kind: "Website look", path: DesignInputs.relative(dest, root),
                           detail: "\((r["fonts"] as? [[Any]])?.count ?? 0) fonts, \((r["text"] as? [[Any]])?.count ?? 0) text colors", visionImages: vision)
    }

    private static func markdown(_ r: [String: Any], url: URL, screenshot: String?) -> String {
        func pairs(_ key: String) -> [(String, Double)] {
            (r[key] as? [[Any]] ?? []).compactMap { p in
                guard p.count == 2, let k = p[0] as? String else { return nil }
                return (k, (p[1] as? Double) ?? Double(p[1] as? Int ?? 0))
            }
        }
        func share(_ key: String) -> String {
            let list = pairs(key)
            let total = max(1, list.reduce(0) { $0 + $1.1 })
            return list.map { "- `\($0.0)` (\(Int(($0.1 / total * 100).rounded()))%)" }.joined(separator: "\n")
        }
        var s = "# Website look: \(url.host ?? url.lastPathComponent)\n\n"
        s += "_Captured by Asteral from \(url.absoluteString). These are the site's real computed styles; shares are by text length or area._\n\n"
        if let t = r["title"] as? String, !t.isEmpty { s += "Page title: \(t)\n" }
        if let d = r["description"] as? String, !d.isEmpty { s += "Description: \(d)\n" }
        if let shot = screenshot { s += "Screenshot: `\(shot)`\n" }
        s += "\n## Colors\n"
        if let bg = r["pageBg"] as? String { s += "Page background: `\(bg)`\n\n" }
        s += "Text colors:\n\(share("text"))\n\nBackground colors (by area):\n\(share("bg"))\n"
        let borders = share("border"); if !borders.isEmpty { s += "\nBorder colors:\n\(borders)\n" }
        if let link = r["link"] as? [String: Any] { s += "\nLinks: `\(link["color"] ?? "")`, decoration \(link["decoration"] ?? "none")\n" }
        s += "\n## Typography\nFont families (by text):\n\(share("fonts"))\n\nFont sizes (by text):\n\(share("sizes"))\n\nWeights:\n\(share("weights"))\n"
        if let hs = r["headings"] as? [[String: Any]], !hs.isEmpty {
            s += "\nHeadings:\n" + hs.map { h in
                "- \(h["tag"] ?? ""): \(h["size"] ?? "") / weight \(h["weight"] ?? "") / line-height \(h["lineHeight"] ?? "") / letter-spacing \(h["letterSpacing"] ?? "") / `\(h["color"] ?? "")` / \(h["family"] ?? "")" + ((h["transform"] as? String).map { $0 == "none" ? "" : " / \($0)" } ?? "") + " — \"\(h["text"] ?? "")\""
            }.joined(separator: "\n") + "\n"
        }
        if let b = r["body"] as? [String: Any] { s += "\nBody text: \(b["size"] ?? "") / line-height \(b["lineHeight"] ?? "") / `\(b["color"] ?? "")` / \(b["family"] ?? "")\n" }
        s += "\n## Shape and space\nCorner radii:\n\(share("radii"))\n\nShadows:\n\(share("shadows"))\n\nCommon spacing values:\n\(share("spacing"))\n"
        let widths = pairs("widths").map { "`\($0.0)`" }.joined(separator: ", ")
        if !widths.isEmpty { s += "\nContent max-widths: \(widths)\n" }
        func components(_ key: String, _ title: String) {
            guard let list = r[key] as? [[String: Any]], !list.isEmpty else { return }
            s += "\n## \(title)\n" + list.map { b in
                "- \"\(b["text"] ?? "")\": background `\(b["bg"] ?? "none")`, text `\(b["color"] ?? "")`, radius \(b["radius"] ?? ""), padding \(b["padding"] ?? ""), font \(b["font"] ?? ""), border \(b["border"] ?? "none")" + ((b["shadow"] as? String).map { $0.isEmpty ? "" : ", shadow \($0)" } ?? "")
            }.joined(separator: "\n") + "\n"
        }
        components("buttons", "Buttons")
        components("inputs", "Form fields")
        if let vars = r["vars"] as? [String: String], !vars.isEmpty {
            s += "\n## CSS custom properties on :root\n```css\n" + vars.sorted { $0.key < $1.key }.prefix(80).map { "\($0.key): \($0.value);" }.joined(separator: "\n") + "\n```\n"
        }
        if let nav = r["nav"] as? [String], !nav.isEmpty { s += "\n## Navigation\n" + nav.joined(separator: " · ") + "\n" }
        if let outline = r["outline"] as? [String], !outline.isEmpty { s += "\n## Page outline\n" + outline.map { "- " + $0 }.joined(separator: "\n") + "\n" }
        s += "\nUse this as the visual reference: match the palette roles, type families and scale, radii, shadows and component treatments. Don't copy the site's text, logos or images.\n"
        return s
    }

    static let extractJS = #"""
    (() => {
      const els = Array.from(document.querySelectorAll('body *')).slice(0, 5000);
      const vis = el => { const r = el.getBoundingClientRect(); const cs = getComputedStyle(el); return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none' && +cs.opacity > 0; };
      const hex = c => { const m = (c || '').match(/rgba?\(([^)]+)\)/); if (!m) return null; const p = m[1].split(/[\s,\/]+/).filter(Boolean).map(Number); if (p.length > 3 && p[3] < 0.5) return null; return '#' + p.slice(0, 3).map(v => Math.round(v).toString(16).padStart(2, '0')).join('').toUpperCase(); };
      const tally = (m, k, w) => { if (k) m[k] = (m[k] || 0) + w; };
      const top = (m, n) => Object.entries(m).sort((a, b) => b[1] - a[1]).slice(0, n);
      const text = {}, bg = {}, border = {}, fonts = {}, sizes = {}, weights = {}, radii = {}, shadows = {}, spacing = {}, widths = {};
      for (const el of els) {
        if (!vis(el)) continue;
        const cs = getComputedStyle(el), r = el.getBoundingClientRect();
        const own = Array.from(el.childNodes).filter(n => n.nodeType === 3).map(n => n.textContent.trim()).join(' ').length;
        if (own) {
          tally(text, hex(cs.color), own);
          tally(fonts, cs.fontFamily.split(',')[0].replace(/["']/g, '').trim(), own);
          tally(sizes, Math.round(parseFloat(cs.fontSize)) + 'px', own);
          tally(weights, cs.fontWeight, own);
        }
        tally(bg, hex(cs.backgroundColor), Math.round(r.width * r.height / 1000));
        if (parseFloat(cs.borderTopWidth) > 0) tally(border, hex(cs.borderTopColor), 1);
        if (parseFloat(cs.borderTopLeftRadius) > 0) tally(radii, cs.borderTopLeftRadius, 1);
        if (cs.boxShadow && cs.boxShadow !== 'none') tally(shadows, cs.boxShadow, 1);
        for (const k of ['paddingTop', 'paddingLeft', 'marginBottom', 'rowGap', 'columnGap']) { const v = parseFloat(cs[k]); if (v > 0 && v < 200) tally(spacing, Math.round(v) + 'px', 1); }
        if (cs.maxWidth.endsWith('px') && parseFloat(cs.maxWidth) > 600) tally(widths, cs.maxWidth, 1);
      }
      const heading = tag => { const el = Array.from(document.querySelectorAll(tag)).find(vis); if (!el) return null; const cs = getComputedStyle(el);
        return { tag, text: el.innerText.trim().replace(/\s+/g, ' ').slice(0, 90), size: cs.fontSize, weight: cs.fontWeight, family: cs.fontFamily, lineHeight: cs.lineHeight, letterSpacing: cs.letterSpacing, color: hex(cs.color), transform: cs.textTransform }; };
      const p = Array.from(document.querySelectorAll('p')).find(vis);
      const body = p ? (cs => ({ size: cs.fontSize, lineHeight: cs.lineHeight, family: cs.fontFamily, color: hex(cs.color) }))(getComputedStyle(p)) : null;
      const comp = sel => Array.from(document.querySelectorAll(sel)).filter(vis).slice(0, 60).map(el => { const cs = getComputedStyle(el);
        return { text: (el.innerText || el.value || el.placeholder || '').trim().replace(/\s+/g, ' ').slice(0, 40), bg: hex(cs.backgroundColor), color: hex(cs.color), radius: cs.borderTopLeftRadius, padding: cs.padding, font: cs.fontWeight + ' ' + cs.fontSize, border: parseFloat(cs.borderTopWidth) > 0 ? cs.borderTopWidth + ' ' + hex(cs.borderTopColor) : 'none', shadow: cs.boxShadow === 'none' ? '' : cs.boxShadow }; });
      const uniq = (list, fill) => { const seen = new Set(); return list.map(b => Object.assign(b, { text: b.text || fill })).filter(b => { const k = [b.bg, b.color, b.radius, b.font, b.border].join(); if (seen.has(k) || !b.text) return false; seen.add(k); return true; }).slice(0, 4); };
      const buttons = uniq(comp('button, a[class*="btn"], a[class*="button"], a[class*="Button"], [role="button"], input[type="submit"]'), '');
      const inputs = uniq(comp('input[type="text"], input[type="email"], input[type="search"], input:not([type]), textarea, select'), 'field');
      const a = Array.from(document.querySelectorAll('main a, p a, li a, a')).find(vis);
      const link = a ? { color: hex(getComputedStyle(a).color), decoration: getComputedStyle(a).textDecorationLine } : null;
      const vars = {};
      for (const sheet of Array.from(document.styleSheets)) {
        let rules; try { rules = sheet.cssRules; } catch (_) { continue; }
        for (const r of Array.from(rules || [])) {
          if (r.selectorText && /(^|,)\s*(:root|html)\s*(,|$)/.test(r.selectorText))
            for (let i = 0; i < r.style.length; i++) { const n = r.style[i]; if (n.startsWith('--') && Object.keys(vars).length < 80) vars[n] = r.style.getPropertyValue(n).trim(); }
        }
      }
      const nav = Array.from(document.querySelectorAll('nav a, header a')).filter(vis).map(x => x.innerText.trim()).filter(Boolean).slice(0, 12);
      const outline = Array.from(document.querySelectorAll('h1, h2, h3')).filter(vis).slice(0, 30).map(h => h.tagName.toLowerCase() + ': ' + h.innerText.trim().replace(/\s+/g, ' ').slice(0, 90));
      const pageBg = hex(getComputedStyle(document.body).backgroundColor) || hex(getComputedStyle(document.documentElement).backgroundColor) || '#FFFFFF';
      return JSON.stringify({ title: document.title, description: (document.querySelector('meta[name=description]') || {}).content || '', pageBg,
        text: top(text, 8), bg: top(bg, 8), border: top(border, 4), fonts: top(fonts, 4), sizes: top(sizes, 10), weights: top(weights, 5),
        radii: top(radii, 5), shadows: top(shadows, 3), spacing: top(spacing, 10), widths: top(widths, 3),
        headings: ['h1', 'h2', 'h3'].map(heading).filter(Boolean), body, buttons, inputs, link, vars, nav, outline,
        height: Math.max(document.documentElement.scrollHeight, document.body.scrollHeight) });
    })()
    """#
}
