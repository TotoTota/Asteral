import AppKit
import Foundation
import PDFKit

/// Cowork's `look_at` (docs/COWORK_REDESIGN.md, step 6): a document rendered the way the user will see it, as page
/// images for the vision model, plus a layout report that needs no vision (text running past its box, empty slides).
@MainActor
enum LookAt {
    struct Result {
        var images: [NSImage] = []
        var notes: [String] = []
        /// Pages (or slides) in the document, and which were shown (1-based).
        var total = 0
        var shown: [Int] = []
        /// False when a deck's text has no position in the slide itself (it inherits a template's), so the drawing is off.
        var placed = true
    }

    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff"]
    static let types: Set<String> = imageTypes.union(["pptx", "pdf", "docx", "xlsx", "md", "markdown", "txt", "csv", "tsv", "html", "htm", "rtf"])

    static func render(_ url: URL, pages wanted: [Int]?, limit: Int = 6) async -> Result {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pptx": return await deck(url, wanted: wanted, limit: limit)
        case "pdf":
            guard let doc = PDFDocument(url: url) else { return Result(notes: ["Couldn't open the PDF."]) }
            return pick(pdfPages(doc), wanted: wanted, limit: limit, unit: "page")
        case _ where imageTypes.contains(ext):
            guard let img = NSImage(contentsOf: url) else { return Result(notes: ["Couldn't open the image."]) }
            return Result(images: [img], total: 1, shown: [1])
        default:
            guard let html = await html(url, ext: ext) else { return Result(notes: ["Couldn't lay out \(url.lastPathComponent)."]) }
            guard let data = try? await DocumentWriter.pdfData(html), let doc = PDFDocument(data: data) else {
                return Result(notes: ["Couldn't lay out \(url.lastPathComponent)."])
            }
            return pick(pdfPages(doc), wanted: wanted, limit: limit, unit: "page")
        }
    }

    /// The pages asked for (1-based), or the first ones up to the limit.
    private static func pick(_ all: [NSImage], wanted: [Int]?, limit: Int, unit: String) -> Result {
        var r = Result(total: all.count)
        let numbers = (wanted?.isEmpty == false ? wanted! : Array(1...max(1, all.count))).filter { $0 >= 1 && $0 <= all.count }
        r.shown = Array(numbers.prefix(limit))
        r.images = r.shown.map { all[$0 - 1] }
        if numbers.count > limit { r.notes.append("Showing \(unit)s \(r.shown.map(String.init).joined(separator: ", ")) of \(all.count); ask for others with pages.") }
        return r
    }

    /// PDF pages as images about 1,000 px wide; a page much taller than A4 (one long WebKit page) is cut into
    /// A4-shaped slices so each stays readable.
    static func pdfPages(_ doc: PDFDocument) -> [NSImage] {
        var out: [NSImage] = []
        for i in 0..<min(doc.pageCount, 60) {
            guard let page = doc.page(at: i) else { continue }
            let b = page.bounds(for: .mediaBox)
            let width = 1000.0, scale = width / max(1, b.width), height = b.height * scale
            let full = page.thumbnail(of: NSSize(width: width, height: height), for: .mediaBox)
            let sliceH = width * 1.414
            if height <= sliceH * 1.15 { out.append(full); continue }
            var y = 0.0
            while y < height - 20 {
                let h = min(sliceH, height - y)
                let slice = NSImage(size: NSSize(width: width, height: h), flipped: false) { _ in
                    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: width, height: h).fill()
                    // Top-down: the slice starting y points from the top of the full page.
                    full.draw(in: NSRect(x: 0, y: 0, width: width, height: h),
                              from: NSRect(x: 0, y: height - y - h, width: width, height: h), operation: .sourceOver, fraction: 1)
                    return true
                }
                out.append(slice)
                y += h
            }
        }
        return out
    }

    /// HTML for documents WebKit lays out: Word through textutil, sheets and text through the document Markdown.
    private static func html(_ url: URL, ext: String) async -> String? {
        switch ext {
        case "html", "htm": return try? String(contentsOf: url, encoding: .utf8)
        case "rtf":
            let tmp = CodePaths.data.appendingPathComponent("exports-tmp/\(UUID().uuidString).html")
            try? FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let r = try? Workspace.run("/usr/bin/textutil", ["-convert", "html", "-output", tmp.path, url.path], timeout: 60)
            guard r?.status == 0 else { return nil }
            return try? String(contentsOf: tmp, encoding: .utf8)
        case "csv", "tsv":
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let rows = CSV.parse(text)
            let md = rows.enumerated().map { i, r in "| " + r.joined(separator: " | ") + " |" + (i == 0 ? "\n|" + r.map { _ in "---|" }.joined() : "") }
            return MiniMarkdown.html(md.joined(separator: "\n"), theme: DocTheme.current())
        default:
            guard let md = DocumentText.markdown(url) else { return nil }
            return MiniMarkdown.html(md, theme: DocTheme.current())
        }
    }

    // MARK: Decks

    private struct Run { var text: String; var size: Double; var bold: Bool; var color: NSColor }
    private struct Shape {
        var frame = CGRect.zero
        var picture: String?
        var paragraphs: [[Run]] = []
        var wrap = true
    }

    /// Each slide drawn from the file itself: pictures, then text boxes at their positions and sizes. Notes text
    /// that runs past its box or off the slide, and slides with nothing on them.
    private static func deck(_ url: URL, wanted: [Int]?, limit: Int) async -> Result {
        let stage = CodePaths.data.appendingPathComponent("imports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        guard await Task.detached(operation: { DocumentText.unzip(url, to: stage) }).value else { return Result(notes: ["Couldn't open the deck."]) }
        var cx = 12_192_000.0, cy = 6_858_000.0
        for e in XMLEvents.parse(stage.appendingPathComponent("ppt/presentation.xml")) {
            if case .start("p:sldSz", let a) = e { cx = Double(a["cx"] ?? "") ?? cx; cy = Double(a["cy"] ?? "") ?? cy }
        }
        let slidesDir = stage.appendingPathComponent("ppt/slides")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: slidesDir.path)) ?? [])
            .filter { $0.hasPrefix("slide") && $0.hasSuffix(".xml") }
            .sorted { (Int($0.dropFirst(5).dropLast(4)) ?? 0) < (Int($1.dropFirst(5).dropLast(4)) ?? 0) }
        let width = 1280.0, k = width / cx, height = cy * k
        var result = Result(total: files.count)
        let numbers = (wanted?.isEmpty == false ? wanted! : Array(1...max(1, files.count))).filter { $0 >= 1 && $0 <= files.count }
        // The layout report covers every slide; images only the ones shown.
        for (n, file) in files.enumerated() {
            let shapes = parseSlide(slidesDir.appendingPathComponent(file), rels: slidesDir.appendingPathComponent("_rels/\(file).rels"), k: k)
            let texts = shapes.filter { !$0.paragraphs.allSatisfy { $0.isEmpty } }
            if texts.contains(where: { $0.wrap && $0.frame.width <= 0 }) { result.placed = false }
            if texts.isEmpty && !shapes.contains(where: { $0.picture != nil && $0.frame.width < width * 0.98 }) {
                result.notes.append("Slide \(n + 1) has no text.")
            }
            for s in texts {
                let text = attributed(s)
                let need = text.boundingRect(with: NSSize(width: s.wrap ? s.frame.width : 100_000, height: 100_000),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading]).size
                let first = s.paragraphs.flatMap { $0 }.map(\.text).joined().prefix(40)
                if s.wrap, need.height > s.frame.height * 1.15 + 6 || s.frame.minY + need.height > height + 2 {
                    result.notes.append("Slide \(n + 1): text runs past its box (\"\(first)…\", needs \(Int(need.height)) px, has \(Int(s.frame.height))).")
                } else if !s.wrap, s.frame.minX + need.width > width + 2 {
                    result.notes.append("Slide \(n + 1): a line runs off the slide (\"\(first)…\").")
                }
            }
            guard numbers.prefix(limit).contains(n + 1) else { continue }
            // Pictures are read now: the image draws later, after the unzipped deck is gone.
            let pictures: [(NSImage, CGRect)] = shapes.compactMap { s in
                guard let p = s.picture, let data = try? Data(contentsOf: slidesDir.appendingPathComponent(p).standardizedFileURL),
                      let pic = NSImage(data: data) else { return nil }
                return (pic, s.frame)
            }
            let img = NSImage(size: NSSize(width: width, height: height), flipped: true) { r in
                NSColor.white.setFill(); r.fill()
                for (pic, frame) in pictures {
                    pic.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                for s in shapes where !s.paragraphs.isEmpty {
                    attributed(s).draw(with: NSRect(x: s.frame.minX, y: s.frame.minY, width: s.wrap ? s.frame.width : 100_000, height: 100_000),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
                return true
            }
            result.images.append(img)
            result.shown.append(n + 1)
        }
        if numbers.count > limit { result.notes.append("Showing slides \(result.shown.map(String.init).joined(separator: ", ")) of \(files.count); ask for others with pages.") }
        return result
    }

    private static func attributed(_ s: Shape) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, p) in s.paragraphs.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n")) }
            for r in p {
                let font = NSFont(name: r.bold ? "HelveticaNeue-Bold" : "HelveticaNeue", size: r.size) ?? .systemFont(ofSize: r.size)
                out.append(NSAttributedString(string: r.text, attributes: [.font: font, .foregroundColor: r.color]))
            }
        }
        return out
    }

    /// Shapes in a slide: pictures (by their media path) and text boxes, in pixels at this scale.
    private static func parseSlide(_ url: URL, rels: URL, k: Double) -> [Shape] {
        var targets: [String: String] = [:]
        for e in XMLEvents.parse(rels) { if case .start("Relationship", let a) = e, let id = a["Id"], let t = a["Target"] { targets[id] = t } }
        var shapes: [Shape] = []
        var cur: Shape?
        var run: Run?
        var para: [Run] = []
        var inT = false, gotFrame = false
        let pxPerPt = 12_700 * k
        for e in XMLEvents.parse(url) {
            switch e {
            case .start("p:sp", _), .start("p:pic", _): cur = Shape(); gotFrame = false
            case .end("p:sp"), .end("p:pic"): if let c = cur { shapes.append(c) }; cur = nil
            case .start("a:off", let a) where cur != nil && !gotFrame:
                cur!.frame.origin = CGPoint(x: (Double(a["x"] ?? "") ?? 0) * k, y: (Double(a["y"] ?? "") ?? 0) * k)
            case .start("a:ext", let a) where cur != nil && !gotFrame:
                cur!.frame.size = CGSize(width: (Double(a["cx"] ?? "") ?? 0) * k, height: (Double(a["cy"] ?? "") ?? 0) * k)
                gotFrame = true
            case .start("a:blip", let a) where cur != nil: cur!.picture = a["r:embed"].flatMap { targets[$0] }
            case .start("a:bodyPr", let a) where cur != nil: cur!.wrap = a["wrap"] != "none"
            case .start("a:p", _): para = []
            case .end("a:p"): cur?.paragraphs.append(para)
            case .start("a:r", _): run = Run(text: "", size: 18 * pxPerPt, bold: false, color: .black)
            case .start("a:rPr", let a) where run != nil:
                if let sz = Double(a["sz"] ?? "") { run!.size = sz / 100 * pxPerPt }
                run!.bold = a["b"] == "1"
            case .start("a:srgbClr", let a) where run != nil: run!.color = DocTheme.ns(a["val"] ?? "000000")
            case .end("a:r"): if let r = run { para.append(r) }; run = nil
            case .start("a:t", _): inT = true
            case .end("a:t"): inT = false
            case .text(let t) where inT: run?.text += t
            default: break
            }
        }
        return shapes
    }
}
