import Foundation

/// Changes cells of an Excel file, or words in a Word or PowerPoint file, inside the file itself: only the parts that
/// change are touched, so formatting, charts, pictures and everything else stay as they were.
enum OfficeEdit {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Cell: Equatable {
        /// The sheet's name (the first sheet when nil).
        var sheet: String?
        var ref: CellRef
        /// A number, a text, "=FORMULA", or "" to empty the cell.
        var value: String
    }

    struct Replacement { var old: String; var new: String; var all = false }

    static let textTypes: Set<String> = ["docx", "pptx"]
    static let types: Set<String> = ["xlsx", "docx", "pptx"]

    // MARK: The package

    /// Unpacks the file, lets `change` edit its parts, and returns the packed result. The original isn't touched.
    private static func rebuild(_ url: URL, _ change: (URL) throws -> [String]) throws -> (data: Data, notes: [String]) {
        let base = CodePaths.data.appendingPathComponent("exports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let stage = base.appendingPathComponent("stage", isDirectory: true)
        guard DocumentText.unzip(url, to: stage), FileManager.default.fileExists(atPath: stage.appendingPathComponent("[Content_Types].xml").path) else {
            throw Failure(message: "\(url.lastPathComponent) can't be opened. It may be damaged or protected with a password.")
        }
        let notes = try change(stage)
        let out = base.appendingPathComponent("out.zip")
        try DocumentWriter.zip(stage, to: out)
        return (try Data(contentsOf: out), notes)
    }

    private static func xml(_ url: URL) throws -> XMLDocument {
        try XMLDocument(contentsOf: url, options: [.nodePreserveAll, .nodeLoadExternalEntitiesNever])
    }

    private static func save(_ doc: XMLDocument, _ url: URL) throws {
        try doc.xmlData(options: [.nodePreserveAll]).write(to: url)
    }

    private static func children(_ e: XMLElement, _ name: String) -> [XMLElement] {
        (e.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == name }
    }

    private static func all(_ e: XMLElement, _ name: String) -> [XMLElement] {
        var out: [XMLElement] = []
        for c in e.children ?? [] {
            guard let c = c as? XMLElement else { continue }
            if c.localName == name { out.append(c) }
            out += all(c, name)
        }
        return out
    }

    private static func attr(_ e: XMLElement, _ name: String) -> String? { e.attribute(forName: name)?.stringValue }

    private static func set(_ e: XMLElement, _ name: String, _ value: String?) {
        guard let value else { e.removeAttribute(forName: name); return }
        // In place, so its position and quotes stay as Office wrote them.
        if let a = e.attribute(forName: name) { a.stringValue = value; return }
        let a = XMLNode(kind: .attribute, options: .nodeUseDoubleQuotes)
        a.name = name; a.stringValue = value
        e.addAttribute(a)
    }

    /// The parts a part points to, by id: (type's last word, path inside the package).
    private static func relations(_ part: String, _ root: URL) -> [String: (type: String, path: String)] {
        let p = part as NSString
        let rels = root.appendingPathComponent(p.deletingLastPathComponent).appendingPathComponent("_rels/\(p.lastPathComponent).rels")
        guard let doc = try? xml(rels), let r = doc.rootElement() else { return [:] }
        var out: [String: (String, String)] = [:]
        for e in children(r, "Relationship") where attr(e, "TargetMode") != "External" {
            guard let id = attr(e, "Id"), let t = attr(e, "Target") else { continue }
            var parts = t.hasPrefix("/") ? [] : p.deletingLastPathComponent.split(separator: "/").map(String.init), outside = false
            for c in t.split(separator: "/") where c != "." {
                if c == ".." { if parts.isEmpty { outside = true } else { parts.removeLast() } } else { parts.append(String(c)) }
            }
            // Never outside the unpacked file.
            guard !outside, !parts.isEmpty else { continue }
            out[id] = ((attr(e, "Type") ?? "").components(separatedBy: "/").last ?? "", parts.joined(separator: "/"))
        }
        return out
    }

    // MARK: Excel

    static func cells(_ url: URL, _ edits: [Cell]) throws -> (data: Data, notes: [String]) {
        try rebuild(url) { root in
            var notes: [String] = []
            let bookURL = root.appendingPathComponent("xl/workbook.xml")
            let book = try xml(bookURL)
            guard let b = book.rootElement(), let list = children(b, "sheets").first else { throw Failure(message: "The workbook has no sheets.") }
            let rels = relations("xl/workbook.xml", root)
            let sheets = children(list, "sheet").compactMap { s -> (name: String, path: String)? in
                guard let name = attr(s, "name"), let id = s.attributes?.first(where: { $0.localName == "id" && $0.name != "id" })?.stringValue, let r = rels[id] else { return nil }
                return (name, r.path)
            }
            guard let first = sheets.first else { throw Failure(message: "The workbook has no sheets.") }
            var bySheet: [String: [Cell]] = [:], paths: [String: String] = [:]
            for e in edits {
                guard let s = e.sheet.map({ n in sheets.first { $0.name.compare(n, options: .caseInsensitive) == .orderedSame } }) ?? first else {
                    throw Failure(message: "There's no sheet “\(e.sheet ?? "")”. The sheets are: \(sheets.map(\.name).joined(separator: ", ")).")
                }
                bySheet[s.name, default: []].append(e)
                paths[s.name] = s.path
            }
            for (name, cells) in bySheet.sorted(by: { $0.key < $1.key }) {
                notes += try sheet(root, paths[name]!, cells, prefix: sheets.count > 1 ? "\(name)!" : "")
            }
            // Excel works every formula out again when it opens the file.
            let calc = children(b, "calcPr").first ?? {
                let c = XMLElement(name: b.prefix.map { $0.isEmpty ? "calcPr" : "\($0):calcPr" } ?? "calcPr", uri: b.uri)
                // calcPr comes after sheets and definedNames.
                let after = (children(b, "definedNames").first ?? list).index
                b.insertChild(c, at: after + 1)
                return c
            }()
            set(calc, "fullCalcOnLoad", "1")
            try save(book, bookURL)
            try dropCalcChain(root)
            return notes
        }
    }

    /// The saved calculation order names cells that may no longer hold a formula; Excel writes a new one.
    private static func dropCalcChain(_ root: URL) throws {
        let chain = root.appendingPathComponent("xl/calcChain.xml")
        guard FileManager.default.fileExists(atPath: chain.path) else { return }
        try FileManager.default.removeItem(at: chain)
        for (file, name, key) in [("[Content_Types].xml", "Override", "PartName"), ("xl/_rels/workbook.xml.rels", "Relationship", "Target")] {
            let u = root.appendingPathComponent(file)
            let doc = try xml(u)
            for e in doc.rootElement().map({ children($0, name) }) ?? [] where attr(e, key)?.hasSuffix("calcChain.xml") == true { e.detach() }
            try save(doc, u)
        }
    }

    private static func sheet(_ root: URL, _ path: String, _ edits: [Cell], prefix: String) throws -> [String] {
        let url = root.appendingPathComponent(path)
        let doc = try xml(url)
        guard let top = doc.rootElement(), let data = children(top, "sheetData").first else { throw Failure(message: "That sheet holds a chart, not cells.") }
        let uri = data.uri, ns = (data.prefix ?? "").isEmpty ? "" : data.prefix! + ":"
        func element(_ n: String) -> XMLElement { XMLElement(name: ns + n, uri: uri) }
        var notes: [String] = []

        var rows: [Int: XMLElement] = [:]
        var last = 0
        for r in children(data, "row") { last = attr(r, "r").flatMap(Int.init) ?? last + 1; rows[last] = r }
        var cells: [CellRef: XMLElement] = [:]
        for (n, r) in rows {
            var col = -1
            for c in children(r, "c") {
                let ref = attr(c, "r").flatMap { CellRef($0) } ?? CellRef(row: n - 1, col: col + 1)
                col = ref.col
                cells[ref] = c
            }
        }
        // A merged area keeps its value in its first cell.
        let merged = all(top, "mergeCell").compactMap { attr($0, "ref") }.compactMap { r -> (CellRef, CellRef)? in
            let p = r.components(separatedBy: ":")
            guard p.count == 2, let a = CellRef(p[0]), let b = CellRef(p[1]) else { return nil }
            return (a, b)
        }
        let edited = Set(edits.map(\.ref))
        for e in edits {
            let ref = e.ref, name = prefix + ref.name
            guard ref.row < 1_048_576, ref.col < 16_384 else { throw Failure(message: "\(ref.name) is outside the sheet.") }
            if let m = merged.first(where: { (a, b) in ref != a && (a.row...b.row).contains(ref.row) && (a.col...b.col).contains(ref.col) }) {
                throw Failure(message: "\(name) is part of a merged area; change \(m.0.name) instead. Nothing was changed.")
            }
            if let f = cells[ref].flatMap({ children($0, "f").first }) {
                // The first cell of a shared or array formula holds it for the others.
                if let t = attr(f, "t"), t == "shared" || t == "array", let area = attr(f, "ref"), area.contains(":") {
                    let p = area.components(separatedBy: ":")
                    if let a = CellRef(p[0]), let b = CellRef(p[1]),
                       (a.row...b.row).contains(where: { r in (a.col...b.col).contains { !edited.contains(CellRef(row: r, col: $0)) } }) {
                        throw Failure(message: "\(name) holds a formula that \(area) shares. Change all of \(area) together, or change it in Excel. Nothing was changed.")
                    }
                }
                if !e.value.hasPrefix("="), let old = f.stringValue, !old.isEmpty { notes.append("\(name) held the formula =\(old); it's a fixed value now.") }
            }
            let row: XMLElement = rows[ref.row + 1] ?? {
                let r = element("row")
                set(r, "r", "\(ref.row + 1)")
                if let next = rows.keys.filter({ $0 > ref.row + 1 }).min() { data.insertChild(r, at: rows[next]!.index) } else { data.addChild(r) }
                rows[ref.row + 1] = r
                return r
            }()
            let cell: XMLElement = cells[ref] ?? {
                let c = element("c")
                set(c, "r", ref.name)
                // A new cell looks like the one above it (a new row in a table), else like its left neighbour.
                let near = cells[CellRef(row: ref.row - 1, col: ref.col)] ?? cells[CellRef(row: ref.row, col: ref.col - 1)]
                if let s = near.flatMap({ attr($0, "s") }) { set(c, "s", s) }
                if let next = cells.keys.filter({ $0.row == ref.row && $0.col > ref.col }).min() { row.insertChild(c, at: cells[next]!.index) } else { row.addChild(c) }
                cells[ref] = c
                return c
            }()
            cell.setChildren(nil)
            set(cell, "t", nil)
            set(cell, "cm", nil)
            let v = e.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { continue }
            if v.hasPrefix("="), v.count > 1 {
                let f = element("f"); f.stringValue = String(v.dropFirst()); cell.addChild(f)
            } else if let n = number(v) {
                let x = element("v"); x.stringValue = n; cell.addChild(x)
            } else {
                set(cell, "t", "inlineStr")
                let i = element("is"), t = element("t")
                t.stringValue = e.value
                if e.value != v, let a = XMLNode.attribute(withName: "xml:space", stringValue: "preserve") as? XMLNode { t.addAttribute(a) }
                i.addChild(t); cell.addChild(i)
            }
        }
        // The used area, when it grew.
        if let d = children(top, "dimension").first, let maxRow = cells.keys.map(\.row).max(), let maxCol = cells.keys.map(\.col).max(),
           let minRow = cells.keys.map(\.row).min(), let minCol = cells.keys.map(\.col).min() {
            set(d, "ref", CellRef(row: minRow, col: minCol).name + ":" + CellRef(row: maxRow, col: maxCol).name)
        }
        try tables(root, path, edits)
        recalculate(cells, shared: sharedStrings(root), element: element)
        try save(doc, url)
        return notes
    }

    private static func number(_ s: String) -> String? {
        // "007" and "+33…" are texts; "12%" is 0.12.
        if s.count > 1, s.hasPrefix("0"), !s.hasPrefix("0."), Double(s) != 0 { return nil }
        guard s.range(of: #"^-?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?%?$"#, options: .regularExpression) != nil else { return nil }
        if s.hasSuffix("%") { return Double(s.dropLast()).map { String($0 / 100) } }
        // More digits than a number keeps (card and account numbers) stay as text.
        return s.filter(\.isNumber).count > 15 ? nil : s
    }

    /// A table's column names are kept twice; Excel repairs the file when they differ.
    private static func tables(_ root: URL, _ sheet: String, _ edits: [Cell]) throws {
        for (_, r) in relations(sheet, root) where r.type == "table" {
            let u = root.appendingPathComponent(r.path)
            guard let doc = try? xml(u), let t = doc.rootElement(), attr(t, "headerRowCount") != "0", let area = attr(t, "ref"),
                  let start = CellRef(area.components(separatedBy: ":")[0]), let columns = children(t, "tableColumns").first.map({ children($0, "tableColumn") }) else { continue }
            var touched = false
            for e in edits where e.ref.row == start.row && columns.indices.contains(e.ref.col - start.col) {
                guard !e.value.isEmpty, !e.value.hasPrefix("=") else { throw Failure(message: "\(e.ref.name) names a table's column, so it needs a text. Nothing was changed.") }
                set(columns[e.ref.col - start.col], "name", e.value)
                touched = true
            }
            if touched { try save(doc, u) }
        }
    }

    private static func sharedStrings(_ root: URL) -> [String] {
        guard let doc = try? xml(root.appendingPathComponent("xl/sharedStrings.xml")), let r = doc.rootElement() else { return [] }
        return children(r, "si").map { si in
            (children(si, "t") + children(si, "r").flatMap { children($0, "t") }).compactMap(\.stringValue).joined()
        }
    }

    /// Works the sheet's formulas out again, so previews that don't calculate show the new results. What this can't
    /// work out (other sheets, rare functions) keeps its old result until Excel opens the file.
    private static func recalculate(_ cells: [CellRef: XMLElement], shared: [String], element: (String) -> XMLElement) {
        let maxRow = cells.keys.map(\.row).max() ?? 0, maxCol = cells.keys.map(\.col).max() ?? 0
        // Working out only part of a sheet would write wrong totals: a larger one waits for Excel.
        guard maxRow < 5_000, maxCol < 200 else { return }
        var rows = Array(repeating: Array(repeating: "", count: maxCol + 1), count: maxRow + 1)
        var formulas: [CellRef] = []
        for (ref, c) in cells {
            if let f = children(c, "f").first, let s = f.stringValue, !s.isEmpty { rows[ref.row][ref.col] = "=" + s; formulas.append(ref); continue }
            let v = children(c, "v").first?.stringValue ?? ""
            switch attr(c, "t") {
            case "s": rows[ref.row][ref.col] = Int(v).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
            case "inlineStr": rows[ref.row][ref.col] = all(c, "t").compactMap(\.stringValue).joined()
            case "b": rows[ref.row][ref.col] = v == "1" ? "TRUE" : "FALSE"
            default: rows[ref.row][ref.col] = v
            }
        }
        guard !formulas.isEmpty, formulas.count < 20_000 else { return }
        let ev = SheetFormula.Evaluator(rows)
        for ref in formulas.sorted() {
            guard let c = cells[ref] else { continue }
            var text: String?, type: String?
            let result = ev.value(ref)
            // IFERROR and COUNT hide an unknown function's error, so its cell is skipped even when the result looks fine.
            guard !ev.unsure.contains(ref) else { continue }
            switch result {
            case .number(let d) where d.isFinite: text = d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
            case .text(let s): text = s; type = "str"
            default: continue
            }
            for v in children(c, "v") { v.detach() }
            let v = element("v"); v.stringValue = text; c.addChild(v)
            set(c, "t", type)
        }
    }

    // MARK: Word and PowerPoint

    /// Replaces words inside paragraphs. The new words take the look of the first ones they replace.
    static func text(_ url: URL, _ edits: [Replacement]) throws -> (data: Data, notes: [String]) {
        try rebuild(url) { root in
            let parts = try textParts(root, url).map { p in (path: p, doc: try xml(root.appendingPathComponent(p))) }
            for (i, e) in edits.enumerated() {
                let old = plain(e.old), new = plain(e.new)
                guard !old.isEmpty else { throw Failure(message: "Edit \(i + 1): old_string is empty.") }
                guard !old.contains("\n"), !old.hasPrefix("|") else {
                    throw Failure(message: "Edit \(i + 1): give one edit per paragraph or table cell, with only its own words. Nothing was changed.")
                }
                guard !new.contains("\n") else {
                    throw Failure(message: "Edit \(i + 1): new_string has several paragraphs. Edits change words in place; write the whole document again to add paragraphs. Nothing was changed.")
                }
                let places = parts.flatMap { p in paragraphs(p.doc).filter { joined($0).contains(old) } }
                let count = places.reduce(0) { $0 + joined($1).components(separatedBy: old).count - 1 }
                if count == 0 { throw Failure(message: "Edit \(i + 1): “\(old.prefix(80))” isn't in \(url.lastPathComponent). Copy the words exactly, without the list or heading marks. Nothing was changed.") }
                if count > 1, !e.all { throw Failure(message: "Edit \(i + 1): “\(old.prefix(80))” appears \(count) times. Give more of the paragraph, or use replace_all. Nothing was changed.") }
                for p in places { replace(p, old, new) }
            }
            for p in parts { try save(p.doc, root.appendingPathComponent(p.path)) }
            return []
        }
    }

    /// The paragraphs of one slide (from 1), in reading order of the file.
    static func slideText(_ url: URL, slide: Int) -> [String] {
        let tmp = CodePaths.data.appendingPathComponent("imports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard DocumentText.unzip(url, to: tmp), let parts = try? textParts(tmp, url), parts.indices.contains(slide - 1),
              let doc = try? xml(tmp.appendingPathComponent(parts[slide - 1])) else { return [] }
        return paragraphs(doc).map(joined)
    }

    /// Sets the paragraphs of one slide, in the same order; unchanged ones aren't touched.
    static func setSlideText(_ url: URL, slide: Int, _ lines: [String]) throws -> Data {
        try rebuild(url) { root in
            let parts = try textParts(root, url)
            guard parts.indices.contains(slide - 1) else { throw Failure(message: "There's no slide \(slide).") }
            let u = root.appendingPathComponent(parts[slide - 1]), doc = try xml(u), ps = paragraphs(doc)
            guard ps.count == lines.count else { throw Failure(message: "The slide changed meanwhile. Open it again.") }
            for (p, line) in zip(ps, lines) where joined(p) != line { replace(p, joined(p), line.replacingOccurrences(of: "\n", with: " ")) }
            try save(doc, u)
            return []
        }.data
    }

    /// The parts that hold text: the document with its headers and footers, or the slides in order.
    private static func textParts(_ root: URL, _ url: URL) throws -> [String] {
        if url.pathExtension.lowercased() == "docx" {
            let more = relations("word/document.xml", root).values.filter { ["header", "footer", "footnotes"].contains($0.type) }.map(\.path).sorted()
            return ["word/document.xml"] + more
        }
        let rels = relations("ppt/presentation.xml", root)
        guard let doc = try xml(root.appendingPathComponent("ppt/presentation.xml")).rootElement() else { throw Failure(message: "The deck has no slides.") }
        return all(doc, "sldId").compactMap { s in s.attributes?.first { $0.localName == "id" && $0.name != "id" }?.stringValue.flatMap { rels[$0]?.path } }
    }

    /// Paragraphs with words in them. A paragraph inside another (a text box in Word) counts on its own.
    private static func paragraphs(_ doc: XMLDocument) -> [XMLElement] {
        (doc.rootElement().map { all($0, "p") } ?? []).filter { !texts($0).isEmpty && !joined($0).trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static func texts(_ p: XMLElement) -> [XMLElement] {
        var out: [XMLElement] = []
        for c in p.children ?? [] {
            guard let c = c as? XMLElement, c.localName != "p", c.localName != "del" else { continue }
            if c.localName == "t" { out.append(c) } else { out += texts(c) }
        }
        return out
    }

    private static func joined(_ p: XMLElement) -> String { texts(p).map { $0.stringValue ?? "" }.joined() }

    private static func replace(_ p: XMLElement, _ old: String, _ new: String) {
        let runs = texts(p)
        var from = joined(p).startIndex
        while true {
            let text = joined(p)
            guard from <= text.endIndex, let r = text.range(of: old, range: from..<text.endIndex) else { return }
            var at = text.distance(from: text.startIndex, to: r.lowerBound), left = old.count, put = false
            let resume = at + new.count
            for t in runs {
                let s = t.stringValue ?? ""
                if at >= s.count, !(s.isEmpty && at == 0 && left == 0) { at -= s.count; continue }
                let take = min(left, s.count - at), a = s.index(s.startIndex, offsetBy: at), b = s.index(a, offsetBy: take)
                t.stringValue = s[..<a] + (put ? "" : new) + s[b...]
                if t.prefix == "w", let v = t.stringValue, v != v.trimmingCharacters(in: .whitespaces), t.attribute(forName: "xml:space") == nil,
                   let sp = XMLNode.attribute(withName: "xml:space", stringValue: "preserve") as? XMLNode { t.addAttribute(sp) }
                put = true; left -= take; at = 0
                if left == 0 { break }
            }
            let now = joined(p)
            guard put, resume <= now.count else { return }
            from = now.index(now.startIndex, offsetBy: resume)
        }
    }

    /// The words without the marks read_document adds for lists and headings.
    private static func plain(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(#{1,6} |[-*•] |\d+[.)] )"#, with: "", options: .regularExpression)
    }
}

/// What the user pointed at beside the chat: it goes with their next message, and for cells of a file it is also the
/// only part of that file the reply may change.
struct Pointed: Equatable {
    var thing: MadeThing
    var name: String
    var selection: ArtifactSelection
}

/// A block of cells of one sheet.
struct CellArea: Equatable {
    var sheet: String?
    var from: CellRef
    var to: CellRef
    var name: String { from == to ? from.name : from.name + ":" + to.name }
    func holds(_ r: CellRef, sheet s: String?) -> Bool {
        (s == nil || sheet == nil || s!.compare(sheet!, options: .caseInsensitive) == .orderedSame)
            && (from.row...to.row).contains(r.row) && (from.col...to.col).contains(r.col)
    }
}
