import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// The app's layout shell (docs/COWORK_REDESIGN.md): a Cowork · Design · Code switch in the title bar, one sidebar
// with the same shape in every mode (New, Search, Projects, Artifacts, More; Pinned; Recents; Nova), and the mode's
// screen or a page in the main area.

/// The three modes in the title-bar switch.
enum AppMode: String, CaseIterable, Identifiable {
    case cowork, design, code
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cowork: return "Cowork"
        case .design: return "Design"
        case .code: return "Code"
        }
    }

    var symbol: String {
        switch self {
        case .cowork: return "bubble.left"
        case .design: return "paintpalette"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var newTitle: String {
        switch self {
        case .cowork: return "New task"
        case .design: return "New design"
        case .code: return "New session"
        }
    }
}

/// A page that replaces the mode's screen until a mode or an item is picked.
enum ShellPage: Hashable {
    enum Artifacts: Hashable { case pages, documents, images }
    case projects, project(String), artifacts(Artifacts), dashboard, customize, duo, imagine
}

// MARK: Navigation

extension CodeApp {
    var mode: AppMode {
        if area == .design { return .design }
        return space == .cowork ? .cowork : .code
    }

    func switchMode(_ m: AppMode) {
        page = nil
        switch m {
        case .cowork:
            area = .code
            space = .cowork
            reloadCowork()
        case .design:
            space = nil
            enterDesign()
        case .code:
            space = nil
            area = .code
        }
    }

    /// ⌘N and the sidebar's New row: a new task, design or session in the current mode.
    func newInMode() {
        let m = mode
        page = nil
        switch m {
        case .cowork:
            coworkCurrent = nil
            coworkPage = nil
            homeKind = .cowork
        case .design:
            showNewDesign = true
        case .code:
            if project == nil { chooseProject() } else { newSession() }
        }
    }

    /// Back to the mode's own screen (from a page, or from a Library action that returns to the session).
    func backToSession() { page = nil }

    /// Opens a sidebar item in its mode.
    func open(_ item: ShellItem) {
        switch item.kind {
        case .code:
            space = nil
            area = .code
            page = nil
            if let p = item.folder, project?.path != p { open(project: URL(fileURLWithPath: p)) }
            reloadSessions()
            select(item.ref)
        case .cowork:
            switchMode(.cowork)
            openCowork(item.ref)
            coworkPage = nil
        case .design:
            switchMode(.design)
            if let d = designs.first(where: { $0.id == item.ref }) { open(design: d) }
        }
        shell.reload(self)
    }

    func delete(_ item: ShellItem) {
        switch item.kind {
        case .code:
            if sessions.contains(where: { $0.id == item.ref }) { delete(item.ref) } else {
                liveSession(id: item.ref)?.stop(); forget(item.ref); SessionStore.delete(item.ref)
            }
        case .cowork: deleteCowork(item.ref)
        case .design: if let d = designs.first(where: { $0.id == item.ref }) { delete(design: d) }
        }
        shell.unpin(item.id)
        shell.reload(self)
    }

    /// Whether this item is the one on screen.
    func isOpen(_ item: ShellItem) -> Bool {
        guard page == nil else { return false }
        switch item.kind {
        case .code: return mode == .code && current?.id == item.ref
        case .cowork: return mode == .cowork && coworkPage == nil && coworkCurrent?.id == item.ref
        case .design: return mode == .design && openDesign?.id == item.ref
        }
    }

    /// The session behind the mode's screen, for Nova.
    var modeSession: AgentSession? {
        switch mode {
        case .cowork: return coworkCurrent
        case .design: return designSession
        case .code: return current
        }
    }

    /// Opens this folder as the Code project.
    func openInCode(_ path: String) {
        switchMode(.code)
        if project?.path != path { open(project: URL(fileURLWithPath: path)) }
    }

    /// A new Cowork task in this project's folder.
    func newTask(in folder: String) {
        coworkFolder = URL(fileURLWithPath: folder)
        switchMode(.cowork)
        coworkCurrent = nil
        coworkPage = nil
    }
}

// MARK: Index of sidebar items

/// A task, session or design in the sidebar.
struct ShellItem: Identifiable, Equatable {
    enum Kind: String { case code, cowork, design }
    let kind: Kind
    let ref: UUID
    var title: String
    /// The folder it works in; nil for designs.
    var folder: String?
    /// The project it's filed under: one it was moved to, or the project its folder is. Nil: in Recents.
    var project: String?
    var updated: Date
    var symbol: String
    var unseen = false
    /// Waiting for the engine behind another task.
    var queued = false

    /// Also the pin key.
    var id: String { "\(kind.rawValue):\(ref.uuidString)" }

    var kindTitle: String {
        switch kind {
        case .code: return "Code session"
        case .cowork: return "Cowork task"
        case .design: return "Design"
        }
    }
}

/// Everything the sidebar lists: sessions and tasks read from disk (only files that changed are read again),
/// designs, projects and pins.
@MainActor
final class ShellIndex: ObservableObject {
    /// Just the fields the sidebar needs from a saved session.
    private struct Summary: Decodable {
        var id: UUID
        var title: String
        var project: String
        var updated: Date
        var purpose: String
        var cowork: CoworkOptions?

        enum CodingKeys: String, CodingKey { case id, title, project, updated, purpose, cowork }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Session"
            project = try c.decode(String.self, forKey: .project)
            updated = try c.decodeIfPresent(Date.self, forKey: .updated) ?? .distantPast
            purpose = try c.decodeIfPresent(String.self, forKey: .purpose) ?? "code"
            cowork = try? c.decodeIfPresent(CoworkOptions.self, forKey: .cowork)
        }
    }

    /// Projects (folders) and where chats are filed, in `data/code/projects.json`.
    private struct ProjectsFile: Codable {
        var projects: [String] = []
        /// Projects removed from the list, so the Code project history doesn't bring them back.
        var hidden: [String] = []
        /// Chat id → the project it was moved to ("" = taken out of its folder's project).
        var filed: [String: String] = [:]
    }

    @Published private(set) var items: [ShellItem] = []
    @Published private(set) var projects: [String] = []
    @Published private(set) var pins: [String] = []

    private var cache: [String: (Date, Summary)] = [:]
    private var store = ProjectsFile()
    private var seeded = false
    private var pinsFile: URL { CodePaths.data.appendingPathComponent("pins.json") }
    private var projectsFile: URL { CodePaths.data.appendingPathComponent("projects.json") }

    init() {
        pins = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: pinsFile))) ?? []
        if let data = try? Data(contentsOf: projectsFile), let f = try? JSONDecoder().decode(ProjectsFile.self, from: data) {
            store = f
            seeded = true
        }
    }

    func reload(_ app: CodeApp) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: CodePaths.sessions, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "json" }
        var seen = Set<String>()
        for f in files {
            seen.insert(f.path)
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if let hit = cache[f.path], hit.0 == date { continue }
            if let s = try? dec.decode(Summary.self, from: Data(contentsOf: f)) { cache[f.path] = (date, s) }
        }
        for k in cache.keys where !seen.contains(k) { cache.removeValue(forKey: k) }
        if app.designs.isEmpty { app.designs = DesignStore.loadDesigns() }

        let workRoot = CoworkStore.folder.appendingPathComponent("work").path
        var out: [ShellItem] = []
        let cowork = cache.values.map(\.1).filter { $0.purpose == "cowork" && !$0.project.hasPrefix(workRoot) }.map(\.project)
        // Code projects and the folders Cowork tasks worked in join the list (once; removing one hides it).
        var list = store.projects
        for p in (seeded ? app.settings.recentProjects : app.settings.recentProjects + cowork)
        where !list.contains(p) && !store.hidden.contains(p) { list.append(p) }
        if !seeded { seeded = true }
        if list != store.projects { store.projects = list; saveProjects() }
        for (_, s) in cache.values {
            guard s.purpose == "code" || s.purpose == "cowork" else { continue }
            let live = app.liveSession(id: s.id)?.record
            let title = live?.title ?? s.title
            let isOpen = app.current?.id == s.id || app.coworkCurrent?.id == s.id
            // A session nobody has written in yet stays out of the list until it's used.
            if title == "New session", !isOpen, live?.items.isEmpty ?? true { continue }
            if s.purpose == "code" {
                out.append(ShellItem(kind: .code, ref: s.id, title: title, folder: s.project, updated: live?.updated ?? s.updated,
                                     symbol: AppMode.code.symbol))
            } else {
                let options = live?.cowork ?? s.cowork
                out.append(ShellItem(kind: .cowork, ref: s.id, title: title, folder: s.project, updated: live?.updated ?? s.updated,
                                     symbol: Self.coworkSymbol(options?.template), unseen: options?.unseen == true, queued: options?.queued != nil))
            }
        }
        for d in app.designs {
            out.append(ShellItem(kind: .design, ref: d.id, title: d.title, folder: nil, updated: d.updated, symbol: d.kind.symbol))
        }
        let visible = store.projects.filter { fm.fileExists(atPath: $0) }
        for i in out.indices {
            if let filed = store.filed[out[i].id] {
                out[i].project = filed.isEmpty || !visible.contains(filed) ? nil : filed
            } else if let f = out[i].folder, visible.contains(f) {
                out[i].project = f
            }
        }
        out.sort { $0.updated > $1.updated }
        if out != items { items = out }
        if visible != projects { projects = visible }
    }

    // MARK: Projects

    /// Adds a folder as a project (or shows it again).
    func addProject(_ path: String) {
        store.hidden.removeAll { $0 == path }
        if !store.projects.contains(path) { store.projects.insert(path, at: 0) }
        saveProjects()
    }

    /// Takes a project off the list; its folder and chats stay as they are.
    func removeProject(_ path: String) {
        store.projects.removeAll { $0 == path }
        if !store.hidden.contains(path) { store.hidden.append(path) }
        store.filed = store.filed.filter { $0.value != path }
        saveProjects()
    }

    /// Files a chat under a project (nil: back to Recents).
    func file(_ itemID: String, in project: String?) {
        store.filed[itemID] = project ?? ""
        saveProjects()
    }

    private func saveProjects() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(store).write(to: projectsFile, options: .atomic)
    }

    /// The type icon for a Cowork task (from the old work type, if it had one).
    static func coworkSymbol(_ template: String?) -> String {
        switch template {
        case "chat": return "bubble.left"
        case "presentation": return "rectangle.on.rectangle.angled"
        case "spreadsheet": return "tablecells"
        case "document": return "doc.richtext"
        case "organize": return "folder.badge.gearshape"
        case "notes": return "note.text"
        case "calendar": return "calendar"
        case "inbox": return "tray.full"
        default: return "doc.text"
        }
    }

    func tasks(in project: String) -> [ShellItem] { items.filter { $0.project == project } }

    // MARK: Pins

    func isPinned(_ key: String) -> Bool { pins.contains(key) }
    func togglePin(_ key: String) { if isPinned(key) { unpin(key) } else { pins.append(key); savePins() } }
    func unpin(_ key: String) { guard pins.contains(key) else { return }; pins.removeAll { $0 == key }; savePins() }
    private func savePins() { try? JSONEncoder().encode(pins).write(to: pinsFile, options: .atomic) }
}

// MARK: Root

/// The whole window: the sidebar and the main area.
struct ShellView: View {
    @EnvironmentObject var app: CodeApp

    @State private var popup: ShellPopup?
    @State private var anchors: [ShellPopup: CGRect] = [:]

    var body: some View {
        HStack(spacing: 0) {
            ShellSidebar(shell: app.shell, popup: $popup).frame(width: 236)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            ShellMain()
                .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.canvas)
                .clipped()
        }
        .coordinateSpace(name: "shell")
        .onPreferenceChange(PopupAnchorKey.self) { anchors = $0 }
        .overlay { if let popup, let r = anchors[popup] { PopupLayer(popup: $popup, kind: popup, anchor: r, shell: app.shell) } }
        .ignoresSafeArea()
        .overlay { if let kind = app.palette, app.project != nil, app.mode == .code, app.page == nil { PaletteOverlay(kind: kind) } }
        .sheet(isPresented: $app.showSettings) { CodeSettingsSheet() }
        .sheet(isPresented: $app.showNewDesign) { NewDesignSheet() }
        .sheet(isPresented: $app.showNewSystem) { NewSystemSheet() }
        .tint(Palette.lilacStrong)
        .frame(minWidth: 1080, minHeight: 640)
        .onAppear { app.shell.reload(app) }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            app.refreshList()
            app.shell.reload(app)
        }
    }
}

private struct ShellMain: View {
    @EnvironmentObject var app: CodeApp

    var body: some View {
        if let page = app.page {
            ShellPageView(page: page)
        } else {
            switch app.mode {
            case .cowork: CoworkMain()
            case .design: DesignRootView()
            case .code: CodeArea()
            }
        }
    }
}

// MARK: Sidebar

private struct ShellSidebar: View {
    @ObservedObject var shell: ShellIndex
    @Binding var popup: ShellPopup?
    @EnvironmentObject var app: CodeApp
    @State private var pinnedOpen = true
    @State private var projectsOpen = true
    @State private var recentsOpen = true
    @State private var expanded: Set<String> = []
    @State private var recentLimit = 30
    @State private var dropTarget: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                ModeSwitch()
            }
            .padding(.trailing, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())

            VStack(alignment: .leading, spacing: 1) {
                NavRow(symbol: "plus", title: app.mode.newTitle, trailing: "⌘N") { app.newInMode() }
                NavRow(symbol: "magnifyingglass", title: "Search", selected: popup == .search) { popup = .search }
                    .popupAnchor(.search)
                NavRow(symbol: "square.on.square", title: "Artifacts", selected: isArtifactsPage) {
                    app.page = .artifacts(app.mode == .cowork ? .documents : .pages)
                }
                NavRow(symbol: "paintpalette", title: "Design", selected: app.mode == .design && app.page == nil) { app.switchMode(.design) }
                NavRow(symbol: "ellipsis", title: "More", selected: popup == .more || isMorePage) { popup = .more }
                    .overlay(alignment: .trailing) { MoreBadge(duo: app.duo, imagine: app.imagine).padding(.trailing, 10).allowsHitTesting(false) }
                    .popupAnchor(.more)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let pinned = shell.pins.compactMap { key in shell.items.first { $0.id == key } }
                    if !pinned.isEmpty {
                        SectionToggle(title: "Pinned", open: $pinnedOpen)
                        if pinnedOpen { ForEach(pinned) { item in ShellRow(item: item) } }
                    }

                    SectionToggle(title: "Projects", open: $projectsOpen, onAdd: newProject, onTitle: { app.page = .projects })
                    if projectsOpen {
                        if shell.projects.isEmpty {
                            NavRow(symbol: "folder.badge.plus", title: "New project", action: newProject)
                        }
                        ForEach(shell.projects.prefix(8), id: \.self) { path in project(path) }
                        if shell.projects.count > 8 {
                            textButton("All projects", indent: 8) { app.page = .projects }
                        }
                    }

                    SectionToggle(title: "Recents", open: $recentsOpen)
                    if recentsOpen {
                        let recents = shell.items.filter { $0.project == nil && !shell.isPinned($0.id) }
                        if recents.isEmpty {
                            Text("Chats outside a project show up here.")
                                .font(Typo.caption).foregroundStyle(Palette.ink3).padding(.horizontal, 8).padding(.vertical, 4)
                        }
                        ForEach(recents.prefix(recentLimit)) { item in ShellRow(item: item) }
                        if recents.count > recentLimit { textButton("Show more", indent: 8) { recentLimit += 30 } }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            NovaRow(popup: $popup)
        }
        .background(Palette.sidebar)
    }

    private var isArtifactsPage: Bool {
        if case .artifacts? = app.page { return true }
        return false
    }

    private var isMorePage: Bool {
        switch app.page {
        case .duo?, .imagine?, .customize?: return true
        default: return false
        }
    }

    /// A project row (opens its page; the chevron shows its chats here), a drop target for chats.
    @ViewBuilder private func project(_ path: String) -> some View {
        let open = expanded.contains(path)
        let chats = shell.tasks(in: path)
        ProjectRow(path: path, expanded: open, count: chats.count, highlighted: dropTarget == path) {
            if open { expanded.remove(path) } else { expanded.insert(path) }
        }
        .dropDestination(for: String.self) { ids, _ in
            for id in ids { shell.file(id, in: path) }
            shell.reload(app)
            expanded.insert(path)
            return !ids.isEmpty
        } isTargeted: { dropTarget = $0 ? path : (dropTarget == path ? nil : dropTarget) }
        if open {
            ForEach(chats.prefix(5)) { item in ShellRow(item: item, indent: true) }
            if chats.isEmpty {
                Text("Drag chats here, or start one in this folder.").font(Typo.caption).foregroundStyle(Palette.ink3)
                    .padding(.leading, 30).padding(.vertical, 4)
            }
            if chats.count > 5 { textButton("View all", indent: 30) { app.page = .project(path) } }
        }
    }

    private func textButton(_ title: String, indent: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Typo.body).foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, indent).frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func newProject() { app.newProject() }
}

extension CodeApp {
    /// Picks (or creates) a folder and adds it as a project.
    func newProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Create project"
        panel.message = "A project is a folder Nova works in. Its chats are kept together in the sidebar."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path
        shell.addProject(path)
        shell.reload(self)
        page = .project(path)
    }
}

/// Cowork · Design · Code, as icons in the title bar.
private struct ModeSwitch: View {
    @EnvironmentObject var app: CodeApp

    var body: some View {
        HStack(spacing: 2) {
            // Cowork and Code; Design is a row in the sidebar, under Artifacts.
            ForEach([AppMode.cowork, .code]) { m in item(m) }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func item(_ m: AppMode) -> some View {
        let on = app.mode == m
        let key: String
        switch m {
        case .cowork: key = " (⌥⌘K)"
        case .design: key = ""
        case .code: key = " (⌃⌘0)"
        }
        return Button { app.switchMode(m) } label: {
            Image(systemName: m.symbol).font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(on ? Palette.onPastel : Palette.ink2)
                .frame(width: 28, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Palette.lilac : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(m.title + key)
    }
}

/// A fixed row at the top of the sidebar.
private struct NavRow: View {
    let symbol: String
    let title: String
    var trailing: String?
    var selected = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(selected ? Palette.ink : Palette.ink2).frame(width: 18)
                Text(title).font(Typo.body).foregroundStyle(Palette.ink)
                Spacer(minLength: 4)
                if let trailing { Text(trailing).font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Palette.selection : (hovered ? Palette.selection.opacity(0.45) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// A dot when a Duo agent finished something, a spinner while Imagine draws.
private struct MoreBadge: View {
    @ObservedObject var duo: DuoModel
    @ObservedObject var imagine: ImagineModel
    var body: some View {
        if imagine.generating > 0 {
            ProgressView().controlSize(.mini)
        } else if duo.agents.contains(where: \.unseen) {
            Circle().fill(Palette.lilacStrong).frame(width: 7, height: 7)
        }
    }
}

/// "Pinned ⌄", "Projects ⌄ +", "Recents ⌄".
private struct SectionToggle: View {
    let title: String
    @Binding var open: Bool
    var onAdd: (() -> Void)?
    var onTitle: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Button { withAnimation(.snappy(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(title).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink3)
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
            if let onTitle {
                Button(action: onTitle) { Image(systemName: "square.grid.2x2").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("All \(title.lowercased())")
            }
            if let onAdd {
                Button(action: onAdd) { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("New project")
            }
        }
        .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
    }
}

/// A task, design or session: its title, and on the right a spinner, an unseen dot or its type icon. Drag it onto
/// a project to file it there.
private struct ShellRow: View {
    let item: ShellItem
    var indent = false
    @EnvironmentObject var app: CodeApp
    @State private var hovered = false

    var body: some View {
        let selected = app.isOpen(item)
        Button { app.open(item) } label: {
            HStack(spacing: 6) {
                Text(item.title).font(selected ? Typo.label : Typo.body).foregroundStyle(indent ? Palette.ink2 : Palette.ink).lineLimit(1)
                Spacer(minLength: 4)
                if let s = app.liveSession(id: item.ref) { LiveMark(session: s, item: item) } else { StaticMark(item: item) }
            }
            .padding(.leading, indent ? 30 : 8).padding(.trailing, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Palette.selection : (hovered ? Palette.selection.opacity(0.45) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(item.id) {
            Label(item.title, systemImage: item.symbol).font(Typo.body).padding(6)
                .background(RoundedRectangle(cornerRadius: 7).fill(Palette.surface))
        }
        .help("\(item.kindTitle) · \(shortAge(item.updated)) ago")
        .onHover { hovered = $0 }
        .contextMenu {
            Button(app.shell.isPinned(item.id) ? "Unpin" : "Pin") { app.shell.togglePin(item.id) }
            Menu("Move to project") {
                ForEach(app.shell.projects, id: \.self) { p in
                    Button((p as NSString).lastPathComponent) { app.shell.file(item.id, in: p); app.shell.reload(app) }
                        .disabled(item.project == p)
                }
                if !app.shell.projects.isEmpty { Divider() }
                Button("New project…") {
                    app.newProject()
                    if case .project(let p)? = app.page { app.shell.file(item.id, in: p); app.shell.reload(app) }
                }
            }
            if item.project != nil {
                Button("Remove from project") { app.shell.file(item.id, in: nil); app.shell.reload(app) }
            }
            if let f = item.folder {
                Button("Show folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)]) }
            }
            Divider()
            Button("Delete", role: .destructive) { app.delete(item) }
        }
    }
}

private struct LiveMark: View {
    @ObservedObject var session: AgentSession
    let item: ShellItem
    var body: some View {
        if session.pendingPlan != nil || session.pendingPermission != nil || session.pendingPause != nil {
            Image(systemName: "hand.raised.fill").font(.system(size: 10)).foregroundStyle(Palette.lilacStrong)
                .help(session.pendingPlan != nil ? "Plan ready for you" : "Needs you")
        } else if session.running {
            ProgressView().controlSize(.mini)
        } else if session.record.cowork?.queued != nil {
            Image(systemName: "clock").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).help("Queued")
        } else {
            StaticMark(item: item)
        }
    }
}

private struct StaticMark: View {
    let item: ShellItem
    var body: some View {
        if item.queued {
            Image(systemName: "clock").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).help("Queued")
        } else if item.unseen {
            Circle().fill(Palette.lilacStrong).frame(width: 7, height: 7)
        } else {
            Image(systemName: item.symbol).font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
        }
    }
}

/// A project in the sidebar: a chevron that shows its chats, its folder name (opens the project page), a count.
private struct ProjectRow: View {
    let path: String
    let expanded: Bool
    let count: Int
    var highlighted = false
    let toggle: () -> Void
    @EnvironmentObject var app: CodeApp
    @State private var hovered = false

    var body: some View {
        let selected = app.page == .project(path)
        HStack(spacing: 6) {
            Button(action: toggle) {
                Image(systemName: hovered || expanded ? (expanded ? "chevron.down" : "chevron.right") : "folder")
                    .font(.system(size: hovered || expanded ? 9 : 12, weight: hovered || expanded ? .semibold : .regular))
                    .foregroundStyle(Palette.ink2).frame(width: 18, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Hide chats" : "Show chats")
            Button { app.page = .project(path) } label: {
                HStack(spacing: 6) {
                    Text((path as NSString).lastPathComponent).font(selected ? Typo.label : Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    if count > 0, !expanded { Text("\(count)").font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3) }
                }
                .frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 8).padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(highlighted ? Palette.lilac.opacity(0.6) : selected ? Palette.selection : (hovered ? Palette.selection.opacity(0.45) : .clear)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(highlighted ? Palette.lilacStrong : .clear, lineWidth: 1.5))
        .onHover { hovered = $0 }
        .contextMenu {
            Button("New task here") { app.newTask(in: path) }
            Button("Open in Code") { app.openInCode(path) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Divider()
            Button("Remove from projects") { app.shell.removeProject(path); app.shell.reload(app) }
        }
    }
}

/// Nova, the model and the engine's state; its panel starts the engine and opens the Dashboard and Settings.
private struct NovaRow: View {
    @Binding var popup: ShellPopup?
    @EnvironmentObject var app: CodeApp
    var body: some View {
        Group {
            if let s = app.modeSession { NovaRowBody(session: s, popup: $popup) } else { NovaRowContent(session: nil, popup: $popup) }
        }
        .popupAnchor(.nova)
    }
}

private struct NovaRowBody: View {
    @ObservedObject var session: AgentSession
    @Binding var popup: ShellPopup?
    var body: some View { NovaRowContent(session: session, popup: $popup) }
}

private struct NovaRowContent: View {
    let session: AgentSession?
    @Binding var popup: ShellPopup?
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings

    var body: some View {
        Button { popup = popup == .nova ? nil : .nova } label: {
            HStack(spacing: 9) {
                if settings.showNova {
                    PetView(mood: novaMood(session, engine: engine), effort: session?.displayEffort ?? .medium, size: 30,
                            waiting: session?.pendingPermission != nil || session?.pendingPause != nil)
                }
                VStack(alignment: .leading, spacing: 3) {
                    PetName().font(Typo.label).foregroundStyle(Palette.ink)
                    chip
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.ink2)
                    .frame(width: 24, height: 24)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Engine, Dashboard and Settings")
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    /// "Inkling · Ready" on aqua; butter while working or starting; plain while the engine is off.
    private var chip: some View {
        let status = novaStatus(session, engine: engine)
        let working = engine.state == .starting || engine.launching || session?.running == true
        let fill: Color = engine.state == .offline && !engine.launching ? Palette.selection : (working ? Palette.butter : Palette.aqua)
        let ink: Color = engine.state == .offline && !engine.launching ? Palette.ink2 : (working ? Palette.onPastel : Palette.aquaInk)
        return Text("\(engine.modelShortName) · \(status)")
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(ink).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Capsule().fill(fill))
    }
}

// MARK: Popups

/// The sidebar's popups. They're Asteral panels (solid surface, hairline, soft shadow), not system glass menus.
enum ShellPopup: Hashable { case search, more, nova }

private struct PopupAnchorKey: PreferenceKey {
    static let defaultValue: [ShellPopup: CGRect] = [:]
    static func reduce(value: inout [ShellPopup: CGRect], nextValue: () -> [ShellPopup: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    /// Where a popup opens from, in the shell's coordinates.
    func popupAnchor(_ p: ShellPopup) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: PopupAnchorKey.self, value: [p: g.frame(in: .named("shell"))]) })
    }
}

/// A click anywhere outside closes the popup; the panel sits beside its row (above it, for Nova).
private struct PopupLayer: View {
    @Binding var popup: ShellPopup?
    let kind: ShellPopup
    let anchor: CGRect
    let shell: ShellIndex

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { popup = nil }
                if kind == .nova {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        panel.padding(.bottom, geo.size.height - anchor.minY + 6)
                    }
                    .padding(.leading, anchor.minX + 10)
                } else {
                    panel.padding(.leading, anchor.maxX - 14).padding(.top, anchor.minY - 4)
                }
            }
        }
        .onExitCommand { popup = nil }
    }

    @ViewBuilder private var panel: some View {
        Group {
            switch kind {
            case .search: ShellSearch(shell: shell) { popup = nil }
            case .more: MorePanel { popup = nil }
            case .nova: NovaPanel { popup = nil }
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: Palette.onPastel.opacity(0.14), radius: 16, y: 6)
        .fixedSize()
    }
}

/// One row in a popup panel.
private struct PanelItem: View {
    let symbol: String
    let title: String
    var detail: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Palette.ink2).frame(width: 18)
                Text(title).font(Typo.body).foregroundStyle(Palette.ink)
                Spacer(minLength: 12)
                if let detail { Text(detail).font(Typo.caption).foregroundStyle(Palette.ink3) }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovered ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct PanelDivider: View {
    var body: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6) }
}

/// More: Imagine, Duo, then Customize.
private struct MorePanel: View {
    let close: () -> Void
    @EnvironmentObject var app: CodeApp
    var body: some View {
        VStack(spacing: 0) {
            PanelItem(symbol: "photo.badge.plus", title: "Imagine", detail: "⌥⌘I") { app.page = .imagine; close() }
            PanelItem(symbol: "person.2", title: "Duo", detail: "⌥⌘J") { app.page = .duo; close() }
            PanelDivider()
            PanelItem(symbol: "briefcase", title: "Customize") { app.page = .customize; close() }
        }
        .padding(5)
        .frame(width: 210)
    }
}

/// Nova's panel: the engine, the Dashboard and Settings.
private struct NovaPanel: View {
    let close: () -> Void
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(engine.modelName).font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Text(engine.state == .ready ? "Ready" : engine.state == .starting || engine.launching ? "Starting" : "Off")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            .padding(.horizontal, 10).frame(height: 30)
            PanelDivider()
            if engine.state == .offline && !engine.launching {
                PanelItem(symbol: "power", title: engine.external ? "Retry server" : "Start engine") { engine.startAsteral(); close() }
            }
            PanelItem(symbol: "gauge.with.dots.needle.50percent", title: "Dashboard", detail: "⌥⌘8") { app.page = .dashboard; close() }
            PanelItem(symbol: "gearshape", title: "Settings…", detail: "⌘,") { app.showSettings = true; close() }
        }
        .padding(5)
        .frame(width: 220)
    }
}

// MARK: Search

private struct ShellSearch: View {
    @ObservedObject var shell: ShellIndex
    let close: () -> Void
    @EnvironmentObject var app: CodeApp
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let projects = shell.projects.filter { q.isEmpty || ($0 as NSString).lastPathComponent.lowercased().contains(q) }.prefix(5)
        let items = shell.items.filter { q.isEmpty || $0.title.lowercased().contains(q) }.prefix(30)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.ink3)
                TextField("Search chats and projects", text: $query)
                    .textFieldStyle(.plain).font(Typo.body).focused($focused)
                    .onSubmit { if let first = items.first { app.open(first); close() } }
            }
            .padding(12)
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(projects), id: \.self) { p in
                        PanelItem(symbol: "folder", title: (p as NSString).lastPathComponent, detail: "Project") { app.page = .project(p); close() }
                    }
                    ForEach(Array(items)) { item in
                        PanelItem(symbol: item.symbol, title: item.title,
                                  detail: item.project.map { ($0 as NSString).lastPathComponent } ?? shortAge(item.updated)) { app.open(item); close() }
                    }
                    if projects.isEmpty && items.isEmpty {
                        Text("Nothing matches.").font(Typo.caption).foregroundStyle(Palette.ink3).padding(12)
                    }
                }
                .padding(5)
            }
        }
        .frame(width: 380, height: 420)
        .onAppear { focused = true }
    }
}

// MARK: Pages

private struct ShellPageView: View {
    let page: ShellPage
    @EnvironmentObject var app: CodeApp

    var body: some View {
        switch page {
        case .projects: ProjectsPage(shell: app.shell)
        case .project(let path): ProjectPage(path: path, shell: app.shell)
        case .artifacts(let kind): ArtifactsHub(kind: kind)
        case .dashboard: LibraryView(page: .dashboard)
        case .customize: CustomizePage()
        case .duo: DuoMain() // Duet-style: the agent switcher and the tabs are in its header
        case .imagine: WithListColumn(title: "Imagine", symbol: "photo.badge.plus") { ImagineSidebarContent() } main: { ImagineMain() }
        }
    }
}

/// Duo and Imagine keep their own list (agents, imaginations) in a column beside their screen.
private struct WithListColumn<Column: View, Main: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var list: Column
    @ViewBuilder var main: Main
    var body: some View {
        HStack(spacing: 0) {
            // The list starts below the title-bar strip (which takes clicks for moving the window), level with the
            // header line of the screen beside it.
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(Palette.lilacStrong)
                    Text(title).font(Typo.title).foregroundStyle(Palette.ink)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 52)
                .contentShape(Rectangle()).gesture(WindowDragGesture())
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                list.padding(.top, 10)
            }
                .frame(width: 236)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Palette.sidebar.opacity(0.6))
                .environment(\.novaFooterHidden, true)
            Rectangle().fill(Palette.hairline).frame(width: 1)
            main.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A page title bar: optional back button, title, a caption, and controls on the right.
private struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var onBack: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Back")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1)
                if let subtitle { Text(subtitle).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.head) }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }
}

func tildePath(_ path: String) -> String { path.replacingOccurrences(of: Containment.realHome, with: "~") }

/// Every project: a folder the agent works in, with its tasks.
private struct ProjectsPage: View {
    @ObservedObject var shell: ShellIndex
    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var settings: CodeSettings

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Projects", subtitle: "Folders Nova works in: their instructions, memory and tasks") {
                Button("Add folder…") { addFolder() }.buttonStyle(SecondaryButtonStyle(height: 28))
            }
            ScrollView {
                if shell.projects.isEmpty {
                    VStack(spacing: 10) {
                        Text("No projects yet").font(Typo.title).foregroundStyle(Palette.ink)
                        Text("Add a folder, or pick one when you start a task.").font(Typo.body).foregroundStyle(Palette.ink2)
                    }
                    .padding(.top, 80).frame(maxWidth: .infinity)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                    ForEach(shell.projects, id: \.self) { p in card(p) }
                }
                .padding(20)
            }
        }
    }

    private func card(_ path: String) -> some View {
        let tasks = shell.tasks(in: path)
        return Button { app.page = .project(path) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "folder").foregroundStyle(Palette.ink2)
                    Text((path as NSString).lastPathComponent).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer()
                }
                Text(tildePath(path)).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.head)
                Text(tasks.isEmpty ? "No tasks yet" : "\(tasks.count) task\(tasks.count == 1 ? "" : "s") · last \(shortAge(tasks[0].updated)) ago")
                    .font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("New task here") { app.newTask(in: path) }
            Button("Open in Code") { app.openInCode(path) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            Divider()
            Button("Remove from projects") { shell.removeProject(path); shell.reload(app) }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Add project"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path
        app.shell.addProject(path)
        app.shell.reload(app)
        app.page = .project(path)
    }
}

/// One project: its folder, instructions, and every task done in it.
private struct ProjectPage: View {
    let path: String
    @ObservedObject var shell: ShellIndex
    @EnvironmentObject var app: CodeApp

    var body: some View {
        let tasks = shell.tasks(in: path)
        VStack(spacing: 0) {
            PageHeader(title: (path as NSString).lastPathComponent, subtitle: tildePath(path), onBack: { app.page = .projects }) {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Show in Finder")
                Button("Open in Code") { app.openInCode(path) }
                .buttonStyle(SecondaryButtonStyle(height: 28))
                Button("New task") { app.newTask(in: path) }.buttonStyle(PrimaryButtonStyle(height: 28))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let memory = instructions {
                        HStack(spacing: 8) {
                            Image(systemName: "text.book.closed").foregroundStyle(Palette.ink2)
                            Text("Instructions and memory: \(memory)").font(Typo.body).foregroundStyle(Palette.ink2)
                            Spacer()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
                    }
                    Text("Tasks").font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink3)
                    if tasks.isEmpty {
                        Text("Nothing done here yet. Start a task, or open it in Code.").font(Typo.body).foregroundStyle(Palette.ink2)
                    }
                    VStack(spacing: 0) {
                        ForEach(tasks) { item in
                            Button { app.open(item) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: item.symbol).font(.system(size: 12)).foregroundStyle(Palette.ink2).frame(width: 18)
                                    Text(item.title).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(item.kindTitle).font(Typo.caption).foregroundStyle(Palette.ink3)
                                    Text(shortAge(item.updated)).font(Typo.caption).monospacedDigit().foregroundStyle(Palette.ink3).frame(width: 34, alignment: .trailing)
                                }
                                .padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(20)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var instructions: String? {
        ["ASTERAL.md", "AGENTS.md", "CLAUDE.md"].first { FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent($0)) }
    }
}

/// Artifacts: the pages Nova made in Code, the documents Cowork made, and images.
private struct ArtifactsHub: View {
    let kind: ShellPage.Artifacts
    @EnvironmentObject var app: CodeApp

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: Binding(get: { kind }, set: { app.page = .artifacts($0) })) {
                    Text("Documents").tag(ShellPage.Artifacts.documents)
                    Text("Pages").tag(ShellPage.Artifacts.pages)
                    Text("Images").tag(ShellPage.Artifacts.images)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300)
            }
            .frame(maxWidth: .infinity).frame(height: 44)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            Group {
                switch kind {
                case .documents: CoworkArtifactsPage().onAppear { app.reloadCowork() }
                case .pages, .images:
                    if app.project == nil {
                        Text("Open a project in Code to see the pages and images made in it.")
                            .font(Typo.body).foregroundStyle(Palette.ink2).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        LibraryView(page: kind == .pages ? .artifacts : .images)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Customize: connectors (MCP servers) and design systems.
private struct CustomizePage: View {
    enum Tab { case skills, connectors, systems }
    @State private var tab = Tab.skills
    @State private var skills: [CoworkSkill] = []
    @EnvironmentObject var app: CodeApp

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Customize") {
                Picker("", selection: $tab) {
                    Text("Skills").tag(Tab.skills)
                    Text("Connectors").tag(Tab.connectors)
                    Text("Design systems").tag(Tab.systems)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 320)
                Button("Settings…") { app.showSettings = true }.buttonStyle(SecondaryButtonStyle(height: 28))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .skills:
                        HStack {
                            Text("How Nova does a kind of work in Cowork tasks. It loads a skill when a task needs it; edit one to change how that work is done.")
                                .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("New skill") {
                                let file = CoworkSkills.create(named: "my-skill")
                                skills = CoworkSkills.all()
                                NSWorkspace.shared.open(file)
                            }
                            .buttonStyle(PrimaryButtonStyle(height: 28))
                        }
                        VStack(spacing: 0) {
                            ForEach(skills) { k in
                                HStack(spacing: 10) {
                                    Image(systemName: k.builtIn ? "book.closed" : "book.closed.fill").foregroundStyle(Palette.ink2).frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(k.name).font(Typo.label).foregroundStyle(Palette.ink)
                                        Text(k.description).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(2)
                                    }
                                    Spacer(minLength: 8)
                                    Text(k.builtIn ? "Built in" : "Yours").font(Typo.caption).foregroundStyle(Palette.ink3)
                                    Button("Open") { NSWorkspace.shared.open(k.folder.appendingPathComponent("SKILL.md")) }
                                        .buttonStyle(SecondaryButtonStyle(height: 24))
                                    Button { NSWorkspace.shared.activateFileViewerSelecting([k.folder]) } label: { Image(systemName: "folder") }
                                        .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Show in Finder")
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text("Skills are in data/code/cowork/skills. The deck theme (colors and font) is skills/pptx/theme.json.")
                            .font(Typo.caption).foregroundStyle(Palette.ink3)
                    case .connectors:
                        Text("Tools Nova can use in your tasks: notes, calendars, mail, messages and more. Cowork tasks use them when Connectors is on.")
                            .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                        MCPMarketplace(mcp: app.mcp)
                    case .systems:
                        HStack {
                            Text("Design systems give your designs their colors, type and components.")
                                .font(Typo.body).foregroundStyle(Palette.ink2)
                            Spacer()
                            Button("New design system") { app.showNewSystem = true }.buttonStyle(PrimaryButtonStyle(height: 28))
                        }
                        VStack(spacing: 0) {
                            ForEach(app.systems) { s in
                                Button {
                                    app.switchMode(.design)
                                    app.open(system: s)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "swatchpalette").foregroundStyle(Palette.ink2).frame(width: 18)
                                        Text(s.name).font(Typo.body).foregroundStyle(Palette.ink)
                                        Spacer()
                                        Text(s.builtIn ? "Built in" : "Custom").font(Typo.caption).foregroundStyle(Palette.ink3)
                                    }
                                    .padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                                .contextMenu { if !s.builtIn { Button("Delete design system", role: .destructive) { app.delete(system: s) } } }
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(20)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            if app.systems.isEmpty { app.systems = DesignStore.loadSystems() }
            skills = CoworkSkills.all()
        }
    }
}

// MARK: Cowork home

/// Cowork with no task open, laid out like Claude's Cowork box: the text, then + · Chat | Cowork · the model and
/// effort · send inside the box, and the folder and how it asks under it. No templates. The menus are Asteral panels.
struct CoworkHome: View {
    enum Kind: String { case chat, cowork }
    enum Menu { case add, model, folder, ask }
    /// Snapshots open a menu to check its panel.
    nonisolated(unsafe) static var snapshotMenu: Menu?
    nonisolated(unsafe) static var snapshotKind: Kind?

    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @EnvironmentObject var settings: CodeSettings
    @State private var text = ""
    private var kind: Kind {
        get { app.homeKind }
        nonmutating set { app.homeKind = newValue }
    }
    @State private var connectors = false
    @State private var faster = false
    @State private var planFirst = true
    @State private var effort: Effort?
    @State private var menu: Menu?
    @State private var dropping = false
    /// Chat: images and documents to send with the message.
    @State private var files: [URL] = []
    @FocusState private var focused: Bool

    private var chosenEffort: Effort {
        effort ?? Effort(rawValue: settings.defaultEffort).flatMap { $0.isAuto && !engine.autoEffort ? .xhigh : $0 } ?? .xhigh
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 40)
            PetView(mood: engine.state == .ready ? .ready : .napping, size: 60)
            Text(kind == .cowork ? "What should we get done?" : "What's on your mind?").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            VStack(alignment: .leading, spacing: 10) {
                box
                // Cowork works in a folder; a chat doesn't.
                if kind == .cowork { underRow }
            }
            .frame(maxWidth: 640)
            Spacer(minLength: 40)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { menu = nil }
        .overlay(alignment: .top) { Color.clear.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .onAppear { focused = true; menu = Self.snapshotMenu; if let k = Self.snapshotKind { kind = k } else if Self.snapshotMenu != nil { kind = .cowork } }
    }

    private var underRow: some View {
                HStack(spacing: 14) {
                    under(.folder, symbol: "folder", title: app.coworkFolder.map { $0.lastPathComponent } ?? "Work in a project or folder")
                    if kind == .cowork { under(.ask, symbol: "hand.raised", title: planFirst ? "Plan first" : "Just start") }
                    Spacer()
                }
                .padding(.leading, 6)
                .overlay(alignment: .topLeading) {
                    if menu == .folder { panel { folderMenu }.offset(x: 0, y: 30) }
                    if menu == .ask { panel { askMenu }.offset(x: 210, y: 30) }
                }
                .zIndex(2)
    }

    // MARK: The box

    private var box: some View {
        VStack(alignment: .leading, spacing: 12) {
            if kind == .chat && !files.isEmpty { fileChips }
            TextField(kind == .cowork ? "Describe the task, or drop files here" : "Ask anything, or add an image or a document", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5)).foregroundStyle(Palette.ink)
                .lineLimit(3...12)
                .focused($focused)
                .onSubmit(send)
                .shiftReturnAddsLine($text)
            HStack(spacing: 8) {
                Button { toggle(.add) } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink2)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(menu == .add || connectors ? Palette.selection : .clear))
                }
                .buttonStyle(.plain).help(kind == .chat ? "Add images or documents" : "Files, folder and connectors")
                kindSwitch
                Spacer(minLength: 6)
                Button { toggle(.model) } label: {
                    HStack(spacing: 4) {
                        Text(engine.modelName).foregroundStyle(Palette.ink2)
                        Text(chosenEffort.title).foregroundStyle(Palette.ink3)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
                    }
                    .font(Typo.caption.weight(.medium))
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(menu == .model ? Palette.selection : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Model and effort")
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.onPastel)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(canSend ? Palette.lilacStrong : Palette.selection))
                }
                .buttonStyle(.plain).disabled(!canSend).help("Start (⏎; ⇧⏎ adds a line)")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropping ? Palette.lilacStrong : Palette.hairline, lineWidth: dropping ? 2 : 1))
        .shadow(color: Palette.onPastel.opacity(0.06), radius: 10, y: 3)
        .onDrop(of: [.fileURL], isTargeted: $dropping, perform: drop)
        .overlay(alignment: .bottomLeading) { if menu == .add { panel { addMenu }.offset(x: 8, y: -46).alignmentGuide(.bottom) { $0[.bottom] } } }
        .overlay(alignment: .bottomTrailing) { if menu == .model { panel { modelMenu }.offset(x: -40, y: -46) } }
        .zIndex(3)
    }

    /// Chat | Cowork, as in Claude's box.
    private var kindSwitch: some View {
        HStack(spacing: 2) {
            ForEach([Kind.chat, .cowork], id: \.self) { k in
                Button { kind = k } label: {
                    Text(k == .chat ? "Chat" : "Cowork").font(Typo.caption.weight(.medium))
                        .foregroundStyle(kind == k ? Palette.onPastel : Palette.ink2)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(kind == k ? Palette.lilac : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
        .help("Chat answers you directly; Cowork plans a task and works through it")
    }

    /// The links under the box: "Work in a project or folder ⌄", "Plan first ⌄".
    private func under(_ m: Menu, symbol: String, title: String) -> some View {
        Button { toggle(m) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11.5))
                Text(title).font(Typo.caption.weight(.medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(menu == m ? Palette.ink : Palette.ink2)
            .padding(.horizontal, 6).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(menu == m ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Menus (Asteral panels, not system menus)

    private func toggle(_ m: Menu) { withAnimation(.snappy(duration: 0.12)) { menu = menu == m ? nil : m } }

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(5)
            .frame(width: 260, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: Palette.onPastel.opacity(0.14), radius: 16, y: 6)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ symbol: String, _ title: String, detail: String? = nil, checked: Bool = false, action: @escaping () -> Void) -> some View {
        MenuRow(symbol: symbol, title: title, detail: detail, checked: checked, action: action)
    }

    private func caption(_ t: String) -> some View {
        Text(t).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
    }

    private var divider: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6) }

    @ViewBuilder private var addMenu: some View {
        if kind == .chat {
            row("photo", "Add images…") { pick(images: true); menu = nil }
            row("doc", "Add documents…", detail: "Word, Excel, PowerPoint, PDF, text") { pick(images: false); menu = nil }
        } else {
            coworkAddMenu
        }
    }

    /// The images and documents waiting to go with a chat message.
    private var fileChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(files, id: \.self) { u in
                    HStack(spacing: 5) {
                        Image(systemName: ChatAttachments.isImage(u) ? "photo" : DocumentViewer.symbol(u)).font(.system(size: 11)).foregroundStyle(Palette.ink2)
                        Text(u.lastPathComponent).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                        Button { files.removeAll { $0 == u } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Palette.ink3)
                    }
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.sidebar))
                }
            }
        }
    }

    private func pick(images: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if images { panel.allowedContentTypes = [.image] }
        panel.prompt = "Add"
        if panel.runModal() == .OK { files += panel.urls.filter { !files.contains($0) } }
    }

    @ViewBuilder private var coworkAddMenu: some View {
        row("doc.badge.plus", "Add files…") { chooseFiles(); menu = nil }
        row("folder", "Choose a folder…") { chooseFolder(); menu = nil }
        divider
        row("powerplug", "Web and connectors", detail: connectors ? "On" : "Off", checked: connectors) { connectors.toggle() }
    }

    @ViewBuilder private var modelMenu: some View {
        caption("Model")
        if engine.external {
            row("network", engine.modelShortName, detail: "Your server", checked: true) { menu = nil }
        } else {
            row("sparkles", "Inkling 2 Mini", checked: engine.modelShortName == "Inkling") {
                menu = nil
                if engine.modelShortName != "Inkling" { Task { await engine.switchModel(to: "inkling") } }
            }
            row("square.stack.3d.up", "Qwen4-35B-A3B", checked: engine.modelID == "qwen4") {
                menu = nil
                if engine.modelID != "qwen4" { Task { await engine.switchModel(to: "qwen4") } }
            }
            row("arrow.triangle.2.circlepath", "Looped Qwen 4", detail: "3 passes", checked: engine.modelID == "qwen4loop") {
                menu = nil
                if engine.modelID != "qwen4loop" { Task { await engine.switchModel(to: "qwen4loop") } }
            }
        }
        divider
        caption("Effort")
        ForEach(Effort.allCases.filter { !$0.isAuto || engine.autoEffort }) { e in
            row(e.isAuto ? "wand.and.stars" : "gauge.with.dots.needle.50percent", e.title, checked: chosenEffort == e) { effort = e }
        }
        if kind == .cowork {
            divider
            row("hare", "Faster steps", detail: "Steps at Medium", checked: faster) { faster.toggle() }
        }
    }

    @ViewBuilder private var folderMenu: some View {
        row("sparkle", kind == .cowork ? "A new folder for this task" : "No folder", checked: app.coworkFolder == nil) { app.coworkFolder = nil; menu = nil }
        if !app.shell.projects.isEmpty {
            divider
            caption("Projects")
            ForEach(app.shell.projects.prefix(10), id: \.self) { p in
                row("folder", (p as NSString).lastPathComponent, checked: app.coworkFolder?.path == p) { app.coworkFolder = URL(fileURLWithPath: p); menu = nil }
            }
        }
        divider
        row("folder.badge.plus", "Choose a folder…") { chooseFolder(); menu = nil }
    }

    @ViewBuilder private var askMenu: some View {
        row("checklist", "Plan first", detail: "Approve once, then it works", checked: planFirst) { planFirst = true; menu = nil }
        row("bolt", "Just start", detail: "No plan to approve", checked: !planFirst) { planFirst = false; menu = nil }
        Text("Deleting a file always asks.").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 6)
    }

    // MARK: Actions

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use folder"
        if panel.runModal() == .OK, let url = panel.url { app.coworkFolder = url.standardizedFileURL }
    }

    /// Files chosen here make their folder the working folder (the task reads them there).
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Use"
        if panel.runModal() == .OK, let url = panel.urls.first { app.coworkFolder = url.deletingLastPathComponent().standardizedFileURL }
    }

    /// A dropped folder becomes the working folder; dropped files make their folder the working folder.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        if kind == .chat {
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, !((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) else { return }
                    Task { @MainActor in if !files.contains(url) { files.append(url) } }
                }
            }
            return true
        }
        guard let p = providers.first else { return false }
        let app = self.app
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let folder = (isDir ? url : url.deletingLastPathComponent()).standardizedFileURL
            Task { @MainActor in app.coworkFolder = folder }
        }
        return true
    }

    private func send() {
        let task = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else { return }
        menu = nil
        let name = task.split(separator: " ").prefix(5).joined(separator: " ")
        if kind == .chat {
            app.startChat(task, attachments: files, effort: chosenEffort.rawValue)
            files = []
        } else {
            let folder = app.coworkFolder ?? CodeApp.newWorkFolder(name: name)
            app.startCowork(outcome: task, folder: folder, web: connectors, fasterSteps: faster, effort: chosenEffort.rawValue, planFirst: planFirst)
        }
        text = ""
        app.shell.reload(app)
    }
}

/// A row in the home box's panels: icon, title, a detail, and a check when it's the current choice.
private struct MenuRow: View {
    let symbol: String
    let title: String
    var detail: String?
    var checked = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 12.5)).foregroundStyle(Palette.ink2).frame(width: 18)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if checked { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.lilacStrong) }
            }
            .padding(.horizontal, 10).padding(.vertical, detail == nil ? 6 : 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovered ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: Resizable panes

/// The right panels' widths (Code's side pane, Cowork's task panel), in `data/code/panes.json`.
struct PaneWidths: Codable {
    var code: Double?
    var cowork: Double?
    /// Duo's chat column (the computer takes the rest).
    var duo: Double?
    private static var file: URL { CodePaths.data.appendingPathComponent("panes.json") }
    static func load() -> PaneWidths { (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file))) ?? PaneWidths() }
    func save() { try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic) }
}

/// The line on a right panel's left edge: drag it to resize the panel (wider to the left); a double click resets it.
struct ResizeDivider: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    var onReset: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double?
    @State private var hovered = false

    var body: some View {
        Rectangle().fill(hovered || start != nil ? Palette.lilacStrong : Palette.hairline)
            .frame(width: hovered || start != nil ? 2 : 1)
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .onHover { h in
                        hovered = h
                        if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { v in
                            if start == nil { start = width }
                            width = min(range.upperBound, max(range.lowerBound, (start ?? width) - v.translation.width))
                        }
                        .onEnded { _ in start = nil; onEnd() })
                    .onTapGesture(count: 2) { onReset() }
            }
            .help("Drag to resize; double-click to reset")
    }
}

// MARK: Composer keys

extension View {
    /// Shift+Return adds a new line; plain Return goes on to the field's onSubmit (send). ⌥Return still works too.
    func shiftReturnAddsLine(_ text: Binding<String>) -> some View {
        onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.contains(.shift) else { return .ignored }
            text.wrappedValue += "\n"
            return .handled
        }
    }
}

// MARK: Nova footer inside a page

private struct NovaFooterHiddenKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set where Nova already shows in the main sidebar (Duo's and Imagine's list columns).
    var novaFooterHidden: Bool {
        get { self[NovaFooterHiddenKey.self] }
        set { self[NovaFooterHiddenKey.self] = newValue }
    }
}
