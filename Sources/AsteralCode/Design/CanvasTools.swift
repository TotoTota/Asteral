import AppKit
import AsteralBrand
import SwiftUI
import WebKit

// MARK: Style edits (edits.css)

/// The Edit tool's rules: one per element, keyed by a selector built from the element's position, written to the
/// design's edits.css (loaded last, so they win). No model call: the user's edits are plain CSS.
enum CanvasEdits {
    struct Rule: Equatable {
        var selector: String
        var label: String
        var props: [String: String]
    }

    /// The properties the inspector writes, in the order they're written.
    static let order = ["color", "background-color", "font-size", "font-weight", "line-height", "letter-spacing",
                        "padding", "border-radius", "opacity", "translate", "width", "max-width", "height", "display"]

    static func url(_ d: DesignProject) -> URL { d.folder.appendingPathComponent("edits.css") }

    /// `[data-asteral-frame="2"] > div:nth-of-type(1) > h1:nth-of-type(1)`: the frame number is stamped by the
    /// runtime everywhere (canvas, captures, exports), and the tag:nth-of-type chain survives class changes.
    static func selector(frame: Int, chain: [(String, Int)]) -> String {
        let steps = chain.compactMap { tag, n -> String? in
            let t = tag.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
            return t.isEmpty || n < 1 ? nil : "\(t):nth-of-type(\(n))"
        }
        let root = frame > 0 ? "[data-asteral-frame=\"\(frame)\"]" : "body"
        return ([root] + steps).joined(separator: " > ")
    }

    static func css(_ rules: [Rule]) -> String {
        var out = "/* Style edits made on Asteral's canvas with the Edit tool. Loaded last, so they win over styles.css. */\n"
        for r in rules where !r.props.isEmpty {
            let label = r.label.replacingOccurrences(of: "*/", with: "* /").replacingOccurrences(of: "\n", with: " ")
            let keys = order.filter { r.props[$0] != nil } + r.props.keys.filter { !order.contains($0) }.sorted()
            out += "\n\(r.selector) {\n"
            if !label.isEmpty { out += "  /* \(label) */\n" }
            for k in keys { out += "  \(k): \(r.props[k]!) !important;\n" }
            out += "}\n"
        }
        return out
    }

    /// Reads edits.css back (also after Nova edited it): selectors, the label comment and declarations.
    static func parse(_ css: String) -> [Rule] {
        let comment = try! NSRegularExpression(pattern: #"/\*([\s\S]*?)\*/"#)
        func strip(_ s: String) -> String {
            comment.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        var rules: [Rule] = []
        var rest = Substring(css)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            let selector = strip(String(rest[..<open])).trimmingCharacters(in: .whitespacesAndNewlines)
            let body = String(rest[rest.index(after: open)..<close])
            rest = rest[rest.index(after: close)...]
            guard !selector.isEmpty else { continue }
            var label = ""
            if let m = comment.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)), let r = Range(m.range(at: 1), in: body) {
                label = body[r].trimmingCharacters(in: .whitespaces)
            }
            var props: [String: String] = [:]
            for decl in strip(body).split(separator: ";") {
                let parts = decl.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = parts[1].replacingOccurrences(of: "!important", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty, !value.isEmpty { props[key] = value }
            }
            if let i = rules.firstIndex(where: { $0.selector == selector }) { rules[i].props.merge(props) { $1 } } else {
                rules.append(Rule(selector: selector, label: label, props: props))
            }
        }
        return rules
    }

    static func load(_ d: DesignProject) -> [Rule] {
        (try? String(contentsOf: url(d), encoding: .utf8)).map(parse) ?? []
    }

    /// Writes edits.css; the first time, links it from every HTML page of the design (once).
    static func save(_ rules: [Rule], _ d: DesignProject) {
        try? css(rules).write(to: url(d), atomically: true, encoding: .utf8)
        ensureLinked(d)
    }

    static func ensureLinked(_ d: DesignProject) {
        let pages = ((try? FileManager.default.contentsOfDirectory(atPath: d.folder.path)) ?? []).filter { $0.lowercased().hasSuffix(".html") }
        for name in pages {
            let file = d.folder.appendingPathComponent(name)
            if let html = try? String(contentsOf: file, encoding: .utf8), let linked = link(html) {
                try? linked.write(to: file, atomically: true, encoding: .utf8)
            }
        }
    }

    /// The page with `<link rel="stylesheet" href="edits.css">` at the end of <head>; nil when it already links it.
    static func link(_ html: String) -> String? {
        guard !html.contains("edits.css") else { return nil }
        let tag = "<link rel=\"stylesheet\" href=\"edits.css\">"
        var out = html
        if let r = out.range(of: "</head>", options: .caseInsensitive) { out.replaceSubrange(r, with: tag + "\n</head>") }
        else if let r = out.range(of: "<body", options: .caseInsensitive) { out.insert(contentsOf: tag + "\n", at: r.lowerBound) }
        else { return nil }
        return out
    }

    // MARK: Values

    /// `rgb(12, 34, 56)` or `rgba(…)` as `#0C2238` and its alpha.
    static func hex(_ css: String) -> (String, Double)? {
        if css.hasPrefix("#") { return (css.uppercased(), 1) }
        guard let open = css.firstIndex(of: "("), let close = css.lastIndex(of: ")") else { return nil }
        let p = css[css.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).compactMap { Double($0) }
        guard p.count >= 3 else { return nil }
        let a = p.count > 3 ? p[3] : 1
        return (String(format: "#%02X%02X%02X", Int(p[0].rounded()), Int(p[1].rounded()), Int(p[2].rounded())), a)
    }

    /// The numbers in a CSS value: "24px 32px" → [24, 32].
    static func numbers(_ value: String) -> [Double] {
        value.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0.trimmingCharacters(in: CharacterSet.letters.union(CharacterSet(charactersIn: "%")))) }
    }

    static func fmt(_ v: Double) -> String {
        if v == v.rounded() { return String(Int(v)) }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

/// The element selected with the Edit tool, as the page reported it.
struct CanvasPick: Equatable {
    var frame: Int
    var selector: String
    var label: String
    var isText: Bool
    var rect: CGRect
    var styles: [String: Double]
    var colors: [String: String]
    /// The other selected elements (⇧-click): a change in Properties applies to all of them.
    var also: [Target] = []

    struct Target: Equatable { var selector: String; var label: String }

    /// An element as the page names it: `chain` is its tag:nth-of-type steps from the frame.
    static func target(_ body: [String: Any]) -> Target? {
        guard let chain = body["chain"] as? [[Any]] else { return nil }
        let steps = chain.compactMap { step -> (String, Int)? in
            guard step.count == 2, let tag = step[0] as? String else { return nil }
            return (tag, (step[1] as? Int) ?? Int((step[1] as? Double) ?? 0))
        }
        return Target(selector: CanvasEdits.selector(frame: body["frame"] as? Int ?? 0, chain: steps), label: body["label"] as? String ?? "")
    }

    init?(_ body: [String: Any], zoom: Double) {
        guard let me = Self.target(body) else { return nil }
        frame = body["frame"] as? Int ?? 0
        selector = me.selector
        label = me.label
        also = (body["also"] as? [[String: Any]] ?? []).compactMap(Self.target)
        isText = body["text"] as? Bool ?? false
        func d(_ k: String, _ from: [String: Any] = body) -> Double { (from[k] as? Double) ?? Double(from[k] as? Int ?? 0) }
        rect = CGRect(x: d("x") * zoom, y: d("y") * zoom, width: d("w") * zoom, height: d("h") * zoom)
        let st = body["styles"] as? [String: Any] ?? [:]
        styles = [:]
        for k in ["fontSize", "fontWeight", "lineHeight", "letterSpacing", "paddingV", "paddingH", "radius", "opacity", "width", "height"] { styles[k] = d(k, st) }
        colors = ["color": st["color"] as? String ?? "", "background": st["background"] as? String ?? "", "translate": st["translate"] as? String ?? "none"]
    }
}

/// One row of the layers list.
struct CanvasLayer: Identifiable, Equatable {
    var id: String { selector }
    let selector: String
    let frame: Int
    /// The element's steps as JSON, to send back to the page.
    let chain: String
    let depth: Int
    let kind: String
    let name: String
    let more: Bool
    let hidden: Bool

    init?(_ body: [String: Any]) {
        guard let t = CanvasPick.target(body), let data = try? JSONSerialization.data(withJSONObject: body["chain"] ?? []) else { return nil }
        selector = t.selector
        frame = body["frame"] as? Int ?? 0
        chain = String(decoding: data, as: UTF8.self)
        depth = body["depth"] as? Int ?? 0
        kind = body["kind"] as? String ?? "group"
        name = body["name"] as? String ?? ""
        more = body["more"] as? Bool ?? false
        hidden = body["hidden"] as? Bool ?? false
    }

    var symbol: String {
        switch kind {
        case "heading": return "textformat.size.larger"
        case "text": return "text.alignleft"
        case "image": return "photo"
        case "button": return "button.horizontal"
        case "input": return "character.cursor.ibeam"
        case "link": return "link"
        case "frame": return "rectangle"
        default: return "square.on.square.dashed"
        }
    }

    /// Whether this row holds the element with that selector.
    func contains(_ other: String) -> Bool { other.hasPrefix(selector + " > ") }
}

/// The Edit tool's state: the selected element, the rules and an undo list. Every change is shown live on the
/// canvas and saved to edits.css right away.
@MainActor
final class CanvasEditor: ObservableObject {
    @Published var pick: CanvasPick?
    @Published private(set) var rules: [CanvasEdits.Rule] = []
    @Published private(set) var layers: [CanvasLayer] = []
    @Published private(set) var undoStack: [[CanvasEdits.Rule]] = []
    /// True while text is being edited in the page (⌘Z then belongs to the page).
    private(set) var textEditing = false
    weak var canvas: CanvasModel?
    weak var session: AgentSession?
    private var design: DesignProject?
    private var lastChange: (key: String, at: Date)?
    /// The conversation length when Nova was last told about edits.css (once per message is enough).
    private var notedAt = -1

    func attach(canvas: CanvasModel, design: DesignProject, session: AgentSession) {
        self.canvas = canvas
        self.design = design
        self.session = session
        rules = CanvasEdits.load(design)
    }

    /// edits.css changed on disk (Nova edited it, or a version was restored): read it again and show it.
    func reload() {
        guard let design else { return }
        rules = CanvasEdits.load(design)
        undoStack.removeAll()
        push()
    }

    func handle(_ body: [String: Any]) {
        switch body["type"] as? String {
        case "pick": pick = CanvasPick(body, zoom: Double(canvas?.webView.pageZoom ?? 1))
        case "deselect", "ready": pick = nil; textEditing = false
        case "editing": textEditing = body["on"] as? Bool ?? false
        case "layers": layers = (body["items"] as? [[String: Any]] ?? []).compactMap(CanvasLayer.init)
        case "moved":
            let items = (body["items"] as? [[String: Any]] ?? []).compactMap { i in CanvasPick.target(i).map { ($0, i["props"] as? [String: String] ?? [:]) } }
            apply(items.map { ($0.0, $0.1.mapValues { $0 as String? }) }, key: body["coalesce"] as? Bool == true ? "nudge" : nil)
            canvas?.run("window.__asteralCanvas && __asteralCanvas.refreshSelection()")
        default: break
        }
    }

    func deselect() {
        pick = nil
        canvas?.run("window.__asteralCanvas && __asteralCanvas.clearSelection()")
    }

    func editText() { canvas?.run("window.__asteralCanvas && __asteralCanvas.editSelected()") }

    private var rule: CanvasEdits.Rule? { pick.flatMap { p in rules.first { $0.selector == p.selector } } }

    /// The value the user set for the selected element, if any.
    func value(_ prop: String) -> String? { rule?.props[prop] }
    var hasEdits: Bool { !(rule?.props.isEmpty ?? true) }

    /// Sets (or with nil, removes) one property of the selected element. Quick repeats of the same control
    /// (a slider drag, stepper clicks) are one step to undo.
    func set(_ prop: String, _ value: String?) {
        guard let p = pick else { return }
        let all = [CanvasPick.Target(selector: p.selector, label: p.label)] + p.also
        apply(all.map { ($0, [prop: value]) }, key: p.selector + "|" + prop)
    }

    /// Changes several elements as one step to undo; quick repeats with the same `key` stay one step.
    private func apply(_ changes: [(CanvasPick.Target, [String: String?])], key: String?) {
        var list = rules
        for (t, props) in changes {
            for (prop, value) in props {
                if let i = list.firstIndex(where: { $0.selector == t.selector }) {
                    list[i].props[prop] = value
                    list[i].label = t.label
                    if list[i].props.isEmpty { list.remove(at: i) }
                } else if let value {
                    list.append(CanvasEdits.Rule(selector: t.selector, label: t.label, props: [prop: value]))
                }
            }
        }
        guard list != rules else { return }
        if key == nil || lastChange?.key != key || Date().timeIntervalSince(lastChange?.at ?? .distantPast) > 1.2 { remember() }
        lastChange = key.map { ($0, Date()) }
        rules = list
        persist()
    }

    // MARK: Layers

    func select(_ l: CanvasLayer, adding: Bool) { canvas?.run("window.__asteralCanvas && __asteralCanvas.select(\(l.frame), \(l.chain), \(adding))") }
    func hover(_ l: CanvasLayer?) { canvas?.run("window.__asteralCanvas && __asteralCanvas.hover(\(l?.frame ?? 0), \(l?.chain ?? "null"))") }

    /// The eye in the list: hides an element (or shows one hidden this way) without removing it from the page.
    func toggleHidden(_ l: CanvasLayer) {
        let mine = rules.first { $0.selector == l.selector }?.props["display"] == "none"
        apply([(CanvasPick.Target(selector: l.selector, label: l.name), ["display": mine ? nil : l.hidden ? "revert" : "none"])], key: nil)
        canvas?.run("window.__asteralCanvas && __asteralCanvas.layers()")
    }

    /// Snapshots and tests fill the list without a page.
    func setLayers(_ l: [CanvasLayer]) { layers = l }

    func resetElement() {
        guard let p = pick else { return }
        let all = Set([p.selector] + p.also.map(\.selector))
        guard rules.contains(where: { all.contains($0.selector) }) else { return }
        remember()
        lastChange = nil
        rules.removeAll { all.contains($0.selector) }
        persist()
        canvas?.run("window.__asteralCanvas && __asteralCanvas.refreshSelection()")
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        lastChange = nil
        rules = previous
        persist()
        canvas?.run("window.__asteralCanvas && __asteralCanvas.refreshSelection()")
    }

    private func remember() {
        undoStack.append(rules)
        if undoStack.count > 60 { undoStack.removeFirst() }
    }

    private func persist() {
        guard let design else { return }
        CanvasEdits.save(rules, design)
        push()
        // Nova learns about the edits with the next message, so it keeps them.
        if let session, session.record.messages.count != notedAt {
            notedAt = session.record.messages.count
            session.attachContext("(Note: the user restyled elements directly on the canvas with the Edit tool. Those rules are in edits.css, loaded last with !important. Keep them; when asked to change one of those elements, update or remove its rule in edits.css too.)")
        }
    }

    private func push() {
        guard let data = try? JSONSerialization.data(withJSONObject: [CanvasEdits.css(rules)]) else { return }
        let arg = String(decoding: data, as: UTF8.self).dropFirst().dropLast()
        canvas?.run("window.__asteralCanvas && __asteralCanvas.setEditsCSS(\(arg))")
    }
}

// MARK: Edit inspector

/// The floating "Edit" card for the selected element: type, color, box and position, applied live.
struct EditInspector: View {
    @ObservedObject var editor: CanvasEditor
    let pick: CanvasPick
    /// In the column beside the canvas instead of a card over it.
    var docked = false

    var body: some View {
        if docked { card.frame(maxHeight: .infinity, alignment: .top) } else { card.frame(width: 284).floatingCard() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pick.also.isEmpty ? "Properties" : "\(pick.also.count + 1) elements").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(pick.also.isEmpty ? pick.label : "A change applies to all of them").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button { editor.deselect() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Done (esc)")
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
            Divider().overlay(Palette.hairline)
            // Grows with its rows; scrolls only when the canvas is shorter than the card.
            if docked { ScrollView { controls } } else {
                ViewThatFits(in: .vertical) {
                    controls
                    ScrollView { controls }
                }
            }
            Divider().overlay(Palette.hairline)
            HStack(spacing: 8) {
                if pick.isText, pick.also.isEmpty {
                    Button { editor.editText() } label: { Label("Edit text", systemImage: "character.cursor.ibeam") }
                        .buttonStyle(SecondaryButtonStyle(height: 24)).help("Edit the text (or double-click it)")
                }
                Spacer(minLength: 4)
                Button { editor.undo() } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(editor.canUndo ? Palette.ink2 : Palette.ink3.opacity(0.5)).disabled(!editor.canUndo)
                    .help("Undo the last change")
                Button("Reset") { editor.resetElement() }.buttonStyle(SecondaryButtonStyle(height: 24)).disabled(!editor.hasEdits)
                    .help("Remove your edits to what's selected")
            }
            .padding(.horizontal, 12).frame(height: 44)
        }
    }

    private var controls: some View {
                VStack(alignment: .leading, spacing: 16) {
                    section("Type") {
                        numberRow("Size", value: num("font-size", pick.styles["fontSize"] ?? 16), unit: "px", step: 1, range: 1...400) { set("font-size", px($0)) }
                        row("Weight") {
                            Picker("", selection: Binding(get: { Int(num("font-weight", pick.styles["fontWeight"] ?? 400) / 100) * 100 },
                                                          set: { set("font-weight", String($0)) })) {
                                ForEach(Array(stride(from: 100, through: 900, by: 100)), id: \.self) { Text(Self.weightName($0)).tag($0) }
                            }
                            .labelsHidden().controlSize(.small).frame(width: 128)
                        }
                        numberRow("Line height", value: lineHeight, unit: "×", step: 0.05, range: 0.5...4) { set("line-height", CanvasEdits.fmt(($0 * 100).rounded() / 100)) }
                        numberRow("Letter spacing", value: num("letter-spacing", pick.styles["letterSpacing"] ?? 0), unit: "px", step: 0.5, range: -20...60) { set("letter-spacing", px($0)) }
                    }
                    section("Color") {
                        colorRow("Text", prop: "color", computed: pick.colors["color"] ?? "")
                        colorRow("Background", prop: "background-color", computed: pick.colors["background"] ?? "", clearable: true)
                    }
                    section("Box") {
                        numberRow("Padding ↕", value: padding.0, unit: "px", step: 2, range: 0...600) { set("padding", "\(px($0)) \(px(padding.1))") }
                        numberRow("Padding ↔", value: padding.1, unit: "px", step: 2, range: 0...600) { set("padding", "\(px(padding.0)) \(px($0))") }
                        numberRow("Corner radius", value: num("border-radius", pick.styles["radius"] ?? 0), unit: "px", step: 1, range: 0...999) { set("border-radius", px($0)) }
                        row("Opacity") {
                            Slider(value: Binding(get: { num("opacity", pick.styles["opacity"] ?? 1) }, set: { set("opacity", CanvasEdits.fmt(($0 * 100).rounded() / 100)) }), in: 0...1)
                                .controlSize(.mini).frame(width: 96)
                            Text("\(Int((num("opacity", pick.styles["opacity"] ?? 1) * 100).rounded()))%").font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.ink3).frame(width: 34, alignment: .trailing)
                        }
                    }
                    section("Move and resize") {
                        numberRow("X offset", value: offset.0, unit: "px", step: 1, range: -4000...4000) { set("translate", "\(px($0)) \(px(offset.1))") }
                        numberRow("Y offset", value: offset.1, unit: "px", step: 1, range: -4000...4000) { set("translate", "\(px(offset.0)) \(px($0))") }
                        numberRow("Width", value: num("width", pick.styles["width"] ?? 0), unit: "px", step: 4, range: 0...8000) { set("width", px($0)) }
                        numberRow("Height", value: num("height", pick.styles["height"] ?? 0), unit: "px", step: 4, range: 0...8000) { set("height", px($0)) }
                    }
                }
                .padding(14)
    }

    // MARK: Values

    private func set(_ prop: String, _ value: String?) { editor.set(prop, value) }
    private func px(_ v: Double) -> String { v == 0 ? "0" : CanvasEdits.fmt(v) + "px" }

    /// The user's value for a property when set, else the element's computed one.
    private func num(_ prop: String, _ computed: Double) -> Double {
        editor.value(prop).flatMap { CanvasEdits.numbers($0).first } ?? computed
    }

    private var lineHeight: Double {
        if let v = editor.value("line-height").flatMap({ CanvasEdits.numbers($0).first }) { return v }
        let size = pick.styles["fontSize"] ?? 16, lh = pick.styles["lineHeight"] ?? 0
        return lh > 0 && size > 0 ? (lh / size * 100).rounded() / 100 : 1.2
    }

    private var padding: (Double, Double) {
        if let v = editor.value("padding").map(CanvasEdits.numbers), !v.isEmpty { return (v[0], v.count > 1 ? v[1] : v[0]) }
        return (pick.styles["paddingV"] ?? 0, pick.styles["paddingH"] ?? 0)
    }

    private var offset: (Double, Double) {
        let v = CanvasEdits.numbers(editor.value("translate") ?? pick.colors["translate"] ?? "")
        return (v.first ?? 0, v.count > 1 ? v[1] : 0)
    }

    static func weightName(_ w: Int) -> String {
        let names = [100: "Thin", 200: "Extra light", 300: "Light", 400: "Regular", 500: "Medium", 600: "Semibold", 700: "Bold", 800: "Extra bold", 900: "Black"]
        return "\(w) · \(names[w] ?? "")"
    }

    // MARK: Rows

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Palette.ink3)
            content()
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(label).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 6)
            content()
        }
        .frame(minHeight: 24)
    }

    private func numberRow(_ label: String, value: Double, unit: String, step: Double, range: ClosedRange<Double>, apply: @escaping (Double) -> Void) -> some View {
        row(label) {
            NudgeField(value: value, step: step, range: range, apply: apply)
            Text(unit).font(Typo.caption).foregroundStyle(Palette.ink3).frame(width: 16, alignment: .leading)
        }
    }

    private func colorRow(_ label: String, prop: String, computed: String, clearable: Bool = false) -> some View {
        let css = editor.value(prop) ?? computed
        let parsed = CanvasEdits.hex(css)
        let none = css == "transparent" || (parsed?.1 ?? 1) == 0
        return row(label) {
            Text(none ? "None" : parsed?.0 ?? css).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3).lineLimit(1)
            if clearable && !none {
                Button { set(prop, "transparent") } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("No background")
            }
            ColorPicker("", selection: Binding(get: { none ? .white : Color(hexString: parsed?.0 ?? "") ?? .gray },
                                               set: { set(prop, $0.hexString) }), supportsOpacity: false)
                .labelsHidden().controlSize(.small)
        }
    }
}

/// A number with a stepper: type a value (⏎ applies it) or click the arrows.
private struct NudgeField: View {
    let value: Double
    let step: Double
    let range: ClosedRange<Double>
    let apply: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: $text)
                .textFieldStyle(.plain).font(.system(size: 11.5, design: .monospaced)).multilineTextAlignment(.trailing)
                .focused($focused)
                .padding(.horizontal, 6).frame(width: 58, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.canvas))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused ? Palette.lilacStrong : Palette.hairline))
                .onSubmit(commit)
                .onChange(of: focused) { _, f in if !f { commit() } }
            Stepper("", onIncrement: { apply(min(range.upperBound, value + step)) }, onDecrement: { apply(max(range.lowerBound, value - step)) })
                .labelsHidden().controlSize(.mini)
        }
        .onAppear { text = CanvasEdits.fmt(value) }
        .onChange(of: value) { _, v in if !focused { text = CanvasEdits.fmt(v) } }
    }

    private func commit() {
        guard let v = Double(text.trimmingCharacters(in: CharacterSet.letters.union(.whitespaces))) else { text = CanvasEdits.fmt(value); return }
        let clamped = v.clamped(to: range)
        text = CanvasEdits.fmt(clamped)
        if clamped != value { apply(clamped) }
    }
}

// MARK: Version history

/// Undo and redo for Nova's edit passes: before each message in a design session the design folder is copied to
/// data/code/design-history/<design id>/<n>/ (the last 20 are kept). Restoring copies a version back.
enum DesignHistory {
    struct Entry: Codable, Equatable {
        var n: Int
        var prompt: String
        var date = Date()
    }

    struct Manifest: Codable, Equatable {
        var entries: [Entry] = []
        /// The entry the design was restored to; nil when it shows the latest version.
        var position: Int?
        var next = 1

        var canUndo: Bool { position.map { $0 > 0 } ?? !entries.isEmpty }
        var canRedo: Bool { position != nil }
        /// The message whose changes Undo takes back.
        var undoPrompt: String? { canUndo ? entries[(position ?? entries.count) - 1].prompt : nil }
    }

    static let keep = 20

    static func root(_ d: DesignProject) -> URL {
        CodePaths.data.appendingPathComponent("design-history/\(d.id.uuidString)", isDirectory: true)
    }

    static func manifest(_ d: DesignProject) -> Manifest {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(Manifest.self, from: Data(contentsOf: root(d).appendingPathComponent("history.json")))) ?? Manifest()
    }

    private static func save(_ m: Manifest, _ d: DesignProject) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        try? FileManager.default.createDirectory(at: root(d), withIntermediateDirectories: true)
        try? enc.encode(m).write(to: root(d).appendingPathComponent("history.json"), options: .atomic)
    }

    /// Asteral's own files (comments, screens) and the design's record stay as they are.
    private static func kept(_ name: String) -> Bool { name.hasPrefix(".") || name == "design.json" }

    /// Copies the design's files (not Asteral's working files) from one folder to another.
    private static func copy(_ from: URL, to: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: from.path) where !kept(name) {
            try fm.copyItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
        }
    }

    static let failed = "That version couldn't be restored (is the disk full?). Nothing was changed."

    /// Replaces the design's files with a saved version: copied in full first, so a failure leaves the design as it is.
    private static func restore(_ version: URL, into folder: URL) -> Bool {
        let fm = FileManager.default
        let id = UUID().uuidString.prefix(8)
        let new = folder.appendingPathComponent(".restore-\(id)"), old = folder.appendingPathComponent(".replaced-\(id)")
        defer { try? fm.removeItem(at: new) }
        guard fm.fileExists(atPath: version.path), (try? copy(version, to: new)) != nil,
              (try? fm.createDirectory(at: old, withIntermediateDirectories: true)) != nil else { return false }
        var out: [String] = [], placed: [String] = []
        do {
            for name in try fm.contentsOfDirectory(atPath: folder.path) where !kept(name) {
                try fm.moveItem(at: folder.appendingPathComponent(name), to: old.appendingPathComponent(name)); out.append(name)
            }
            for name in try fm.contentsOfDirectory(atPath: new.path) {
                try fm.moveItem(at: new.appendingPathComponent(name), to: folder.appendingPathComponent(name)); placed.append(name)
            }
        } catch {
            for name in placed { try? fm.moveItem(at: folder.appendingPathComponent(name), to: new.appendingPathComponent(name)) }
            var back = true
            for name in out where (try? fm.moveItem(at: old.appendingPathComponent(name), to: folder.appendingPathComponent(name))) == nil { back = false }
            if back { try? fm.removeItem(at: old) } // otherwise the files stay in the hidden folder
            return false
        }
        try? fm.removeItem(at: old)
        return true
    }

    /// Before a message: saves the design as it is. After an undo, the versions past the restored one are dropped.
    static func snapshot(_ d: DesignProject, prompt: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: d.rootFolder.path) else { return }
        var m = manifest(d)
        let dir = root(d)
        if let p = m.position {
            for e in m.entries[p...] { try? fm.removeItem(at: dir.appendingPathComponent(String(e.n))) }
            m.entries.removeSubrange(p...)
            m.position = nil
        }
        try? fm.removeItem(at: dir.appendingPathComponent("head"))
        let n = m.next
        m.next += 1
        let target = dir.appendingPathComponent(String(n))
        try? fm.removeItem(at: target)
        do { try copy(d.rootFolder, to: target) } catch {
            // Half a version would lose files when restored: none is better.
            try? fm.removeItem(at: target)
            save(m, d)
            return
        }
        let line = prompt.split(separator: "\n").first.map(String.init) ?? prompt
        m.entries.append(Entry(n: n, prompt: line.trimmingCharacters(in: .whitespaces)))
        while m.entries.count > keep {
            try? fm.removeItem(at: dir.appendingPathComponent(String(m.entries.removeFirst().n)))
        }
        save(m, d)
    }

    /// Restores the version before the latest change; returns the note to show, nil when there's nothing to undo.
    static func undo(_ d: DesignProject) -> String? {
        var m = manifest(d)
        guard m.canUndo else { return nil }
        let dir = root(d)
        if m.position == nil {
            // Keep the latest version, so Redo can bring it back.
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("head"))
            do { try copy(d.rootFolder, to: dir.appendingPathComponent("head")) } catch { return failed }
        }
        let p = (m.position ?? m.entries.count) - 1
        guard restore(dir.appendingPathComponent(String(m.entries[p].n)), into: d.rootFolder) else { return failed }
        m.position = p
        save(m, d)
        return "Restored the version before ‘\(short(m.entries[p].prompt))’"
    }

    static func redo(_ d: DesignProject) -> String? {
        var m = manifest(d)
        guard let p = m.position else { return nil }
        let dir = root(d)
        let note: String
        if p + 1 < m.entries.count {
            guard restore(dir.appendingPathComponent(String(m.entries[p + 1].n)), into: d.rootFolder) else { return failed }
            m.position = p + 1
            note = "Restored the version before ‘\(short(m.entries[p + 1].prompt))’"
        } else {
            guard restore(dir.appendingPathComponent("head"), into: d.rootFolder) else { return failed }
            m.position = nil
            note = "Restored the latest version, after ‘\(short(m.entries[p].prompt))’"
        }
        save(m, d)
        return note
    }

    static func short(_ s: String) -> String { s.count > 60 ? s.prefix(58).trimmingCharacters(in: .whitespaces) + "…" : s }

    static func delete(_ d: DesignProject) { try? FileManager.default.removeItem(at: root(d)) }
}

// MARK: Canvas shortcuts

/// ⌘Z and ⇧⌘Z on the canvas (not while typing in a field or editing text on the page).
struct CanvasUndoKeys: ViewModifier {
    let webView: WKWebView
    let isTyping: () -> Bool
    let undo: () -> Void
    let redo: () -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    guard flags == .command || flags == [.command, .shift],
                          event.charactersIgnoringModifiers?.lowercased() == "z",
                          let window = event.window, window === webView.window, window.attachedSheet == nil,
                          !(window.firstResponder is NSText), !isTyping() else { return event }
                    if flags.contains(.shift) { redo() } else { undo() }
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

// MARK: Presenter notes

/// The speaker's view while presenting: the current and next slide, the notes, a clock and a timer.
@MainActor
final class PresenterNotesModel: ObservableObject {
    let title: String
    @Published var index = 0
    @Published var count: Int
    @Published var notes: [String]
    @Published var images: [Int: NSImage] = [:]
    @Published var started = Date()
    @Published var pausedAt: Date?
    @Published var notesSize: CGFloat = 20
    var onGo: (Int) -> Void = { _ in }
    var onExit: () -> Void = {}

    init(title: String, count: Int = 0, notes: [String] = []) {
        self.title = title
        self.count = count
        self.notes = notes
    }

    func elapsed(at now: Date) -> TimeInterval { (pausedAt ?? now).timeIntervalSince(started) }

    func toggleTimer() {
        if let p = pausedAt { started = started.addingTimeInterval(Date().timeIntervalSince(p)); pausedAt = nil } else { pausedAt = Date() }
    }

    func resetTimer() { started = Date(); if pausedAt != nil { pausedAt = started } }
}

struct PresenterNotesView: View {
    @ObservedObject var model: PresenterNotesModel
    private let ink = Color.white
    private let dim = Color.white.opacity(0.55)

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        caption("Current")
                        slide(model.index)
                    }
                    .frame(width: geo.size.width * 0.6)
                    VStack(alignment: .leading, spacing: 8) {
                        caption("Next")
                        if model.index + 1 < max(model.count, 1) { slide(model.index + 1) } else {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05))
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .overlay(Text("End of the deck").font(.system(size: 13, weight: .medium)).foregroundStyle(dim))
                        }
                        HStack {
                            caption("Notes")
                            Spacer()
                            Button { model.notesSize = max(13, model.notesSize - 2) } label: { Image(systemName: "textformat.size.smaller") }
                                .help("Smaller notes")
                            Button { model.notesSize = min(40, model.notesSize + 2) } label: { Image(systemName: "textformat.size.larger") }
                                .help("Larger notes")
                        }
                        .buttonStyle(.plain).foregroundStyle(dim).padding(.top, 10)
                        ScrollView {
                            Text(currentNotes.isEmpty ? "No notes for this slide." : currentNotes)
                                .font(.system(size: model.notesSize)).lineSpacing(model.notesSize * 0.3)
                                .foregroundStyle(currentNotes.isEmpty ? dim : ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.horizontal, 26).padding(.top, 18)
            }
            HStack(spacing: 6) {
                Text("← → or space to move · esc to end the presentation").font(.system(size: 11)).foregroundStyle(dim)
                Spacer()
                Button("End") { model.onExit() }.buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(ink)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .padding(.horizontal, 26).frame(height: 48)
        }
        .background(Color(red: 0.07, green: 0.065, blue: 0.09))
        .environment(\.colorScheme, .dark)
    }

    private var currentNotes: String { model.notes.indices.contains(model.index) ? model.notes[model.index] : "" }

    private var topBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 14) {
                Text(model.count > 0 ? "Slide \(model.index + 1) of \(model.count)" : "Slide \(model.index + 1)")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                Text(model.title).font(.system(size: 12)).foregroundStyle(dim).lineLimit(1)
                Spacer()
                HStack(spacing: 8) {
                    Text(Self.clock(model.elapsed(at: ctx.date)))
                        .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(model.pausedAt == nil ? ink : dim)
                    Button { model.toggleTimer() } label: { Image(systemName: model.pausedAt == nil ? "pause.fill" : "play.fill").frame(width: 24, height: 24) }
                        .help(model.pausedAt == nil ? "Pause the timer" : "Resume the timer")
                    Button { model.resetTimer() } label: { Image(systemName: "arrow.counterclockwise").frame(width: 24, height: 24) }
                        .help("Restart the timer")
                }
                .buttonStyle(.plain).foregroundStyle(dim)
                Rectangle().fill(Color.white.opacity(0.15)).frame(width: 1, height: 20)
                Text(ctx.date, format: .dateTime.hour().minute())
                    .font(.system(size: 16, weight: .medium).monospacedDigit()).foregroundStyle(dim)
            }
            .padding(.horizontal, 26).frame(height: 58)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
        }
    }

    private func caption(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(dim)
    }

    private func slide(_ i: Int) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05))
            if let img = model.images[i] {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(aspect(i), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
    }

    private func aspect(_ i: Int) -> CGFloat {
        guard let s = model.images[i]?.size, s.height > 0 else { return 16 / 9 }
        return s.width / s.height
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// Opens and closes the presenter-notes window next to the presentation (see Presenter).
@MainActor
enum PresenterNotes {
    private(set) static var model: PresenterNotesModel?
    private static var window: NSWindow?
    private static var monitor: Any?
    private static var render: Task<Void, Never>?

    static var isOpen: Bool { window != nil }

    static func open(_ design: DesignProject, onGo: @escaping (Int) -> Void, onExit: @escaping () -> Void) {
        close()
        let m = PresenterNotesModel(title: design.title)
        m.onGo = onGo
        m.onExit = onExit
        model = m
        let host = NSHostingView(rootView: PresenterNotesView(model: m))
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: min(1280, frame.width - 80), height: min(780, frame.height - 80))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.title = "Presenter notes · \(design.title)"
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = host
        // With one display the slides take the whole screen: the notes float over them (drag them aside).
        if NSScreen.screens.count < 2 {
            w.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
            w.level = .floating
        }
        w.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        window = w
        w.orderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let w = window, event.window === w, let m = model else { return event }
            switch event.keyCode {
            case 124, 125, 49, 121: m.onGo(m.index + 1) // → ↓ space page down
            case 123, 126, 116: m.onGo(m.index - 1) // ← ↑ page up
            case 115: m.onGo(0) // home
            case 119: m.onGo(max(0, m.count - 1)) // end
            case 53: m.onExit() // esc
            default: return event
            }
            return nil
        }
        // Slide pictures for the current and next views, rendered once in the background.
        render = Task {
            let r = DesignRenderer()
            let count = await r.frameCount(design)
            if model === m, m.count == 0 { m.count = count }
            let (fw, fh) = design.kind.frameSize
            for i in 0..<count {
                guard !Task.isCancelled, model === m else { return }
                await r.load(design, width: CGFloat(fw), height: CGFloat(fh), fragment: "capture=\(i)")
                if let img = await r.snapshot() { m.images[i] = img }
            }
        }
    }

    /// The presentation is ready: its slide count and notes.
    static func ready(count: Int, notes: [String]) {
        model?.count = count
        model?.notes = notes
    }

    static func show(_ index: Int) { model?.index = index }

    static func close() {
        render?.cancel(); render = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        model = nil
    }
}

// MARK: Self-test

extension CanvasEdits {
    /// `--self-test`: edits.css selectors, round trips and persistence, and the version history.
    static func selfTest(_ check: (Bool, String) -> Void) {
        let sel = selector(frame: 2, chain: [("div", 1), ("h1", 1)])
        check(sel == "[data-asteral-frame=\"2\"] > div:nth-of-type(1) > h1:nth-of-type(1)"
              && selector(frame: 0, chain: [("main", 1), ("section", 3), ("p", 2)]) == "body > main:nth-of-type(1) > section:nth-of-type(3) > p:nth-of-type(2)"
              && selector(frame: 1, chain: []) == "[data-asteral-frame=\"1\"]"
              && !selector(frame: 0, chain: [("h1{color:red}", 1)]).contains("{"),
              "edit tool: selectors from the frame number and a tag:nth-of-type chain, sanitized (\(sel))")
        let rules = [Rule(selector: sel, label: "h1 \"A */ title\"", props: ["color": "#7C61C9", "font-size": "48px", "translate": "0 12px"]),
                     Rule(selector: "body > main:nth-of-type(1)", label: "", props: ["padding": "24px 32px"])]
        let css = css(rules)
        let parsed = parse(css)
        check(parsed.map(\.selector) == rules.map(\.selector) && parsed.map(\.props) == rules.map(\.props) && css.contains("color: #7C61C9 !important;")
              && parsed[0].label == "h1 \"A * / title\"", "edit tool: edits.css round-trips (selectors, values, labels; !important on every value)")
        let html = "<html><head><link rel=\"stylesheet\" href=\"styles.css\"></head><body></body></html>"
        let linked = link(html)
        check(linked?.contains("<link rel=\"stylesheet\" href=\"edits.css\">\n</head>") == true && linked.flatMap(link) == nil,
              "edit tool: edits.css is linked at the end of <head>, once")
        check(hex("rgb(124, 97, 201)")?.0 == "#7C61C9" && hex("rgba(0, 0, 0, 0)")?.1 == 0 && numbers("24px 32px") == [24, 32] && fmt(1.25) == "1.25" && fmt(48) == "48",
              "edit tool: computed colors and numbers are read back")
        check(DesignRuntime.js.contains("data-asteral-frame") && DesignRuntime.js.contains("setEditsCSS") && DesignRuntime.js.contains("dblclick")
              && DesignRuntime.css.contains("aside.notes"), "runtime: frames are numbered, edits show live, double-click edits text, notes are hidden")

        // Persistence and history on a scratch design.
        let d = DesignProject(title: "Self-test", kind: .slides, systemID: "builtin-nebula", sessionID: UUID())
        let fm = FileManager.default
        try? fm.createDirectory(at: d.rootFolder.appendingPathComponent(".asteral"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: d.rootFolder); DesignHistory.delete(d) }
        let page = { (v: String) in try? "<html><head></head><body><section class=\"slide\">\(v)</section></body></html>".write(to: d.entry, atomically: true, encoding: .utf8) }
        let shown = { (try? String(contentsOf: d.entry, encoding: .utf8)) ?? "" }
        page("v1")
        save(rules, d)
        save(rules, d)
        check(load(d).map(\.props) == rules.map(\.props) && load(d).map(\.selector) == rules.map(\.selector) && shown().components(separatedBy: "edits.css").count == 2, "edit tool: rules persist in edits.css and the page links it once")
        try? "[]".write(to: d.rootFolder.appendingPathComponent(".asteral/comments.json"), atomically: true, encoding: .utf8)
        page("v1")
        DesignHistory.snapshot(d, prompt: "Make it blue")
        page("v2")
        DesignHistory.snapshot(d, prompt: "Bigger title\nand more")
        page("v3")
        let u1 = DesignHistory.undo(d)
        let afterUndo = shown()
        _ = DesignHistory.undo(d)
        let first = shown()
        let blocked = DesignHistory.undo(d) == nil
        _ = DesignHistory.redo(d)
        _ = DesignHistory.redo(d)
        let latest = shown()
        check(afterUndo.contains("v2") && u1 == "Restored the version before ‘Bigger title’" && first.contains("v1") && blocked && latest.contains("v3")
              && DesignHistory.manifest(d).position == nil && fm.fileExists(atPath: d.rootFolder.appendingPathComponent(".asteral/comments.json").path),
              "history: undo and redo restore the versions before and after each message; comments stay")
        _ = DesignHistory.undo(d)
        DesignHistory.snapshot(d, prompt: "A new direction")
        let m = DesignHistory.manifest(d)
        check(m.entries.map(\.prompt) == ["Make it blue", "A new direction"] && !m.canRedo && m.canUndo,
              "history: a new message after an undo drops the undone versions")
        for i in 0..<25 { DesignHistory.snapshot(d, prompt: "Pass \(i)") }
        let dirs = ((try? fm.contentsOfDirectory(atPath: DesignHistory.root(d).path)) ?? []).filter { Int($0) != nil }
        check(DesignHistory.manifest(d).entries.count == DesignHistory.keep && dirs.count == DesignHistory.keep, "history: keeps the last \(DesignHistory.keep) versions")
    }
}
