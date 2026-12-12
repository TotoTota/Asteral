import AppKit
import AsteralBrand
import SwiftUI

// MARK: Project search

struct SearchTab: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var query = ""
    @State private var regex = false
    @State private var caseSensitive = false
    @State private var results: [Workspace.GrepHit] = []
    @State private var error: String?
    @State private var searching = false
    @State private var pending: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.ink3)
                TextField("Search in project", text: $query).textFieldStyle(.plain).font(Typo.body).focused($focused)
                    .onSubmit(search)
                toggle("Aa", on: $caseSensitive, help: "Match case")
                toggle(".*", on: $regex, help: "Regular expression")
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.canvas))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Palette.lilacStrong : Palette.hairline))
            .padding(12)
            if let error { Text(error).font(Typo.caption).foregroundStyle(Palette.roseInk).padding(.horizontal, 14) }
            if !query.isEmpty, !searching {
                Text(results.isEmpty ? "No results" : "\(results.count) result\(results.count == 1 ? "" : "s") in \(Set(results.map(\.file)).count) files\(results.count >= 2000 ? " (capped)" : "")")
                    .font(Typo.caption).foregroundStyle(Palette.ink3).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.0) { file, hits in
                        Text(file).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(Palette.ink)
                            .padding(.top, 8).padding(.horizontal, 14)
                        ForEach(hits, id: \.line) { h in
                            Button { app.openFile(session.workspace.root.appendingPathComponent(h.file), line: h.line) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(h.line)").font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.ink3).frame(width: 40, alignment: .trailing)
                                    Text(h.text.trimmingCharacters(in: .whitespaces)).font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(Palette.ink2).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 3).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in debounce() }
        .onChange(of: regex) { _, _ in search() }
        .onChange(of: caseSensitive) { _, _ in search() }
    }

    private var groups: [(String, [Workspace.GrepHit])] {
        var order: [String] = []
        var map: [String: [Workspace.GrepHit]] = [:]
        for h in results { if map[h.file] == nil { order.append(h.file) }; map[h.file, default: []].append(h) }
        return order.map { ($0, map[$0]!) }
    }

    private func toggle(_ label: String, on: Binding<Bool>, help: String) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(label).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(on.wrappedValue ? Palette.onPastel : Palette.ink3)
                .frame(width: 26, height: 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(on.wrappedValue ? Palette.lilac : .clear))
        }
        .buttonStyle(.plain).help(help)
    }

    private func debounce() {
        pending?.cancel()
        pending = Task { try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled { search() } }
    }

    private func search() {
        let q = query
        guard q.count >= 2 else { results = []; return }
        let pattern = regex ? q : NSRegularExpression.escapedPattern(for: q)
        let ws = session.workspace, ci = !caseSensitive
        searching = true
        Task {
            do {
                let hits = try await Task.detached { try ws.grep(pattern, in: nil, fileGlob: nil, caseInsensitive: ci, maxHits: 2000) }.value
                if q == query { results = hits; error = nil }
            } catch {
                self.error = "Invalid regular expression"
                results = []
            }
            searching = false
        }
    }
}

// MARK: Problems

struct Problem: Identifiable, Hashable {
    enum Severity: String { case error, warning, note }
    var id: String { "\(file):\(line):\(column ?? 0):\(message)" }
    let file: String // absolute
    let line: Int
    let column: Int?
    let severity: Severity
    let message: String
}

/// Turns compiler, type-checker and linter output into problems.
enum ProblemParser {
    private static let rules: [(String, (NSTextCheckingResult, String) -> (String, Int, Int?, Problem.Severity, String)?)] = {
        func g(_ m: NSTextCheckingResult, _ s: String, _ i: Int) -> String? {
            guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: s) else { return nil }
            return String(s[r])
        }
        func sev(_ s: String?) -> Problem.Severity { s?.contains("warn") == true ? .warning : s == "note" ? .note : .error }
        return [
            // clang / swiftc / gcc / go vet:  path:12:5: error: message
            (#"^(\S[^:\n]*):(\d+):(?:(\d+):)?\s*(error|warning|note|fatal error):\s*(.+)$"#, { m, s in
                guard let f = g(m, s, 1), let l = Int(g(m, s, 2) ?? "") else { return nil }
                return (f, l, g(m, s, 3).flatMap(Int.init), sev(g(m, s, 4)), g(m, s, 5) ?? "")
            }),
            // tsc:  src/a.ts(3,7): error TS2322: message
            (#"^(\S[^(\n]*)\((\d+),(\d+)\):\s*(error|warning)\s+(TS\d+):\s*(.+)$"#, { m, s in
                guard let f = g(m, s, 1), let l = Int(g(m, s, 2) ?? "") else { return nil }
                return (f, l, Int(g(m, s, 3) ?? ""), sev(g(m, s, 4)), "\(g(m, s, 6) ?? "") (\(g(m, s, 5) ?? ""))")
            }),
            // ruff / flake8 / eslint unix:  path:3:1: F401 message
            (#"^(\S[^:\n]*):(\d+):(\d+):\s*([A-Z]+\d+)\s+(.+)$"#, { m, s in
                guard let f = g(m, s, 1), let l = Int(g(m, s, 2) ?? "") else { return nil }
                return (f, l, Int(g(m, s, 3) ?? ""), .warning, "\(g(m, s, 5) ?? "") (\(g(m, s, 4) ?? ""))")
            }),
            // go build:  ./main.go:3:2: message
            (#"^(\S[^:\n]*\.go):(\d+):(\d+):\s+(.+)$"#, { m, s in
                guard let f = g(m, s, 1), let l = Int(g(m, s, 2) ?? "") else { return nil }
                return (f, l, Int(g(m, s, 3) ?? ""), .error, g(m, s, 4) ?? "")
            }),
        ]
    }()

    static func parse(_ output: String, root: URL) -> [Problem] {
        var out: [Problem] = []
        let lines = output.components(separatedBy: "\n")
        func resolve(_ f: String) -> String {
            let p = f.hasPrefix("/") ? URL(fileURLWithPath: f) : root.appendingPathComponent(f)
            return p.standardizedFileURL.path
        }
        for (i, line) in lines.enumerated() {
            var matched = false
            for (pattern, build) in rules {
                guard let re = try? NSRegularExpression(pattern: pattern),
                      let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let (f, l, c, s, msg) = build(m, line) else { continue }
                out.append(Problem(file: resolve(f), line: l, column: c, severity: s, message: msg))
                matched = true
                break
            }
            if matched { continue }
            // rustc:  error[E0308]: message  /  --> src/main.rs:4:5
            if let re = try? NSRegularExpression(pattern: #"^(error|warning)(?:\[\w+\])?: (.+)$"#),
               let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let kind = Range(m.range(at: 1), in: line), let msg = Range(m.range(at: 2), in: line) {
                for next in lines[(i + 1)..<min(lines.count, i + 4)] {
                    if let r = next.range(of: #"-->\s*([^:\s]+):(\d+):(\d+)"#, options: .regularExpression) {
                        let parts = next[r].replacingOccurrences(of: "-->", with: "").trimmingCharacters(in: .whitespaces).split(separator: ":")
                        if parts.count >= 3, let l = Int(parts[1]) {
                            out.append(Problem(file: resolve(String(parts[0])), line: l, column: Int(parts[2]),
                                               severity: line[kind] == "warning" ? .warning : .error, message: String(line[msg])))
                        }
                        break
                    }
                }
            }
            // Python traceback: last 'File "x", line N' before an "XError: message" line.
            if let re = try? NSRegularExpression(pattern: #"^(\w+(?:Error|Exception)):\s*(.+)$"#),
               let m = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let k = Range(m.range(at: 1), in: line), let msg = Range(m.range(at: 2), in: line),
               let frame = lines[..<i].last(where: { $0.contains("File \"") && $0.contains(", line ") }),
               let fr = frame.range(of: #"File "([^"]+)", line (\d+)"#, options: .regularExpression) {
                let text = String(frame[fr])
                let file = text.components(separatedBy: "\"")[1]
                let l = Int(text.components(separatedBy: "line ").last ?? "") ?? 1
                out.append(Problem(file: resolve(file), line: l, column: nil, severity: .error, message: "\(line[k]): \(line[msg])"))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }.prefix(500).map { $0 }
    }
}

struct ProblemsTab: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                let errors = app.problems.filter { $0.severity == .error }.count
                let warnings = app.problems.filter { $0.severity == .warning }.count
                if app.checking {
                    ProgressView().controlSize(.small)
                    Text("Running \(session.checks.map(\.name).joined(separator: ", "))…").font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(1)
                } else if let date = app.checkedAt {
                    StatusPill(text: "\(errors) error\(errors == 1 ? "" : "s")", kind: errors > 0 ? .error : .ready)
                    StatusPill(text: "\(warnings) warning\(warnings == 1 ? "" : "s")", kind: warnings > 0 ? .busy : .neutral)
                    Text(date, style: .relative).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
                Spacer()
                if !app.problems.isEmpty {
                    Button("Fix all with agent") { fix(app.problems) }
                        .buttonStyle(PrimaryButtonStyle(height: 24)).disabled(session.running)
                }
                Button("Run checks") { app.runChecks() }.buttonStyle(SecondaryButtonStyle(height: 24))
                    .disabled(app.checking || session.checks.isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider().overlay(Palette.hairline)
            if app.problems.isEmpty && session.checks.isEmpty {
                empty("No checks found", "Asteral Code runs the project's build, type-check or lint commands. Add `.asteral/verify.sh` to choose them.")
            } else if app.problems.isEmpty {
                empty(app.checkedAt == nil ? "Not checked yet" : "No problems",
                      app.checkedAt == nil ? "Run the project's checks to list build and lint problems here." : "The last check found nothing to fix.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(app.problems) { p in row(p) }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func row(_ p: Problem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: p.severity == .error ? "xmark.octagon" : p.severity == .warning ? "exclamationmark.triangle" : "info.circle")
                .foregroundStyle(p.severity == .error ? Palette.roseInk : p.severity == .warning ? Palette.ink2 : Palette.ink3)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.message).font(Typo.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                Text("\(session.relative(p.file)):\(p.line)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            Button("Fix") { fix([p]) }.buttonStyle(SecondaryButtonStyle(height: 22)).disabled(session.running)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { app.openFile(URL(fileURLWithPath: p.file), line: p.line) }
    }

    private func empty(_ title: String, _ body: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal").font(.system(size: 26)).foregroundStyle(Palette.lilacStrong)
            Text(title).font(Typo.title).foregroundStyle(Palette.ink)
            Text(LocalizedStringKey(body)).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fix(_ problems: [Problem]) {
        // The verify loop's format: location, message and the lines around it.
        let list = problems.prefix(40).map { p -> String in
            let all = ((try? String(contentsOfFile: p.file, encoding: .utf8)) ?? "").components(separatedBy: "\n")
            let from = max(1, p.line - 2), to = min(all.count, p.line + 2)
            let snippet = from <= to ? (from...to).map { "\($0 == p.line ? ">" : " ") \($0) | \(all[$0 - 1])" }.joined(separator: "\n") : nil
            return VerifyLoop.feedback(file: session.relative(p.file), line: p.line, message: "\(p.severity.rawValue): \(p.message)", snippet: snippet)
        }.joined(separator: "\n")
        session.send("Fix \(problems.count == 1 ? "this problem" : "these problems") reported by the project's checks, then run the checks again:\n\(list)")
    }
}
