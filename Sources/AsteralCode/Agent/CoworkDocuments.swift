import AppKit
import Foundation

// Cowork skills and documents (docs/COWORK_REDESIGN.md, step 5): skills are folders with a SKILL.md the agent loads
// when a task needs it; decks, Word, PDF and Excel files get a theme instead of plain text on white.

// MARK: Skills

struct CoworkSkill: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let description: String
    let body: String
    let folder: URL
    let builtIn: Bool
}

/// `data/code/cowork/skills/<name>/SKILL.md` (front matter with name and description, then the instructions), plus
/// any assets next to it (the deck theme in `pptx/theme.json`). The built-in ones are written when missing; edits
/// you make to them are kept.
enum CoworkSkills {
    static var folder: URL { CodePaths.dir(CoworkStore.folder.appendingPathComponent("skills", isDirectory: true)) }

    static func all() -> [CoworkSkill] {
        installBuiltIns()
        let dirs = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let names = Set(builtIns.map(\.name))
        return dirs.compactMap { d -> CoworkSkill? in
            guard let text = try? String(contentsOf: d.appendingPathComponent("SKILL.md"), encoding: .utf8) else { return nil }
            let (meta, body) = frontMatter(text)
            let name = meta["name"] ?? d.lastPathComponent
            return CoworkSkill(name: name, description: meta["description"] ?? "", body: body, folder: d, builtIn: names.contains(d.lastPathComponent))
        }
        .sorted { ($0.builtIn ? 0 : 1, $0.name) < ($1.builtIn ? 0 : 1, $1.name) }
    }

    static func skill(_ name: String) -> CoworkSkill? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return enabled().first { $0.name.lowercased() == key || $0.folder.lastPathComponent.lowercased() == key }
    }

    /// The list for the system prompt: one line per skill.
    static func promptList() -> String {
        // Design skills write HTML designs; Cowork's documents come from its own skills.
        enabled().filter { !DesignSkills.names.contains($0.name) || $0.name == MotionSkill.name }.map { "- \($0.name): \($0.description)" }.joined(separator: "\n")
    }

    /// A new skill of your own, from a template; returns its SKILL.md.
    static func create(named raw: String) -> URL {
        let base = raw.trimmingCharacters(in: .whitespaces).isEmpty ? "my-skill" : raw.lowercased().replacingOccurrences(of: " ", with: "-").safeFileName
        var name = base, n = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) { name = "\(base)-\(n)"; n += 1 }
        let dir = CodePaths.dir(folder.appendingPathComponent(name, isDirectory: true))
        let file = dir.appendingPathComponent("SKILL.md")
        try? """
        ---
        name: \(name)
        description: One line: what this skill is for, so Nova knows when to load it.
        ---

        # \(name)

        How to do this kind of work: the steps, the format, what to watch out for.
        """.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    static func installBuiltIns() {
        for s in builtIns {
            let dir = folder.appendingPathComponent(s.name, isDirectory: true)
            let file = dir.appendingPathComponent("SKILL.md")
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            CodePaths.dir(dir)
            try? "---\nname: \(s.name)\ndescription: \(s.description)\n---\n\n\(s.body)\n".write(to: file, atomically: true, encoding: .utf8)
            if s.name == "pptx" {
                let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                try? enc.encode(DocTheme.nebula).write(to: dir.appendingPathComponent("theme.json"))
            }
        }
    }

    static func frontMatter(_ text: String) -> ([String: String], String) {
        guard text.hasPrefix("---") else { return ([:], text) }
        let lines = text.components(separatedBy: "\n")
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return ([:], text) }
        var meta: [String: String] = [:]
        for l in lines[1..<end] {
            guard let c = l.firstIndex(of: ":") else { continue }
            meta[l[..<c].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        return (meta, lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static let builtIns: [(name: String, description: String, body: String)] = [
        ("pptx", "PowerPoint decks with a theme and layouts (title, section, content, two columns, figure).", """
        # Decks (pptx)

        Write the deck with write_document (format pptx) in this Markdown:

        ```
        # Deck title
        A subtitle line (optional)

        ## Section: Results            ← a section divider slide

        ## A slide title                ← a content slide
        - A bullet, short and concrete
        - **Bold** works inside a line
        A plain line is a paragraph.

        ## Two columns: Before and after
        - Left column bullets
        ---
        - Right column bullets

        ## Figure: Revenue by quarter
        ![Revenue by quarter](charts/revenue.png)
        - One or two lines that explain the figure
        ```

        - One idea per slide, at most 6 bullets of about 10 words; split a slide that needs more.
        - Slide titles say the point ("Q3 revenue grew 12%"), not the topic ("Revenue").
        - Use real figures from the files and say where they came from on the slide or in a short source line.
        - Figures are images already in the folder (PNG or JPEG), by their path in the folder.
        - The theme (colors, fonts) is in this skill's theme.json; the user can change it there.
        - After writing it, read it back with read_document and fix slides that are too long.
        """),
        ("docx", "Word documents: reports, briefs, letters and memos with styled headings and tables.", """
        # Word documents (docx)

        Write it with write_document (format docx) in Markdown: # title, ## and ### headings, paragraphs, - lists,
        1. numbered lists, **bold**, *italic*, and | tables | with a header row.

        - Start with the title and a two- or three-sentence summary of the point.
        - Short paragraphs; headings a reader can skim; tables for anything with numbers in rows.
        - Name the source of each fact or figure (the file it came from).
        - Letters: date, recipient, greeting, body, closing, in that order, no Markdown headings.
        - Read it back with read_document before you report.
        """),
        ("xlsx", "Excel workbooks: tables, trackers and figures, with formulas, several sheets and a styled header row.", """
        # Excel workbooks (xlsx)

        Write it with write_document (format xlsx) as CSV: the first row is the header. Several sheets: put a line
        `## Sheet: Name` before each sheet's CSV.

        - One row per item, one column per field, the same columns in every row.
        - Numbers as plain numbers (1200.50, not "$1,200.50"); dates as 2026-12-02.
        - Formulas start with = and use the cells, e.g. =SUM(B2:B10) for a totals row, =B2*C2 for a line total.
          Quote a formula that contains a comma: "=ROUND(B2*C2, 2)".
        - The header row is bold, frozen and filterable; columns are sized to their contents.
        - Read it back with read_document to check the values.
        """),
        ("pdf", "PDF documents with the same styling as Word, for things to share or print as they are.", """
        # PDF documents

        Write it with write_document (format pdf) in the same Markdown as Word documents (see the docx skill):
        headings, paragraphs, lists, bold and italic, and tables. Use a PDF when the result should look the same
        everywhere and not be edited; otherwise prefer docx.
        """),
        ("organize", "Sorting, renaming and de-duplicating files in the folder.", """
        # Organizing files

        - Look first: find with no arguments for the layout, find_duplicates for copies.
        - Propose the structure in the plan: the folders and the naming rule, with two or three examples.
        - make_folder, then move_file for each file; names never replace an existing file, so pick free names.
        - Keep originals unless the user asked otherwise; delete_file always asks the user and goes to Asteral's trash.
        - End by listing the new layout with find.
        """),
        ("notes", "Notes from meetings, recordings or text: summary, decisions and action items.", """
        # Notes

        Structure: a one-paragraph summary, then Decisions, then Action items (owner, what, by when), then open
        questions. Keep the user's own words for decisions. With a Notion connector on, write them to Notion;
        otherwise save notes.md (or a docx) in the folder and say where.
        """),
        ("inbox", "A digest of Slack, Outlook and mail: only what needs the user, by urgency.", """
        # Inbox digest

        Read through the connected tools (connectors must be on). Keep only direct asks, deadlines, decisions, and
        anything from the user's manager or clients. Group by urgency (today, this week, later), one line each with
        who and where. Never reply or send anything without asking the user first.
        """),
        ("calendar", "Planning and keeping a calendar current through a connected calendar.", """
        # Calendar

        Use the connected calendar (Google Calendar or Outlook; connectors must be on). Read before you change
        anything; list proposed changes in the plan; ask before creating, moving or deleting events.
        """),
        (MotionSkill.name, MotionSkill.description, MotionSkill.body),
        (SkillCreator.name, SkillCreator.description, SkillCreator.body),
    ] + DesignSkills.builtIns
}

// MARK: Theme

/// Colors and fonts for decks (and the accent for Word, PDF and Excel). The deck theme can be edited in
/// `skills/pptx/theme.json`.
struct DocTheme: Codable, Equatable {
    var background = "#FBFAF7"
    var text = "#3A2F5E"
    var muted = "#736C86"
    var accent = "#D6C8F4"
    var accent2 = "#B9E4E8"
    var onAccent = "#3A2F5E"
    var font = "Helvetica Neue"

    static let nebula = DocTheme()

    static func current() -> DocTheme {
        let file = CoworkSkills.folder.appendingPathComponent("pptx/theme.json")
        return (try? JSONDecoder().decode(DocTheme.self, from: Data(contentsOf: file))) ?? .nebula
    }

    static func ns(_ hex: String) -> NSColor {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let v = UInt32(h, radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// "rgb(58, 47, 94)" for the deck exporter.
    static func rgb(_ hex: String) -> String {
        let c = ns(hex)
        return "rgb(\(Int(c.redComponent * 255)), \(Int(c.greenComponent * 255)), \(Int(c.blueComponent * 255)))"
    }

    /// The hex without "#", for OOXML.
    static func bare(_ hex: String) -> String { hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased() }
}

// MARK: Decks

/// The deck Markdown (see the pptx skill) as slides with layouts.
enum DeckBuilder {
    enum Layout: Equatable { case title, section, content, twoColumns, figure }

    struct Slide: Equatable {
        var layout: Layout
        var title: String
        var lines: [String] = []
        var right: [String] = []
        var image: String?
        var caption: String?
    }

    static func parse(_ md: String) -> [Slide] {
        var slides: [Slide] = []
        var inRight = false
        for raw in md.components(separatedBy: "\n") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { continue }
            if t.hasPrefix("# ") && !t.hasPrefix("## ") {
                slides.append(Slide(layout: slides.isEmpty ? .title : .section, title: String(t.dropFirst(2))))
                inRight = false
                continue
            }
            if t.hasPrefix("## ") || (t.hasPrefix("#") && t.drop { $0 == "#" }.hasPrefix(" ")) {
                var title = t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                var layout = Layout.content
                for (prefix, l) in [("section:", Layout.section), ("two columns:", .twoColumns), ("figure:", .figure)]
                where title.lowercased().hasPrefix(prefix) {
                    layout = l
                    title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                }
                slides.append(Slide(layout: layout, title: title))
                inRight = false
                continue
            }
            guard !t.isEmpty else { continue }
            if slides.isEmpty { slides.append(Slide(layout: .content, title: "")) }
            let i = slides.count - 1
            if t == "---" || t == "|||" { inRight = true; if slides[i].layout == .content { slides[i].layout = .twoColumns }; continue }
            if t.hasPrefix("!["), let close = t.firstIndex(of: "]"), let open = t[close...].firstIndex(of: "("), let end = t.lastIndex(of: ")") {
                slides[i].image = String(t[t.index(after: open)..<end])
                slides[i].caption = String(t[t.index(t.startIndex, offsetBy: 2)..<close])
                if slides[i].layout == .content { slides[i].layout = .figure }
                continue
            }
            let line = t.hasPrefix("- ") || t.hasPrefix("* ") ? "• " + t.dropFirst(2) : t
            if inRight { slides[i].right.append(line) } else { slides[i].lines.append(line) }
        }
        return slides
    }

    static let size = CGSize(width: 1280, height: 720)

    /// Slides as exporter frames: the layout's shapes (and any figure) drawn as the background, the text editable.
    @MainActor
    static func frames(_ slides: [Slide], theme: DocTheme, base: URL, root: URL) -> [PPTXExport.Frame] {
        slides.enumerated().compactMap { n, s in
            let figure = s.image.flatMap { imageURL($0, base: base, root: root) }.flatMap(NSImage.init(contentsOf:))
            guard let png = background(s, number: n + 1, of: slides.count, theme: theme, figure: figure) else { return nil }
            return PPTXExport.Frame(png: png, size: size, boxes: boxes(s, number: n + 1, theme: theme))
        }
    }

    /// An image path inside the task folder (never outside it).
    static func imageURL(_ path: String, base: URL, root: URL) -> URL? {
        let u = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path)).standardizedFileURL
        let r = root.standardizedFileURL.path
        guard u.path == r || u.path.hasPrefix(r + "/"), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }

    private static func background(_ s: Slide, number: Int, of total: Int, theme: DocTheme, figure: NSImage?) -> Data? {
        let bg = DocTheme.ns(theme.background), accent = DocTheme.ns(theme.accent), accent2 = DocTheme.ns(theme.accent2)
        let img = NSImage(size: size, flipped: true) { r in
            bg.setFill(); r.fill()
            switch s.layout {
            case .title:
                accent.setFill(); NSBezierPath(rect: NSRect(x: 860, y: 0, width: 420, height: 720)).fill()
                accent2.setFill(); NSBezierPath(ovalIn: NSRect(x: 760, y: 470, width: 200, height: 200)).fill()
                accent.withAlphaComponent(0.6).setFill(); NSBezierPath(rect: NSRect(x: 80, y: 420, width: 120, height: 8)).fill()
            case .section:
                accent.setFill(); r.fill()
                accent2.setFill(); NSBezierPath(rect: NSRect(x: 80, y: 400, width: 120, height: 8)).fill()
            case .content, .twoColumns, .figure:
                accent.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 16, height: 720)).fill()
                accent2.setFill(); NSBezierPath(rect: NSRect(x: 80, y: 150, width: 80, height: 6)).fill()
                if s.layout == .twoColumns {
                    DocTheme.ns(theme.muted).withAlphaComponent(0.25).setFill()
                    NSBezierPath(rect: NSRect(x: 639, y: 190, width: 1, height: 450)).fill()
                }
                if let figure {
                    let area = NSRect(x: 80, y: 180, width: s.lines.isEmpty ? 1120 : 720, height: 470)
                    let fs = figure.size, k = min(area.width / max(1, fs.width), area.height / max(1, fs.height), 4)
                    let w = fs.width * k, h = fs.height * k
                    figure.draw(in: NSRect(x: area.minX, y: area.minY + (area.height - h) / 2, width: w, height: h),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            return true
        }
        guard let tiff = img.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    /// Runs for one line, with **bold** as bold runs.
    static func runs(_ line: String, size: Double, color: String, font: String, bold: Bool = false) -> [[String: Any]] {
        var out: [[String: Any]] = []
        let parts = line.components(separatedBy: "**")
        for (i, p) in parts.enumerated() where !p.isEmpty {
            out.append(["text": p, "size": size, "bold": bold || i % 2 == 1, "color": color, "font": font])
        }
        return out
    }

    private static func block(_ lines: [String], x: Double, y: Double, w: Double, h: Double, theme: DocTheme) -> [String: Any]? {
        guard !lines.isEmpty else { return nil }
        // Long slides get a smaller size rather than running off the slide.
        let size: Double = lines.count > 8 ? 17 : lines.count > 6 ? 20 : 24
        var rs: [[String: Any]] = []
        for (i, l) in lines.enumerated() {
            if i > 0 { rs.append(["br": true]) }
            rs += runs(l, size: size, color: DocTheme.rgb(theme.text), font: theme.font)
        }
        return ["x": x, "y": y, "w": w, "h": h, "multi": true, "blockX": x, "blockW": w, "lineHeight": size * 1.5, "runs": rs]
    }

    private static func boxes(_ s: Slide, number: Int, theme: DocTheme) -> [[String: Any]] {
        var b: [[String: Any]] = []
        let ink = DocTheme.rgb(theme.text), muted = DocTheme.rgb(theme.muted), on = DocTheme.rgb(theme.onAccent)
        switch s.layout {
        case .title:
            // A title that fits on one line sits just above the accent bar; a longer one starts higher.
            let oneLine = Double(s.title.count) * 54 * 0.56 < 740
            b.append(["x": 80.0, "y": oneLine ? 320.0 : 250.0, "w": 740.0, "h": oneLine ? 80.0 : 150.0, "multi": true, "blockX": 80.0, "blockW": 740.0, "lineHeight": 64.0,
                      "runs": runs(s.title, size: 54, color: ink, font: theme.font, bold: true)])
            if !s.lines.isEmpty {
                b.append(["x": 80.0, "y": 450.0, "w": 740.0, "h": 120.0, "multi": true, "blockX": 80.0, "blockW": 740.0, "lineHeight": 36.0,
                          "runs": s.lines.prefix(3).enumerated().flatMap { i, l in (i > 0 ? [["br": true]] : []) + runs(l, size: 26, color: muted, font: theme.font) }])
            }
        case .section:
            b.append(["x": 80.0, "y": 280.0, "w": 1120.0, "h": 110.0, "multi": true, "blockX": 80.0, "blockW": 1120.0, "lineHeight": 58.0,
                      "runs": runs(s.title, size: 48, color: on, font: theme.font, bold: true)])
        case .content, .twoColumns, .figure:
            if !s.title.isEmpty {
                b.append(["x": 80.0, "y": 60.0, "w": 1120.0, "h": 80.0, "multi": true, "blockX": 80.0, "blockW": 1120.0, "lineHeight": 46.0,
                          "runs": runs(s.title, size: 38, color: ink, font: theme.font, bold: true)])
            }
            switch s.layout {
            case .twoColumns:
                if let l = block(s.lines, x: 80, y: 190, w: 520, h: 460, theme: theme) { b.append(l) }
                if let r = block(s.right, x: 680, y: 190, w: 520, h: 460, theme: theme) { b.append(r) }
            case .figure:
                if let l = block(s.lines, x: 830, y: 190, w: 370, h: 400, theme: theme) { b.append(l) }
                if let c = s.caption, !c.isEmpty {
                    b.append(["x": 80.0, "y": 662.0, "w": 720.0, "h": 26.0, "runs": runs(c, size: 14, color: muted, font: theme.font)])
                }
            default:
                if let l = block(s.lines, x: 80, y: 190, w: 1120, h: 460, theme: theme) { b.append(l) }
            }
        }
        if s.layout != .title {
            b.append(["x": 1150.0, "y": 672.0, "w": 60.0, "h": 22.0, "align": "right", "runs": runs("\(number)", size: 14, color: muted, font: theme.font)])
        }
        return b
    }
}

// MARK: Workbooks

/// CSV (with optional `## Sheet: Name` lines) as a styled workbook: a bold, filled, frozen and filterable header,
/// sized columns, numbers as numbers, formulas as formulas.
enum WorkbookBuilder {
    static func sheets(_ text: String) -> [(String, [[String]])] {
        var out: [(String, String)] = []
        var name = "Sheet1", buf: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.lowercased().hasPrefix("## sheet:") || (t.hasPrefix("## ") && out.isEmpty && buf.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                if buf.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { out.append((name, buf.joined(separator: "\n"))) }
                name = String(t.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "Sheet:", with: "", options: .caseInsensitive))
                    .trimmingCharacters(in: .whitespaces)
                buf = []
                continue
            }
            buf.append(line)
        }
        if buf.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) || out.isEmpty { out.append((name, buf.joined(separator: "\n"))) }
        var used = Set<String>()
        return out.enumerated().map { i, s in
            var n = String(s.0.replacingOccurrences(of: "[\\[\\]:*?/\\\\]", with: " ", options: .regularExpression).prefix(31))
            if n.isEmpty || !used.insert(n.lowercased()).inserted { n = "Sheet\(i + 1)"; used.insert(n.lowercased()) }
            return (n, CSV.parse(s.1.trimmingCharacters(in: .whitespacesAndNewlines)).filter { !($0.count == 1 && $0[0].isEmpty) })
        }
    }

    static func number(_ v: String) -> Double? {
        let t = v.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.first != "0" || t == "0" || t.hasPrefix("0.") else { return nil }
        return Double(t.replacingOccurrences(of: ",", with: ""))
    }

    static func column(_ i: Int) -> String {
        var n = i + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    static func sheetXML(_ rows: [[String]]) -> String {
        let cols = rows.map(\.count).max() ?? 0
        var widths = [Double](repeating: 8, count: cols)
        for row in rows { for (c, v) in row.enumerated() { widths[c] = min(50, max(widths[c], Double(v.count) * 1.15 + 2)) } }
        let colXML = cols == 0 ? "" : "<cols>" + widths.enumerated().map { "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\(String(format: "%.1f", $0.element))\" customWidth=\"1\"/>" }.joined() + "</cols>"
        let data = rows.enumerated().map { r, row in
            "<row r=\"\(r + 1)\">" + row.enumerated().map { c, v -> String in
                let ref = "\(column(c))\(r + 1)"
                if r == 0 { return "<c r=\"\(ref)\" t=\"inlineStr\" s=\"1\"><is><t xml:space=\"preserve\">\(DocumentWriter.esc(v))</t></is></c>" }
                if v.hasPrefix("=") && v.count > 1 { return "<c r=\"\(ref)\" s=\"2\"><f>\(DocumentWriter.esc(String(v.dropFirst())))</f></c>" }
                if let d = number(v) {
                    let text = d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
                    return "<c r=\"\(ref)\" s=\"2\"><v>\(text)</v></c>"
                }
                return "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(DocumentWriter.esc(v))</t></is></c>"
            }.joined() + "</row>"
        }.joined()
        let header = rows.count > 1 && cols > 0
        let view = header ? "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>"
            : "<sheetViews><sheetView workbookViewId=\"0\"/></sheetViews>"
        let filter = header ? "<autoFilter ref=\"A1:\(column(cols - 1))\(rows.count)\"/>" : ""
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">"#
            + view + "<sheetFormatPr defaultRowHeight=\"16\"/>" + colXML + "<sheetData>" + data + "</sheetData>" + filter + "</worksheet>"
    }

    /// The defined names Excel keeps for each sheet's header filter.
    static func filterNames(_ sheets: [(String, [[String]])]) -> String {
        let names = sheets.enumerated().compactMap { i, s -> String? in
            let cols = s.1.map(\.count).max() ?? 0
            guard s.1.count > 1, cols > 0 else { return nil }
            let sheet = s.0.replacingOccurrences(of: "'", with: "''")
            return "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"\(i)\" hidden=\"1\">'\(DocumentWriter.esc(sheet))'!$A$1:$\(column(cols - 1))$\(s.1.count)</definedName>"
        }
        return names.isEmpty ? "" : "<definedNames>" + names.joined() + "</definedNames>"
    }

    static func styles(_ theme: DocTheme) -> String {
        let fill = "FF" + DocTheme.bare(theme.accent), ink = "FF" + DocTheme.bare(theme.text)
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">"#
            + ##"<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.##"/></numFmts>"##
            + #"<fonts count="2"><font><sz val="12"/><name val="Helvetica Neue"/></font><font><b/><sz val="12"/><color rgb="\#(ink)"/><name val="Helvetica Neue"/></font></fonts>"#
            + #"<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="\#(fill)"/><bgColor indexed="64"/></patternFill></fill></fills>"#
            + #"<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left/><right/><top/><bottom style="thin"><color rgb="\#(ink)"/></bottom><diagonal/></border></borders>"#
            + #"<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>"#
            + #"<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs>"#
            + #"<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>"#
    }
}

// MARK: Word

/// Markdown as a Word document written directly (textutil drops tables): Title, Heading 1–3 and Normal styles in the
/// theme, bold, italic and code runs, bullet and numbered lists, and tables with a filled header row.
enum DocxBuilder {
    private static func esc(_ s: String) -> String { DocumentWriter.esc(s) }

    /// Runs for a line: **bold**, *italic* and `code`.
    static func runs(_ text: String, bold: Bool = false) -> String {
        var out = "", i = text.startIndex
        var b = false, it = false, code = false, buf = ""
        func flush() {
            guard !buf.isEmpty else { return }
            var pr = ""
            if b || bold { pr += "<w:b/>" }
            if it { pr += "<w:i/>" }
            if code { pr += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\"/><w:sz w:val=\"19\"/>" }
            out += "<w:r>" + (pr.isEmpty ? "" : "<w:rPr>\(pr)</w:rPr>") + "<w:t xml:space=\"preserve\">\(esc(buf))</w:t></w:r>"
            buf = ""
        }
        while i < text.endIndex {
            let rest = text[i...]
            if !code && rest.hasPrefix("**") { flush(); b.toggle(); i = text.index(i, offsetBy: 2); continue }
            if rest.hasPrefix("`") { flush(); code.toggle(); i = text.index(after: i); continue }
            if !code && rest.hasPrefix("*") && !rest.hasPrefix("* ") || (!code && it && rest.hasPrefix("*")) {
                flush(); it.toggle(); i = text.index(after: i); continue
            }
            buf.append(text[i]); i = text.index(after: i)
        }
        flush()
        return out
    }

    static func paragraph(_ text: String, style: String? = nil, indent: Bool = false) -> String {
        var pr = ""
        if let style { pr += "<w:pStyle w:val=\"\(style)\"/>" }
        if indent { pr += "<w:ind w:left=\"720\" w:hanging=\"360\"/>" }
        return "<w:p>" + (pr.isEmpty ? "" : "<w:pPr>\(pr)</w:pPr>") + runs(text) + "</w:p>"
    }

    static func table(_ rows: [[String]], theme: DocTheme) -> String {
        let cols = rows.map(\.count).max() ?? 1
        let w = 9638 / max(1, cols)
        let border = "w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"D9D4E4\""
        var x = "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblBorders><w:top \(border)/><w:left \(border)/><w:bottom \(border)/><w:right \(border)/><w:insideH \(border)/><w:insideV \(border)/></w:tblBorders><w:tblCellMar><w:left w:w=\"108\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr><w:tblGrid>"
        x += String(repeating: "<w:gridCol w:w=\"\(w)\"/>", count: cols) + "</w:tblGrid>"
        for (r, row) in rows.enumerated() {
            x += "<w:tr>"
            for c in 0..<cols {
                let v = c < row.count ? row[c] : ""
                let shade = r == 0 ? "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(DocTheme.bare(theme.accent))\"/>" : ""
                x += "<w:tc><w:tcPr><w:tcW w:w=\"\(w)\" w:type=\"dxa\"/>\(shade)</w:tcPr><w:p><w:pPr><w:spacing w:before=\"40\" w:after=\"40\"/></w:pPr>\(runs(v, bold: r == 0))</w:p></w:tc>"
            }
            x += "</w:tr>"
        }
        return x + "</w:tbl><w:p/>"
    }

    static func body(_ md: String, theme: DocTheme) -> String {
        var out: [String] = []
        var para: [String] = []
        var table: [[String]] = []
        var sawTitle = false
        func flushPara() { if !para.isEmpty { out.append(paragraph(para.joined(separator: " "))); para = [] } }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.filter { !$0.allSatisfy { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-: ")).isEmpty } }
            if !rows.isEmpty { out.append(self.table(rows, theme: theme)) }
            table = []
        }
        for line in md.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") {
                flushPara()
                table.append(t.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                continue
            }
            flushTable()
            if t.isEmpty { flushPara(); continue }
            if let level = t.prefix(6).firstIndex(where: { $0 != "#" }).map({ t.distance(from: t.startIndex, to: $0) }), level > 0, t.dropFirst(level).hasPrefix(" ") {
                flushPara()
                let text = String(t.dropFirst(level + 1))
                let style = level == 1 && !sawTitle ? "Title" : level <= 1 ? "Heading1" : level == 2 ? "Heading2" : "Heading3"
                if level == 1 { sawTitle = true }
                out.append(paragraph(text, style: style))
            } else if t.hasPrefix("- ") || t.hasPrefix("* ") {
                flushPara()
                out.append(paragraph("•\t" + t.dropFirst(2), indent: true))
            } else if let r = t.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                flushPara()
                out.append(paragraph(String(t[r].dropLast()) + "\t" + t[r.upperBound...], indent: true))
            } else {
                para.append(t)
            }
        }
        flushPara(); flushTable()
        return out.joined()
    }

    static func styles(_ theme: DocTheme) -> String {
        let ink = DocTheme.bare(theme.text), muted = DocTheme.bare(theme.muted), accent = DocTheme.bare(theme.accent)
        let font = esc(theme.font)
        func heading(_ id: String, _ name: String, _ size: Int, _ color: String, before: Int, after: Int, level: Int, border: Bool = false) -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/>"
                + "<w:pPr><w:keepNext/><w:spacing w:before=\"\(before)\" w:after=\"\(after)\"/>"
                + (border ? "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"18\" w:space=\"6\" w:color=\"\(accent)\"/></w:pBdr>" : "")
                + (level >= 0 ? "<w:outlineLvl w:val=\"\(level)\"/>" : "") + "</w:pPr>"
                + "<w:rPr><w:b/><w:color w:val=\"\(color)\"/><w:sz w:val=\"\(size)\"/></w:rPr></w:style>"
        }
        return #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">"#
            + "<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\" w:cs=\"\(font)\"/><w:color w:val=\"\(ink)\"/><w:sz w:val=\"22\"/><w:lang w:val=\"en-US\"/></w:rPr></w:rPrDefault>"
            + "<w:pPrDefault><w:pPr><w:spacing w:after=\"120\" w:line=\"288\" w:lineRule=\"auto\"/></w:pPr></w:pPrDefault></w:docDefaults>"
            + "<w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>"
            + heading("Title", "Title", 48, ink, before: 0, after: 200, level: -1, border: true)
            + heading("Heading1", "heading 1", 34, ink, before: 360, after: 120, level: 0)
            + heading("Heading2", "heading 2", 30, ink, before: 280, after: 80, level: 1)
            + heading("Heading3", "heading 3", 24, muted, before: 200, after: 40, level: 2)
            + "</w:styles>"
    }

    static func write(_ md: String, theme: DocTheme, to url: URL) throws {
        let stage = CodePaths.data.appendingPathComponent("exports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        func put(_ path: String, _ text: String) throws {
            let u = stage.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        try put("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/></Types>"#)
        try put("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#)
        try put("word/_rels/document.xml.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#)
        try put("word/styles.xml", styles(theme))
        try put("word/document.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>"#
            + body(md, theme: theme)
            + #"<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>"#)
        try? FileManager.default.removeItem(at: url)
        let r = try Workspace.run("/usr/bin/zip", ["-X", "-D", "-r", "-q", url.path, "[Content_Types].xml", "_rels", "word"], cwd: stage, timeout: 60)
        guard r.status == 0 else { throw NSError(domain: "cowork", code: 6, userInfo: [NSLocalizedDescriptionKey: "Couldn't package the Word file: \(r.text)"]) }
    }
}
