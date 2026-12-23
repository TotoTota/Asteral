import AppKit
import AsteralBrand
import SwiftUI

enum PaletteKind: Equatable { case files, commands }

/// ⌘P quick open (files, or symbols with "@") and ⇧⌘P command palette.
struct PaletteOverlay: View {
    let kind: PaletteKind
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings
    @State private var query = ""
    @State private var selected = 0
    @State private var files: [String] = []
    @FocusState private var focused: Bool

    struct Row: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let action: () -> Void
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { app.palette = nil }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: kind == .files ? "magnifyingglass" : "command").foregroundStyle(Palette.ink3)
                    TextField(kind == .files ? "Go to file, or @ for symbols" : "Type a command", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Palette.ink)
                        .focused($focused)
                        .onSubmit { run(selected) }
                        .onKeyPress(.downArrow) { selected = min(selected + 1, max(0, rows.count - 1)); return .handled }
                        .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                        .onKeyPress(.escape) { app.palette = nil; return .handled }
                }
                .padding(14)
                Divider().overlay(Palette.hairline)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                                Button { run(i) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: row.symbol).font(.system(size: 12)).foregroundStyle(Palette.ink2).frame(width: 18)
                                        Text(row.title).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                                        Spacer(minLength: 8)
                                        Text(row.detail).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.head)
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(i == selected ? Palette.selection : .clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).id(i)
                            }
                            if rows.isEmpty {
                                Text(kind == .files ? "No matching files" : "No matching commands")
                                    .font(Typo.body).foregroundStyle(Palette.ink3).padding(20)
                            }
                        }
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: selected) { _, i in proxy.scrollTo(i) }
                }
            }
            .frame(width: 620)
            .background(RoundedRectangle(cornerRadius: 14).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.2), radius: 24, y: 8)
            .padding(.top, 90)
        }
        .onAppear {
            focused = true
            if kind == .files, let ws = app.current?.workspace {
                Task.detached { let f = ws.allFiles(limit: 30_000); await MainActor.run { files = f } }
                Task.detached { CodeIndex.for(ws).refresh() }
            }
        }
        .onChange(of: query) { _, _ in selected = 0 }
    }

    private var rows: [Row] { kind == .files ? fileRows : commandRows }

    private var fileRows: [Row] {
        guard let session = app.current else { return [] }
        let root = session.workspace.root
        if query.hasPrefix("@") {
            return CodeIndex.for(session.workspace).symbols(matching: String(query.dropFirst()), limit: 40).map { s in
                Row(id: "\(s.file):\(s.line)", title: s.name, detail: "\(s.kind) · \(s.file):\(s.line)", symbol: "function") {
                    app.openFile(root.appendingPathComponent(s.file), line: s.line)
                }
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        let ranked: [String] = q.isEmpty ? Array(files.prefix(60))
            : files.compactMap { f -> (String, Int)? in
                guard let s = Fuzzy.score(q, f) else { return nil }
                let name = (f as NSString).lastPathComponent
                return (f, s + (Fuzzy.score(q, name) ?? 0) * 2)
            }.sorted { $0.1 > $1.1 }.prefix(60).map(\.0)
        return ranked.map { f in
            Row(id: f, title: (f as NSString).lastPathComponent, detail: (f as NSString).deletingLastPathComponent, symbol: "doc") {
                app.openFile(root.appendingPathComponent(f))
            }
        }
    }

    private var commandRows: [Row] {
        var all: [Row] = [
            Row(id: "new", title: "New session", detail: "⌘N", symbol: "square.and.pencil") { app.newSession() },
            Row(id: "open", title: "Open project…", detail: "⌘O", symbol: "folder") { app.chooseProject() },
            Row(id: "goto", title: "Go to file…", detail: "⌘P", symbol: "doc") { DispatchQueue.main.async { app.palette = .files } },
            Row(id: "search", title: "Search in project", detail: "⇧⌘F", symbol: "text.magnifyingglass") { app.sidePane = .search },
            Row(id: "checks", title: "Run project checks", detail: "Problems", symbol: "exclamationmark.triangle") { app.sidePane = .problems; app.runChecks() },
            Row(id: "files", title: "Show files", detail: "⌥⌘1", symbol: "doc.text") { app.sidePane = .files },
            Row(id: "changes", title: "Review changes", detail: "⌥⌘2", symbol: "plusminus") { app.sidePane = .changes },
            Row(id: "terminal", title: "Show terminal", detail: "⌥⌘3", symbol: "terminal") { app.sidePane = .terminal },
            Row(id: "plan", title: "Show plan", detail: "⌥⌘7", symbol: "checklist") { app.sidePane = .plan },
            Row(id: "tasks", title: "Show background tasks", detail: "⌥⌘9", symbol: "square.stack.3d.up") { app.sidePane = .tasks },
            Row(id: "hide", title: "Show or hide the side panel", detail: "⌥⌘0", symbol: "sidebar.right") { app.togglePanes() },
            Row(id: "auto", title: settings.autocomplete ? "Turn autocomplete off" : "Turn autocomplete on", detail: "Editor", symbol: "text.cursor") {
                settings.autocomplete.toggle()
            },
            Row(id: "nova", title: settings.showNova ? "Hide Nova" : "Show Nova", detail: "Appearance", symbol: "star") { settings.showNova.toggle() },
        ]
        if let s = app.current {
            all += [
                Row(id: "stop", title: "Stop the agent", detail: "⌘.", symbol: "stop.circle") { s.stop() },
                Row(id: "compact", title: "Compact the conversation", detail: "/compact", symbol: "rectangle.compress.vertical") { s.send("/compact") },
                Row(id: "init", title: "Write ASTERAL.md for this project", detail: "/init", symbol: "doc.badge.gearshape") { s.send("/init") },
                Row(id: "review", title: "Review uncommitted changes", detail: "/review", symbol: "checkmark.seal") { s.send("/review") },
            ]
            all += AgentMode.allCases.map { m in Row(id: "mode-\(m.rawValue)", title: "Mode: \(m.title)", detail: m.blurb, symbol: m.symbol) { s.record.mode = m } }
            all += Effort.allCases.map { e in Row(id: "effort-\(e.rawValue)", title: "Effort: \(e.title)", detail: e.blurb, symbol: "gauge.with.dots.needle.50percent") { s.record.effort = e.rawValue; s.save() } }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.compactMap { r in Fuzzy.score(q, r.title).map { (r, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private func run(_ i: Int) {
        let r = rows
        guard r.indices.contains(i) else { return }
        app.palette = nil
        r[i].action()
    }
}
