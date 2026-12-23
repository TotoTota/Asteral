import AppKit
import Foundation

// Decks, documents, whiteboards and spreadsheets as artifacts. Each is kept as a short source file the local model can
// write in one go (Markdown, a small JSON, CSV) next to the artifact's index.html, which is a rendering of it for the
// browser. The Artifacts library opens them in native viewers (UI/ArtifactViewers.swift) and exports them as
// PPTX/PDF, DOCX/PDF/Markdown, PNG/SVG and XLSX/CSV. The agent makes them with create_artifact's `kind`.

enum ArtifactKind: String, CaseIterable, Identifiable {
    case deck, doc, whiteboard, sheet
    var id: String { rawValue }

    /// The source file in the artifact's folder (and `versions/v<n>.<file>` for earlier versions).
    var file: String {
        switch self {
        case .deck: return "deck.md"
        case .doc: return "doc.md"
        case .whiteboard: return "board.json"
        case .sheet: return "sheet.csv"
        }
    }

    var title: String {
        switch self {
        case .deck: return "Deck"
        case .doc: return "Document"
        case .whiteboard: return "Whiteboard"
        case .sheet: return "Spreadsheet"
        }
    }

    var symbol: String {
        switch self {
        case .deck: return "rectangle.on.rectangle.angled"
        case .doc: return "doc.text"
        case .whiteboard: return "point.3.connected.trianglepath.dotted"
        case .sheet: return "tablecells"
        }
    }

    /// Export formats, the first being the usual one.
    var exports: [String] {
        switch self {
        case .deck: return ["pptx", "pdf"]
        case .doc: return ["docx", "pdf", "md"]
        case .whiteboard: return ["png", "svg"]
        case .sheet: return ["xlsx", "csv"]
        }
    }

    /// The kind the model asked for, with the names it tends to use instead.
    init?(argument: String?) {
        guard let a = argument?.lowercased().trimmingCharacters(in: .whitespaces), !a.isEmpty else { return nil }
        switch a {
        case "deck", "slides", "slide", "presentation", "pptx", "slideshow": self = .deck
        case "doc", "document", "docx", "markdown", "md", "report", "memo": self = .doc
        case "whiteboard", "board", "diagram", "canvas", "mindmap", "flowchart": self = .whiteboard
        case "sheet", "spreadsheet", "excel", "xlsx", "csv", "table", "workbook": self = .sheet
        default: return nil
        }
    }

    /// The kind of a saved artifact, from its source file; nil for an HTML page.
    static func of(_ a: Artifact) -> ArtifactKind? {
        allCases.first { FileManager.default.fileExists(atPath: a.folder.appendingPathComponent($0.file).path) }
    }
}

// MARK: Store

enum ArtifactKinds {
    struct Saved {
        let artifact: Artifact
        let kind: ArtifactKind
        /// One line on what was saved and anything the model should fix.
        let report: String
    }

    /// The source of `a` at `version` (nil: the latest).
    static func source(_ a: Artifact, kind: ArtifactKind, version: Int? = nil) -> String? {
        let url = version.map { $0 == a.version ? a.folder.appendingPathComponent(kind.file) : a.folder.appendingPathComponent("versions/v\($0).\(kind.file)") }
            ?? a.folder.appendingPathComponent(kind.file)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Creates the artifact, or a new version of `id` (earlier sources are kept beside the earlier pages).
    static func save(_ kind: ArtifactKind, id: String?, title: String, summary: String, content: String,
                     project: URL, locked: Bool) throws -> Saved {
        let (text, report) = try normalize(kind, content)
        let name = title.isEmpty ? (id.flatMap { ArtifactStore.find($0, project: project)?.title } ?? kind.title) : title
        let html = renderHTML(kind, text, title: name, project: project)
        if let id, let old = ArtifactStore.find(id, project: project), let oldKind = ArtifactKind.of(old) {
            let versions = CodePaths.dir(old.folder.appendingPathComponent("versions", isDirectory: true))
            let dest = versions.appendingPathComponent("v\(old.version).\(oldKind.file)")
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: old.folder.appendingPathComponent(oldKind.file), to: dest)
        }
        let a = try ArtifactStore.save(id: id, title: title, summary: summary, html: html, project: project, locked: locked)
        for k in ArtifactKind.allCases where k != kind { try? FileManager.default.removeItem(at: a.folder.appendingPathComponent(k.file)) }
        try text.write(to: a.folder.appendingPathComponent(kind.file), atomically: true, encoding: .utf8)
        return Saved(artifact: a, kind: kind, report: report)
    }

    /// A change made in the viewer (a node dragged, a cell edited): saved in place, without a new version.
    static func saveEdit(_ a: Artifact, kind: ArtifactKind, content: String) {
        try? content.write(to: a.folder.appendingPathComponent(kind.file), atomically: true, encoding: .utf8)
        try? renderHTML(kind, content, title: a.title, project: URL(fileURLWithPath: a.project)).write(to: a.page, atomically: true, encoding: .utf8)
        let meta = a.folder.appendingPathComponent("meta.json")
        if let data = try? Data(contentsOf: meta), var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            obj["updated"] = ISO8601DateFormatter().string(from: Date())
            if let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) { try? out.write(to: meta) }
        }
    }

    /// Saves the edits made in a viewer. The first one in a sitting starts a new version, so the one before it (often
    /// Nova's) stays in the history and can be restored; later ones update that version in place.
    final class EditSession {
        private(set) var artifact: Artifact
        let kind: ArtifactKind
        private var started = false
        /// Called after the first save made a new version.
        var onNewVersion: ((Artifact) -> Void)?

        init(_ a: Artifact, kind: ArtifactKind) { artifact = a; self.kind = kind }

        func save(_ content: String) {
            if !started, let saved = try? ArtifactKinds.save(kind, id: artifact.id, title: "", summary: "", content: content,
                                                              project: URL(fileURLWithPath: artifact.project), locked: false) {
                started = true
                artifact = ArtifactStore.markByUser(saved.artifact)
                onNewVersion?(artifact)
                return
            }
            started = true
            saveEdit(artifact, kind: kind, content: content)
        }
    }

    /// Checks and tidies what the model wrote; returns the text to keep and a short report.
    static func normalize(_ kind: ArtifactKind, _ raw: String) throws -> (String, String) {
        let content = stripFence(raw)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw err("The \(kind.title.lowercased()) is empty: pass its content.")
        }
        switch kind {
        case .deck:
            let md = DeckSource.normalize(content)
            let slides = DeckSource.slides(md)
            guard !slides.isEmpty else { throw err("No slides found: start each slide with a \"## Slide title\" line.") }
            let long = slides.enumerated().filter { $0.element.lines.count + $0.element.right.count > 7 }.map { "\($0.offset + 1)" }
            return (md, "\(slides.count) slide\(slides.count == 1 ? "" : "s")"
                + (long.isEmpty ? "" : "; slide\(long.count == 1 ? "" : "s") \(long.joined(separator: ", ")) \(long.count == 1 ? "has" : "have") more than 7 lines, split \(long.count == 1 ? "it" : "them")"))
        case .doc:
            let blocks = DocBlocks.parse(content)
            let words = content.split { $0.isWhitespace }.count
            let headings = blocks.filter { if case .heading = $0 { return true }; return false }.count
            return (content, "\(words) words, \(headings) heading\(headings == 1 ? "" : "s")")
        case .whiteboard:
            var board = try Board.parse(content)
            let dropped = board.dropDanglingEdges()
            board.layout()
            return (board.encoded(), "\(board.nodes.count) item\(board.nodes.count == 1 ? "" : "s"), \(board.edges.count) arrow\(board.edges.count == 1 ? "" : "s")"
                + (dropped.isEmpty ? "" : "; dropped arrows to unknown ids: " + dropped.joined(separator: ", ")))
        case .sheet:
            let book = SheetBook(content)
            guard book.sheets.contains(where: { !$0.rows.isEmpty }) else { throw err("No rows found: write CSV, one row per line.") }
            var errors: [String] = []
            for s in book.sheets {
                for (ref, e) in SheetFormula.Evaluator(s.rows).errors() { errors.append((book.sheets.count > 1 ? s.name + "!" : "") + ref.name + " " + e) }
            }
            let dims = book.sheets.map { "\($0.rows.count) rows × \($0.columns) columns" }.joined(separator: ", ")
            let charts = book.sheets.reduce(0) { $0 + $1.charts.count }
            return (book.serialized(), dims + (charts == 0 ? "" : ", \(charts) chart\(charts == 1 ? "" : "s")")
                    + (errors.isEmpty ? "" : "; formula errors to fix: " + errors.prefix(8).joined(separator: ", ")))
        }
    }

    static func err(_ s: String) -> NSError { NSError(domain: "artifact", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }

    /// Content wrapped in a Markdown code fence (```json … ```), as models often send it.
    static func stripFence(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("```"), t.hasSuffix("```"), t.count > 6 else { return s }
        var lines = t.components(separatedBy: "\n")
        guard lines.count >= 2 else { return s }
        lines.removeFirst()
        lines.removeLast()
        return lines.joined(separator: "\n")
    }

    // MARK: Agent tool

    /// create_artifact for a deck, doc, whiteboard or sheet; nil for an HTML page (the caller handles those).
    /// With an id and no content it returns the current source, so the model can change it.
    static func handleTool(_ args: [String: Any], root: URL, locked: Bool) throws -> (output: String, id: String?, message: String)? {
        let id = (args["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let existing = id.flatMap { ArtifactStore.find($0, project: root) }
        // An HTML page's id with nothing to save: its current HTML, so the model can change it.
        if let existing, ArtifactKind.of(existing) == nil, ArtifactKind(argument: args["kind"] as? String) == nil,
           ["content", "html", "path"].allSatisfy({ ((args[$0] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
           let html = try? String(contentsOf: existing.page, encoding: .utf8) {
            let cut = html.count > 60_000 ? String(html.prefix(60_000)) + "\n<!-- (cut here: the page is longer) -->" : html
            return ("read v\(existing.version)", nil, "Current HTML of the page \"\(existing.title)\" (id \(existing.id), version \(existing.version)). "
                    + "To change it, call create_artifact with id \(existing.id) and the whole new page as html:\n\n" + cut)
        }
        guard let kind = ArtifactKind(argument: args["kind"] as? String) ?? existing.flatMap(ArtifactKind.of) else { return nil }
        var content = (args["content"] as? String) ?? (args["html"] as? String) ?? ""
        if content.isEmpty, let p = args["path"] as? String, !p.isEmpty {
            let ws = Workspace(root: root)
            let url = ws.resolve(p)
            guard ws.isInside(url), let text = try? String(contentsOf: url, encoding: .utf8) else { throw err("Couldn't read \(p) in the project.") }
            content = text
        }
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let existing, let old = ArtifactKind.of(existing), let src = source(existing, kind: old) else {
                throw err("Pass the \(kind.title.lowercased())'s content.")
            }
            return ("read v\(existing.version)", nil, "Current source of the \(old.title.lowercased()) \"\(existing.title)\" (id \(existing.id), version \(existing.version)). "
                    + "To change it, call create_artifact with id \(existing.id) and the whole new content:\n\n" + src)
        }
        let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = try save(kind, id: id, title: title, summary: args["summary"] as? String ?? "", content: content, project: root, locked: locked)
        let a = saved.artifact
        return ("v\(a.version) · \(saved.report)", a.id,
                "\(kind.title) \"\(a.title)\" saved as version \(a.version) (\(saved.report)); it opens in the Artifacts library when you finish (id \(a.id)). "
                + "To change it, call create_artifact with id \(a.id) (without content to read it first).")
    }

    /// The create_artifact schema: HTML pages plus the four kinds, with their formats in a few lines.
    static let toolDefinition = ToolCatalog.fn("create_artifact", """
    Show the user an artifact in their Artifacts library (opens when you finish, keeps every version, stays on this \
    Mac). Not for project files. Pick kind and pass content:
    - deck: Markdown slides. "# Deck title" then a subtitle line; "## Slide title" starts a slide (up to 6 short "- " bullets); \
    "## Section: Name" is a divider; "## Two columns: Title" with a "---" line between the columns; "![caption](file.png)" a figure; \
    a "Notes: …" line under a slide holds its speaker notes.
    - doc: a document in Markdown (# title, ## headings, lists, | tables |, > quotes).
    - whiteboard: JSON {"nodes":[{"id":"a","text":"Web app","shape":"box","color":"lilac"}],"edges":[{"from":"a","to":"b","label":"calls"}]}. \
    shape: box, pill, circle, diamond, note (sticky), text, frame; color: lilac, butter, aqua, rose, mint, peach, gray. \
    x,y are optional (laid out left to right when left out).
    - sheet: CSV, first row headers; formulas start with = (A1 refs, ranges, + - * / ^, SUM AVERAGE MIN MAX COUNT IF ROUND); \
    quote cells that contain commas. "## Sheet: Name" starts another sheet; "## Chart: bar A1:B6 Title" (or line) after the rows draws a chart.
    - page: a complete self-contained HTML document in html (dashboards, charts, small tools).
    To change one, pass its id: without content you get its current source back; with content (the whole of it) you save a new version.
    """, [
        "kind": ["type": "string", "enum": ["deck", "doc", "whiteboard", "sheet", "page"], "description": "What to make (default page)"],
        "title": ["type": "string", "description": "Short name shown in the library"],
        "content": ["type": "string", "description": "The deck, doc, whiteboard or sheet source"],
        "html": ["type": "string", "description": "For kind page: the full HTML document"],
        "path": ["type": "string", "description": "Instead of content or html: a file in the project to publish"],
        "summary": ["type": "string", "description": "One sentence on what it shows"],
        "id": ["type": "string", "description": "An existing artifact's id, to read it or save a new version"],
    ], required: [])

    // MARK: HTML rendering (index.html)

    static func renderHTML(_ kind: ArtifactKind, _ text: String, title: String, project: URL) -> String {
        let theme = DocTheme.current()
        let head = "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>\(DocumentWriter.esc(title))</title>"
        switch kind {
        case .deck:
            let slides = DeckSource.slides(text)
            let css = "body{margin:0;background:#ECE8F3;font-family:'\(theme.font)',Helvetica,Arial,sans-serif;padding:24px 0}"
                + ".slide{position:relative;width:min(94vw,1120px);aspect-ratio:16/9;margin:0 auto 24px;overflow:hidden;border-radius:8px;box-shadow:0 2px 14px rgba(58,47,94,.16);container-type:inline-size}"
                + ".slide>*{position:absolute;box-sizing:border-box;margin:0}.t{line-height:1.3;white-space:pre-wrap}img{object-fit:contain}"
            let body = slides.enumerated().map { n, s -> String in
                let l = DeckLayout.layout(s, number: n + 1, theme: theme)
                func pct(_ v: Double, _ of: Double) -> String { String(format: "%.3f%%", v / of * 100) }
                func box(_ r: CGRect) -> String { "left:\(pct(r.minX, 1280));top:\(pct(r.minY, 720));width:\(pct(r.width, 1280));height:\(pct(r.height, 720))" }
                var parts = l.shapes.map { sh in
                    "<div style=\"\(box(sh.rect));background:\(sh.color);\(sh.oval ? "border-radius:50%" : "")\"></div>"
                }
                if let f = l.figure, let url = DeckBuilder.imageURL(f.path, base: project, root: project),
                   let data = try? Data(contentsOf: url) {
                    let mime = url.pathExtension.lowercased() == "png" ? "png" : "jpeg"
                    parts.append("<img style=\"\(box(f.rect))\" src=\"data:image/\(mime);base64,\(data.base64EncodedString())\" alt=\"\(DocumentWriter.esc(f.caption))\">")
                }
                parts += l.texts.map { t in
                    let lines = t.lines.map { MiniMarkdown.inline($0) }.joined(separator: "<br>")
                    return "<div class=\"t\" style=\"\(box(t.rect));font-size:\(String(format: "%.3f", t.size / 12.8))cqw;color:\(t.color);font-weight:\(t.bold ? 700 : 400);text-align:\(t.right ? "right" : "left");line-height:\(t.lineHeight)\">\(lines)</div>"
                }
                return "<section class=\"slide\" style=\"background:\(theme.background)\">" + parts.joined() + "</section>"
            }.joined(separator: "\n")
            return head + "<style>\(css)</style></head><body>\n\(body)\n</body></html>"
        case .doc:
            return DocBlocks.html(DocBlocks.parse(text), title: title, theme: theme)
        case .whiteboard:
            let board = (try? Board.parse(text)) ?? Board()
            return head + "<style>body{margin:0;background:#FBFAF7}svg{display:block;max-width:100%;height:auto;margin:0 auto}</style></head><body>"
                + board.svg() + "</body></html>"
        case .sheet:
            let book = SheetBook(text)
            let css = "body{margin:24px;font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:13px;color:\(theme.text)}"
                + "table{border-collapse:collapse;margin:8px 0 28px}td,th{border:1px solid #E3DEEA;padding:5px 10px;text-align:left}"
                + "th{background:\(theme.accent);font-weight:600}td.n{text-align:right;font-variant-numeric:tabular-nums}td.e{color:#B0304A}h2{font-size:15px;margin:0}"
            let body = book.sheets.map { s -> String in
                let ev = SheetFormula.Evaluator(s.rows)
                let rows = s.rows.enumerated().map { r, row -> String in
                    "<tr>" + row.indices.map { c -> String in
                        let v = ev.value(CellRef(row: r, col: c))
                        let shown = SheetBook.isFormula(row[c]) ? v.display : row[c]
                        if r == 0 { return "<th>\(DocumentWriter.esc(shown))</th>" }
                        let cls: String
                        if v.isError { cls = " class=\"e\"" } else if case .number = v { cls = " class=\"n\"" } else { cls = "" }
                        return "<td\(cls)>\(DocumentWriter.esc(shown))</td>"
                    }.joined() + "</tr>"
                }.joined()
                return (book.sheets.count > 1 ? "<h2>\(DocumentWriter.esc(s.name))</h2>" : "") + "<table>\(rows)</table>"
                    + s.charts.map { "<figure style=\"margin:0 0 28px\">" + $0.svg(s.rows) + "</figure>" }.joined()
            }.joined()
            return head + "<style>\(css)</style></head><body>\(body)</body></html>"
        }
    }
}

// MARK: Decks

enum DeckSource {
    /// The deck Markdown in DeckBuilder's format (the pptx skill's), accepting the other common shapes too: front
    /// matter, "---" between slides, and one "# Heading" per slide.
    static func normalize(_ md: String) -> String {
        var lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Front matter (---\nmarp: true\n---).
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().prefix(12).firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }),
           lines[1..<end].allSatisfy({ $0.contains(":") || $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            lines.removeSubrange(0...end)
        }
        func heading(_ l: String) -> Bool { l.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        // "---" followed by a heading separates slides; elsewhere it splits a slide into two columns.
        var out: [String] = []
        for (i, l) in lines.enumerated() {
            if l.trimmingCharacters(in: .whitespaces) == "---" {
                let next = lines[(i + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if next == nil || heading(next!) || out.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            }
            out.append(l)
        }
        // One "# Heading" per slide (no "##" at all): every heading after the first is a slide.
        let h1 = out.indices.filter { out[$0].hasPrefix("# ") }
        if h1.count > 1, !out.contains(where: { $0.hasPrefix("## ") }) {
            for i in h1.dropFirst() { out[i] = "#" + out[i] }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    static func slides(_ md: String) -> [DeckBuilder.Slide] { DeckBuilder.parse(withoutNotes(md)) }

    // MARK: Speaker notes

    /// "Notes: …" lines hold a slide's speaker notes; they never show on the slide.
    static func isNote(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("notes:") }
    static func withoutNotes(_ md: String) -> String { md.components(separatedBy: "\n").filter { !isNote($0) }.joined(separator: "\n") }
    /// Each slide's notes, in slide order.
    static func notes(_ md: String) -> [String] { chunks(md).slides.map { slideText($0).notes } }

    // MARK: Slides as pieces of Markdown

    /// A slide heading, as DeckBuilder reads it: "# ", "## ", "### "…
    static func isHeading(_ t: String) -> Bool { t.hasPrefix("#") && t.drop { $0 == "#" }.hasPrefix(" ") }

    /// The deck as one piece of Markdown per slide (in the order of `slides`), and what comes before the first
    /// slide when it isn't a slide of its own.
    static func chunks(_ md: String) -> (prefix: String, slides: [String]) {
        var prefix: [String] = [], out: [[String]] = []
        for line in md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if isHeading(line.trimmingCharacters(in: .whitespaces)) { out.append([line]); continue }
            if out.isEmpty { prefix.append(line) } else { out[out.count - 1].append(line) }
        }
        // Text before the first heading is an untitled slide.
        if prefix.contains(where: { let t = $0.trimmingCharacters(in: .whitespaces); return !t.isEmpty && !t.hasPrefix("```") && !isNote(t) }) {
            out.insert(prefix, at: 0)
            prefix = []
        }
        func tidy(_ l: [String]) -> String { l.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
        return (tidy(prefix), out.map(tidy))
    }

    static func join(prefix: String, _ slides: [String]) -> String {
        ((prefix.isEmpty ? [] : [prefix]) + slides).joined(separator: "\n\n") + "\n"
    }

    private static func edit(_ md: String, _ change: (inout [String]) -> Void) -> String {
        let c = chunks(md)
        var slides = c.slides
        change(&slides)
        return join(prefix: c.prefix, slides)
    }

    /// Moves a slide so it ends up at index `to`.
    static func moveSlide(_ md: String, from: Int, to: Int) -> String {
        edit(md) { s in
            guard s.indices.contains(from), from != to else { return }
            let item = s.remove(at: from)
            s.insert(item, at: min(max(0, to), s.count))
        }
    }

    static func duplicateSlide(_ md: String, at i: Int) -> String {
        edit(md) { s in
            guard s.indices.contains(i) else { return }
            // A copy of an untitled first slide needs a heading, or it would join the slide before it.
            s.insert(isHeading(s[i].trimmingCharacters(in: .whitespaces)) ? s[i] : "## Untitled\n" + s[i], at: i + 1)
        }
    }

    static func deleteSlide(_ md: String, at i: Int) -> String {
        edit(md) { s in if s.indices.contains(i), s.count > 1 { s.remove(at: i) } }
    }

    static func insertSlide(_ md: String, after i: Int, _ text: String = "## New slide\n- First point") -> String {
        edit(md) { s in s.insert(text, at: min(max(0, i + 1), s.count)) }
    }

    static func replaceSlide(_ md: String, at i: Int, with text: String) -> String {
        edit(md) { s in if s.indices.contains(i) { s[i] = text } }
    }

    /// One slide's text, as the slide editor shows it.
    struct SlideText: Equatable {
        /// The heading's start, kept as it was: "# ", "## ", "## Section: ", "## Two columns: ", "## Figure: " ("" untitled).
        var marker: String
        var title: String
        var body: String
        var notes: String
    }

    static func slideText(_ chunk: String) -> SlideText {
        var lines = chunk.components(separatedBy: "\n")
        var marker = "", title = ""
        if let first = lines.first, isHeading(first.trimmingCharacters(in: .whitespaces)) {
            let t = first.trimmingCharacters(in: .whitespaces)
            let hashes = String(t.prefix { $0 == "#" })
            var rest = t.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces)
            marker = hashes + " "
            for p in ["section:", "two columns:", "figure:"] where rest.lowercased().hasPrefix(p) {
                marker += String(rest.prefix(p.count)) + " "
                rest = String(rest.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            }
            title = rest
            lines.removeFirst()
        }
        let notes = lines.filter(isNote).map { String($0.trimmingCharacters(in: .whitespaces).dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        let body = lines.filter { !isNote($0) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return SlideText(marker: marker, title: title, body: body, notes: notes.joined(separator: "\n"))
    }

    static func chunk(_ s: SlideText) -> String {
        var out: [String] = []
        let title = s.title.trimmingCharacters(in: .whitespaces)
        if !s.marker.isEmpty || !title.isEmpty { out.append((s.marker.isEmpty ? "## " : s.marker) + (title.isEmpty ? "Untitled" : title)) }
        if !s.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(s.body.trimmingCharacters(in: .whitespacesAndNewlines)) }
        for n in s.notes.components(separatedBy: "\n") where !n.trimmingCharacters(in: .whitespaces).isEmpty {
            out.append("Notes: " + n.trimmingCharacters(in: .whitespaces))
        }
        return out.joined(separator: "\n")
    }
}

/// Where each shape and text box of a slide goes, on a 1280×720 slide, matching the PPTX export's layouts. Used by
/// the native viewer, the PDF export and the HTML rendering.
enum DeckLayout {
    struct Shape { var rect: CGRect; var color: String; var oval = false }
    struct TextBox { var rect: CGRect; var lines: [String]; var size: Double; var color: String; var bold = false; var right = false; var lineHeight = 1.3 }
    struct Figure { var rect: CGRect; var path: String; var caption: String }
    struct Slide { var shapes: [Shape] = []; var texts: [TextBox] = []; var figure: Figure? }

    static func layout(_ s: DeckBuilder.Slide, number: Int, theme: DocTheme) -> Slide {
        var out = Slide()
        let ink = theme.text, muted = theme.muted
        func body(_ lines: [String]) -> Double { lines.count > 8 ? 17 : lines.count > 6 ? 20 : 24 }
        switch s.layout {
        case .title:
            out.shapes = [Shape(rect: CGRect(x: 860, y: 0, width: 420, height: 720), color: theme.accent),
                          Shape(rect: CGRect(x: 760, y: 470, width: 200, height: 200), color: theme.accent2, oval: true),
                          Shape(rect: CGRect(x: 80, y: 420, width: 120, height: 8), color: theme.accent)]
            let oneLine = Double(s.title.count) * 54 * 0.56 < 740
            out.texts.append(TextBox(rect: CGRect(x: 80, y: oneLine ? 320 : 250, width: 740, height: oneLine ? 90 : 160), lines: [s.title], size: 54, color: ink, bold: true, lineHeight: 1.15))
            if !s.lines.isEmpty {
                out.texts.append(TextBox(rect: CGRect(x: 80, y: 450, width: 740, height: 140), lines: Array(s.lines.prefix(3)), size: 26, color: muted, lineHeight: 1.4))
            }
        case .section:
            out.shapes = [Shape(rect: CGRect(x: 0, y: 0, width: 1280, height: 720), color: theme.accent),
                          Shape(rect: CGRect(x: 80, y: 400, width: 120, height: 8), color: theme.accent2)]
            out.texts.append(TextBox(rect: CGRect(x: 80, y: 270, width: 1120, height: 120), lines: [s.title], size: 48, color: theme.onAccent, bold: true, lineHeight: 1.15))
        case .content, .twoColumns, .figure:
            out.shapes = [Shape(rect: CGRect(x: 0, y: 0, width: 16, height: 720), color: theme.accent),
                          Shape(rect: CGRect(x: 80, y: 150, width: 80, height: 6), color: theme.accent2)]
            if !s.title.isEmpty {
                out.texts.append(TextBox(rect: CGRect(x: 80, y: 56, width: 1120, height: 90), lines: [s.title], size: 38, color: ink, bold: true, lineHeight: 1.15))
            }
            switch s.layout {
            case .twoColumns:
                out.shapes.append(Shape(rect: CGRect(x: 639, y: 190, width: 1, height: 450), color: muted + "40"))
                out.texts.append(TextBox(rect: CGRect(x: 80, y: 190, width: 520, height: 460), lines: s.lines, size: body(s.lines), color: ink, lineHeight: 1.5))
                out.texts.append(TextBox(rect: CGRect(x: 680, y: 190, width: 520, height: 460), lines: s.right, size: body(s.right), color: ink, lineHeight: 1.5))
            case .figure:
                if let p = s.image { out.figure = Figure(rect: CGRect(x: 80, y: 180, width: s.lines.isEmpty ? 1120 : 720, height: 470), path: p, caption: s.caption ?? "") }
                if !s.lines.isEmpty { out.texts.append(TextBox(rect: CGRect(x: 830, y: 190, width: 370, height: 400), lines: s.lines, size: min(body(s.lines), 22), color: ink, lineHeight: 1.5)) }
                if let c = s.caption, !c.isEmpty { out.texts.append(TextBox(rect: CGRect(x: 80, y: 660, width: 720, height: 28), lines: [c], size: 14, color: muted)) }
            default:
                out.texts.append(TextBox(rect: CGRect(x: 80, y: 190, width: 1120, height: 460), lines: s.lines, size: body(s.lines), color: ink, lineHeight: 1.5))
            }
        }
        if s.layout != .title {
            out.texts.append(TextBox(rect: CGRect(x: 1110, y: 670, width: 100, height: 24), lines: ["\(number)"], size: 14, color: s.layout == .section ? theme.onAccent : muted, right: true))
        }
        out.texts.removeAll { $0.lines.isEmpty }
        return out
    }
}

// MARK: Documents

enum DocBlock: Equatable {
    case heading(Int, String), paragraph(String), bullets([String]), numbered([String]), quote(String), code(String)
    case table([[String]]), rule, image(String, String)
}

enum DocBlocks {
    static func parse(_ md: String) -> [DocBlock] {
        var out: [DocBlock] = []
        var para: [String] = [], list: [String] = [], ordered = false, quote: [String] = [], table: [[String]] = []
        var code: [String]? = nil
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
            if !list.isEmpty { out.append(ordered ? .numbered(list) : .bullets(list)); list = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: " "))); quote = [] }
            if !table.isEmpty {
                let rows = table.filter { !$0.allSatisfy { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-: ")).isEmpty } }
                if !rows.isEmpty { out.append(.table(rows)) }
                table = []
            }
        }
        for raw in md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if t.hasPrefix("```") { out.append(.code(code!.joined(separator: "\n"))); code = nil } else { code!.append(raw) }
                continue
            }
            if t.hasPrefix("```") { flush(); code = []; continue }
            if t.isEmpty { flush(); continue }
            if t.hasPrefix("|") {
                if !para.isEmpty || !list.isEmpty || !quote.isEmpty { flush() }
                table.append(t.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                continue
            }
            if !table.isEmpty { flush() }
            if t == "---" || t == "***" || t == "___" { flush(); out.append(.rule); continue }
            let hashes = t.prefix { $0 == "#" }.count
            if hashes > 0, hashes <= 6, t.dropFirst(hashes).hasPrefix(" ") {
                flush(); out.append(.heading(hashes, t.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces))); continue
            }
            if t.hasPrefix("!["), let close = t.firstIndex(of: "]"), t[close...].hasPrefix("]("), t.hasSuffix(")") {
                flush()
                out.append(.image(String(t[t.index(t.startIndex, offsetBy: 2)..<close]), String(t[t.index(close, offsetBy: 2)..<t.index(before: t.endIndex)])))
                continue
            }
            if t.hasPrefix(">") { if !para.isEmpty || !list.isEmpty { flush() }; quote.append(t.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces)); continue }
            let bullet = t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ")
            let number = t.range(of: #"^\d+[.)] "#, options: .regularExpression)
            if bullet || number != nil {
                if !para.isEmpty || !quote.isEmpty || (!list.isEmpty && ordered != (number != nil)) { flush() }
                ordered = number != nil
                list.append(bullet ? String(t.dropFirst(2)) : String(t[number!.upperBound...]))
                continue
            }
            // A line under a list item continues it.
            if !list.isEmpty, raw.hasPrefix("  ") { list[list.count - 1] += " " + t; continue }
            if !list.isEmpty || !quote.isEmpty { flush() }
            para.append(t)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }

    /// The document as a printable page (also used for the PDF export).
    static func html(_ blocks: [DocBlock], title: String, theme: DocTheme) -> String {
        func inline(_ s: String) -> String { MiniMarkdown.inline(s) }
        func task(_ s: String) -> String {
            if s.hasPrefix("[ ] ") { return "&#9744; " + inline(String(s.dropFirst(4))) }
            if s.lowercased().hasPrefix("[x] ") { return "&#9745; " + inline(String(s.dropFirst(4))) }
            return inline(s)
        }
        let body = blocks.map { b -> String in
            switch b {
            case .heading(let l, let t): return "<h\(l)>\(inline(t))</h\(l)>"
            case .paragraph(let t): return "<p>\(inline(t))</p>"
            case .bullets(let items): return "<ul>" + items.map { "<li>\(task($0))</li>" }.joined() + "</ul>"
            case .numbered(let items): return "<ol>" + items.map { "<li>\(task($0))</li>" }.joined() + "</ol>"
            case .quote(let t): return "<blockquote>\(inline(t))</blockquote>"
            case .code(let c): return "<pre><code>\(DocumentWriter.esc(c))</code></pre>"
            case .rule: return "<hr>"
            case .image(let alt, let src): return "<figure><img src=\"\(DocumentWriter.esc(src))\" alt=\"\(DocumentWriter.esc(alt))\"><figcaption>\(inline(alt))</figcaption></figure>"
            case .table(let rows):
                return "<table>" + rows.enumerated().map { i, r in
                    "<tr>" + r.map { i == 0 ? "<th>\(inline($0))</th>" : "<td>\(inline($0))</td>" }.joined() + "</tr>"
                }.joined() + "</table>"
            }
        }.joined(separator: "\n")
        let css = "body{font-family:'\(theme.font)',Helvetica,Arial,sans-serif;font-size:11.5pt;line-height:1.6;max-width:720px;margin:48px auto;padding:0 40px;color:\(theme.text)}"
            + "h1{font-size:26pt;line-height:1.2;margin:0 0 10pt;padding-bottom:8pt;border-bottom:3px solid \(theme.accent)}"
            + "h2{font-size:16pt;margin:22pt 0 6pt}h3{font-size:12.5pt;margin:16pt 0 4pt;color:\(theme.muted)}h4,h5,h6{font-size:11.5pt;margin:12pt 0 2pt}"
            + "p{margin:0 0 9pt}ul,ol{margin:0 0 9pt;padding-left:22pt}li{margin:2pt 0}"
            + "blockquote{margin:10pt 0;padding:4pt 14pt;border-left:3px solid \(theme.accent);color:\(theme.muted)}"
            + "pre{background:#F4F1EA;border-radius:6px;padding:10pt 12pt;overflow:auto}code{font-family:Menlo,monospace;font-size:9.5pt}"
            + "table{border-collapse:collapse;margin:8pt 0 12pt;width:100%}th,td{padding:5pt 9pt;border:1px solid #E3DEEA;text-align:left;vertical-align:top}th{background:\(theme.accent)}"
            + "hr{border:none;border-top:1px solid #E3DEEA;margin:18pt 0}figure{margin:12pt 0}img{max-width:100%}figcaption{font-size:9.5pt;color:\(theme.muted)}"
            + "@media print{body{margin:0 auto}}"
        return "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>\(DocumentWriter.esc(title))</title><style>\(css)</style></head><body>\n"
            + body + "\n</body></html>"
    }
}

// MARK: Whiteboards

/// A whiteboard: boxes, sticky notes and other shapes at positions, joined by arrows.
struct Board: Equatable {
    struct Node: Equatable, Identifiable {
        var id: String
        var text: String
        var shape: String = "box"
        var color: String?
        var x: Double?
        var y: Double?
        var w: Double?
        var h: Double?

        var frame: CGRect { CGRect(x: x ?? 0, y: y ?? 0, width: w ?? Board.size(shape).width, height: h ?? Board.size(shape).height) }
    }
    struct Edge: Equatable {
        var from: String
        var to: String
        var label: String?
        var dashed = false
    }

    var nodes: [Node] = []
    var edges: [Edge] = []

    static let shapes = ["box", "pill", "circle", "diamond", "note", "text", "frame"]

    /// Pastel fills that fit the app; the ink on them is always the dark one.
    static let colors: [String: String] = [
        "lilac": "#D6C8F4", "butter": "#F7E7AE", "aqua": "#B9E4E8", "rose": "#F4C6CF", "mint": "#C9EBD3",
        "peach": "#F8D5BC", "gray": "#E7E4EC", "white": "#FFFFFF",
    ]

    static func defaultColor(_ shape: String) -> String? {
        switch shape {
        case "box": return "lilac"
        case "pill": return "aqua"
        case "circle": return "rose"
        case "diamond": return "butter"
        case "note": return "butter"
        default: return nil
        }
    }

    /// The fill as hex (nil: none).
    func fill(_ n: Node) -> String? {
        guard let c = n.color ?? Board.defaultColor(n.shape) else { return nil }
        if c.hasPrefix("#") { return c }
        return Board.colors[c.lowercased()] ?? Board.colors["lilac"]
    }

    static func size(_ shape: String) -> CGSize {
        switch shape {
        case "circle": return CGSize(width: 120, height: 120)
        case "diamond": return CGSize(width: 150, height: 110)
        case "note": return CGSize(width: 170, height: 140)
        case "pill": return CGSize(width: 170, height: 56)
        case "text": return CGSize(width: 220, height: 44)
        case "frame": return CGSize(width: 420, height: 300)
        default: return CGSize(width: 170, height: 72)
        }
    }

    // Parsing is lenient: models write "label" for text, "source"/"target" for from/to, numbers as strings, and
    // sometimes keep sticky notes in their own list.
    static func parse(_ text: String) throws -> Board {
        let t = ArtifactKinds.stripFence(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = t.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw ArtifactKinds.err("The whiteboard isn't valid JSON. Send {\"nodes\":[…],\"edges\":[…]}.")
        }
        var b = Board()
        let obj: [String: Any] = (any as? [String: Any]) ?? ["nodes": any as? [Any] ?? []]
        func str(_ d: [String: Any], _ keys: [String]) -> String? {
            for k in keys { if let s = d[k] as? String { return s }; if let n = d[k] as? NSNumber { return n.stringValue } }
            return nil
        }
        func num(_ d: [String: Any], _ keys: [String]) -> Double? {
            for k in keys {
                // Positions and sizes a board can have: 1e300 or "nan" from the model would crash the drawing.
                if let v = (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? String).flatMap(Double.init), v.isFinite { return min(max(v, -1_000_000), 1_000_000) }
            }
            return nil
        }
        var used = Set<String>()
        func addNodes(_ list: [Any], shape fallback: String) {
            for case let d as [String: Any] in list {
                var id = str(d, ["id", "key", "name"]) ?? ""
                if id.isEmpty || used.contains(id) { id = "n\(b.nodes.count + 1)"; while used.contains(id) { id += "x" } }
                used.insert(id)
                var shape = (str(d, ["shape", "type", "kind"]) ?? fallback).lowercased()
                if ["sticky", "stickynote", "sticky-note", "postit"].contains(shape) { shape = "note" }
                if ["rect", "rectangle", "node", "process", "square"].contains(shape) { shape = "box" }
                if ["ellipse", "oval"].contains(shape) { shape = "circle" }
                if ["decision", "rhombus"].contains(shape) { shape = "diamond" }
                if ["label", "title"].contains(shape) { shape = "text" }
                if ["group", "area", "zone"].contains(shape) { shape = "frame" }
                if !shapes.contains(shape) { shape = "box" }
                b.nodes.append(Node(id: id, text: str(d, ["text", "label", "title", "content"]) ?? "", shape: shape,
                                    color: str(d, ["color", "fill"])?.lowercased(),
                                    x: num(d, ["x", "left"]), y: num(d, ["y", "top"]), w: num(d, ["w", "width"]), h: num(d, ["h", "height"])))
            }
        }
        addNodes(obj["nodes"] as? [Any] ?? obj["items"] as? [Any] ?? obj["shapes"] as? [Any] ?? [], shape: "box")
        addNodes(obj["stickies"] as? [Any] ?? obj["notes"] as? [Any] ?? [], shape: "note")
        for case let d as [String: Any] in obj["edges"] as? [Any] ?? obj["arrows"] as? [Any] ?? obj["links"] as? [Any] ?? obj["connections"] as? [Any] ?? [] {
            guard let f = str(d, ["from", "source", "start"]), let to = str(d, ["to", "target", "end"]) else { continue }
            let style = str(d, ["style"])?.lowercased()
            b.edges.append(Edge(from: f, to: to, label: str(d, ["label", "text"]).flatMap { $0.isEmpty ? nil : $0 },
                                dashed: (d["dashed"] as? Bool) == true || style == "dashed" || style == "dotted"))
        }
        guard !b.nodes.isEmpty else { throw ArtifactKinds.err("The whiteboard has no nodes. Send {\"nodes\":[{\"id\":\"a\",\"text\":\"…\"}],\"edges\":[]}.") }
        return b
    }

    /// Removes arrows whose ends aren't nodes; returns them as "from→to".
    mutating func dropDanglingEdges() -> [String] {
        let ids = Set(nodes.map(\.id))
        let bad = edges.filter { !ids.contains($0.from) || !ids.contains($0.to) }
        edges.removeAll { !ids.contains($0.from) || !ids.contains($0.to) }
        return bad.map { "\($0.from)→\($0.to)" }
    }

    /// Gives every node without a position one: columns by how far along the arrows it is, left to right; notes
    /// and unconnected items in a column after them. Long text gets a taller box.
    mutating func layout() {
        for i in nodes.indices where nodes[i].h == nil && !["circle", "frame", "text"].contains(nodes[i].shape) {
            let size = Board.size(nodes[i].shape)
            let w = nodes[i].w ?? size.width
            let perLine = max(8, Int((w - 24) / 7.4))
            let lines = nodes[i].text.components(separatedBy: "\n").reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / Double(perLine)))) }
            let need = Double(lines) * 18 + 28
            if need > size.height { nodes[i].h = need.rounded() }
        }
        let missing = nodes.indices.filter { nodes[$0].x == nil || nodes[$0].y == nil }
        guard !missing.isEmpty else { return }
        let ids = Set(nodes.map(\.id))
        var rank: [String: Int] = [:]
        let connected = Set(edges.flatMap { [$0.from, $0.to] }).intersection(ids)
        // Longest path from the sources, with a cap so cycles end.
        for n in nodes where connected.contains(n.id) && !edges.contains(where: { $0.to == n.id && $0.from != n.id }) { rank[n.id] = 0 }
        if rank.isEmpty, let first = nodes.first(where: { connected.contains($0.id) }) { rank[first.id] = 0 }
        for _ in 0..<nodes.count {
            var changed = false
            for e in edges where e.from != e.to {
                if let r = rank[e.from], (rank[e.to] ?? -1) < r + 1, r + 1 < nodes.count { rank[e.to] = r + 1; changed = true }
            }
            if !changed { break }
        }
        let placed = nodes.filter { $0.x != nil && $0.y != nil }
        let originX = (placed.map { $0.frame.maxX }.max() ?? 0) > 0 ? (placed.map { $0.frame.maxX }.max()! + 80) : 60
        var rowsUsed: [Int: Double] = [:]
        let colWidth = 270.0
        let flow = missing.filter { connected.contains(nodes[$0].id) }
        for i in flow {
            let col = rank[nodes[i].id] ?? 0
            let f = nodes[i].frame
            let y = rowsUsed[col] ?? 60
            nodes[i].x = (originX + Double(col) * colWidth + (colWidth - 80 - f.width) / 2).rounded()
            nodes[i].y = y.rounded()
            rowsUsed[col] = y + f.height + 40
        }
        // Center each column vertically against the tallest one.
        let tallest = rowsUsed.values.max() ?? 0
        for i in flow {
            let col = rank[nodes[i].id] ?? 0
            nodes[i].y = (nodes[i].y! + ((tallest - (rowsUsed[col] ?? tallest)) / 2)).rounded()
        }
        // Notes and unconnected items in rows under the flow (four to a row).
        let loose = missing.filter { !connected.contains(nodes[$0].id) }
        let top = flow.isEmpty ? 60 : (nodes.filter { $0.y != nil && $0.x != nil }.map { $0.frame.maxY }.max() ?? 0) + 70
        var x = originX, y = top, rowHeight = 0.0
        for (k, i) in loose.enumerated() {
            if k > 0 && k % 4 == 0 { x = originX; y += rowHeight + 40; rowHeight = 0 }
            let f = nodes[i].frame
            nodes[i].x = x.rounded()
            nodes[i].y = y.rounded()
            x += f.width + 40
            rowHeight = max(rowHeight, f.height)
        }
    }

    var bounds: CGRect {
        nodes.map(\.frame).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -40, dy: -40)
    }

    /// Compact JSON, one item per line, so the model can read and resend it cheaply.
    func encoded() -> String {
        func q(_ s: String) -> String {
            (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed])).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        func n(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }
        let ns = nodes.map { v -> String in
            var parts = ["\"id\":\(q(v.id))", "\"text\":\(q(v.text))", "\"shape\":\(q(v.shape))"]
            if let c = v.color { parts.append("\"color\":\(q(c))") }
            if let x = v.x { parts.append("\"x\":\(n(x))") }
            if let y = v.y { parts.append("\"y\":\(n(y))") }
            if let w = v.w { parts.append("\"w\":\(n(w))") }
            if let h = v.h { parts.append("\"h\":\(n(h))") }
            return "  {" + parts.joined(separator: ",") + "}"
        }
        let es = edges.map { e -> String in
            var parts = ["\"from\":\(q(e.from))", "\"to\":\(q(e.to))"]
            if let l = e.label { parts.append("\"label\":\(q(l))") }
            if e.dashed { parts.append("\"dashed\":true") }
            return "  {" + parts.joined(separator: ",") + "}"
        }
        return "{\"nodes\":[\n" + ns.joined(separator: ",\n") + "\n],\"edges\":[\n" + es.joined(separator: ",\n") + (es.isEmpty ? "" : "\n") + "]}\n"
    }

    /// Where an arrow from a's center towards b leaves a's outline.
    static func clip(_ r: CGRect, toward p: CGPoint, shape: String) -> CGPoint {
        let c = CGPoint(x: r.midX, y: r.midY)
        let dx = p.x - c.x, dy = p.y - c.y
        guard dx != 0 || dy != 0 else { return c }
        if shape == "circle" {
            let a = atan2(dy, dx)
            return CGPoint(x: c.x + cos(a) * r.width / 2, y: c.y + sin(a) * r.height / 2)
        }
        if shape == "diamond" {
            let k = 1 / (abs(dx) / (r.width / 2) + abs(dy) / (r.height / 2))
            return CGPoint(x: c.x + dx * k, y: c.y + dy * k)
        }
        let k = min(abs(dx) > 0 ? (r.width / 2) / abs(dx) : .infinity, abs(dy) > 0 ? (r.height / 2) / abs(dy) : .infinity)
        return CGPoint(x: c.x + dx * k, y: c.y + dy * k)
    }

    /// The arrow's ends (nil when an end is missing).
    func line(_ e: Edge) -> (CGPoint, CGPoint)? {
        guard let a = nodes.first(where: { $0.id == e.from }), let b = nodes.first(where: { $0.id == e.to }), a.id != b.id else { return nil }
        let fa = a.frame, fb = b.frame
        let start = Board.clip(fa, toward: CGPoint(x: fb.midX, y: fb.midY), shape: a.shape)
        let end = Board.clip(fb, toward: CGPoint(x: fa.midX, y: fa.midY), shape: b.shape)
        return (start, end)
    }

    /// The board as a standalone SVG (the PNG export draws the same view natively).
    func svg() -> String {
        let r = bounds
        func e(_ s: String) -> String { DocumentWriter.esc(s) }
        func f(_ d: Double) -> String { String(format: "%.1f", d) }
        var out = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(f(r.minX)) \(f(r.minY)) \(f(r.width)) \(f(r.height))\" width=\"\(Int(r.width))\" height=\"\(Int(r.height))\" font-family=\"Helvetica Neue, Helvetica, Arial, sans-serif\">"
        out += "<defs><marker id=\"arrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"8\" markerHeight=\"8\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\" fill=\"#736C86\"/></marker></defs>"
        out += "<rect x=\"\(f(r.minX))\" y=\"\(f(r.minY))\" width=\"\(f(r.width))\" height=\"\(f(r.height))\" fill=\"#FBFAF7\"/>"
        for n in nodes where n.shape == "frame" {
            let fr = n.frame
            out += "<rect x=\"\(f(fr.minX))\" y=\"\(f(fr.minY))\" width=\"\(f(fr.width))\" height=\"\(f(fr.height))\" rx=\"16\" fill=\"\(fill(n).map { $0 + "55" } ?? "none")\" stroke=\"#A59FB5\" stroke-dasharray=\"6 5\"/>"
            out += "<text x=\"\(f(fr.minX + 16))\" y=\"\(f(fr.minY + 26))\" font-size=\"14\" font-weight=\"600\" fill=\"#736C86\">\(e(n.text))</text>"
        }
        for edge in edges {
            guard let (a, b) = line(edge) else { continue }
            out += "<line x1=\"\(f(a.x))\" y1=\"\(f(a.y))\" x2=\"\(f(b.x))\" y2=\"\(f(b.y))\" stroke=\"#736C86\" stroke-width=\"1.6\" marker-end=\"url(#arrow)\"\(edge.dashed ? " stroke-dasharray=\"6 5\"" : "")/>"
            if let l = edge.label {
                let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), w = Double(l.count) * 6.4 + 12
                out += "<rect x=\"\(f(m.x - w / 2))\" y=\"\(f(m.y - 10))\" width=\"\(f(w))\" height=\"20\" rx=\"10\" fill=\"#FBFAF7\"/>"
                out += "<text x=\"\(f(m.x))\" y=\"\(f(m.y + 4))\" font-size=\"11.5\" text-anchor=\"middle\" fill=\"#736C86\">\(e(l))</text>"
            }
        }
        for n in nodes where n.shape != "frame" {
            let fr = n.frame, fillColor = fill(n) ?? "none"
            switch n.shape {
            case "circle": out += "<ellipse cx=\"\(f(fr.midX))\" cy=\"\(f(fr.midY))\" rx=\"\(f(fr.width / 2))\" ry=\"\(f(fr.height / 2))\" fill=\"\(fillColor)\" stroke=\"#3A2F5E\" stroke-opacity=\".18\"/>"
            case "diamond": out += "<polygon points=\"\(f(fr.midX)),\(f(fr.minY)) \(f(fr.maxX)),\(f(fr.midY)) \(f(fr.midX)),\(f(fr.maxY)) \(f(fr.minX)),\(f(fr.midY))\" fill=\"\(fillColor)\" stroke=\"#3A2F5E\" stroke-opacity=\".18\"/>"
            case "text": break
            case "note": out += "<rect x=\"\(f(fr.minX))\" y=\"\(f(fr.minY))\" width=\"\(f(fr.width))\" height=\"\(f(fr.height))\" rx=\"3\" fill=\"\(fillColor)\"/>"
            default:
                out += "<rect x=\"\(f(fr.minX))\" y=\"\(f(fr.minY))\" width=\"\(f(fr.width))\" height=\"\(f(fr.height))\" rx=\"\(n.shape == "pill" ? f(fr.height / 2) : "12")\" fill=\"\(fillColor)\" stroke=\"#3A2F5E\" stroke-opacity=\".18\"/>"
            }
            // Text wrapped by an estimate of the width (SVG has no wrapping).
            let size = n.shape == "text" ? 18.0 : 13.5
            let perLine = max(4, Int((fr.width - (n.shape == "diamond" ? 50 : 22)) / (size * 0.55)))
            var lines: [String] = []
            for para in n.text.components(separatedBy: "\n") {
                var cur = ""
                for word in para.split(separator: " ") {
                    if cur.isEmpty { cur = String(word) } else if cur.count + 1 + word.count <= perLine { cur += " " + word } else { lines.append(cur); cur = String(word) }
                }
                lines.append(cur)
            }
            let lh = size * 1.3
            let top = n.shape == "note" ? fr.minY + 18 + size : fr.midY - Double(lines.count - 1) * lh / 2 + size * 0.35
            let anchor = n.shape == "note" ? "start" : "middle"
            let x = n.shape == "note" ? fr.minX + 14 : fr.midX
            for (i, l) in lines.enumerated() {
                out += "<text x=\"\(f(x))\" y=\"\(f(top + Double(i) * lh))\" font-size=\"\(f(size))\" text-anchor=\"\(anchor)\" fill=\"#3A2F5E\"\(n.shape == "text" ? " font-weight=\"600\"" : "")>\(e(l))</text>"
            }
        }
        return out + "</svg>"
    }
}

// MARK: Spreadsheets

/// The sheet source: CSV, with "## Sheet: Name" lines between sheets.
struct SheetBook: Equatable {
    struct Sheet: Equatable {
        var name: String
        var rows: [[String]]
        var charts: [SheetChart] = []
        var columns: Int { rows.map(\.count).max() ?? 0 }
    }
    var sheets: [Sheet]

    init(_ text: String) {
        var parts: [(String, [String], [SheetChart])] = []
        var name = "Sheet1", buf: [String] = [], charts: [SheetChart] = []
        func flush() {
            if buf.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { parts.append((name, buf, charts)) }
            buf = []; charts = []
        }
        for line in ArtifactKinds.stripFence(text).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if SheetChart.isChartLine(t) {
                if let c = SheetChart(line: t) { charts.append(c) }
                continue
            }
            if t.lowercased().hasPrefix("## sheet:") || (t.hasPrefix("## ") && parts.isEmpty && buf.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                flush()
                name = String(t.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if name.lowercased().hasPrefix("sheet:") { name = String(name.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            buf.append(line)
        }
        flush()
        var used = Set<String>()
        sheets = parts.enumerated().map { i, p in
            var n = String(p.0.replacingOccurrences(of: "[\\[\\]:*?/\\\\]", with: " ", options: .regularExpression).prefix(31))
            if n.isEmpty || !used.insert(n.lowercased()).inserted { n = "Sheet\(i + 1)"; used.insert(n.lowercased()) }
            return Sheet(name: n, rows: SheetBook.parseCSV(p.1.joined(separator: "\n")).filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) },
                         charts: p.2)
        }
        if sheets.isEmpty { sheets = [Sheet(name: "Sheet1", rows: [])] }
    }

    /// CSV where an unquoted formula keeps its commas: `=ROUND(A1/B1,2)` is one cell (models rarely quote formulas).
    static func parseCSV(_ text: String) -> [[String]] {
        var chars = Array(text)
        if text.contains("\t") && !text.contains(",") { chars = chars.map { $0 == "\t" ? "," : $0 } }
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, formula = false, depth = 0, inString = false, fieldStart = true
        var i = 0
        func endField() { row.append(field); field = ""; formula = false; depth = 0; inString = false; fieldStart = true }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false } } else { field.append(c) }
            } else if fieldStart && c == "\"" {
                quoted = true; fieldStart = false
            } else if c == "\n" {
                endField(); rows.append(row); row = []
            } else if formula {
                if c == "\"" { inString.toggle() }
                if !inString { if c == "(" { depth += 1 } else if c == ")" { depth = max(0, depth - 1) } }
                if c == ",", depth == 0, !inString { endField() } else { field.append(c) }
            } else if c == "," {
                endField()
            } else {
                if fieldStart && c == "=" { formula = true }
                if c != " " { fieldStart = false }
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    static func isFormula(_ s: String) -> Bool { let t = s.trimmingCharacters(in: .whitespaces); return t.hasPrefix("=") && t.count > 1 }

    static func csvField(_ s: String) -> String {
        s.contains(",") || s.contains("\"") || s.contains("\n") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    static func csv(_ rows: [[String]]) -> String {
        rows.map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\n")
    }

    /// Back to the source text (trailing empty cells trimmed).
    func serialized() -> String {
        let trimmed = sheets.map { s -> Sheet in
            var rows = s.rows.map { row -> [String] in
                var r = row
                while let last = r.last, last.isEmpty, r.count > 1 { r.removeLast() }
                return r
            }
            while let last = rows.last, last.allSatisfy(\.isEmpty) { rows.removeLast() }
            return Sheet(name: s.name, rows: rows, charts: s.charts)
        }
        func body(_ s: Sheet) -> String { SheetBook.csv(s.rows) + s.charts.map { "\n" + $0.line }.joined() }
        if trimmed.count == 1 && trimmed[0].name == "Sheet1" { return body(trimmed[0]) + "\n" }
        return trimmed.map { "## Sheet: \($0.name)\n" + body($0) }.joined(separator: "\n\n") + "\n"
    }

    /// One sheet's computed values as CSV (for the CSV export).
    static func valuesCSV(_ s: Sheet) -> String {
        let ev = SheetFormula.Evaluator(s.rows)
        return csv(s.rows.enumerated().map { r, row in
            row.indices.map { c in
                guard isFormula(row[c]) else { return row[c] }
                switch ev.value(CellRef(row: r, col: c)) {
                case .number(let d): return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(format: "%.12g", d)
                case let v: return v.display
                }
            }
        }) + "\n"
    }

    /// The source without its chart lines (for exporters that only read CSV).
    static func withoutCharts(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { !SheetChart.isChartLine($0.trimmingCharacters(in: .whitespaces)) }.joined(separator: "\n")
    }

    /// Sets one cell, growing the sheet as needed.
    mutating func set(_ ref: CellRef, _ value: String, sheet i: Int) {
        guard sheets.indices.contains(i) else { return }
        var rows = sheets[i].rows
        while rows.count <= ref.row { rows.append([]) }
        while rows[ref.row].count <= ref.col { rows[ref.row].append("") }
        rows[ref.row][ref.col] = value
        sheets[i].rows = rows
    }

    func raw(_ ref: CellRef, sheet i: Int) -> String {
        guard sheets.indices.contains(i) else { return "" }
        let rows = sheets[i].rows
        return ref.row < rows.count && ref.col < rows[ref.row].count ? rows[ref.row][ref.col] : ""
    }

    /// Cells whose text differs from an earlier version's, sheet by sheet name.
    func changedCells(since old: SheetBook, sheet i: Int) -> Set<CellRef> {
        guard sheets.indices.contains(i) else { return [] }
        let s = sheets[i]
        guard let j = old.sheets.firstIndex(where: { $0.name == s.name }) ?? (old.sheets.count == 1 && sheets.count == 1 ? 0 : nil) else {
            return []
        }
        var out = Set<CellRef>()
        let rows = max(s.rows.count, old.sheets[j].rows.count), cols = max(s.columns, old.sheets[j].columns)
        for r in 0..<rows { for c in 0..<cols {
            let ref = CellRef(row: r, col: c)
            if raw(ref, sheet: i).trimmingCharacters(in: .whitespaces) != old.raw(ref, sheet: j).trimmingCharacters(in: .whitespaces) { out.insert(ref) }
        } }
        return out
    }
}

/// A chart drawn from a range of a sheet, kept in the source as "## Chart: bar A1:C6 Revenue by drink".
struct SheetChart: Equatable {
    enum Kind: String, CaseIterable { case bar, line }
    var kind: Kind
    var from: CellRef
    var to: CellRef
    var title: String

    struct Series: Equatable { var name: String; var values: [Double] }

    init(kind: Kind, from: CellRef, to: CellRef, title: String) {
        self.kind = kind
        self.from = CellRef(row: min(from.row, to.row), col: min(from.col, to.col))
        self.to = CellRef(row: max(from.row, to.row), col: max(from.col, to.col))
        self.title = title
    }

    static func isChartLine(_ t: String) -> Bool { t.lowercased().hasPrefix("## chart:") }

    init?(line: String) {
        let words = line.trimmingCharacters(in: .whitespaces).dropFirst(9).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var kind = Kind.bar, rest = words[...]
        if let k = rest.first.flatMap({ Kind(rawValue: $0.lowercased()) }) { kind = k; rest = rest.dropFirst() }
        guard let range = rest.first else { return nil }
        let ends = range.split(separator: ":").map(String.init)
        guard ends.count == 2, let a = CellRef(ends[0]), let b = CellRef(ends[1]) else { return nil }
        self.init(kind: kind, from: a, to: b, title: rest.dropFirst().joined(separator: " "))
    }

    var rangeName: String { from.name + ":" + to.name }
    var line: String { "## Chart: \(kind.rawValue) \(rangeName)" + (title.isEmpty ? "" : " " + title) }

    /// Labels down the first column and one series per other column (named by the header row) when the range has
    /// text there; otherwise every column is a series, labelled by row number.
    func data(_ rows: [[String]]) -> (labels: [String], series: [Series]) {
        // A range past the sheet ("A1:ZZ999999") is cut to what's there.
        let to = CellRef(row: max(from.row, min(self.to.row, rows.count - 1)), col: max(from.col, min(self.to.col, (rows.map(\.count).max() ?? 1) - 1)))
        let ev = SheetFormula.Evaluator(rows)
        func raw(_ r: Int, _ c: Int) -> String { r < rows.count && c < rows[r].count ? rows[r][c] : "" }
        func value(_ r: Int, _ c: Int) -> Double? { if case .number(let d) = ev.value(CellRef(row: r, col: c)) { return d }; return nil }
        func isText(_ r: Int, _ c: Int) -> Bool { let t = raw(r, c).trimmingCharacters(in: .whitespaces); return !t.isEmpty && value(r, c) == nil }
        let header = from.row < to.row && (from.col...to.col).contains { isText(from.row, $0) }
        let first = header ? from.row + 1 : from.row
        let labelled = from.col < to.col && (first...to.row).contains { isText($0, from.col) }
        let cols = labelled ? Array((from.col + 1)...to.col) : Array(from.col...to.col)
        let labels = (first...to.row).map { labelled ? ev.value(CellRef(row: $0, col: from.col)).display : "\($0 + 1)" }
        let series = cols.map { c in
            Series(name: header ? ev.value(CellRef(row: from.row, col: c)).display : CellRef.columnName(c), values: (first...to.row).map { value($0, c) ?? 0 })
        }
        return (labels, series)
    }

    static let palette = ["#8B6FD6", "#3FA7B3", "#E0A43A", "#D9667E", "#5BAA74"]

    /// The chart as a small SVG (the HTML rendering).
    func svg(_ rows: [[String]]) -> String {
        let (labels, series) = data(rows)
        let w = 560.0, h = 300.0, left = 48.0, right = 16.0, top = title.isEmpty ? 16.0 : 40.0, bottom = 44.0
        let maxV = max(series.flatMap(\.values).max() ?? 1, 0.0001), minV = min(0, series.flatMap(\.values).min() ?? 0)
        func y(_ v: Double) -> Double { top + (h - top - bottom) * (1 - (v - minV) / (maxV - minV)) }
        func f(_ d: Double) -> String { String(format: "%.1f", d) }
        var out = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(w)) \(Int(h))\" width=\"\(Int(w))\" height=\"\(Int(h))\" font-family=\"-apple-system, Helvetica, Arial, sans-serif\" font-size=\"11\">"
        out += "<rect width=\"\(Int(w))\" height=\"\(Int(h))\" rx=\"10\" fill=\"#FFFFFF\" stroke=\"#E3DEEA\"/>"
        if !title.isEmpty { out += "<text x=\"16\" y=\"26\" font-size=\"13\" font-weight=\"600\" fill=\"#3A2F5E\">\(DocumentWriter.esc(title))</text>" }
        for k in 0...4 {
            let v = minV + (maxV - minV) * Double(k) / 4
            out += "<line x1=\"\(f(left))\" x2=\"\(f(w - right))\" y1=\"\(f(y(v)))\" y2=\"\(f(y(v)))\" stroke=\"#EEEAF3\"/>"
            out += "<text x=\"\(f(left - 6))\" y=\"\(f(y(v) + 4))\" text-anchor=\"end\" fill=\"#736C86\">\(DocumentWriter.esc(SheetFormula.format(v)))</text>"
        }
        let n = max(1, labels.count), slot = (w - left - right) / Double(n)
        for (i, l) in labels.enumerated() {
            out += "<text x=\"\(f(left + slot * (Double(i) + 0.5)))\" y=\"\(f(h - bottom + 16))\" text-anchor=\"middle\" fill=\"#736C86\">\(DocumentWriter.esc(String(l.prefix(12))))</text>"
        }
        for (k, s) in series.enumerated() {
            let color = Self.palette[k % Self.palette.count]
            switch kind {
            case .bar:
                let bw = slot * 0.7 / Double(max(1, series.count))
                for (i, v) in s.values.enumerated() {
                    let x = left + slot * Double(i) + slot * 0.15 + bw * Double(k)
                    out += "<rect x=\"\(f(x))\" y=\"\(f(min(y(v), y(0))))\" width=\"\(f(bw - 2))\" height=\"\(f(abs(y(0) - y(v))))\" rx=\"3\" fill=\"\(color)\"/>"
                }
            case .line:
                let pts = s.values.enumerated().map { "\(f(left + slot * (Double($0.offset) + 0.5))),\(f(y($0.element)))" }.joined(separator: " ")
                out += "<polyline points=\"\(pts)\" fill=\"none\" stroke=\"\(color)\" stroke-width=\"2.2\" stroke-linejoin=\"round\"/>"
            }
        }
        return out + "</svg>"
    }
}


// MARK: Self-test

extension ArtifactKinds {
    static func selfTest(_ check: (Bool, String) -> Void) {
        SheetFormula.selfTest(check)
        // Decks: the skill's format, and the "---"/one-# style models also write.
        let marp = "---\nmarp: true\n---\n# Harbor Coffee\nQ3 review\n\n---\n\n# Revenue grew 12%\n- Oat lattes led\n- **Weekends** doubled\n\n---\n# Next steps\n- Open a second shop\n"
        let slides = DeckSource.slides(DeckSource.normalize(marp))
        check(slides.count == 3 && slides[0].layout == .title && slides[1].layout == .content && slides[1].lines.count == 2 && slides[2].title == "Next steps",
              "artifact deck: front matter, --- slide breaks and one # per slide become title and content slides")
        let skill = "# Plan\nSubtitle\n\n## Section: Results\n\n## Two columns: Before and after\n- old\n---\n- new\n\n## Figure: Chart\n![Revenue](chart.png)\n"
        let s2 = DeckSource.slides(DeckSource.normalize(skill))
        check(s2.map(\.layout) == [.title, .section, .twoColumns, .figure] && s2[2].right == ["• new"] && s2[3].image == "chart.png",
              "artifact deck: section, two-column (--- inside a slide) and figure layouts are kept")
        let lay = DeckLayout.layout(s2[2], number: 3, theme: .nebula)
        check(lay.texts.count == 4 && lay.texts.contains { $0.lines == ["3"] && $0.right }, "artifact deck: layout has title, both columns and the slide number")
        // Documents.
        let blocks = DocBlocks.parse("# Title\nIntro line one\nline two\n\n## Steps\n1. First\n2. Second\n- a\n\n> Quote\n\n```\ncode()\n```\n| A | B |\n|---|---|\n| 1 | 2 |\n---\n")
        check(blocks == [.heading(1, "Title"), .paragraph("Intro line one line two"), .heading(2, "Steps"), .numbered(["First", "Second"]), .bullets(["a"]),
                         .quote("Quote"), .code("code()"), .table([["A", "B"], ["1", "2"]]), .rule], "artifact doc: headings, paragraphs, lists, quotes, code, tables and rules")
        // Whiteboards: lenient parsing, layout, round trip.
        do {
            var b = try Board.parse("```json\n{\"nodes\":[{\"id\":\"a\",\"label\":\"Web\"},{\"id\":\"b\",\"text\":\"API\",\"shape\":\"rectangle\"},{\"id\":\"c\",\"text\":\"DB\",\"shape\":\"circle\",\"x\":\"900\",\"y\":40}],"
                                    + "\"stickies\":[{\"text\":\"Cache later?\"}],\"edges\":[{\"source\":\"a\",\"target\":\"b\",\"label\":\"calls\"},{\"from\":\"b\",\"to\":\"c\"},{\"from\":\"b\",\"to\":\"zz\"}]}\n```")
            let dropped = b.dropDanglingEdges()
            b.layout()
            check(b.nodes.count == 4 && b.nodes[1].shape == "box" && b.nodes[3].shape == "note" && b.nodes[3].id == "n4" && dropped == ["b→zz"],
                  "artifact whiteboard: label/source/target, shape names, stickies and dangling arrows")
            check(b.nodes.allSatisfy { $0.x != nil && $0.y != nil } && b.nodes[2].x == 900 && b.nodes[0].x! < b.nodes[1].x!,
                  "artifact whiteboard: missing positions are laid out left to right along the arrows; given ones are kept")
            let again = try Board.parse(b.encoded())
            check(again == b, "artifact whiteboard: the saved JSON reads back the same")
            check(b.svg().contains("marker-end") && b.svg().contains(">calls</text>"), "artifact whiteboard: SVG has arrows and labels")
        } catch { check(false, "artifact whiteboard: parse (\(error.localizedDescription))") }
        check((try? Board.parse("not json")) == nil, "artifact whiteboard: invalid JSON is refused with a message")
        // Sheets: round trip and the report lists formula errors for the model.
        let book = SheetBook("Item,Price\nBeans,\"1,200\"\nTotal,=SUM(B2:B2)\n\n## Sheet: Notes\nA,B\n1,=A2/0\n")
        check(book.sheets.count == 2 && book.sheets[0].rows[1][1] == "1,200" && SheetBook(book.serialized()) == book, "artifact sheet: sheets and quoted cells round-trip")
        check(SheetBook.valuesCSV(book.sheets[0]).contains("Total,1200"), "artifact sheet: CSV export has computed values")
        let loose = SheetBook("A,B,C\n1.234,2,=ROUND(A2*B2, 1)\nx,\"a, b\",=IF(A2>1,\"big, really\",\"small\")\n")
        check(loose.sheets[0].rows[1] == ["1.234", "2", "=ROUND(A2*B2, 1)"] && loose.sheets[0].rows[2] == ["x", "a, b", "=IF(A2>1,\"big, really\",\"small\")"]
              && SheetFormula.Evaluator(loose.sheets[0].rows).value(CellRef("C3")!) == .text("big, really"),
              "artifact sheet: unquoted formulas keep their commas")
        if let (_, report) = try? ArtifactKinds.normalize(.sheet, book.serialized()) {
            check(report.contains("Notes!B2 #DIV/0!"), "artifact sheet: the tool reports formula errors to fix (\(report))")
        } else { check(false, "artifact sheet: normalize") }
        check(ArtifactKind(argument: "Presentation") == .deck && ArtifactKind(argument: "excel") == .sheet && ArtifactKind(argument: "page") == nil,
              "artifact kinds: the names models use map to the four kinds; page stays HTML")
        // Store: a new version keeps the earlier source; edits in the viewer don't add versions.
        let root = CodePaths.dir(CodePaths.root.appendingPathComponent(".scratch/selftest-artifacts", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: root) }
        if let first = try? save(.doc, id: nil, title: "Brief", summary: "", content: "# Brief\nOne", project: root, locked: true),
           let second = try? save(.doc, id: first.artifact.id, title: "", summary: "", content: "# Brief\nTwo", project: root, locked: true) {
            check(second.artifact.version == 2 && source(second.artifact, kind: .doc, version: 1)?.contains("One") == true
                  && source(second.artifact, kind: .doc)?.contains("Two") == true && ArtifactKind.of(second.artifact) == .doc,
                  "artifact store: versions keep their sources; the kind is read from the folder")
            saveEdit(second.artifact, kind: .doc, content: "# Brief\nThree")
            let reread = ArtifactStore.find(first.artifact.id, project: root)
            check(reread?.version == 2 && reread.flatMap { source($0, kind: .doc) }?.contains("Three") == true, "artifact store: viewer edits save in place")
            let read = try? handleTool(["id": first.artifact.id], root: root, locked: true)
            check(read != nil && read?.id == nil && read?.message.contains("Three") == true, "artifact tool: an id without content returns the current source")
            let page = try? handleTool(["title": "x", "html": "<p>x</p>"], root: root, locked: true)
            check(page == nil, "artifact tool: HTML pages are left to the page path")
            // Editing in the viewer (the doc's autosave): the first save keeps Nova's version, later ones update in place.
            let edit = EditSession(reread ?? second.artifact, kind: .doc)
            edit.save("# Brief\nFour")
            edit.save("# Brief\nFive")
            let after = ArtifactStore.find(first.artifact.id, project: root)
            check(after?.version == 3 && after.flatMap { source($0, kind: .doc, version: 2) }?.contains("Three") == true
                  && after.flatMap { source($0, kind: .doc) }?.contains("Five") == true && after?.madeByUser(3) == true && after?.madeByUser(2) == false,
                  "artifact edit: autosave writes one new version (marked as the user's) and keeps the one before")
            if let after, let back = try? ArtifactStore.restore(after, version: 1) {
                check(back.version == 4 && source(back, kind: .doc)?.contains("One") == true && back.madeByUser(4), "artifact history: restoring saves the old version as the newest")
            } else { check(false, "artifact history: restore") }
            if let p = try? ArtifactStore.save(id: nil, title: "Dash", summary: "", html: "<h1>Sales</h1>", project: root, locked: true) {
                let r = try? handleTool(["id": p.id], root: root, locked: true)
                check(r?.message.contains("<h1>Sales</h1>") == true && r?.id == nil, "artifact tool: a page's id without html returns its HTML")
            }
        } else { check(false, "artifact store: save") }
        // Slides: reorder, duplicate, delete and the slide editor's text, with speaker notes kept off the slide.
        let deck = "# Plan\nSubtitle\nNotes: Welcome everyone\n\n## One\n- a\n\n## Two\n- b\nNotes: Pause here\n\n## Three\n- c\n"
        check(DeckSource.slides(deck).map(\.title) == ["Plan", "One", "Two", "Three"] && DeckSource.slides(deck)[0].lines == ["Subtitle"]
              && DeckSource.notes(deck) == ["Welcome everyone", "", "Pause here", ""], "artifact deck: Notes: lines are speaker notes, not slide text")
        let moved = DeckSource.moveSlide(deck, from: 3, to: 1)
        check(DeckSource.slides(moved).map(\.title) == ["Plan", "Three", "One", "Two"] && DeckSource.notes(moved)[3] == "Pause here",
              "artifact deck: moving a slide reorders it with its notes")
        let dup = DeckSource.deleteSlide(DeckSource.duplicateSlide(deck, at: 2), at: 1)
        check(DeckSource.slides(dup).map(\.title) == ["Plan", "Two", "Two", "Three"], "artifact deck: duplicate and delete a slide")
        var st = DeckSource.slideText(DeckSource.chunks(deck).slides[2])
        check(st == .init(marker: "## ", title: "Two", body: "- b", notes: "Pause here"), "artifact deck: a slide's title, body and notes for the editor")
        st.title = "Second"; st.body = "- b\n- more"
        let edited = DeckSource.replaceSlide(deck, at: 2, with: DeckSource.chunk(st))
        check(DeckSource.slides(edited)[2].title == "Second" && DeckSource.slides(edited)[2].lines == ["• b", "• more"] && DeckSource.notes(edited)[2] == "Pause here",
              "artifact deck: editing a slide's text rewrites only that slide")
        // Sheets: an edited cell recalculates what depends on it; charts are kept in the source.
        var sb = SheetBook("Item,Cost\nA,10\nB,20\nTotal,=SUM(B2:B3)\n## Chart: bar A1:B3 Costs\n")
        check(sb.sheets[0].charts == [SheetChart(kind: .bar, from: CellRef("A1")!, to: CellRef("B3")!, title: "Costs")] && sb.sheets[0].rows.count == 4
              && SheetBook(sb.serialized()) == sb, "artifact sheet: chart lines are read and written back")
        sb.set(CellRef("B2")!, "15", sheet: 0)
        check(SheetFormula.Evaluator(sb.sheets[0].rows).value(CellRef("B4")!) == .number(35), "artifact sheet: editing a cell recalculates the formulas")
        let cd = sb.sheets[0].charts[0].data(sb.sheets[0].rows)
        check(cd.labels == ["A", "B"] && cd.series == [SheetChart.Series(name: "Cost", values: [15, 20])], "artifact sheet: a chart reads labels, series names and values")
        check(sb.changedCells(since: SheetBook("Item,Cost\nA,10\nB,20\nTotal,=SUM(B2:B3)\n"), sheet: 0) == [CellRef("B2")!], "artifact sheet: the cells a version changed")
        check(!SheetBook.withoutCharts(sb.serialized()).contains("Chart"), "artifact sheet: exports get the CSV without chart lines")
    }
}
