import AppKit
import AsteralBrand
import Foundation

/// `--office-test <folder>`: changing cells and words inside Office files, and pointing at them beside the chat.
/// `<folder>/excel.xlsx`, if there, is also changed (a workbook another program made).
enum OfficeTest {
    nonisolated(unsafe) static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓ \(what)" : "  ✗ \(what)"); if !ok { failures += 1 } }
    static func refused(_ what: String, _ body: () throws -> Void) {
        do { try body(); check(false, "refused: \(what)") } catch { check(true, "refused: \(what) (\(error.localizedDescription.prefix(90)))") }
    }

    static func part(_ url: URL, _ path: String) -> String {
        let r = try? Workspace.run("/usr/bin/unzip", ["-p", url.path, path], timeout: 20)
        return r?.text ?? ""
    }

    @MainActor
    static func run(_ args: [String]) -> Never {
        _ = NSApplication.shared
        let dir = URL(fileURLWithPath: args.first ?? NSTemporaryDirectory()).standardizedFileURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task { @MainActor in
            do { try await all(dir) } catch { check(false, "stopped: \(error.localizedDescription)") }
            print(failures == 0 ? "All office checks passed." : "\(failures) office check(s) failed.")
            exit(failures == 0 ? 0 : 1)
        }
        RunLoop.main.run()
        exit(1)
    }

    @MainActor
    static func all(_ dir: URL) async throws {
        func cells(_ u: URL) -> [String: [[String]]] {
            Dictionary(uniqueKeysWithValues: SheetBook(OfficeFile.sheetSource(u) ?? "").sheets.map { ($0.name, $0.rows) })
        }
        // A workbook Asteral writes.
        let x = dir.appendingPathComponent("budget.xlsx")
        try await DocumentWriter.write("## Sheet: Budget\nItem,Cost,Tax\nRent,900,=B2*0.2\nFood,300,=B3*0.2\nTotal,=SUM(B2:B3),=SUM(C2:C3)\n\n## Sheet: Notes\nWho,What\nAnna,ok\n", format: "xlsx", to: x)
        let styleBefore = part(x, "xl/styles.xml")
        let r = try OfficeEdit.cells(x, [.init(sheet: nil, ref: CellRef("B2")!, value: "1000"), .init(sheet: "notes", ref: CellRef("B2")!, value: "Fish & <chips>"),
                                         .init(sheet: "Budget", ref: CellRef("A6")!, value: "007")])
        try OfficeFile.save(r.data, to: x)
        var c = cells(x)
        check(c["Budget"]?[1][1] == "1000" && c["Budget"]?[2][1] == "300" && c["Budget"]?[1][0] == "Rent", "xlsx: one cell changes, its neighbours don't")
        check(c["Notes"]?[1][1] == "Fish & <chips>" && c["Budget"]?[5][0] == "007", "xlsx: another sheet, special characters, leading zeros")
        check(part(x, "xl/styles.xml") == styleBefore, "xlsx: the formatting part is untouched")
        let sheet1 = part(x, "xl/worksheets/sheet1.xml")
        check(sheet1.contains("SUM(B2:B3)") && sheet1.contains(">1300<"), "xlsx: formulas stay and show the new result")
        check(try OfficeEdit.cells(x, [.init(sheet: nil, ref: CellRef("B4")!, value: "5")]).notes.first?.contains("=SUM(B2:B3)") == true, "xlsx: replacing a formula by a number says so")
        refused("a sheet that isn't there") { _ = try OfficeEdit.cells(x, [.init(sheet: "Nope", ref: CellRef("A1")!, value: "1")]) }
        refused("a file that isn't a workbook") {
            let bad = dir.appendingPathComponent("bad.xlsx"); try Data("no".utf8).write(to: bad)
            _ = try OfficeEdit.cells(bad, [.init(sheet: nil, ref: CellRef("A1")!, value: "1")])
        }
        // A workbook another program made: styles, a table, a merged title, a shared formula, a chart.
        let e = dir.appendingPathComponent("excel.xlsx")
        if FileManager.default.fileExists(atPath: e.path) {
            let before = cells(e), names = try Workspace.run("/usr/bin/unzip", ["-Z1", e.path], timeout: 20).text.split(separator: "\n").sorted()
            let out = try OfficeEdit.cells(e, [.init(sheet: nil, ref: CellRef("B3")!, value: "42"), .init(sheet: nil, ref: CellRef("B2")!, value: "Price")])
            let f = dir.appendingPathComponent("excel-changed.xlsx")
            try? FileManager.default.removeItem(at: f)
            try out.data.write(to: f)
            var expected = before
            expected["Data"]?[2][1] = "42"; expected["Data"]?[1][1] = "Price"
            c = cells(f)
            let diff = zip(expected["Data"] ?? [], c["Data"] ?? []).enumerated().flatMap { r, p in zip(p.0, p.1).enumerated().compactMap { $0.element.0 == $0.element.1 ? nil : "\(CellRef(row: r, col: $0.offset).name) \($0.element.0)→\($0.element.1)" } }
            print("    changed beyond the edit: \(diff)")
            check(diff.allSatisfy { $0.hasPrefix("C") }, "other workbook: only the edited cells and the results that depend on them change")
            let after = try Workspace.run("/usr/bin/unzip", ["-Z1", f.path], timeout: 20).text.split(separator: "\n").sorted()
            check(names.filter { !$0.hasSuffix("calcChain.xml") } == after, "other workbook: charts, styles and every other part stay (\(after.count) parts)")
            check(part(f, "xl/tables/table1.xml").contains("name=\"Price\""), "other workbook: a table's column name follows its header cell")
            refused("a cell inside a merged area") { _ = try OfficeEdit.cells(e, [.init(sheet: nil, ref: CellRef("B1")!, value: "x")]) }
        }
        // A deck and a document.
        let p = dir.appendingPathComponent("deck.pptx")
        try await DocumentWriter.write("# Spring plan\n\n## Goals\n- Grow the **shop** by 10%\n- Hire two people\n", format: "pptx", to: p)
        let first = OfficeEdit.slideText(p, slide: 2)
        check(first.contains { $0.contains("Hire two people") }, "pptx: a slide's words are read (\(first))")
        try OfficeFile.save(try OfficeEdit.text(p, [.init(old: "- Grow the shop by 10%", new: "- Grow the shop by 25%")]).data, to: p)
        check(OfficeEdit.slideText(p, slide: 2).contains { $0.contains("Grow the shop by 25%") }, "pptx: words change across bold and plain runs")
        try OfficeFile.save(try OfficeEdit.setSlideText(p, slide: 2, OfficeEdit.slideText(p, slide: 2).map { $0.replacingOccurrences(of: "two", with: "three") }), to: p)
        check(OfficeEdit.slideText(p, slide: 2).contains { $0.contains("Hire three people") }, "pptx: the slide text editor saves")
        let deck = await LookAt.render(p, pages: nil, limit: 10)
        check(deck.images.count == 2 && deck.placed, "pptx: the changed deck still draws")
        refused("words that aren't there") { _ = try OfficeEdit.text(p, [.init(old: "Fire everyone", new: "x")]) }
        let d = dir.appendingPathComponent("letter.docx")
        try await DocumentWriter.write("# Letter\n\nDear Anna, your invoice of **120 euros** is late.\n\nDear reader, thanks.\n", format: "docx", to: d)
        try OfficeFile.save(try OfficeEdit.text(d, [.init(old: "your invoice of 120 euros is late", new: "your invoice of 95 euros is paid")]).data, to: d)
        check(DocumentText.markdown(d)?.contains("your invoice of 95 euros is paid") == true, "docx: a sentence with bold words changes")
        refused("words that appear twice") { _ = try OfficeEdit.text(d, [.init(old: "Dear", new: "Hi")]) }

        // The tool, through a chat: read, point at cells, change.
        let project = dir.appendingPathComponent("chat")
        try? FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: project.appendingPathComponent("budget.xlsx"))
        try FileManager.default.copyItem(at: x, to: project.appendingPathComponent("budget.xlsx"))
        var rec = SessionRecord(project: project.path)
        rec.purpose = "cowork"; rec.mode = .acceptEdits; rec.cowork = CoworkOptions(staged: true, flow: true); rec.cowork?.consent = true
        rec.checkpoints = [Checkpoint(itemID: UUID(), itemCount: 0, messageCount: 0, todos: [], prompt: "change the budget")]
        let settings = CodeSettings()
        CodeSettings.readOnly = true
        let s = AgentSession(record: rec, engine: EngineConnection(), settings: settings, mcp: MCPManager())
        let file = project.appendingPathComponent("budget.xlsx")
        var sel = ArtifactSelection(label: "B2:B3", detail: "cells B2:B3")
        sel.cells = CellArea(sheet: "Budget", from: CellRef("B2")!, to: CellRef("B3")!)
        s.pointed = Pointed(thing: .file(file), name: "budget.xlsx", selection: sel)
        let unread = await s.testTool("edit_document", ["path": "budget.xlsx", "cells": [["cell": "B2", "value": "1"]]])
        check(unread.contains("Read budget.xlsx"), "tool: a workbook is read before it's changed")
        _ = await s.testTool("read_document", ["path": "budget.xlsx"])
        s.testPoint()
        let out = await s.testTool("edit_document", ["path": "budget.xlsx", "cells": [["cell": "B2", "value": "1100"], ["cell": "A2", "value": "Flat"]]])
        check(out.contains("only those cells may change") && cells(file)["Budget"]?[1][0] == "Rent" && cells(file)["Budget"]?[1][1] == "1000", "tool: a change outside the cells pointed at is refused whole")
        let whole = await s.testTool("write_document", ["path": "budget.xlsx", "format": "xlsx", "content": "a,b"])
        check(whole.contains("pointed at"), "tool: writing the whole file again is refused too")
        let good = await s.testTool("edit_document", ["path": "budget.xlsx", "cells": [["cell": "B2", "value": "1100"], ["cell": "Budget!B3", "value": 310]]])
        check(good.hasPrefix("Done") && cells(file)["Budget"]?[1][1] == "1100" && cells(file)["Budget"]?[2][1] == "310", "tool: the cells pointed at change (\(good))")
        check(s.coworkChanges.contains { $0.title == "Edit budget.xlsx" }, "tool: the change is listed with Undo")
    }
}
