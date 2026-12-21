import AppKit
import Foundation

/// A design system's tokens, structured: tokens.json is the source of truth (color with light and dark values,
/// fonts, type scale, spacing, radii, shadows, motion); tokens.css is generated from it. Exports: CSS variables,
/// JSON, and a Tailwind config.
struct DesignTokens: Codable, Equatable {
    struct Color: Codable, Equatable { var light: String; var dark: String? }
    var color: [String: Color] = [:]
    var font: [String: String] = [:]
    var text: [String: String] = [:]
    var space: [String: String] = [:]
    var radius: [String: String] = [:]
    var shadow: [String: String] = [:]
    var motion: [String: String] = [:]
    /// Custom properties that fit no group, kept as they are.
    var other: [String: String] = [:]

    // MARK: Names

    static let groups = ["color", "font", "text", "space", "radius", "shadow", "motion"]

    /// The CSS custom property for a token: color.bg → --color-bg; shadow.default → --shadow.
    static func variable(_ group: String, _ name: String) -> String {
        group == "shadow" && name == "default" ? "--shadow" : "--\(group)-\(name)"
    }

    /// Natural order: xs, sm, base, md, lg, xl, 2xl…; 1, 2, 10.
    static func order(_ a: String, _ b: String) -> Bool {
        let scale = ["xs", "sm", "base", "md", "lg", "xl", "2xl", "3xl", "4xl", "5xl", "6xl"]
        if let i = scale.firstIndex(of: a), let j = scale.firstIndex(of: b) { return i < j }
        if let x = Double(a), let y = Double(b) { return x < y }
        return a.localizedStandardCompare(b) == .orderedAscending
    }

    /// Every token as (group, name, CSS variable, light value).
    var all: [(group: String, name: String, variable: String, value: String)] {
        var out: [(String, String, String, String)] = []
        for (n, c) in color.sorted(by: { Self.order($0.key, $1.key) }) { out.append(("color", n, Self.variable("color", n), c.light)) }
        for (g, map) in [("font", font), ("text", text), ("space", space), ("radius", radius), ("shadow", shadow), ("motion", motion)] {
            for (n, v) in map.sorted(by: { Self.order($0.key, $1.key) }) { out.append((g, n, Self.variable(g, n), v)) }
        }
        return out
    }

    // MARK: CSS in and out

    /// Reads custom properties from a tokens.css: :root values are light, a prefers-color-scheme: dark block dark.
    static func parse(css: String) -> DesignTokens {
        var t = DesignTokens()
        let decl = try! NSRegularExpression(pattern: #"--([A-Za-z0-9_-]+)\s*:\s*([^;}]+);?"#)
        var dark = ""
        var light = css
        if let r = css.range(of: #"@media\s*\(\s*prefers-color-scheme\s*:\s*dark\s*\)"#, options: .regularExpression) {
            light = String(css[..<r.lowerBound])
            dark = String(css[r.lowerBound...])
        }
        func each(_ s: String, _ f: (String, String) -> Void) {
            for m in decl.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let n = Range(m.range(at: 1), in: s), let v = Range(m.range(at: 2), in: s) else { continue }
                f(String(s[n]), s[v].trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        each(light) { name, value in t.set(name, value) }
        each(dark) { name, value in
            if name.hasPrefix("color-") { let k = String(name.dropFirst(6)); t.color[k, default: Color(light: value)].dark = value }
        }
        return t
    }

    private mutating func set(_ name: String, _ value: String) {
        if name.hasPrefix("color-") { color[String(name.dropFirst(6))] = Color(light: value, dark: color[String(name.dropFirst(6))]?.dark) }
        else if name.hasPrefix("font-") { font[String(name.dropFirst(5))] = value }
        else if name.hasPrefix("text-") { text[String(name.dropFirst(5))] = value }
        else if name.hasPrefix("space-") { space[String(name.dropFirst(6))] = value }
        else if name.hasPrefix("radius-") { radius[String(name.dropFirst(7))] = value }
        else if name == "shadow" { shadow["default"] = value }
        else if name.hasPrefix("shadow-") { shadow[String(name.dropFirst(7))] = value }
        else if name.hasPrefix("motion-") || name.hasPrefix("duration-") || name.hasPrefix("ease-") {
            motion[name.hasPrefix("motion-") ? String(name.dropFirst(7)) : name] = value
        }
        else { other[name] = value }
    }

    func css() -> String {
        var lines = ["/* Generated from tokens.json by Asteral Design. Edit tokens.json (or the style guide), not this file. */", ":root {"]
        for t in all { lines.append("  \(t.variable): \(t.value);") }
        for (n, v) in other.sorted(by: { $0.key < $1.key }) { lines.append("  --\(n): \(v);") }
        lines.append("}")
        let darks = color.filter { $0.value.dark != nil }.sorted { Self.order($0.key, $1.key) }
        if !darks.isEmpty {
            lines.append("@media (prefers-color-scheme: dark) {\n  :root {")
            for (n, c) in darks { lines.append("    \(Self.variable("color", n)): \(c.dark!);") }
            lines.append("  }\n}")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func json() -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(self)) ?? Data("{}".utf8)
    }

    /// A Tailwind config whose theme points at the CSS variables (so dark mode and live edits carry through).
    func tailwind() -> String {
        func block(_ map: [String: String], _ group: String) -> String {
            map.keys.sorted(by: Self.order).map { "        '\($0)': 'var(\(Self.variable(group, $0)))'," }.joined(separator: "\n")
        }
        let colors = color.keys.sorted(by: Self.order).map { "        '\($0)': 'var(\(Self.variable("color", $0)))'," }.joined(separator: "\n")
        let fonts = font.keys.sorted().map { "        '\($0)': ['var(\(Self.variable("font", $0)))']," }.joined(separator: "\n")
        return """
        // Generated by Asteral Design from tokens.json. Include tokens.css in your app so the variables exist.
        /** @type {import('tailwindcss').Config} */
        module.exports = {
          theme: {
            extend: {
              colors: {
        \(colors)
              },
              fontFamily: {
        \(fonts)
              },
              fontSize: {
        \(block(text, "text"))
              },
              spacing: {
        \(block(space, "space"))
              },
              borderRadius: {
        \(block(radius, "radius"))
              },
              boxShadow: {
        \(shadow.keys.sorted().map { "        '\($0 == "default" ? "DEFAULT" : $0)': 'var(\(Self.variable("shadow", $0)))'," }.joined(separator: "\n"))
              },
              transitionDuration: {
        \(motion.filter { $0.value.hasSuffix("ms") || $0.value.hasSuffix("s") }.keys.sorted().map { "        '\($0)': 'var(\(Self.variable("motion", $0)))'," }.joined(separator: "\n"))
              },
            },
          },
        };

        """
    }

    // MARK: Files

    static func file(_ folder: URL) -> URL { folder.appendingPathComponent("tokens.json") }

    static func load(_ folder: URL) -> DesignTokens? {
        guard let data = try? Data(contentsOf: file(folder)) else { return nil }
        return try? JSONDecoder().decode(DesignTokens.self, from: data)
    }

    /// Makes tokens.json the source of truth for a system folder: creates it from tokens.css the first time, and
    /// regenerates tokens.css whenever tokens.json is newer (the builder or the style guide changed it).
    @discardableResult
    static func sync(_ folder: URL) -> DesignTokens? {
        let fm = FileManager.default
        let css = folder.appendingPathComponent("tokens.css")
        func date(_ u: URL) -> Date? { (try? fm.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date }
        if let tokens = load(folder) {
            if let j = date(file(folder)), (date(css) ?? .distantPast) < j {
                try? (tokens.css() + DesignFonts.css(folder)).write(to: css, atomically: true, encoding: .utf8)
            }
            return tokens
        }
        guard let text = try? String(contentsOf: css, encoding: .utf8), !text.isEmpty else { return nil }
        let tokens = parse(css: text)
        try? tokens.json().write(to: file(folder), options: .atomic)
        return tokens
    }

    /// Saves edited tokens: tokens.json, tokens.css, and the copy in every design that uses the system.
    static func save(_ tokens: DesignTokens, system: DesignSystem, designs: [DesignProject]) {
        try? tokens.json().write(to: file(system.folder), options: .atomic)
        let css = tokens.css() + DesignFonts.css(system.folder)
        try? css.write(to: system.folder.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
        for d in designs where d.systemID == system.id {
            try? css.write(to: d.folder.appendingPathComponent("design-system.css"), atomically: true, encoding: .utf8)
        }
        NotificationCenter.default.post(name: .asteralTokensChanged, object: system.id)
    }
}

extension Notification.Name {
    /// object: the design system's id. Open canvases refresh their token stylesheet in place.
    static let asteralTokensChanged = Notification.Name("asteral.tokensChanged")
}

/// Finds values in a design that bypass its tokens (raw hex colors, off-scale spacing, unknown font sizes) and swaps
/// them for the matching token.
enum TokenLint {
    struct Issue: Identifiable, Equatable {
        enum Kind: String { case color = "Raw color", spacing = "Off-scale spacing", fontSize = "Unknown font size" }
        var id: String { "\(file):\(line):\(column):\(value)" }
        let kind: Kind
        let file: String // relative to the design folder
        let line: Int
        let column: Int
        let property: String
        let value: String
        /// The closest token, as var(--…), and whether it's an exact match.
        let suggestion: String?
        let exact: Bool
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var h = hex.trimmingCharacters(in: .whitespaces).lowercased()
        guard h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 || h.count == 4 { h = String(h.prefix(3).flatMap { [$0, $0] }) }
        guard h.count >= 6, let v = UInt32(h.prefix(6), radix: 16) else { return nil }
        return (Double((v >> 16) & 255), Double((v >> 8) & 255), Double(v & 255))
    }

    /// px value of a length (rem and em at 16 px).
    static func px(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        for (unit, f) in [("px", 1.0), ("rem", 16.0), ("em", 16.0)] where t.hasSuffix(unit) {
            return Double(t.dropLast(unit.count)).map { $0 * f }
        }
        return t == "0" ? 0 : nil
    }

    static func scan(folder: URL, tokens: DesignTokens) -> [Issue] {
        let skip: Set<String> = ["design-system.css", "tokens.css", "asteral-runtime.css"]
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { ($0.hasSuffix(".css") || $0.hasSuffix(".html")) && !skip.contains($0) && !$0.hasPrefix("asteral-") }.sorted()
        let colors = tokens.color.compactMap { k, c in rgb(c.light).map { (DesignTokens.variable("color", k), $0) } }
        let spaces = tokens.space.compactMap { k, v in px(v).map { (DesignTokens.variable("space", k), $0) } }
        let sizes = tokens.text.compactMap { k, v in px(v).map { (DesignTokens.variable("text", k), $0) } }
        let decl = try! NSRegularExpression(pattern: #"(?<![-\w])(color|background(?:-color)?|border(?:-[a-z]+)?-?color|border|fill|stroke|outline|box-shadow|margin(?:-[a-z]+)?|padding(?:-[a-z]+)?|gap|row-gap|column-gap|font-size|inset|top|right|bottom|left)\s*:\s*([^;}"]+)"#)
        let hex = try! NSRegularExpression(pattern: #"#[0-9a-fA-F]{3,8}\b"#)
        let length = try! NSRegularExpression(pattern: #"(?<![\w.#-])-?\d*\.?\d+(px|rem|em)\b"#)
        var out: [Issue] = []
        for f in files {
            guard let text = try? String(contentsOf: folder.appendingPathComponent(f), encoding: .utf8) else { continue }
            for (i, line) in text.components(separatedBy: "\n").enumerated() {
                let ns = line as NSString
                for m in decl.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let prop = ns.substring(with: m.range(at: 1)).lowercased()
                    let valueRange = m.range(at: 2)
                    let value = ns.substring(with: valueRange)
                    if prop.contains("color") || ["color", "background", "border", "fill", "stroke", "outline", "box-shadow"].contains(prop) || prop.hasPrefix("border") {
                        for h in hex.matches(in: value, range: NSRange(location: 0, length: (value as NSString).length)) {
                            let raw = (value as NSString).substring(with: h.range)
                            guard let c = rgb(raw) else { continue }
                            let best = colors.min { d($0.1, c) < d($1.1, c) }
                            out.append(Issue(kind: .color, file: f, line: i + 1, column: valueRange.location + h.range.location, property: prop, value: raw,
                                             suggestion: best.map { "var(\($0.0))" }, exact: best.map { d($0.1, c) < 1 } ?? false))
                        }
                    } else {
                        let scale = prop == "font-size" ? sizes : spaces
                        guard !scale.isEmpty, !value.contains("var(") else { continue }
                        for l in length.matches(in: value, range: NSRange(location: 0, length: (value as NSString).length)) {
                            let raw = (value as NSString).substring(with: l.range)
                            guard let v = px(raw), abs(v) > 1 else { continue }
                            if scale.contains(where: { abs($0.1 - abs(v)) < 0.01 }) { continue } // on the scale: fine
                            let best = scale.min { abs($0.1 - abs(v)) < abs($1.1 - abs(v)) }
                            let exact = best.map { abs($0.1 - abs(v)) < 0.01 } ?? false
                            out.append(Issue(kind: prop == "font-size" ? .fontSize : .spacing, file: f, line: i + 1,
                                             column: valueRange.location + l.range.location, property: prop, value: raw,
                                             suggestion: best.map { (v < 0 ? "calc(-1 * var(\($0.0)))" : "var(\($0.0))") }, exact: exact))
                        }
                    }
                }
            }
        }
        return out
    }

    private static func d(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        // Weighted RGB distance ("redmean"): close enough to perception to pick the nearest token.
        let r = (a.0 + b.0) / 2, dr = a.0 - b.0, dg = a.1 - b.1, db = a.2 - b.2
        return ((2 + r / 256) * dr * dr + 4 * dg * dg + (2 + (255 - r) / 256) * db * db).squareRoot() / 3
    }

    /// The file's text with the issue's value replaced by its token (nil if the file moved on).
    static func applied(_ issue: Issue, to text: String) -> String? {
        guard let token = issue.suggestion else { return nil }
        var lines = text.components(separatedBy: "\n")
        guard issue.line <= lines.count else { return nil }
        let line = lines[issue.line - 1] as NSString
        let r = NSRange(location: issue.column, length: (issue.value as NSString).length)
        guard r.location + r.length <= line.length, line.substring(with: r) == issue.value else { return nil }
        lines[issue.line - 1] = line.replacingCharacters(in: r, with: token)
        return lines.joined(separator: "\n")
    }

    /// Several issues in one file, last column first so earlier positions stay valid.
    static func applied(_ issues: [Issue], to text: String) -> String {
        issues.sorted { ($0.line, $0.column) > ($1.line, $1.column) }.reduce(text) { applied($1, to: $0) ?? $0 }
    }

    /// The report section inspect_design adds.
    static func report(_ issues: [Issue]) -> String {
        guard !issues.isEmpty else { return "Tokens: every color, spacing and font size uses the design system's tokens." }
        let lines = issues.prefix(25).map { i in
            "- \(i.file):\(i.line) \(i.property): \(i.value) — \(i.kind.rawValue.lowercased())" + (i.suggestion.map { "; use \($0)\(i.exact ? "" : " (closest)")" } ?? "")
        }
        return "Token issues (\(issues.count)); replace them with the tokens:\n" + lines.joined(separator: "\n") + (issues.count > 25 ? "\n- …" : "")
    }
}
