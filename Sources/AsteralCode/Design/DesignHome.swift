import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// The Design home (prompt box, recent designs, examples, design systems), the new-design panel (type, fidelity,
// speaker notes, your templates, name, design system), duplicating designs and saving them as templates, and the
// Design composer's skills and design-system menu.

// MARK: Templates and duplicates

/// A design saved with "Duplicate as template": a copy of its folder in designs/_templates/<id>. Only your own
/// templates exist (no built-in ones); "From template" in the new-design panel starts a design from one.
struct DesignTemplate: Identifiable, Equatable {
    var design: DesignProject
    var folder: URL
    var id: UUID { design.id }
    var title: String { design.title }
}

extension DesignStore {
    nonisolated static var templatesRoot: URL { CodePaths.dir(designsRoot.appendingPathComponent("_templates", isDirectory: true)) }

    /// A copy of a design under a new id: its files, assets, tweaks and comments, with a new, empty chat.
    static func duplicate(_ d: DesignProject, title: String? = nil) -> DesignProject? {
        var copy = d
        copy.id = UUID()
        copy.sessionID = UUID()
        copy.title = title ?? "\(d.title) copy"
        copy.created = Date()
        copy.updated = Date()
        guard copyFolder(d.folder, to: copy.folder, keepComments: true) else { return nil }
        save(copy)
        return copy
    }

    /// Saves a copy of the design as one of your templates (without its comments or chat).
    static func saveTemplate(_ d: DesignProject) -> DesignTemplate? {
        var t = d
        t.id = UUID()
        t.sessionID = UUID()
        t.created = Date()
        t.updated = Date()
        let folder = templatesRoot.appendingPathComponent(t.id.uuidString, isDirectory: true)
        guard copyFolder(d.folder, to: folder, keepComments: false) else { return nil }
        writeMeta(t, to: folder)
        return DesignTemplate(design: t, folder: folder)
    }

    static func loadTemplates() -> [DesignTemplate] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: templatesRoot, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            (try? dec.decode(DesignProject.self, from: Data(contentsOf: dir.appendingPathComponent("design.json"))))
                .map { DesignTemplate(design: $0, folder: dir) }
        }
        .sorted { $0.design.created > $1.design.created }
    }

    static func deleteTemplate(_ t: DesignTemplate) {
        guard t.folder.deletingLastPathComponent().standardizedFileURL == templatesRoot.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: t.folder)
    }

    /// A new design from a template: its files, under a new name and the chosen design system.
    static func create(from t: DesignTemplate, title: String, system: DesignSystem) -> DesignProject? {
        var d = t.design
        d.id = UUID()
        d.sessionID = UUID()
        d.title = title
        d.systemID = system.id
        d.created = Date()
        d.updated = Date()
        guard copyFolder(t.folder, to: d.folder, keepComments: false) else { return nil }
        installRuntime(in: d.folder, system: system)
        save(d)
        return d
    }

    private static func copyFolder(_ src: URL, to dest: URL, keepComments: Bool) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dest.path) else { return false }
        do { try fm.copyItem(at: src, to: dest) } catch { return false }
        if !keepComments { try? fm.removeItem(at: dest.appendingPathComponent(".asteral/comments.json")) }
        return true
    }

    private static func writeMeta(_ d: DesignProject, to folder: URL) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(d).write(to: folder.appendingPathComponent("design.json"), options: .atomic)
    }

    /// When the design last changed: its newest page file, or its record.
    nonisolated static func edited(_ d: DesignProject, in folder: URL? = nil) -> Date {
        let dir = folder ?? d.folder
        let dates = ["index.html", "styles.css", "script.js"].compactMap {
            (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent($0).path))?[.modificationDate] as? Date
        }
        return max(d.updated, dates.max() ?? .distantPast)
    }
}

extension CodeApp {
    /// The Design home: no design or system open (the Design row in the sidebar, the title's icon in a design).
    func showDesignHome() {
        page = nil
        space = nil
        area = .design
        openDesign = nil
        openSystem = nil
        designSession = nil
        designs = DesignStore.loadDesigns()
        systems = DesignStore.loadSystems()
    }

    @discardableResult
    func duplicate(design d: DesignProject, open: Bool = false) -> DesignProject? {
        guard let copy = DesignStore.duplicate(d) else { return nil }
        designs.insert(copy, at: 0)
        shell.reload(self)
        if open { self.open(design: copy) }
        return copy
    }

    @discardableResult
    func saveAsTemplate(_ d: DesignProject) -> DesignTemplate? {
        let t = DesignStore.saveTemplate(d)
        if t != nil { liveSession(id: d.sessionID)?.notice("Saved \"\(d.title)\" as a template. Start a design from it with New design → From template.") }
        return t
    }

    /// Starts a design from one of your templates, then sends the prompt (if any) with what Nova needs to know.
    @discardableResult
    func newDesign(from t: DesignTemplate, title: String, system: DesignSystem, prompt: String, files: [URL] = []) -> DesignProject? {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard let d = DesignStore.create(from: t, title: name.isEmpty ? t.title : name, system: system) else { return nil }
        designs.insert(d, at: 0)
        shell.reload(self)
        open(design: d)
        let ask = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.isEmpty || !files.isEmpty, let session = designSession else { return d }
        let text = "This design starts from my template \"\(t.title)\": its files are already in the folder. Read index.html and "
            + "styles.css first, keep the structure and visual style, and adapt it to this brief:\n\n" + ask
        if files.isEmpty { session.send(text); return d }
        let canSee = engine.supportsImages
        session.preparing = "Reading the attached material…"
        Task {
            let items = files.compactMap { DesignInputs.importFile($0, into: d.folder, canSee: canSee) }
            session.preparing = nil
            session.send(DesignInputs.message(text, items: items, session: session, canSee: canSee), images: items.flatMap(\.visionImages))
        }
        return d
    }

    /// Switches a design to another design system: its tokens stylesheet, the canvas and Nova's prompt follow.
    func setSystem(_ s: DesignSystem, for d: DesignProject) {
        var changed = designs.first { $0.id == d.id } ?? d
        guard changed.systemID != s.id else { return }
        changed.systemID = s.id
        DesignStore.save(changed)
        DesignStore.installRuntime(in: changed.folder, system: s)
        if let i = designs.firstIndex(where: { $0.id == d.id }) { designs[i] = changed }
        if openDesign?.id == d.id { openDesign = changed }
        if let session = liveSession(id: d.sessionID), let ctx = session.design {
            ctx.design = changed
            ctx.system = s
            session.notice("Design system: \(s.name). Nova follows it from your next message; ask it to restyle the design to apply it everywhere.")
        }
        // After the canvas has the new design: swap the token stylesheet in place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NotificationCenter.default.post(name: .asteralTokensChanged, object: s.id) }
    }
}

// MARK: Thumbnails

/// Small pictures of designs for the home's cards: `.asteral/thumbnail.png`, rendered offscreen one at a time when a
/// design's files are newer than its picture. Screenshots Nova took while checking a design are used meanwhile.
@MainActor
final class DesignThumbnails: ObservableObject {
    static let shared = DesignThumbnails()
    @Published private(set) var version = 0
    private var queue: [DesignProject] = []
    private var running = false
    private var renderer: DesignRenderer?

    nonisolated static func url(in folder: URL) -> URL { folder.appendingPathComponent(".asteral/thumbnail.png") }

    /// The picture to show for a design folder, if there is one.
    nonisolated static func image(in folder: URL) -> URL? {
        let fm = FileManager.default
        let thumb = url(in: folder)
        if fm.fileExists(atPath: thumb.path) { return thumb }
        let screens = folder.appendingPathComponent(".asteral/screens")
        let names = ((try? fm.contentsOfDirectory(atPath: screens.path)) ?? []).filter { $0.hasSuffix(".png") }
        let first = ["desktop.png", "slide-1.png", "page-1.png", "frame-1.png"].first(where: names.contains) ?? names.sorted().first
        return first.map { screens.appendingPathComponent($0) }
    }

    /// True when the design has real content and no picture newer than its files.
    nonisolated static func isStale(_ d: DesignProject) -> Bool {
        guard let html = try? String(contentsOf: d.entry, encoding: .utf8), !html.contains("asteral-empty") else { return false }
        let date = (try? FileManager.default.attributesOfItem(atPath: url(in: d.folder).path))?[.modificationDate] as? Date
        return date.map { $0 < DesignStore.edited(d) } ?? true
    }

    func refresh(_ designs: [DesignProject]) {
        let ids = Set(queue.map(\.id))
        queue += designs.prefix(24).filter { !ids.contains($0.id) && Self.isStale($0) }
        guard !running, !queue.isEmpty else { return }
        running = true
        Task { await drain() }
    }

    private func drain() async {
        while !queue.isEmpty {
            let d = queue.removeFirst()
            guard FileManager.default.fileExists(atPath: d.entry.path) else { continue }
            let r = renderer ?? DesignRenderer()
            renderer = r
            if d.kind.frameSelector != nil && d.kind != .motion {
                let (w, h) = d.kind.frameSize
                await r.load(d, width: CGFloat(w), height: CGFloat(h), fragment: "capture=0")
            } else if d.kind == .motion {
                await r.load(d, width: 1920, height: 1080)
                try? await Task.sleep(nanoseconds: 600_000_000)
            } else {
                await r.load(d, width: 1440, height: 900)
            }
            if let img = await r.snapshot(), let png = Self.downscaled(img, width: 560) {
                let dest = Self.url(in: d.folder)
                try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? png.write(to: dest, options: .atomic)
                version += 1
            }
        }
        running = false
        renderer = nil
    }

    static func downscaled(_ image: NSImage, width: CGFloat) -> Data? {
        // Through TIFF: WebKit's snapshot images draw blank when rendered directly offscreen.
        guard let tiff = image.tiffRepresentation, let cg = NSBitmapImageRep(data: tiff)?.cgImage, cg.width > 0 else { return nil }
        let w = Int(width), h = Int((CGFloat(cg.height) * width / CGFloat(cg.width)).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // A page that hasn't painted comes back fully transparent: keep no picture rather than a blank one.
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let count = ctx.bytesPerRow * h
        guard stride(from: 3, to: count, by: 4 * 97).contains(where: { px[$0] != 0 }) else { return nil }
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

// MARK: Examples

/// Example prompts for the home's Examples tab: briefs to start from (no files, no shipped templates).
enum DesignExamples {
    struct Example: Identifiable { let title: String; let kind: DesignKind; let prompt: String; var id: String { title } }

    static let all: [Example] = [
        Example(title: "Habit tracker app", kind: .prototype, prompt: "A mobile habit tracker for people building a morning routine: today's checklist with streaks, a weekly heatmap, and a sheet to add a habit with a reminder time. Clickable between the three screens."),
        Example(title: "Seed pitch deck", kind: .slides, prompt: "A 10-slide seed pitch deck for \"Harbor\", a bookkeeping assistant for independent cafés: the problem, how it works, traction (240 cafés, 18% monthly growth), business model, team and the ask (€1.5M)."),
        Example(title: "Product launch page", kind: .landing, prompt: "A landing page for \"Halden\", a desk lamp that follows the color of daylight. A hero with the lamp, three benefits, a morning-to-evening comparison, reviews, specs and a pre-order call to action at €149."),
        Example(title: "Case study one-pager", kind: .onepager, prompt: "A printable one-page case study: how a 40-person design studio cut handoff time by 35% with a shared component library. Problem, approach, three big result numbers and a client quote."),
        Example(title: "Operations dashboard", kind: .wireframe, prompt: "A wireframe for a bike-sharing operations dashboard: fleet status, stations that need rebalancing, a map area, alerts and a filter bar. Annotate the key interactions."),
        Example(title: "Workshop announcement", kind: .social, prompt: "Three square social posts announcing a weekend ceramics workshop in Lisbon: a bold title card, a \"what you'll make\" card, and a card with the date, place and price."),
        Example(title: "Podcast logo sting", kind: .motion, prompt: "A 6-second pixel-art logo sting for a podcast called \"Night Shift\": a moon rises over a dithered city skyline, windows light up one by one, then the title types in and holds."),
        Example(title: "Settings with an assistant", kind: .prototype, prompt: "A settings page for a note-taking app: account, appearance, sync, and an assistant that drafts a weekly review from sample notes. Toggles, a theme picker and a danger zone."),
    ]
}

// MARK: Home

struct DesignHomeView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case recent = "Recent", yours = "Your designs", examples = "Examples", systems = "Design systems"
        var id: String { rawValue }
    }
    /// Snapshots pick the tab.
    nonisolated(unsafe) static var snapshotTab: Tab?

    @EnvironmentObject var app: CodeApp
    @EnvironmentObject var engine: EngineConnection
    @ObservedObject private var thumbs = DesignThumbnails.shared
    @State private var tab: Tab = .recent
    @State private var prompt = ""
    @State private var files: [URL] = []
    @State private var site = ""
    @State private var askSite = false
    @State private var siteDraft = ""
    @State private var systemID = ""
    @State private var showPanel = false
    @State private var dropping = false
    @State private var filter = ""
    @State private var confirmDelete: DesignProject?
    @FocusState private var focused: Bool

    private var kind: DesignKind { DesignKind.infer(from: prompt) }
    private var system: DesignSystem? { NewDesignPanel.defaultSystem(app.systems, preferred: systemID) }
    private var canSend: Bool { (!prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty || !site.isEmpty) && system != nil }
    private var sorted: [DesignProject] { app.designs.sorted { DesignStore.edited($0) > DesignStore.edited($1) } }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 14) {
                        PetView(mood: engine.state == .ready ? .ready : .napping, size: 56)
                        Text("What do you want to design?").font(Typo.largeTitle).foregroundStyle(Palette.ink)
                    }
                    .padding(.top, 64).padding(.bottom, 20)
                    .id("top")
                    promptCard.frame(maxWidth: 680)
                    VStack(alignment: .leading, spacing: 22) {
                        tabBar
                        content(proxy)
                    }
                    .frame(maxWidth: 1120)
                    .padding(.top, 52)
                }
                .padding(.horizontal, 40).padding(.bottom, 56)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
        }
        .overlay(alignment: .top) { Color.clear.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .sheet(isPresented: $showPanel) { NewDesignSheet(prompt: prompt, files: files, site: site) }
        .confirmationDialog("Delete \u{201C}\(confirmDelete?.title ?? "")\u{201D}?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete design", role: .destructive) { if let d = confirmDelete { app.delete(design: d); app.shell.reload(app) }; confirmDelete = nil }
            Button("Cancel", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("Its files and chat are removed from this Mac. This can't be undone.")
        }
        .onAppear {
            app.designs = DesignStore.loadDesigns()
            if app.systems.isEmpty { app.systems = DesignStore.loadSystems() }
            if let t = Self.snapshotTab { tab = t }
            thumbs.refresh(sorted)
            focused = true
        }
    }

    // MARK: Prompt

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !files.isEmpty || !site.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if !site.isEmpty { DesignFileChip(text: site, symbol: "globe") { site = "" } }
                        ForEach(files, id: \.self) { url in DesignFileChip(text: url.lastPathComponent, symbol: DesignFileChip.symbol(for: url)) { files.removeAll { $0 == url } } }
                    }
                }
            }
            TextField("Describe what you want to create…", text: $prompt, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14.5)).foregroundStyle(Palette.ink)
                .lineLimit(3...10)
                .focused($focused)
                .onSubmit(send)
                .shiftReturnAddsLine($prompt)
            HStack(spacing: 8) {
                Menu {
                    Button("Images, mockups or documents…") { attach() }
                    Button("A website's look…") { siteDraft = site; askSite = true }
                } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink2)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Attach mockups, screenshots, logos, Word, PowerPoint, Excel, PDF, or a website to match (or drop files here)")
                .popover(isPresented: $askSite, arrowEdge: .bottom) { sitePopover }
                Button { showPanel = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: kind.symbol).font(.system(size: 10.5))
                        Text(prompt.isEmpty ? "Type, fidelity, name…" : kind.title).font(Typo.caption.weight(.medium))
                        Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold))
                    }
                    .foregroundStyle(Palette.ink2).padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.sidebar))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("The kind follows your description. Open the new design panel to choose the type, fidelity, speaker notes, a template and a name.")
                Spacer(minLength: 6)
                Menu {
                    ForEach(app.systems) { s in
                        Toggle(s.pickerLabel, isOn: Binding(get: { s.id == system?.id }, set: { if $0 { systemID = s.id } }))
                    }
                    Divider()
                    Button("New design system…") { app.showNewSystem = true }
                } label: {
                    HStack(spacing: 5) {
                        SystemDot(system: system)
                        Text(system?.name ?? "No design system").font(Typo.caption.weight(.medium)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold))
                    }
                    .foregroundStyle(Palette.ink2).padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Design system")
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.onPastel)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(canSend ? Palette.lilacStrong : Palette.selection))
                }
                .buttonStyle(.plain).disabled(!canSend).keyboardShortcut(.return, modifiers: .command)
                .help("Create (⏎; ⇧⏎ adds a line)")
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropping ? Palette.lilacStrong : focused ? Palette.lilacStrong.opacity(0.7) : Palette.hairline, lineWidth: dropping ? 2 : 1))
        .shadow(color: Palette.onPastel.opacity(0.06), radius: 12, y: 4)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in if !files.contains(url) { files.append(url) } }
                }
            }
            return true
        }
    }

    private var sitePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Match a website's look").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            Text("Nova gets its real colors, fonts, type scale, radii and components, plus a screenshot, and designs in that style.")
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            TextField("example.com", text: $siteDraft).textFieldStyle(.roundedBorder).onSubmit(addSite)
            HStack {
                Spacer()
                Button("Cancel") { askSite = false }.buttonStyle(SecondaryButtonStyle(height: 24))
                Button("Add", action: addSite).buttonStyle(PrimaryButtonStyle(height: 24))
                    .disabled(siteDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16).frame(width: 300)
    }

    private func addSite() { site = siteDraft.trimmingCharacters(in: .whitespaces); askSite = false }

    private func attach() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = DesignInputs.allowedTypes
        if p.runModal() == .OK { files += p.urls.filter { !files.contains($0) } }
    }

    private func send() {
        guard canSend, let system else { return }
        app.newDesign(title: "", kind: kind, system: system, prompt: prompt, files: files, site: site)
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(alignment: .bottom, spacing: 24) {
            ForEach(Tab.allCases) { t in
                Button { tab = t } label: {
                    VStack(spacing: 8) {
                        Text(t.rawValue).font(.system(size: 13, weight: tab == t ? .semibold : .medium))
                            .foregroundStyle(tab == t ? Palette.ink : Palette.ink2)
                        Rectangle().fill(tab == t ? Palette.ink : .clear).frame(height: 2)
                    }
                    .fixedSize().contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 12)
            if tab == .yours && !app.designs.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.ink3)
                    TextField("Search designs", text: $filter).textFieldStyle(.plain).font(Typo.body)
                }
                .padding(.horizontal, 9).frame(width: 200, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
                .padding(.bottom, 8)
            }
            Button { prompt = ""; files = []; site = ""; showPanel = true } label: { Label("New design", systemImage: "plus") }
                .buttonStyle(SecondaryButtonStyle(height: 26)).padding(.bottom, 8)
                .help("New design: prototype, slide deck, from one of your templates, or another kind (⌘N)")
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    @ViewBuilder private func content(_ proxy: ScrollViewProxy) -> some View {
        switch tab {
        case .recent:
            if app.designs.isEmpty {
                empty("No designs yet", "Describe one above, or start from one of the examples.", action: ("See examples", { tab = .examples }))
            } else {
                designGrid(Array(sorted.prefix(8)))
            }
        case .yours:
            let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
            let list = sorted.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.kind.title.lowercased().contains(q) }
            if app.designs.isEmpty {
                empty("Your designs appear here", "Every design you make is kept in the designs folder on this Mac.", action: nil)
            } else if list.isEmpty {
                empty("No designs match \u{201C}\(filter)\u{201D}", "Try another word from a title or a kind.", action: nil)
            } else {
                designGrid(list)
            }
        case .examples:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 18)], alignment: .leading, spacing: 18) {
                ForEach(DesignExamples.all) { ex in
                    ExampleCard(example: ex) {
                        prompt = ex.prompt
                        focused = true
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) }
                    }
                }
            }
        case .systems:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20)], alignment: .leading, spacing: 22) {
                NewSystemCard { app.showNewSystem = true }
                ForEach(app.systems) { s in
                    SystemCard(system: s, uses: app.designs.filter { $0.systemID == s.id }.count) { app.open(system: s) }
                        .contextMenu {
                            Button("Open") { app.open(system: s) }
                            Button("Start a design with it") { systemID = s.id; focused = true; withAnimation { proxy.scrollTo("top", anchor: .top) } }
                            if !s.builtIn { Divider(); Button("Delete design system", role: .destructive) { app.delete(system: s) } }
                        }
                }
            }
        }
    }

    private func designGrid(_ list: [DesignProject]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 20)], alignment: .leading, spacing: 24) {
            ForEach(list) { d in
                DesignHomeCard(design: d, version: thumbs.version) { app.open(design: d) }
                    .contextMenu {
                        Button("Open") { app.open(design: d) }
                        Button("Duplicate") { app.duplicate(design: d); thumbs.refresh(sorted) }
                        Button("Duplicate as template") { app.saveAsTemplate(d) }
                        Divider()
                        Button("Delete…", role: .destructive) { confirmDelete = d }
                    }
            }
        }
    }

    private func empty(_ title: String, _ text: String, action: (String, () -> Void)?) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(text).font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
            if let action { Button(action.0, action: action.1).buttonStyle(SecondaryButtonStyle(height: 26)).padding(.top, 6) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 56)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
    }
}

/// A design on the home: its picture, title, kind and when it was last edited.
private struct DesignHomeCard: View {
    let design: DesignProject
    let version: Int
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DesignThumb(folder: design.folder, kind: design.kind, version: version, hover: hover)
            VStack(alignment: .leading, spacing: 3) {
                Text(design.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                HStack(spacing: 5) {
                    Image(systemName: design.kind.symbol).font(.system(size: 9.5))
                    Text("\(design.kind.title) · Edited \(Self.relative(DesignStore.edited(design)))").lineLimit(1)
                }
                .font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .help("Open \(design.title)")
    }

    static func relative(_ date: Date) -> String {
        if Date().timeIntervalSince(date) < 60 { return "just now" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }
}

/// A design's picture in a 16:10 frame, or a quiet placeholder with its kind's symbol.
private struct DesignThumb: View {
    let folder: URL
    let kind: DesignKind
    var version = 0
    var hover = false
    var selected = false

    var body: some View {
        Color.clear
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let url = DesignThumbnails.image(in: folder) {
                    Thumbnail(path: url.path, maxPixels: 640, fill: true).id("\(url.path)#\(version)")
                } else {
                    ZStack {
                        Palette.sidebar
                        Image(systemName: kind.symbol).font(.system(size: 24, weight: .light)).foregroundStyle(Palette.ink3)
                    }
                }
            }
            .background(Palette.sidebar)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Palette.lilacStrong : hover ? Palette.lilacStrong.opacity(0.8) : Palette.hairline, lineWidth: selected ? 2 : 1))
            .shadow(color: .black.opacity(hover ? 0.08 : 0), radius: 10, y: 4)
            .animation(.easeOut(duration: 0.15), value: hover)
    }
}

private struct ExampleCard: View {
    let example: DesignExamples.Example
    let use: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: example.kind.symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.onPastel)
                    .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.lilac))
                VStack(alignment: .leading, spacing: 1) {
                    Text(example.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(example.kind.title).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            Text(example.prompt).font(.system(size: 12)).foregroundStyle(Palette.ink2).lineSpacing(2)
                .lineLimit(6).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Use this prompt", action: use).buttonStyle(SecondaryButtonStyle(height: 26))
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hover ? Palette.lilacStrong.opacity(0.8) : Palette.hairline))
        .onHover { hover = $0 }
    }
}

/// A design system's colors as a small strip.
private struct SystemSwatches: View {
    let system: DesignSystem
    var body: some View {
        let colors = system.structuredTokens?.color ?? [:]
        let keys = ["bg", "subtle", "accent", "warm", "cool", "text"].filter { colors[$0] != nil }
        HStack(spacing: 0) {
            if keys.isEmpty { Palette.sidebar } else {
                ForEach(keys, id: \.self) { k in (Color(hexString: colors[k]?.light ?? "") ?? Palette.sidebar) }
            }
        }
    }
}

/// A design system's accent as a dot (in the prompt box's system menu).
private struct SystemDot: View {
    let system: DesignSystem?
    var body: some View {
        Circle().fill(system?.structuredTokens?.color["accent"].flatMap { Color(hexString: $0.light) } ?? Palette.lilac)
            .frame(width: 9, height: 9).overlay(Circle().strokeBorder(Palette.ink.opacity(0.15)))
    }
}

private struct SystemCard: View {
    let system: DesignSystem
    let uses: Int
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SystemSwatches(system: system)
                .frame(height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hover ? Palette.lilacStrong.opacity(0.8) : Palette.hairline))
            VStack(alignment: .leading, spacing: 3) {
                Text(system.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(caption).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .help("Open the style guide and its chat")
    }

    private var caption: String {
        let origin = system.builtIn ? "Built in" : system.source.map { "From \(($0 as NSString).lastPathComponent)" } ?? "Yours"
        return uses == 0 ? origin : "\(origin) · \(uses) design\(uses == 1 ? "" : "s")"
    }
}

private struct NewSystemCard: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hover ? Palette.sidebar : .clear)
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.ink3.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Image(systemName: "plus").font(.system(size: 18, weight: .light)).foregroundStyle(Palette.ink2)
            }
            .frame(height: 72)
            VStack(alignment: .leading, spacing: 3) {
                Text("New design system").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("From a codebase, a website or your notes").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hover = $0 }
    }
}

/// An attached file or website, removable.
struct DesignFileChip: View {
    let text: String
    let symbol: String
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(text).font(Typo.caption).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(Palette.ink3)
        }
        .foregroundStyle(Palette.ink2).padding(.horizontal, 9).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
    }

    static func symbol(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if DesignInputs.imageTypes.contains(ext) { return "photo" }
        if ["ppt", "pptx", "key"].contains(ext) { return "rectangle.on.rectangle" }
        if ["xls", "xlsx", "csv", "numbers"].contains(ext) { return "tablecells" }
        return "doc.text"
    }
}

// MARK: New design panel

/// "New design": the type (Prototype, Slide deck, From template, Other), its options, then a name (required), the
/// design system and an optional prompt.
struct NewDesignPanel: View {
    enum TypeTab: String, CaseIterable, Identifiable {
        case prototype = "Prototype", deck = "Slide deck", template = "From template", other = "Other"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .prototype: return "cursorarrow.click.2"
            case .deck: return "rectangle.on.rectangle"
            case .template: return "square.on.square.dashed"
            case .other: return "square.grid.2x2"
            }
        }
    }
    enum Fidelity { case wireframe, high }

    /// The kinds under Other, with the names the panel shows.
    static let otherKinds: [(DesignKind, String, String)] = [
        (.onepager, "Document or one-pager", "Printable A4 pages: briefs, reports, case studies, resumes"),
        (.landing, "Landing page", "A responsive marketing web page"),
        (.social, "Social posts", "Square, portrait or story posts"),
        (.motion, "Animated video", "Pixel-art or dithered motion, exported to video"),
    ]

    /// The design system a new design starts with: the one picked, else the one marked Default for new designs,
    /// else Asteral Nebula, else the first.
    static func defaultSystem(_ systems: [DesignSystem], preferred: String = "") -> DesignSystem? {
        systems.first { $0.id == preferred } ?? DesignStore.defaultSystemID.flatMap { id in systems.first { $0.id == id } }
            ?? systems.first { $0.id == "builtin-nebula" } ?? systems.first
    }

    @EnvironmentObject var app: CodeApp
    @Environment(\.dismiss) private var dismiss
    @State private var type: TypeTab
    @State private var fidelity: Fidelity
    @State private var notes = false
    @State private var otherKind: DesignKind
    @State private var templateID: UUID?
    @State private var templates: [DesignTemplate] = []
    @State private var name = ""
    @State private var systemID = ""
    @State private var prompt: String
    @State private var files: [URL]
    @State private var site: String
    @FocusState private var nameFocused: Bool

    init(prompt: String = "", files: [URL] = [], site: String = "", type: TypeTab? = nil) {
        let k = DesignKind.infer(from: prompt)
        let empty = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inferred: TypeTab = empty ? .prototype : k == .slides ? .deck : (k == .prototype || k == .wireframe) ? .prototype : .other
        _type = State(initialValue: type ?? inferred)
        _fidelity = State(initialValue: !empty && k == .wireframe ? .wireframe : .high)
        _otherKind = State(initialValue: Self.otherKinds.map(\.0).contains(k) ? k : .onepager)
        _prompt = State(initialValue: prompt)
        _files = State(initialValue: files)
        _site = State(initialValue: site)
    }

    private var kind: DesignKind {
        switch type {
        case .prototype: return fidelity == .wireframe ? .wireframe : .prototype
        case .deck: return .slides
        case .template: return selectedTemplate?.design.kind ?? .prototype
        case .other: return otherKind
        }
    }
    private var selectedTemplate: DesignTemplate? { templates.first { $0.id == templateID } }
    private var system: DesignSystem? { Self.defaultSystem(app.systems, preferred: systemID) }
    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && system != nil && (type != .template || selectedTemplate != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("New design").font(Typo.title).foregroundStyle(Palette.ink)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).keyboardShortcut(.cancelAction).help("Close")
            }
            typeTabs
            typeOptions.frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            HStack(alignment: .top, spacing: 14) {
                field("Project name") {
                    TextField("e.g. Harbor onboarding", text: $name).textFieldStyle(.roundedBorder).focused($nameFocused).onSubmit(create)
                }
                field("Design system") {
                    Picker("", selection: Binding(get: { system?.id ?? "" }, set: { systemID = $0 })) {
                        ForEach(app.systems) { Text($0.pickerLabel).tag($0.id) }
                    }
                    .labelsHidden()
                }
                .frame(width: 220)
            }
            field("Prompt (optional)") {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $prompt)
                            .font(.system(size: 13)).scrollContentBackground(.hidden).scrollIndicators(.never)
                            .padding(.horizontal, 5).padding(.vertical, 7)
                        if prompt.isEmpty {
                            Text(promptPlaceholder).font(.system(size: 13)).foregroundStyle(Palette.ink3)
                                .padding(.horizontal, 10).padding(.vertical, 7).allowsHitTesting(false)
                        }
                    }
                    .frame(height: 76)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                    HStack(spacing: 6) {
                        SquareIconButton(symbol: "paperclip", help: "Attach mockups, screenshots, logos, Word, PowerPoint, Excel, PDF or text") { attach() }
                        if !site.isEmpty { DesignFileChip(text: site, symbol: "globe") { site = "" } }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(files, id: \.self) { url in DesignFileChip(text: url.lastPathComponent, symbol: DesignFileChip.symbol(for: url)) { files.removeAll { $0 == url } } }
                            }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Text(footnote).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28))
                Button("Create", action: create).buttonStyle(PrimaryButtonStyle(height: 28))
                    .keyboardShortcut(.return, modifiers: .command).disabled(!canCreate)
                    .help(name.trimmingCharacters(in: .whitespaces).isEmpty ? "Name the project first" : "Create (⌘⏎)")
            }
        }
        .padding(24)
        .frame(width: 640)
        .background(Palette.canvas)
        .onAppear {
            if app.systems.isEmpty { app.systems = DesignStore.loadSystems() }
            templates = DesignStore.loadTemplates()
            if templateID == nil { templateID = templates.first?.id }
            nameFocused = true
        }
    }

    private var promptPlaceholder: String {
        if type == .template { return "How to adapt the template: the new content, audience, changes…" }
        switch kind {
        case .slides: return "What the deck is about, who it's for, and how many slides…"
        case .wireframe: return "The screens or page to wireframe, and what matters most…"
        default: return "Describe what you want to create…"
        }
    }

    private var footnote: String {
        switch type {
        case .prototype: return fidelity == .wireframe ? "Grayscale and low fidelity. Nova uses the wireframe rules." : "Interactive, on the design system, with real content."
        case .deck: return notes ? "16:9 slides with speaker notes. Export to PDF or PowerPoint." : "16:9 slides. Export to PDF or PowerPoint."
        case .template: return selectedTemplate.map { "A copy of \u{201C}\($0.title)\u{201D} (\($0.design.kind.title.lowercased()))." } ?? "Your templates only."
        case .other: return kind.blurb + "."
        }
    }

    // MARK: Type

    private var typeTabs: some View {
        HStack(spacing: 2) {
            ForEach(TypeTab.allCases) { t in
                Button { type = t } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.symbol).font(.system(size: 10.5))
                        Text(t.rawValue).font(Typo.label)
                    }
                    .foregroundStyle(type == t ? Palette.onPastel : Palette.ink2)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(type == t ? Palette.lilac : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.sidebar))
    }

    @ViewBuilder private var typeOptions: some View {
        switch type {
        case .prototype:
            HStack(spacing: 12) {
                OptionCard(symbol: "square.dashed", title: "Wireframe", text: "Grayscale and low fidelity, to settle structure and flow fast.", on: fidelity == .wireframe) { fidelity = .wireframe }
                OptionCard(symbol: "sparkles", title: "High fidelity", text: "Polished and on your design system, with real content and states.", on: fidelity == .high) { fidelity = .high }
            }
        case .deck:
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Use speaker notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("Nova writes what to say for each slide, kept with the slide. Present with notes shows them to you while you present.")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle("Use speaker notes", isOn: $notes).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        case .template:
            if templates.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "square.on.square.dashed").font(.system(size: 18, weight: .light)).foregroundStyle(Palette.ink3).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No templates yet").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                        Text("Turn any design into a template: right-click it on the Design home, or choose ⋯ → Duplicate as template in an open design. Your templates appear here.")
                            .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 180), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(templates) { t in
                            VStack(alignment: .leading, spacing: 6) {
                                DesignThumb(folder: t.folder, kind: t.design.kind, selected: templateID == t.id)
                                Text(t.title).font(.system(size: 12, weight: templateID == t.id ? .semibold : .medium)).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { templateID = t.id; systemID = t.design.systemID }
                            .contextMenu {
                                Button("Delete template", role: .destructive) {
                                    DesignStore.deleteTemplate(t)
                                    templates = DesignStore.loadTemplates()
                                    if templateID == t.id { templateID = templates.first?.id }
                                }
                            }
                        }
                    }
                    .padding(2)
                }
                .frame(maxHeight: 196)
            }
        case .other:
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Self.otherKinds, id: \.0) { k, title, text in
                    OptionCard(symbol: k.symbol, title: title, text: text, on: otherKind == k, compact: true) { otherKind = k }
                }
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Palette.ink3)
            content()
        }
    }

    private func attach() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.allowedContentTypes = DesignInputs.allowedTypes
        if p.runModal() == .OK { files += p.urls.filter { !files.contains($0) } }
    }

    private func create() {
        guard canCreate, let system else { return }
        let title = name.trimmingCharacters(in: .whitespaces)
        if type == .template, let t = selectedTemplate {
            app.newDesign(from: t, title: title, system: system, prompt: prompt, files: files)
        } else {
            app.newDesign(title: title, kind: kind, system: system, prompt: prompt, files: files, site: site, speakerNotes: type == .deck && notes)
        }
        dismiss()
    }
}

/// A choice in the new-design panel: symbol, title and a line of text; lilac ring when chosen.
private struct OptionCard: View {
    let symbol: String
    let title: String
    let text: String
    let on: Bool
    var compact = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Palette.onPastel : Palette.ink2)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Palette.lilac : Palette.sidebar))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(text).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(compact ? 2 : 3)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
                    .foregroundStyle(on ? Palette.lilacStrong : Palette.ink3.opacity(0.6))
            }
            .padding(compact ? 12 : 14)
            .frame(maxWidth: .infinity, minHeight: compact ? 84 : 112, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Palette.lilacStrong : hover ? Palette.lilacStrong.opacity(0.6) : Palette.hairline, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: Composer menu

/// The Design composer's "+" menu section: the design skills (picking one puts `/name ` before the draft, which loads
/// the skill with the message) and the design's design system.
struct DesignComposerSkills: View {
    @ObservedObject var session: AgentSession
    @EnvironmentObject var app: CodeApp

    var body: some View {
        Section("Skills and design systems") {
            ForEach(CoworkSkills.all().filter { DesignSkills.names.contains($0.name) }) { s in
                Button { use(s.name) } label: {
                    Text(s.name)
                    Text(s.description.replacingOccurrences(of: "Asteral Design: ", with: ""))
                }
            }
            if let d = session.design?.design {
                Menu("Design system: \(session.design?.system?.name ?? "none")") {
                    ForEach(app.systems) { s in
                        Toggle(s.name, isOn: Binding(get: { s.id == d.systemID }, set: { if $0 { app.setSystem(s, for: d) } }))
                    }
                    Divider()
                    Button("New design system…") { app.showNewSystem = true }
                }
            }
        }
    }

    private func use(_ name: String) {
        let draft = session.draft
        let rest = draft.hasPrefix("/") ? (draft.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? "") : draft
        session.draft = "/\(name) " + rest
    }
}

// MARK: Snapshots

/// `--snapshot <out> <project> --design --home`: the Design home (each tab) and the new-design panel (each type),
/// with a few demo designs and a template that are removed afterwards.
enum DesignHomeSnapshot {
    @MainActor
    static func run(app: CodeApp, out: URL, dark: Bool, args: [String]) -> Never {
        app.enterDesign()
        let nebula = app.systems.first { $0.id == "builtin-nebula" }!
        let neutral = app.systems.first { $0.id == "builtin-neutral" } ?? nebula
        func page(_ body: String, kind: DesignKind) -> String {
            """
            <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="design-system.css"><link rel="stylesheet" href="asteral-runtime.css">
            <style>body{margin:0;font-family:var(--font-body);color:var(--color-text);background:var(--color-bg)} h1{font-family:var(--font-display);margin:0}
            .slide{padding:140px;box-sizing:border-box;background:var(--color-accent)} .slide h1{font-size:150px;line-height:1} .slide p{font-size:44px}
            .hero{padding:120px 120px 80px} .hero h1{font-size:88px;max-width:900px;line-height:1.02} .hero p{font-size:24px;color:var(--color-text-muted);max-width:640px}
            .btn{display:inline-block;margin-top:24px;padding:16px 28px;border-radius:12px;background:var(--color-accent);font-weight:600}
            .cards{display:grid;grid-template-columns:repeat(3,1fr);gap:24px;padding:0 120px} .card{height:220px;border-radius:20px;background:var(--color-surface);border:1px solid var(--color-border)}
            </style></head><body data-kind="\(kind.rawValue)">\(body)<script src="asteral-runtime.js"></script></body></html>
            """
        }
        var made: [DesignProject] = []
        func make(_ title: String, _ kind: DesignKind, _ system: DesignSystem, _ body: String?) -> DesignProject {
            let d = DesignStore.create(title: title, kind: kind, system: system)
            if let body { try? page(body, kind: kind).write(to: d.entry, atomically: true, encoding: .utf8) }
            made.append(d)
            return d
        }
        _ = make("Habit tracker", .prototype, neutral, nil)
        _ = make("Tidewater landing page", .landing, neutral, "<section class=\"hero\"><h1>Tides you can trust, even offline.</h1><p>Predictions for 3,000 harbours, on your iPhone.</p><span class=\"btn\">Get Tidewater</span></section><div class=\"cards\"><div class=\"card\"></div><div class=\"card\"></div><div class=\"card\"></div></div>")
        let deck = make("Asteral pitch", .slides, nebula, "<section class=\"slide\"><h1>Your models.<br>Your Mac.</h1><p>A private AI studio for code and design.</p></section>")
        _ = make("Studio case study", .onepager, nebula, nil)
        app.designs = DesignStore.loadDesigns()
        // Pictures for two cards, drawn here (offscreen WebKit doesn't paint in snapshot runs).
        for (d, colors) in [(made[1], (0xFFFFFF, 0x2563EB)), (made[2], (0xD6C8F4, 0x3A2F5E))] {
            let img = NSImage(size: NSSize(width: 560, height: 350), flipped: true) { r in
                Palette.nsHex(UInt32(colors.0)).setFill(); r.fill()
                Palette.nsHex(UInt32(colors.1)).setFill()
                NSBezierPath(roundedRect: NSRect(x: 48, y: 70, width: 300, height: 34), xRadius: 6, yRadius: 6).fill()
                NSBezierPath(roundedRect: NSRect(x: 48, y: 116, width: 220, height: 34), xRadius: 6, yRadius: 6).fill()
                Palette.nsHex(UInt32(colors.1), 0.35).setFill()
                NSBezierPath(roundedRect: NSRect(x: 48, y: 176, width: 260, height: 12), xRadius: 4, yRadius: 4).fill()
                NSBezierPath(roundedRect: NSRect(x: 48, y: 230, width: 120, height: 36), xRadius: 8, yRadius: 8).fill()
                return true
            }
            let dest = DesignThumbnails.url(in: d.folder)
            try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let png = DesignThumbnails.downscaled(img, width: 560) { try? png.write(to: dest) }
        }
        let template = DesignStore.saveTemplate(deck)

        func render(_ view: AnyView, _ name: String, size: CGSize) {
            let host = NSHostingView(rootView: view.environmentObject(app).environmentObject(app.settings).environmentObject(app.engine))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
            }
        }
        let width = args.firstIndex(of: "--width").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 1440
        for tab in DesignHomeView.Tab.allCases {
            DesignHomeView.snapshotTab = tab
            let slug = tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            render(AnyView(CodeRootView()), "design-home-\(slug)-\(Int(width))", size: CGSize(width: width, height: 900))
        }
        DesignHomeView.snapshotTab = nil
        for t in NewDesignPanel.TypeTab.allCases {
            let slug = t.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            render(AnyView(NewDesignPanel(prompt: t == .deck ? "A 10-slide pitch deck for a local-first AI coding app" : "", type: t)), "design-panel-\(slug)", size: CGSize(width: 640, height: 640))
        }
        // The template tab when there are no templates.
        if let template { DesignStore.deleteTemplate(template) }
        render(AnyView(NewDesignPanel(type: .template)), "design-panel-from-template-empty", size: CGSize(width: 640, height: 640))
        for d in made { app.delete(design: d) }
        print("wrote design home shots")
        exit(0)
    }
}
