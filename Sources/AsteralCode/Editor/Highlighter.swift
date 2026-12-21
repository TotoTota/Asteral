import AppKit
import AsteralBrand
import SwiftUI

/// Regex-based syntax highlighting with Nebula-derived colors that keep ≥4.5:1 contrast in both modes.
enum Highlighter {
    struct Language {
        let name: String
        let keywords: Set<String>
        let lineComment: String?
        let blockComment: (String, String)?
        let hashComments: Bool
    }

    static func language(forExtension ext: String) -> Language? {
        switch ext.lowercased() {
        case "swift": return swift
        case "js", "mjs", "cjs", "jsx", "ts", "tsx", "javascript", "typescript": return js
        case "py", "python": return python
        case "rs", "rust": return rust
        case "go": return go
        case "c", "h", "m", "mm", "cpp", "cc", "hpp", "cxx", "objc", "java", "kt", "kts", "cs", "dart", "scala", "php": return cFamily
        case "sh", "bash", "zsh", "fish", "shell", "command": return shell
        case "rb", "ruby": return ruby
        case "json", "jsonc": return json
        case "yml", "yaml", "toml", "ini", "cfg", "conf": return config
        case "html", "xml", "svg", "plist", "vue", "svelte": return markup
        case "css", "scss", "less": return css
        case "sql": return sql
        case "md", "markdown": return nil
        default: return nil
        }
    }

    static func language(for url: URL) -> Language? {
        if ["Makefile", "Dockerfile", ".zshrc", ".bashrc"].contains(url.lastPathComponent) { return shell }
        return language(forExtension: url.pathExtension)
    }

    // MARK: Colors

    static func color(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? Palette.nsHex(dark) : Palette.nsHex(light) }
    }
    static let plain = color(0x3A2F5E, 0xEFEAFB)
    static let keyword = color(0x6B4FB8, 0xC9B8F0)
    static let string = color(0x1B6B73, 0x9FD8DD)
    static let comment = color(0x7F7893, 0x8C86A0)
    static let number = color(0x87620C, 0xF2DC8E)
    static let type = color(0x9C3D5C, 0xF2B8C6)
    static let lineNumber = color(0xA59FB5, 0x6E6880)
    static func colorA(_ light: UInt32, _ la: Double, _ dark: UInt32, _ da: Double) -> NSColor {
        NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? Palette.nsHex(dark, da) : Palette.nsHex(light, la) }
    }
    static let addedFg = color(0x1B4A50, 0xB9E4E8)
    static let addedBg = colorA(0xB9E4E8, 0.45, 0xB9E4E8, 0.13)
    static let removedFg = color(0x6B2737, 0xF4C6CF)
    static let removedBg = colorA(0xF4C6CF, 0.45, 0xF4C6CF, 0.13)

    // MARK: Highlighting

    struct Span { let range: NSRange; let color: NSColor; let italic: Bool }

    static func spans(_ text: String, _ lang: Language?) -> [Span] {
        guard let lang else { return [] }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard ns.length < 400_000 else { return [] }
        var out: [Span] = []
        func add(_ pattern: String, _ color: NSColor, italic: Bool = false, options: NSRegularExpression.Options = []) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for m in re.matches(in: text, range: full) { out.append(Span(range: m.range, color: color, italic: italic)) }
        }
        if !lang.keywords.isEmpty {
            add("\\b(" + lang.keywords.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")\\b", keyword)
        }
        if lang.name != "json" && lang.name != "config" { add("\\b[A-Z][A-Za-z0-9_]*\\b", type) }
        add("\\b(0x[0-9a-fA-F_]+|\\d[\\d_]*(\\.\\d+)?([eE][+-]?\\d+)?)\\b", number)
        if lang.name == "json" || lang.name == "config" { add("\\b(true|false|null|yes|no)\\b", keyword) }
        if lang.name == "markup" { add("</?[A-Za-z][\\w:-]*|/?>", keyword); add("\\b[\\w:-]+(?==)", type) }
        if lang.name == "config" { add("^\\s*[\\w.\\-\"]+(?=\\s*[:=])", keyword, options: .anchorsMatchLines); add("^\\s*\\[[^\\]]+\\]", type, options: .anchorsMatchLines) }
        // Strings after keywords so keywords inside strings get recolored.
        add(#""(?:[^"\\\n]|\\.)*""#, string)
        if lang.name != "rust" { add(#"'(?:[^'\\\n]|\\.)*'"#, string) }
        if lang.name == "js" { add(#"`(?:[^`\\]|\\.)*`"#, string) }
        if lang.name == "python" { add(#"\"\"\"[\s\S]*?\"\"\"|'''[\s\S]*?'''"#, string) }
        if lang.name == "swift" { add(#"\"\"\"[\s\S]*?\"\"\""#, string) }
        // Comments last: they win over everything.
        if let lc = lang.lineComment { add(NSRegularExpression.escapedPattern(for: lc) + ".*$", comment, italic: true, options: .anchorsMatchLines) }
        if lang.hashComments { add("(^|\\s)#(?!!).*$", comment, italic: true, options: .anchorsMatchLines) }
        if let (open, close) = lang.blockComment {
            add(NSRegularExpression.escapedPattern(for: open) + "[\\s\\S]*?" + NSRegularExpression.escapedPattern(for: close), comment, italic: true)
        }
        return out
    }

    static func apply(to storage: NSTextStorage, language: Language?, font: NSFont) {
        let text = storage.string
        let full = NSRange(location: 0, length: storage.length)
        let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        storage.beginEditing()
        storage.setAttributes([.font: font, .foregroundColor: plain], range: full)
        for s in spans(text, language) where NSMaxRange(s.range) <= storage.length {
            storage.addAttribute(.foregroundColor, value: s.color, range: s.range)
            if s.italic { storage.addAttribute(.font, value: italic, range: s.range) }
        }
        storage.endEditing()
    }

    static func attributed(_ code: String, language: Language?) -> AttributedString {
        let m = NSMutableAttributedString(string: code, attributes: [.foregroundColor: plain])
        for s in spans(code, language) where NSMaxRange(s.range) <= m.length {
            m.addAttribute(.foregroundColor, value: s.color, range: s.range)
        }
        return (try? AttributedString(m, including: \.appKit)) ?? AttributedString(code)
    }

    // MARK: Languages

    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }

    static let swift = Language(name: "swift", keywords: words("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in init inout internal is lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while @MainActor @Published @State @Binding @ObservedObject @StateObject @EnvironmentObject @Environment @escaping @main @discardableResult"), lineComment: "//", blockComment: ("/*", "*/"), hashComments: false)
    static let js = Language(name: "js", keywords: words("abstract as async await break case catch class const constructor continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let new null of private protected public readonly return satisfies set static super switch this throw true try type typeof undefined var void while with yield"), lineComment: "//", blockComment: ("/*", "*/"), hashComments: false)
    static let python = Language(name: "python", keywords: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return self try while with yield"), lineComment: nil, blockComment: nil, hashComments: true)
    static let rust = Language(name: "rust", keywords: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"), lineComment: "//", blockComment: ("/*", "*/"), hashComments: false)
    static let go = Language(name: "go", keywords: words("break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var"), lineComment: "//", blockComment: ("/*", "*/"), hashComments: false)
    static let cFamily = Language(name: "c", keywords: words("auto bool break case catch char class const constexpr continue default delete do double else enum explicit extern false final float for friend goto if import inline int interface long namespace new nil null nullptr operator override package private protected public return short signed sizeof static struct super switch template this throw true try typedef typename union unsigned using val var virtual void volatile while fun when object"), lineComment: "//", blockComment: ("/*", "*/"), hashComments: false)
    static let shell = Language(name: "shell", keywords: words("if then else elif fi for while until do done case esac function in return export local readonly set unset source alias echo exit"), lineComment: nil, blockComment: nil, hashComments: true)
    static let ruby = Language(name: "ruby", keywords: words("alias and begin break case class def defined do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield"), lineComment: nil, blockComment: nil, hashComments: true)
    static let json = Language(name: "json", keywords: [], lineComment: "//", blockComment: nil, hashComments: false)
    static let config = Language(name: "config", keywords: [], lineComment: nil, blockComment: nil, hashComments: true)
    static let markup = Language(name: "markup", keywords: [], lineComment: nil, blockComment: ("<!--", "-->"), hashComments: false)
    static let css = Language(name: "css", keywords: words("important media import from to"), lineComment: nil, blockComment: ("/*", "*/"), hashComments: false)
    static let sql = Language(name: "sql", keywords: words("select from where join left right inner outer on group by order having insert into values update set delete create table index primary key foreign references not null and or as distinct limit offset union SELECT FROM WHERE JOIN LEFT RIGHT INNER OUTER ON GROUP BY ORDER HAVING INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE INDEX PRIMARY KEY FOREIGN REFERENCES NOT NULL AND OR AS DISTINCT LIMIT OFFSET UNION"), lineComment: "--", blockComment: ("/*", "*/"), hashComments: false)
}

/// Unified diff rendering shared by tool cards and the Changes tab.
struct DiffView: View {
    let lines: [DiffLine]
    var maxLines = 2000
    /// The Changes view: a "+" on a hovered line adds a comment to it.
    var onComment: ((DiffLine) -> Void)? = nil
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.prefix(maxLines).enumerated()), id: \.offset) { i, l in
                HStack(alignment: .top, spacing: 0) {
                    Text(l.kind == .hunk ? "" : (l.oldLine.map(String.init) ?? ""))
                        .frame(width: 34, alignment: .trailing).foregroundStyle(Color(nsColor: Highlighter.lineNumber))
                    Text(l.kind == .hunk ? "" : (l.newLine.map(String.init) ?? ""))
                        .frame(width: 34, alignment: .trailing).foregroundStyle(Color(nsColor: Highlighter.lineNumber))
                    Text(prefix(l)).frame(width: 16).foregroundStyle(fg(l))
                    Text(l.text.isEmpty ? " " : l.text).foregroundStyle(fg(l)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.vertical, 1)
                .background(bg(l))
                .overlay(alignment: .leading) {
                    if let onComment, hovered == i, l.kind != .hunk {
                        Button { onComment(l) } label: {
                            Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.onPastel)
                                .frame(width: 16, height: 16).background(RoundedRectangle(cornerRadius: 4).fill(Palette.lilacStrong))
                        }
                        .buttonStyle(.plain).help("Comment on this line").padding(.leading, 2)
                    }
                }
                .onHover { inside in if onComment != nil { hovered = inside ? i : (hovered == i ? nil : hovered) } }
            }
            if lines.count > maxLines {
                Text("… \(lines.count - maxLines) more lines").font(Typo.caption).foregroundStyle(Palette.ink3).padding(6)
            }
        }
        .textSelection(.enabled)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.hairline))
    }

    private func prefix(_ l: DiffLine) -> String {
        switch l.kind { case .added: return "+"; case .removed: return "−"; case .context: return " "; case .hunk: return "" }
    }
    private func fg(_ l: DiffLine) -> Color {
        switch l.kind {
        case .added: return Color(nsColor: Highlighter.addedFg)
        case .removed: return Color(nsColor: Highlighter.removedFg)
        case .hunk: return Palette.ink3
        case .context: return Palette.ink2
        }
    }
    private func bg(_ l: DiffLine) -> Color {
        switch l.kind {
        case .added: return Color(nsColor: Highlighter.addedBg)
        case .removed: return Color(nsColor: Highlighter.removedBg)
        case .hunk: return Palette.sidebar
        case .context: return .clear
        }
    }
}
