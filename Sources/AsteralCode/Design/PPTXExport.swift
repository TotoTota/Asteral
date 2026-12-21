import AppKit
import Foundation

/// Writes a PowerPoint file from slides (or pages and posts): each frame becomes a slide with the design as
/// a background picture and every piece of text as a real, editable text box on top.
@MainActor
enum PPTXExport {
    struct Frame {
        var png: Data
        var size: CGSize // CSS pixels
        var boxes: [[String: Any]]
    }

    /// `screenshots`: each slide is one full-bleed picture of the frame (exactly as on the canvas, text not editable).
    static func export(_ design: DesignProject, to dest: URL, screenshots: Bool = false) async -> Bool {
        let frames = screenshots ? await screenshotFrames(design) : await DesignRenderer().pptxFrames(design)
        guard !frames.isEmpty else { return false }
        return write(frames, title: design.title, kind: design.kind, to: dest)
    }

    static func screenshotFrames(_ design: DesignProject) async -> [Frame] {
        await DesignRenderer().images(design).compactMap { _, img in
            guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return nil }
            return Frame(png: png, size: img.size, boxes: [])
        }
    }

    /// EMU per CSS pixel: slides and posts use PowerPoint's 13.33-inch widescreen scale; pages use real A4.
    static func emuPerPx(_ kind: DesignKind) -> Double { kind == .onepager ? 9525 : 6350 }

    static func write(_ frames: [Frame], title: String, kind: DesignKind, to dest: URL) -> Bool {
        let fm = FileManager.default
        let stagingRoot = CodePaths.data.appendingPathComponent("exports-tmp", isDirectory: true)
        let stage = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: stagingRoot) }
        let scale = emuPerPx(kind)
        let size = frames[0].size
        let cx = Int((size.width * scale).rounded()), cy = Int((size.height * scale).rounded())

        func put(_ path: String, _ text: String) {
            let url = stage.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let n = frames.count
        put("[Content_Types].xml", contentTypes(n))
        put("_rels/.rels", rels([("rId1", "officeDocument", "ppt/presentation.xml"),
                                 ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"),
                                 ("rId3", "extended-properties", "docProps/app.xml")]))
        put("docProps/core.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>\(esc(title))</dc:title></cp:coreProperties>
        """)
        put("docProps/app.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>Asteral Design</Application><Slides>\(n)</Slides></Properties>
        """)
        put("ppt/presentation.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:presentation \(ns) saveSubsetFonts="1"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>\((0..<n).map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 10)\"/>" }.joined())</p:sldIdLst><p:sldSz cx="\(cx)" cy="\(cy)"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>
        """)
        put("ppt/_rels/presentation.xml.rels", rels([("rId1", "slideMaster", "slideMasters/slideMaster1.xml"),
                                                     ("rId2", "theme", "theme/theme1.xml"),
                                                     ("rId3", "presProps", "presProps.xml"),
                                                     ("rId4", "viewProps", "viewProps.xml"),
                                                     ("rId5", "tableStyles", "tableStyles.xml")]
                                                    + (0..<n).map { ("rId\($0 + 10)", "slide", "slides/slide\($0 + 1).xml") }))
        put("ppt/presProps.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:presentationPr \(ns)/>")
        put("ppt/viewProps.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:viewPr \(ns)><p:normalViewPr><p:restoredLeft sz=\"15620\"/><p:restoredTop sz=\"94660\"/></p:normalViewPr><p:gridSpacing cx=\"76200\" cy=\"76200\"/></p:viewPr>")
        put("ppt/tableStyles.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<a:tblStyleLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" def=\"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}\"/>")
        put("ppt/theme/theme1.xml", theme)
        put("ppt/slideMasters/slideMaster1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldMaster \(ns)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(groupProps)</p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """)
        put("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "theme", "../theme/theme1.xml")]))
        put("ppt/slideLayouts/slideLayout1.xml", """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sldLayout \(ns) type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>\(groupProps)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """)
        put("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")]))

        for (i, f) in frames.enumerated() {
            let media = stage.appendingPathComponent("ppt/media/slide\(i + 1).png")
            try? fm.createDirectory(at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? f.png.write(to: media)
            put("ppt/slides/slide\(i + 1).xml", slide(f, cx: cx, cy: cy, scale: Double(cx) / max(1, f.size.width)))
            put("ppt/slides/_rels/slide\(i + 1).xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "image", "../media/slide\(i + 1).png")]))
        }

        try? fm.removeItem(at: dest)
        let r = try? Workspace.run("/usr/bin/zip", ["-X", "-D", "-r", "-q", dest.path, "[Content_Types].xml", "_rels", "docProps", "ppt"], cwd: stage, timeout: 120)
        return r?.status == 0 && fm.fileExists(atPath: dest.path)
    }

    // MARK: Slide XML

    private static func slide(_ f: Frame, cx: Int, cy: Int, scale: Double) -> String {
        var shapes = """
        <p:pic><p:nvPicPr><p:cNvPr id="2" name="Design"/><p:cNvPicPr><a:picLocks noGrp="1" noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>
        """
        let ptPerPx = scale / 12700
        for (k, box) in f.boxes.enumerated() {
            guard let runs = box["runs"] as? [[String: Any]] else { continue }
            let paragraphs = split(runs)
            guard paragraphs.contains(where: { !$0.isEmpty }) else { continue }
            let multi = box["multi"] as? Bool ?? false
            let align = box["align"] as? String ?? "left"
            var x = num(box["x"]), w = num(box["w"])
            if multi {
                x = num(box["blockX"]); w = num(box["blockW"])
            }
            // A little slack: PowerPoint's text metrics differ slightly from WebKit's.
            let slack = max(4, w * 0.03)
            if align == "center" { x -= slack / 2 } else if align == "right" || align == "end" { x -= slack }
            w += slack
            let y = num(box["y"]), h = max(num(box["h"]), 1)
            let lineHeight = (box["lineHeight"] as? Double).map { "<a:lnSpc><a:spcPts val=\"\(Int(($0 * ptPerPx * 100).rounded()))\"/></a:lnSpc>" } ?? ""
            let algn = align == "center" ? "ctr" : (align == "right" || align == "end") ? "r" : align == "justify" ? "just" : "l"
            let body = paragraphs.map { runs -> String in
                let rs = runs.map { run($0, ptPerPx: ptPerPx) }.joined()
                let endSize = Int(((runs.last?["size"] as? Double ?? 16) * ptPerPx * 100).rounded())
                return "<a:p><a:pPr algn=\"\(algn)\">\(lineHeight)</a:pPr>\(rs)<a:endParaRPr lang=\"en-US\" sz=\"\(max(100, endSize))\" dirty=\"0\"/></a:p>"
            }.joined()
            shapes += """
            <p:sp><p:nvSpPr><p:cNvPr id="\(k + 3)" name="Text \(k + 1)"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="\(emu(x, scale))" y="\(emu(y, scale))"/><a:ext cx="\(emu(w, scale))" cy="\(emu(h, scale))"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap="\(multi ? "square" : "none")" lIns="0" tIns="0" rIns="0" bIns="0" rtlCol="0" anchor="t"><a:noAutofit/></a:bodyPr><a:lstStyle/>\(body)</p:txBody></p:sp>
            """
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:sld \(ns)><p:cSld><p:spTree>\(groupProps)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
        """
    }

    /// Runs split into paragraphs at line breaks, with whitespace collapsed at the edges.
    static func split(_ runs: [[String: Any]]) -> [[[String: Any]]] {
        var paras: [[[String: Any]]] = [[]]
        for r in runs {
            if r["br"] as? Bool == true { paras.append([]); continue }
            paras[paras.count - 1].append(r)
        }
        return paras.map { p in
            var p = p
            // Drop whitespace-only runs at either end, then trim the outer edges of the first and last runs.
            while let f = p.first, (f["text"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty { p.removeFirst() }
            while let l = p.last, (l["text"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty { p.removeLast() }
            guard !p.isEmpty else { return [] }
            p[0]["text"] = String((p[0]["text"] as? String ?? "").drop { $0 == " " })
            let last = p.count - 1
            var t = p[last]["text"] as? String ?? ""
            while t.hasSuffix(" ") { t.removeLast() }
            p[last]["text"] = t
            // Collapse doubled spaces between runs.
            for i in 1..<max(1, p.count) where (p[i - 1]["text"] as? String ?? "").hasSuffix(" ") {
                p[i]["text"] = String((p[i]["text"] as? String ?? "").drop { $0 == " " })
            }
            // Whitespace-only runs inherit the neighbour's style; give them a size so they aren't tiny.
            for i in p.indices where p[i]["size"] == nil { p[i]["size"] = p.first { $0["size"] != nil }?["size"] ?? 16 }
            return p
        }
    }

    private static func run(_ r: [String: Any], ptPerPx: Double) -> String {
        let text = r["text"] as? String ?? ""
        guard !text.isEmpty else { return "" }
        let size = Int(((r["size"] as? Double ?? 16) * ptPerPx * 100).rounded())
        var attrs = "lang=\"en-US\" sz=\"\(max(100, min(400_000, size)))\""
        if r["bold"] as? Bool == true { attrs += " b=\"1\"" }
        if r["italic"] as? Bool == true { attrs += " i=\"1\"" }
        if r["underline"] as? Bool == true { attrs += " u=\"sng\"" }
        if let s = r["spacing"] as? Double, abs(s) > 0.05 { attrs += " spc=\"\(Int((s * ptPerPx * 100).rounded()))\"" }
        attrs += " dirty=\"0\""
        var fill = ""
        if let (hex, alpha) = color(r["color"] as? String ?? "") {
            fill = "<a:solidFill><a:srgbClr val=\"\(hex)\">" + (alpha < 1 ? "<a:alpha val=\"\(Int(alpha * 100_000))\"/>" : "") + "</a:srgbClr></a:solidFill>"
        }
        let face = esc(typeface(r["font"] as? String ?? ""))
        return "<a:r><a:rPr \(attrs)>\(fill)<a:latin typeface=\"\(face)\"/><a:cs typeface=\"\(face)\"/></a:rPr><a:t>\(esc(text))</a:t></a:r>"
    }

    /// The first concrete family in a CSS font stack; system stacks map to fonts every Mac and PC has.
    static func typeface(_ stack: String) -> String {
        for raw in stack.split(separator: ",") {
            let f = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let l = f.lowercased()
            if l.isEmpty { continue }
            if ["system-ui", "-apple-system", "blinkmacsystemfont", "ui-sans-serif", "sans-serif", "ui-rounded"].contains(l) || l.hasPrefix("sf pro") { return "Helvetica Neue" }
            if ["serif", "ui-serif"].contains(l) || l.hasPrefix("new york") { return "Georgia" }
            if ["monospace", "ui-monospace"].contains(l) || l.hasPrefix("sf mono") { return "Menlo" }
            return f
        }
        return "Helvetica Neue"
    }

    /// "rgb(58, 47, 94)" or "rgba(…, 0.5)" → ("3A2F5E", 0.5)
    static func color(_ css: String) -> (String, Double)? {
        guard let open = css.firstIndex(of: "("), let close = css.lastIndex(of: ")") else { return nil }
        let parts = css[css.index(after: open)..<close].split { ", /".contains($0) }.compactMap { Double($0) }
        guard parts.count >= 3 else { return nil }
        let alpha = parts.count > 3 ? parts[3] : 1
        return (String(format: "%02X%02X%02X", Int(parts[0].rounded()), Int(parts[1].rounded()), Int(parts[2].rounded())), alpha)
    }

    private static func num(_ v: Any?) -> Double { (v as? Double) ?? Double(v as? Int ?? 0) }
    private static func emu(_ px: Double, _ scale: Double) -> Int { Int((px * scale).rounded()) }

    static func esc(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                // XML 1.0 forbids most control characters.
                if ch.value < 0x20 && ch != "\t" && ch != "\n" && ch != "\r" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    // MARK: Package parts

    private static let ns = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main""#
    private static let groupProps = #"<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>"#

    private static func rels(_ list: [(String, String, String)]) -> String {
        let items = list.map { id, type, target -> String in
            let t = type.hasPrefix("http") ? type : "http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(type)"
            return "<Relationship Id=\"\(id)\" Type=\"\(t)\" Target=\"\(target)\"/>"
        }.joined()
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(items)</Relationships>"
    }

    private static func contentTypes(_ n: Int) -> String {
        let pml = "application/vnd.openxmlformats-officedocument.presentationml"
        let overrides = [
            ("/ppt/presentation.xml", "\(pml).presentation.main+xml"),
            ("/ppt/slideMasters/slideMaster1.xml", "\(pml).slideMaster+xml"),
            ("/ppt/slideLayouts/slideLayout1.xml", "\(pml).slideLayout+xml"),
            ("/ppt/theme/theme1.xml", "application/vnd.openxmlformats-officedocument.theme+xml"),
            ("/ppt/presProps.xml", "\(pml).presProps+xml"),
            ("/ppt/viewProps.xml", "\(pml).viewProps+xml"),
            ("/ppt/tableStyles.xml", "\(pml).tableStyles+xml"),
            ("/docProps/core.xml", "application/vnd.openxmlformats-package.core-properties+xml"),
            ("/docProps/app.xml", "application/vnd.openxmlformats-officedocument.extended-properties+xml"),
        ] + (1...n).map { ("/ppt/slides/slide\($0).xml", "\(pml).slide+xml") }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/>\(overrides.map { "<Override PartName=\"\($0.0)\" ContentType=\"\($0.1)\"/>" }.joined())</Types>
        """
    }

    private static let theme = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Asteral"><a:themeElements>\
    <a:clrScheme name="Asteral"><a:dk1><a:srgbClr val="1F1A2E"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="3A2F5E"/></a:dk2><a:lt2><a:srgbClr val="F7F5F0"/></a:lt2>\
    <a:accent1><a:srgbClr val="A88FE6"/></a:accent1><a:accent2><a:srgbClr val="7CC4CC"/></a:accent2><a:accent3><a:srgbClr val="E8C766"/></a:accent3><a:accent4><a:srgbClr val="E89AAE"/></a:accent4><a:accent5><a:srgbClr val="8FB996"/></a:accent5><a:accent6><a:srgbClr val="8C86A0"/></a:accent6>\
    <a:hlink><a:srgbClr val="6B4FC8"/></a:hlink><a:folHlink><a:srgbClr val="8C86A0"/></a:folHlink></a:clrScheme>\
    <a:fontScheme name="Asteral"><a:majorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Helvetica Neue"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>\
    <a:fmtScheme name="Asteral"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>\
    <a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>\
    <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>\
    <a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme>\
    </a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>
    """
}
