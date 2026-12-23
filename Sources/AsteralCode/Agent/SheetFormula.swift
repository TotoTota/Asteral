import Foundation

// The spreadsheet artifact's formula engine: CSV cells starting with "=" are evaluated like a small spreadsheet
// (arithmetic, comparisons, text joining, A1 references, ranges and the common functions), so a sheet artifact shows
// computed values and the XLSX export keeps the formulas for Excel to recalculate.

/// A cell address, zero-based.
struct CellRef: Hashable, Comparable {
    var row: Int
    var col: Int

    static func < (a: CellRef, b: CellRef) -> Bool { (a.row, a.col) < (b.row, b.col) }

    /// "A", "B" … "Z", "AA" …
    static func columnName(_ i: Int) -> String {
        var n = i + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    var name: String { CellRef.columnName(col) + String(row + 1) }

    /// "B12" or "$B$12".
    init?(_ text: String) {
        var letters = "", digits = ""
        for ch in text.uppercased() where ch != "$" {
            if ch.isLetter, ch.isASCII, digits.isEmpty { letters.append(ch) }
            else if ch.isNumber, ch.isASCII { digits.append(ch) }
            else { return nil }
        }
        guard !letters.isEmpty, letters.count <= 3, let r = Int(digits), r >= 1 else { return nil }
        var c = 0
        for ch in letters.unicodeScalars { c = c * 26 + Int(ch.value) - 64 }
        self.row = r - 1
        self.col = c - 1
    }

    init(row: Int, col: Int) { self.row = row; self.col = col }
}

/// A computed cell.
enum CellValue: Equatable {
    case empty, number(Double), text(String), bool(Bool), error(String)

    var isError: Bool { if case .error = self { return true }; return false }

    /// The value as the grid shows it.
    var display: String {
        switch self {
        case .empty: return ""
        case .number(let d): return SheetFormula.format(d)
        case .text(let s): return s
        case .bool(let b): return b ? "TRUE" : "FALSE"
        case .error(let e): return e
        }
    }
}

enum SheetFormula {
    // MARK: Numbers

    /// A literal cell as a number: "1200", "1,200.50", "-3", "12%", "$40", "€ 9.5".
    static func number(_ raw: String) -> Double? {
        var t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        var scale = 1.0
        if t.hasSuffix("%") { scale = 0.01; t.removeLast() }
        if let f = t.first, "$€£¥".contains(f) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        if t.range(of: #"^[-+]?(\d{1,3}(,\d{3})+|\d+)?(\.\d+)?([eE][-+]?\d+)?$"#, options: .regularExpression) == nil || t.isEmpty || t == "-" || t == "+" { return nil }
        guard let d = Double(t.replacingOccurrences(of: ",", with: "")) else { return nil }
        return d * scale
    }

    private nonisolated(unsafe) static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.maximumFractionDigits = 2
        return f
    }()
    private static let formatLock = NSLock()

    static func format(_ d: Double) -> String {
        guard d.isFinite else { return "#NUM!" }
        if d == d.rounded(), abs(d) < 1e15 { return formatLock.withLock { formatter.string(from: NSNumber(value: d)) } ?? String(Int64(d)) }
        return formatLock.withLock {
            formatter.maximumFractionDigits = abs(d) >= 1 ? 2 : 4
            defer { formatter.maximumFractionDigits = 2 }
            return formatter.string(from: NSNumber(value: d))
        } ?? String(d)
    }

    // MARK: Parsing

    indirect enum Node {
        case number(Double), text(String), bool(Bool)
        case ref(CellRef), range(CellRef, CellRef)
        case call(String, [Node])
        case negate(Node), percent(Node)
        case binary(String, Node, Node)
        case bad(String)
    }

    private enum Token: Equatable { case num(Double), str(String), word(String), op(String), lparen, rparen, comma, colon }

    private static func tokenize(_ s: String) -> [Token]? {
        var out: [Token] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var j = i
                while j < chars.count, chars[j].isNumber || chars[j] == "." { j += 1 }
                if j < chars.count, chars[j] == "e" || chars[j] == "E", j + 1 < chars.count, chars[j + 1].isNumber || "+-".contains(chars[j + 1]) {
                    j += 2
                    while j < chars.count, chars[j].isNumber { j += 1 }
                }
                guard let d = Double(String(chars[i..<j])) else { return nil }
                out.append(.num(d)); i = j; continue
            }
            if c == "\"" {
                var j = i + 1, text = ""
                while j < chars.count {
                    if chars[j] == "\"" {
                        if j + 1 < chars.count, chars[j + 1] == "\"" { text.append("\""); j += 2; continue }
                        break
                    }
                    text.append(chars[j]); j += 1
                }
                guard j < chars.count else { return nil }
                out.append(.str(text)); i = j + 1; continue
            }
            if c.isLetter || c == "$" || c == "_" {
                var j = i
                while j < chars.count, chars[j].isLetter || chars[j].isNumber || chars[j] == "$" || chars[j] == "_" || chars[j] == "." { j += 1 }
                out.append(.word(String(chars[i..<j]))); i = j; continue
            }
            switch c {
            case "(": out.append(.lparen)
            case ")": out.append(.rparen)
            case ",", ";": out.append(.comma)
            case ":": out.append(.colon)
            case "<", ">":
                if i + 1 < chars.count, chars[i + 1] == "=" || (c == "<" && chars[i + 1] == ">") { out.append(.op(String(chars[i...i + 1]))); i += 2; continue }
                out.append(.op(String(c)))
            case "+", "-", "*", "/", "^", "&", "=", "%": out.append(.op(String(c)))
            default: return nil
            }
            i += 1
        }
        return out
    }

    /// The formula after "=" as a tree; `.bad` when it can't be read.
    static func parse(_ formula: String) -> Node {
        guard let tokens = tokenize(formula), !tokens.isEmpty else { return .bad("#ERROR!") }
        var p = Parser(tokens: tokens)
        guard let n = p.comparison(), p.i == tokens.count else { return .bad("#ERROR!") }
        return n
    }

    private struct Parser {
        let tokens: [Token]
        var i = 0
        var peek: Token? { i < tokens.count ? tokens[i] : nil }
        mutating func take(_ t: Token) -> Bool { if peek == t { i += 1; return true }; return false }

        mutating func comparison() -> Node? {
            guard var l = concat() else { return nil }
            while case .op(let o)? = peek, ["=", "<>", "<", ">", "<=", ">="].contains(o) {
                i += 1
                guard let r = concat() else { return nil }
                l = .binary(o, l, r)
            }
            return l
        }
        mutating func concat() -> Node? {
            guard var l = additive() else { return nil }
            while take(.op("&")) { guard let r = additive() else { return nil }; l = .binary("&", l, r) }
            return l
        }
        mutating func additive() -> Node? {
            guard var l = term() else { return nil }
            while case .op(let o)? = peek, o == "+" || o == "-" {
                i += 1
                guard let r = term() else { return nil }
                l = .binary(o, l, r)
            }
            return l
        }
        mutating func term() -> Node? {
            guard var l = power() else { return nil }
            while case .op(let o)? = peek, o == "*" || o == "/" {
                i += 1
                guard let r = power() else { return nil }
                l = .binary(o, l, r)
            }
            return l
        }
        mutating func power() -> Node? {
            guard var l = unary() else { return nil }
            while take(.op("^")) { guard let r = unary() else { return nil }; l = .binary("^", l, r) }
            return l
        }
        mutating func unary() -> Node? {
            if take(.op("-")) { return unary().map { .negate($0) } }
            if take(.op("+")) { return unary() }
            guard var n = primary() else { return nil }
            while take(.op("%")) { n = .percent(n) }
            return n
        }
        mutating func primary() -> Node? {
            guard let t = peek else { return nil }
            i += 1
            switch t {
            case .num(let d): return .number(d)
            case .str(let s): return .text(s)
            case .lparen:
                guard let n = comparison(), take(.rparen) else { return nil }
                return n
            case .word(let w):
                if take(.lparen) {
                    var args: [Node] = []
                    if !take(.rparen) {
                        repeat {
                            // An empty argument (IF(A1,,2)) counts as empty.
                            if peek == .comma || peek == .rparen { args.append(.text("")); continue }
                            guard let a = comparison() else { return nil }
                            args.append(a)
                        } while take(.comma)
                        guard take(.rparen) else { return nil }
                    }
                    return .call(w.uppercased(), args)
                }
                let up = w.uppercased()
                if up == "TRUE" { return .bool(true) }
                if up == "FALSE" { return .bool(false) }
                guard let a = CellRef(w) else { return .bad("#NAME?") }
                if take(.colon) {
                    guard case .word(let w2)? = peek, let b = CellRef(w2) else { return nil }
                    i += 1
                    return .range(CellRef(row: min(a.row, b.row), col: min(a.col, b.col)), CellRef(row: max(a.row, b.row), col: max(a.col, b.col)))
                }
                return .ref(a)
            default: return nil
            }
        }
    }

    // MARK: Evaluating

    /// Evaluates every cell of one sheet (raw CSV cells), with references between cells and cycle detection.
    final class Evaluator {
        let raw: [[String]]
        private var cache: [CellRef: CellValue] = [:]
        private var visiting: Set<CellRef> = []
        private var trees: [CellRef: Node] = [:]

        init(_ raw: [[String]]) { self.raw = raw }

        func rawText(_ r: CellRef) -> String {
            guard r.row >= 0, r.row < raw.count, r.col >= 0, r.col < raw[r.row].count else { return "" }
            return raw[r.row][r.col]
        }

        /// Cells whose result depends on something this can't work out (a function or reference it doesn't know).
        private(set) var unsure: Set<CellRef> = []
        private var sawUnknown = false
        private var depth = 0
        private var tooDeep: CellRef?

        /// Long chains (each row adding to the next) are worked out from their far end in steps, not by recursion:
        /// thousands of nested calls would run out of stack and end the app.
        func value(_ r: CellRef) -> CellValue {
            if depth > 0 { return compute(r) }
            var stack = [r], waiting: Set<CellRef> = [r]
            while let next = stack.last {
                tooDeep = nil
                let v = compute(next)
                if let deeper = tooDeep {
                    if waiting.insert(deeper).inserted { stack.append(deeper) } else { cache[deeper] = .error("#CYCLE!") }
                    continue
                }
                stack.removeLast(); waiting.remove(next)
                if stack.isEmpty { return v }
            }
            return .empty
        }

        private func compute(_ r: CellRef) -> CellValue {
            if let v = cache[r] { if unsure.contains(r) { sawUnknown = true }; return v }
            if tooDeep != nil { return .empty }
            let text = rawText(r)
            let t = text.trimmingCharacters(in: .whitespaces)
            let v: CellValue
            if t.hasPrefix("="), t.count > 1 {
                if visiting.contains(r) { return .error("#CYCLE!") }
                if depth >= 100 { tooDeep = r; return .empty }
                visiting.insert(r); depth += 1
                let outer = sawUnknown
                sawUnknown = false
                let tree = trees[r] ?? SheetFormula.parse(String(t.dropFirst()))
                trees[r] = tree
                let out = eval(tree)
                visiting.remove(r); depth -= 1
                if tooDeep != nil { sawUnknown = outer; return .empty }
                if sawUnknown { unsure.insert(r) }
                sawUnknown = sawUnknown || outer
                // A reference to an empty cell shows 0, as in spreadsheets.
                v = out == .empty ? .number(0) : out
            } else if t.isEmpty {
                v = .empty
            } else if let d = SheetFormula.number(t) {
                v = .number(d)
            } else if t.uppercased() == "TRUE" || t.uppercased() == "FALSE" {
                v = .bool(t.uppercased() == "TRUE")
            } else {
                v = .text(text)
            }
            cache[r] = v
            return v
        }

        /// Every formula cell that ended in an error, in reading order.
        func errors() -> [(CellRef, String)] {
            var out: [(CellRef, String)] = []
            for (r, row) in raw.enumerated() {
                for (c, cell) in row.enumerated() where cell.trimmingCharacters(in: .whitespaces).hasPrefix("=") {
                    let ref = CellRef(row: r, col: c)
                    if case .error(let e) = value(ref) { out.append((ref, e)) }
                }
            }
            return out
        }

        private func cells(_ a: CellRef, _ b: CellRef) -> [CellValue] {
            // Ranges are clipped to the sheet, so A:A-style huge ranges stay cheap.
            let maxRow = min(b.row, raw.count - 1)
            guard maxRow >= a.row else { return [] }
            var out: [CellValue] = []
            for r in a.row...maxRow {
                let maxCol = min(b.col, (raw[r].count) - 1)
                guard maxCol >= a.col else { continue }
                for c in a.col...maxCol { out.append(value(CellRef(row: r, col: c))) }
            }
            return out
        }

        private func num(_ v: CellValue) -> Result<Double, Err> {
            switch v {
            case .number(let d): return .success(d)
            case .bool(let b): return .success(b ? 1 : 0)
            case .empty: return .success(0)
            case .text(let s):
                if s.isEmpty { return .success(0) }
                return SheetFormula.number(s).map { .success($0) } ?? .failure(Err("#VALUE!"))
            case .error(let e): return .failure(Err(e))
            }
        }

        private func truth(_ v: CellValue) -> Result<Bool, Err> {
            switch v {
            case .bool(let b): return .success(b)
            case .text(let s):
                if s.uppercased() == "TRUE" { return .success(true) }
                if s.uppercased() == "FALSE" || s.isEmpty { return .success(false) }
                return .failure(Err("#VALUE!"))
            default: return num(v).map { $0 != 0 }
            }
        }

        private func text(_ v: CellValue) -> String {
            switch v {
            case .number(let d): return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
            default: return v.display
            }
        }

        struct Err: Error { let code: String; init(_ c: String) { code = c } }

        func eval(_ n: Node) -> CellValue {
            switch n {
            case .number(let d): return .number(d)
            case .text(let s): return .text(s)
            case .bool(let b): return .bool(b)
            case .bad(let e): sawUnknown = true; return .error(e) // another sheet, or a syntax this doesn\'t know
            case .ref(let r): return value(r)
            case .range(let a, let b):
                // A range outside a function: a single cell works, more is an error.
                return a == b ? value(a) : .error("#VALUE!")
            case .negate(let x):
                switch num(eval(x)) { case .success(let d): return .number(-d); case .failure(let e): return .error(e.code) }
            case .percent(let x):
                switch num(eval(x)) { case .success(let d): return .number(d / 100); case .failure(let e): return .error(e.code) }
            case .binary(let op, let l, let r):
                let a = eval(l), b = eval(r)
                if case .error = a { return a }
                if case .error = b { return b }
                if op == "&" { return .text(text(a) + text(b)) }
                if ["=", "<>", "<", ">", "<=", ">="].contains(op) { return .bool(compare(op, a, b)) }
                let x: Double, y: Double
                switch (num(a), num(b)) {
                case (.success(let p), .success(let q)): x = p; y = q
                case (.failure(let e), _), (_, .failure(let e)): return .error(e.code)
                }
                switch op {
                case "+": return .number(x + y)
                case "-": return .number(x - y)
                case "*": return .number(x * y)
                case "/": return y == 0 ? .error("#DIV/0!") : .number(x / y)
                case "^": let p = pow(x, y); return p.isFinite ? .number(p) : .error("#NUM!")
                default: return .error("#ERROR!")
                }
            case .call(let name, let args): return call(name, args)
            }
        }

        private func compare(_ op: String, _ a: CellValue, _ b: CellValue) -> Bool {
            let order: Int
            switch (a, b) {
            case (.text(let x), .text(let y)):
                let c = x.localizedCaseInsensitiveCompare(y)
                order = c == .orderedAscending ? -1 : c == .orderedSame ? 0 : 1
            case (.text(let x), .empty): order = x.isEmpty ? 0 : 1
            case (.empty, .text(let y)): order = y.isEmpty ? 0 : -1
            case (.text, _): order = 1 // text sorts after numbers
            case (_, .text): order = -1
            default:
                let x = (try? num(a).get()) ?? 0, y = (try? num(b).get()) ?? 0
                order = x < y ? -1 : x == y ? 0 : 1
            }
            switch op {
            case "=": return order == 0
            case "<>": return order != 0
            case "<": return order < 0
            case ">": return order > 0
            case "<=": return order <= 0
            default: return order >= 0
            }
        }

        /// Arguments flattened: ranges give their cells (`fromRange` true), others their value.
        private func flat(_ args: [Node]) -> [(CellValue, Bool)] {
            args.flatMap { a -> [(CellValue, Bool)] in
                if case .range(let x, let y) = a { return cells(x, y).map { ($0, true) } }
                return [(eval(a), false)]
            }
        }

        /// The numbers in the arguments: cells in ranges count only when they hold numbers; direct values coerce.
        private func numbers(_ args: [Node]) -> Result<[Double], Err> {
            var out: [Double] = []
            for (v, ranged) in flat(args) {
                if case .error(let e) = v { return .failure(Err(e)) }
                if ranged { if case .number(let d) = v { out.append(d) }; continue }
                if case .empty = v { continue }
                switch num(v) { case .success(let d): out.append(d); case .failure(let e): return .failure(e) }
            }
            return .success(out)
        }

        private func call(_ name: String, _ args: [Node]) -> CellValue {
            func wrap(_ r: Result<Double, Err>) -> CellValue {
                switch r { case .success(let d): return d.isFinite ? .number(d) : .error("#NUM!"); case .failure(let e): return .error(e.code) }
            }
            func nums(_ f: ([Double]) -> CellValue) -> CellValue {
                switch numbers(args) { case .success(let a): return f(a); case .failure(let e): return .error(e.code) }
            }
            func arg(_ i: Int) -> CellValue { i < args.count ? eval(args[i]) : .empty }
            func need(_ n: ClosedRange<Int>) -> Bool { n.contains(args.count) }
            switch name {
            case "SUM": return nums { .number($0.reduce(0, +)) }
            case "PRODUCT": return nums { .number($0.reduce(1, *)) }
            case "AVERAGE", "AVG", "MEAN": return nums { $0.isEmpty ? .error("#DIV/0!") : .number($0.reduce(0, +) / Double($0.count)) }
            case "MIN": return nums { .number($0.min() ?? 0) }
            case "MAX": return nums { .number($0.max() ?? 0) }
            case "MEDIAN":
                return nums { a in
                    guard !a.isEmpty else { return .error("#NUM!") }
                    let s = a.sorted(), m = s.count / 2
                    return .number(s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2)
                }
            case "COUNT":
                return .number(Double(flat(args).filter { v, ranged in
                    if case .number = v { return true }
                    if !ranged, case .text(let s) = v { return SheetFormula.number(s) != nil }
                    return false
                }.count))
            case "COUNTA": return .number(Double(flat(args).filter { v, _ in v != .empty && v != .text("") }.count))
            case "IF":
                guard need(2...3) else { return .error("#N/A") }
                switch truth(arg(0)) {
                case .success(let t): return t ? arg(1) : (args.count > 2 ? arg(2) : .bool(false))
                case .failure(let e): return .error(e.code)
                }
            case "IFERROR":
                guard need(2...2) else { return .error("#N/A") }
                let v = arg(0)
                return v.isError ? arg(1) : v
            case "ROUND", "ROUNDUP", "ROUNDDOWN":
                guard need(1...2) else { return .error("#N/A") }
                let digits: Double
                switch num(arg(1)) { case .success(let d): digits = d.rounded(.towardZero); case .failure(let e): return .error(e.code) }
                return wrap(num(arg(0)).map { x in
                    let k = pow(10, digits)
                    let rule: FloatingPointRoundingRule = name == "ROUND" ? .toNearestOrAwayFromZero : name == "ROUNDUP" ? .awayFromZero : .towardZero
                    return (x * k).rounded(rule) / k
                })
            case "ABS": guard need(1...1) else { return .error("#N/A") }; return wrap(num(arg(0)).map(Swift.abs))
            case "SQRT":
                guard need(1...1) else { return .error("#N/A") }
                return wrap(num(arg(0)).flatMap { $0 < 0 ? .failure(Err("#NUM!")) : .success($0.squareRoot()) })
            case "POWER":
                guard need(2...2) else { return .error("#N/A") }
                switch (num(arg(0)), num(arg(1))) {
                case (.success(let x), .success(let y)): return wrap(.success(pow(x, y)))
                case (.failure(let e), _), (_, .failure(let e)): return .error(e.code)
                }
            case "AND", "OR":
                var vals: [Bool] = []
                for (v, ranged) in flat(args) {
                    if ranged, case .empty = v { continue }
                    switch truth(v) { case .success(let b): vals.append(b); case .failure(let e): return .error(e.code) }
                }
                guard !vals.isEmpty else { return .error("#VALUE!") }
                return .bool(name == "AND" ? !vals.contains(false) : vals.contains(true))
            case "NOT":
                guard need(1...1) else { return .error("#N/A") }
                switch truth(arg(0)) { case .success(let b): return .bool(!b); case .failure(let e): return .error(e.code) }
            case "CONCAT", "CONCATENATE":
                var s = ""
                for (v, _) in flat(args) { if case .error = v { return v }; s += text(v) }
                return .text(s)
            case "LEN": guard need(1...1) else { return .error("#N/A") }; return .number(Double(text(arg(0)).count))
            case "UPPER": guard need(1...1) else { return .error("#N/A") }; return .text(text(arg(0)).uppercased())
            case "LOWER": guard need(1...1) else { return .error("#N/A") }; return .text(text(arg(0)).lowercased())
            default: sawUnknown = true; return .error("#NAME?")
            }
        }
    }

    // MARK: Self-test

    static func selfTest(_ check: (Bool, String) -> Void) {
        let rows: [[String]] = [
            ["Item", "Qty", "Price", "Total"],
            ["Beans", "3", "12.50", "=B2*C2"],
            ["Milk", "10", "1.20", "=B3*C3"],
            ["Cups", "200", "$0.05", "=ROUND(B4*C4, 1)"],
            ["Sum", "=SUM(B2:B4)", "=AVERAGE(C2:C4)", "=SUM(D2:D4)"],
            ["", "=IF(D5>40, \"high\", \"low\")", "=MAX(B2:B4)-MIN(B2:B4)", "=D5/0"],
            ["", "=A1&\" list\"", "=COUNT(A1:D4)", "=E9+1"],
            ["", "=B8", "=(1+2)*3^2-4/2", "=-B2+10%"],
            ["", "=FOO(1)", "=1+", "=COUNTA(A1:A8)"],
        ]
        let e = Evaluator(rows)
        func v(_ s: String) -> CellValue { e.value(CellRef(s)!) }
        check(v("D2") == .number(37.5) && v("D3") == .number(12) && v("D4") == .number(10), "sheet: arithmetic with cell references and currency literals")
        check(v("B5") == .number(213) && v("D5") == .number(59.5), "sheet: SUM over ranges, including other formulas")
        if case .number(let avg) = v("C5") { check(abs(avg - 4.5833) < 0.001, "sheet: AVERAGE") } else { check(false, "sheet: AVERAGE") }
        check(v("B6") == .text("high") && v("C6") == .number(197), "sheet: IF with a comparison, MAX and MIN")
        check(v("D6") == .error("#DIV/0!") && v("D7") == .number(1), "sheet: division by zero is an error; empty cells count as 0")
        check(v("B7") == .text("Item list") && v("C7") == .number(9), "sheet: text joining and COUNT counts only numbers")
        check(v("B8") == .error("#CYCLE!") || v("B8").isError, "sheet: a cell referring to itself is a cycle error")
        check(v("C8") == .number(25) && v("D8") == .number(-2.9), "sheet: precedence, powers, unary minus and percent")
        check(v("B9") == .error("#NAME?") && v("C9") == .error("#ERROR!") && v("D9") == .number(5), "sheet: unknown functions and broken formulas are errors; COUNTA")
        // A chain of 5,000 cells, each adding to the one below: no stack overflow, right result.
        let chain = Evaluator((0..<5_000).map { ["=A\($0 + 2)+1"] } + [["1"]])
        check(chain.value(CellRef("A1")!) == .number(5_001), "sheet: long chains of formulas")
        let loop = Evaluator((0..<1_000).map { ["=A\($0 == 999 ? 1 : $0 + 2)+1"] })
        check(loop.value(CellRef("A1")!).isError, "sheet: a long circle of formulas is an error")
        let odd = Evaluator([["=IFERROR(XLOOKUP(1,B1,B1),7)", "2"], ["=A1+1", "=B1+1"], ["=IFERROR(Other!A1,0)", ""]])
        for c in ["A2", "B2", "A3"] { _ = odd.value(CellRef(c)!) }
        check(odd.unsure == [CellRef("A1")!, CellRef("A2")!, CellRef("A3")!], "sheet: results built on unknown functions are marked")
        check(e.errors().map(\.0.name) == ["B8", "D6", "B9", "C9"].sorted { CellRef($0)! < CellRef($1)! }, "sheet: errors are listed in reading order")
        check(CellRef("$AB$12") == CellRef(row: 11, col: 27) && CellRef(row: 0, col: 26).name == "AA1" && CellRef("A0") == nil, "sheet: A1 references")
        check(format(1234567) == "1,234,567" && format(3.14159) == "3.14" && format(0.12346) == "0.1235", "sheet: number display")
        check(number("1,200.5") == 1200.5 && number("12%") == 0.12 && number("1,2") == nil && number("abc") == nil, "sheet: numbers in literal cells")
    }
}
