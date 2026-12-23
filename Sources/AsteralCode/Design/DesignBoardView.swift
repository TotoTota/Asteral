import AppKit
import AsteralBrand
import SwiftUI

/// An open design: its board, or one of its frames on the canvas.
struct DesignWorkspace: View {
    let design: DesignProject
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp
    @State private var board: DesignBoard

    init(design: DesignProject, session: AgentSession) {
        self.design = design
        self.session = session
        _board = State(initialValue: DesignBoard.load(design))
    }

    var body: some View {
        Group {
            if let f = board.frames.first(where: { $0.id == app.openFrame }) {
                DesignCanvas(design: design.at(f, on: board), session: session, base: design, board: board, frame: f).id("\(design.id)-\(f.id)")
            } else {
                DesignBoardView(design: design, session: session, board: $board)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .asteralBoardChanged)) { n in
            if n.object as? String == design.id.uuidString { reload() }
        }
        .onChange(of: session.filesVersion) { _, _ in reload() }
        .onChange(of: session.running) { _, running in
            guard !running else { return }
            // After a turn: options take their names from their pages, and what changed gets a quiet layout check.
            var b = DesignBoard.load(design)
            if b.nameOptions(design) { b.save(design) }
            let touched = session.design?.touched ?? []
            FrameChecker.shared.check(b.frames.filter { touched.contains($0.id) }.map { design.at($0, on: b) })
            reload()
        }
    }

    private func reload() { let b = DesignBoard.load(design); if b != board { board = b } }
}

/// The board: every frame of the design at a glance. Click selects, double-click opens, drag arranges.
struct DesignBoardView: View {
    let design: DesignProject
    @ObservedObject var session: AgentSession
    @Binding var board: DesignBoard
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @ObservedObject private var thumbs = DesignThumbnails.shared

    @State private var filter: String?
    /// nil fits the board to the window.
    @State private var zoom: Double?
    @State private var pinch: Double = 1
    @State private var room: CGSize = .zero
    @State private var selected: String?
    @State private var moving: (id: String, by: CGSize)?
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: BoardFrame?
    @State private var issues: String?
    @State private var ask: Ask?
    @State private var askText = ""
    @State private var askKind: DesignKind = .landing
    @State private var refresh: Task<Void, Never>?
    @FocusState private var askFocused: Bool

    enum Ask { case options, frame }

    private var groups: [String] { var out: [String] = []; for f in board.frames where !out.contains(f.group) { out.append(f.group) }; return out }
    /// While a kind is picked, its frames close up in rows; the board's own arrangement stays as it is.
    private var shown: [BoardFrame] {
        guard let filter, groups.count > 1 else { return board.frames }
        var b = DesignBoard(frames: board.frames.filter { $0.group == filter })
        b.arrange()
        return b.frames
    }
    private var bounds: CGSize {
        CGSize(width: (shown.map { $0.x + $0.size.width }.max() ?? 0), height: (shown.map { $0.y + $0.size.height }.max() ?? 0))
    }
    private var fit: Double { bounds.width > 0 ? max(0.3, min(1.1, (room.width - 112) / bounds.width)) : 1 }
    private var scale: Double { ((zoom ?? fit) * pinch).clamped(to: 0.2...2.5) }
    private var busy: Bool { session.running || engine.state != .ready }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { selected = nil; renaming = nil; issues = nil }
                        ForEach(shown) { card($0) }
                    }
                    .frame(width: max(geo.size.width, bounds.width * scale + 112), height: max(geo.size.height, bounds.height * scale + 170), alignment: .topLeading)
                }
                .onAppear { room = geo.size }
                .onChange(of: geo.size) { _, s in room = s }
            }
            .background(Palette.sidebar)
            .gesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in zoom = scale; pinch = 1 })
            .overlay(alignment: .bottom) { if let ask { askCard(ask).padding(.bottom, 18).transition(.move(edge: .bottom).combined(with: .opacity)) } else if board.choosing, !session.running { hint } }
            .animation(.easeOut(duration: 0.16), value: ask)
        }
        .onAppear { refreshPictures() }
        .onChange(of: board) { _, _ in refreshPictures() }
        .onChange(of: session.filesVersion) { _, _ in refreshPictures(after: 0.7) }
        .onDeleteCommand { if let f = board.frames.first(where: { $0.id == selected }), f.id != BoardFrame.main { deleting = f } }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete frame", role: .destructive) { if let f = deleting { delete(f) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text(deleting?.view == nil ? "Undo in the ⋯ menu brings it back." : "Only this view goes; the page stays.") }
    }

    private func refreshPictures(after delay: Double = 0) {
        refresh?.cancel()
        refresh = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            if !Task.isCancelled { thumbs.refresh(board.frames.map { design.at($0, on: board) }) }
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            if groups.count > 1 {
                HStack(spacing: 4) {
                    chip("All", nil)
                    ForEach(groups, id: \.self) { chip($0, $0) }
                }
            } else {
                Text(board.frames.count == 1 ? "1 frame" : "\(board.frames.count) frames").font(Typo.label).foregroundStyle(Palette.ink2)
            }
            Spacer(minLength: 8)
            if session.running, board.frames.contains(where: { isEmpty($0) }) {
                ProgressView().controlSize(.mini)
                Text("Nova is drawing…").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            Menu {
                Button("Three options…") { open(.options) }.disabled(busy)
                Button("New frame…") { open(.frame) }.disabled(busy)
                let pages = board.frames.filter { $0.kind.isScrollingPage && $0.view == nil }
                if !pages.isEmpty {
                    Divider()
                    ForEach(pages.prefix(6)) { f in Button("Show “\(f.name)” on a phone") { addView(f, 390) } }
                }
            } label: { Label("Add", systemImage: "plus").font(Typo.label).foregroundStyle(Palette.ink).padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Menu {
                Button("Fit") { zoom = nil }
                Divider()
                ForEach([0.5, 0.75, 1.0, 1.5, 2.0], id: \.self) { z in Button("\(Int(z * 100))%") { zoom = z } }
            } label: {
                Text("\(Int((scale * 100).rounded()))%").font(Typo.caption.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink2)
                    .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Zoom")
            Menu {
                let h = DesignHistory.manifest(design)
                Button(h.undoPrompt.map { "Undo ‘\(DesignHistory.short($0))’" } ?? "Undo") { restore(forward: false) }.disabled(!h.canUndo || session.running)
                Button("Redo") { restore(forward: true) }.disabled(!h.canRedo || session.running)
                Divider()
                Button("Tidy up") { var b = board; b.arrange(); b.save(design); board = b }
                Button("Download project as .zip…") { zip() }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([design.entry]) }
                Divider()
                Button("Duplicate") { app.duplicate(design: design, open: true) }
                Button("Duplicate as template") { app.saveAsTemplate(design) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink2).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More")
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(Palette.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle()).gesture(WindowDragGesture())
    }

    private func chip(_ title: String, _ g: String?) -> some View {
        Button { filter = g } label: {
            Text(title).font(Typo.label).foregroundStyle(filter == g ? Palette.onPastel : Palette.ink2)
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(filter == g ? Palette.lilac : .clear)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(filter == g ? .isSelected : [])
    }

    private var hint: some View {
        Text("Pick the direction you like and Nova finishes that one. Or say what to mix.")
            .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.canvas)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(Palette.ink.opacity(0.88))).padding(.bottom, 16)
            .allowsHitTesting(false)
    }

    // MARK: A frame

    private func isEmpty(_ f: BoardFrame) -> Bool { DesignBoard.isEmpty(DesignBoard.folder(f.view ?? f.id, design)) }

    private func card(_ f: BoardFrame) -> some View {
        let w = f.size.width * scale, h = f.size.height * scale
        let on = selected == f.id
        let page = design.at(f, on: board)
        let empty = isEmpty(f)
        let passed = f.option == true && board.frames.contains { $0.picked == true }
        let by = moving?.id == f.id ? moving!.by : .zero
        return VStack(alignment: .leading, spacing: 7) {
            label(f, page: page).frame(width: w, alignment: .leading)
            ZStack {
                Palette.surface
                if let url = DesignThumbnails.picture(page) {
                    Thumbnail(path: url.path, maxPixels: 1100, fill: true).id("\(url.path)#\(thumbs.version)")
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: f.kind.symbol).font(.system(size: 22, weight: .light))
                        Text(empty ? (session.running ? (drawingNow(f) ? "Drawing…" : "Next") : "Empty") : "").font(Typo.caption)
                    }
                    .foregroundStyle(Palette.ink3)
                }
            }
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Palette.lilacStrong : Palette.hairline, lineWidth: on ? 2 : 1))
            .shadow(color: .black.opacity(by == .zero ? 0.07 : 0.16), radius: by == .zero ? 8 : 16, y: 3)
            .opacity(passed ? 0.5 : 1)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { app.show(frame: f.id) }
            .simultaneousGesture(TapGesture().onEnded { selected = f.id; issues = nil })
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .onChanged { if filter == nil { selected = f.id; moving = (f.id, $0.translation) } }
                .onEnded { move(f, $0.translation) })
            HStack(spacing: 6) {
                if f.option == true, !empty, !passed {
                    Button("Pick this one") { app.pick(f, of: design) }.buttonStyle(PrimaryButtonStyle(height: 26)).disabled(busy)
                }
                if on || (f.option == true && !empty && !passed) { Button("Open") { app.show(frame: f.id) }.buttonStyle(SecondaryButtonStyle(height: 26)) }
            }
            .frame(height: 26)
        }
        .offset(x: 56 + f.x * scale + by.width, y: 40 + f.y * scale + by.height)
        .zIndex(on ? 1 : 0)
        .contextMenu { menu(f, page: page) }
        .accessibilityElement(children: .contain).accessibilityLabel("Frame \(f.name)")
        .accessibilityAction(named: "Open") { app.show(frame: f.id) }
    }

    /// The first empty option is the one being drawn; the others wait.
    private func drawingNow(_ f: BoardFrame) -> Bool { board.frames.first { isEmpty($0) }?.id == f.id }

    private func label(_ f: BoardFrame, page: DesignProject) -> some View {
        HStack(spacing: 6) {
            if renaming == f.id {
                TextField("Name", text: $newName).textFieldStyle(.plain).font(Typo.label.weight(.semibold)).onSubmit { rename(f) }
                    .onExitCommand { renaming = nil }
            } else {
                Text(f.name).font(Typo.label.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    .onTapGesture(count: 2) { newName = f.name; renaming = f.id }
            }
            if f.picked == true { Text("Picked").font(.system(size: 10, weight: .semibold)).fixedSize().foregroundStyle(Palette.onPastel).padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(Palette.lilac)) }
            Spacer(minLength: 2)
            if f.view == nil, let c = FrameCheck.load(page.folder), !c.issues.isEmpty {
                IssueBadge(count: c.issues.count) { issues = issues == f.id ? nil : f.id }
                    .popover(isPresented: Binding(get: { issues == f.id }, set: { if !$0 { issues = nil } }), arrowEdge: .bottom) {
                        IssueList(issues: c.issues, busy: busy) { issues = nil; fix(f, c.issues) }
                    }
            }
            if f.size.width * scale > 210 { Text(f.device ?? f.kind.title).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).fixedSize() }
        }
        .frame(height: 18)
    }

    @ViewBuilder private func menu(_ f: BoardFrame, page: DesignProject) -> some View {
        Button("Open") { app.show(frame: f.id) }
        if f.option == true { Button("Pick this one") { app.pick(f, of: design) }.disabled(busy) }
        Button("Rename") { newName = f.name; renaming = f.id }
        if f.view == nil { Button("Duplicate") { var b = board; if b.duplicate(f, design) != nil { b.save(design); board = b } } }
        if f.kind.isScrollingPage {
            Divider()
            Button("Show on a phone") { addView(f, 390) }
            Button("Show on a tablet") { addView(f, 834) }
        }
        Divider()
        Button("Open in browser") { NSWorkspace.shared.open(page.entry) }
        if f.id != BoardFrame.main { Button("Delete…", role: .destructive) { deleting = f } }
    }

    // MARK: Changes

    private func move(_ f: BoardFrame, _ by: CGSize) {
        moving = nil
        guard filter == nil, let i = board.frames.firstIndex(where: { $0.id == f.id }) else { return }
        var b = board
        b.frames[i].x = max(0, ((f.x + by.width / scale) / 8).rounded() * 8)
        b.frames[i].y = max(0, ((f.y + by.height / scale) / 8).rounded() * 8)
        board = b
        b.save(design)
    }

    private func rename(_ f: BoardFrame) {
        defer { renaming = nil }
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = board.frames.firstIndex(where: { $0.id == f.id }) else { return }
        var b = board
        b.frames[i].name = String(n.prefix(60))
        board = b
        b.save(design)
    }

    private func addView(_ f: BoardFrame, _ width: Int) {
        var b = board
        selected = b.addView(of: f, width: width).id
        board = b
        b.save(design)
    }

    private func delete(_ f: BoardFrame) {
        guard !session.running else { return }
        DesignHistory.snapshot(design, prompt: "Delete \(f.name)")
        var b = board
        b.remove(f, design)
        board = b
        b.save(design)
    }

    private func fix(_ f: BoardFrame, _ list: [String]) {
        session.attachContext("(This is about the frame “\(f.name)”: \(DesignBoard.path(f))index.html.)")
        session.send("Fix these layout problems in \(f.name):\n" + list.map { "- \($0)" }.joined(separator: "\n"))
    }

    private func restore(forward: Bool) {
        guard let note = forward ? DesignHistory.redo(design) : DesignHistory.undo(design) else { return }
        session.attachContext("(Note: the user restored the design's files: \(note). Read the files again before editing them.)")
        NotificationCenter.default.post(name: .asteralBoardChanged, object: design.id.uuidString)
        refreshPictures()
    }

    private func zip() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = design.title.safeFileName + ".zip"
        if panel.runModal() == .OK, let url = panel.url { _ = DesignRenderer.zip(design, to: url) }
    }

    // MARK: Asking for options or a frame

    private func open(_ a: Ask) { askText = ""; askKind = design.kind == .landing ? .social : .landing; ask = a; DispatchQueue.main.async { askFocused = true } }

    private func askCard(_ a: Ask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(a == .options ? "Three options" : "New frame").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                if a == .frame {
                    Picker("Kind", selection: $askKind) { ForEach(DesignKind.allCases.filter { $0 != .motion }) { Text($0.title).tag($0) } }.labelsHidden().controlSize(.small).fixedSize()
                }
                Button { ask = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(a == .options ? "What should they explore?" : "What goes in it?", text: $askText, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body).lineLimit(1...4).focused($askFocused).onSubmit { submit(a) }
                Button(a == .options ? "Draw them" : "Add") { submit(a) }.buttonStyle(PrimaryButtonStyle(height: 26))
                    .disabled(busy || askText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14).frame(width: 460).floatingCard()
    }

    private func submit(_ a: Ask) {
        let text = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        ask = nil
        guard a == .frame else { return app.drawOptions(design, brief: text) }
        var b = board
        let f = b.add(design, name: text.split(separator: " ").prefix(4).joined(separator: " "), kind: askKind, system: app.systems.first { $0.id == design.systemID })
        board = b
        b.save(design)
        app.markFrames(design, [f])
        session.attachContext("(I added an empty \(f.kind.title.lowercased()) frame “\(f.name)” to the board. Draw this in frames/\(f.id)/ (index.html and styles.css), "
            + "matching the look of the design's other frames.\n\n\(DesignPrompt.contract(f.kind)))")
        session.send(text)
    }
}

/// How many layout problems the quiet check found.
struct IssueBadge: View {
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 8.5))
                Text("\(count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(Palette.roseInk).padding(.horizontal, 6).frame(height: 17)
            .background(Capsule().fill(Palette.rose.opacity(0.6))).contentShape(Capsule())
        }
        .buttonStyle(.plain).help("\(count) layout problem\(count == 1 ? "" : "s") found")
        .accessibilityLabel("\(count) layout problems")
    }
}

struct IssueList: View {
    let issues: [String]
    let busy: Bool
    let fix: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, t in Text(t).font(Typo.caption).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Fix", action: fix).buttonStyle(PrimaryButtonStyle(height: 24)).disabled(busy) }
        }
        .padding(14).frame(width: 330)
    }
}
