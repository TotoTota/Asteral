import AppKit
import AsteralBrand
import ImageIO
import SwiftUI

/// The Library pages (Artifacts, Images), opened from the Code sidebar under the sessions. They take the chat's place.
struct LibraryView: View {
    let page: CodeApp.LibraryPage
    @EnvironmentObject var app: CodeApp

    var body: some View {
        Group {
            switch page {
            case .artifacts: ArtifactsLibrary(model: app.artifacts)
            case .images: ImagesLibrary()
            case .dashboard: DashboardPage()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
    }
}

/// The page header shared by the Library pages: back to the chat, a title, and page controls.
struct LibraryHeader<Trailing: View>: View {
    let title: String
    var subtitle: String = ""
    var onBack: (() -> Void)?
    @ViewBuilder var trailing: Trailing
    @EnvironmentObject var app: CodeApp

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Back")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                if !subtitle.isEmpty { Text(subtitle).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1) }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            trailing
            if app.current != nil {
                Button { app.backToSession() } label: {
                    Label("Back to session", systemImage: "bubble.left.and.text.bubble.right").labelStyle(.iconOnly)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Back to the session")
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }
}

// MARK: Artifacts

/// Pages the agent made (reports, dashboards, charts, tools), newest first, and a viewer with every version.
struct ArtifactsLibrary: View {
    @ObservedObject var model: ArtifactsModel
    @EnvironmentObject var app: CodeApp
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let a = model.current { viewer(a) } else { gallery }
        }
        .onAppear { model.reload(project: app.project) }
        .onChange(of: app.current?.filesVersion) { _, _ in model.reload(project: app.project) }
    }

    // MARK: Gallery

    private var gallery: some View {
        VStack(spacing: 0) {
            LibraryHeader(title: "Artifacts", subtitle: model.items.isEmpty ? "" : "\(model.items.count) in this project") { EmptyView() }
            if model.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.on.square").font(.system(size: 28)).foregroundStyle(Palette.lilacStrong)
                    Text("No artifacts yet").font(Typo.title).foregroundStyle(Palette.ink)
                    Text("Ask for something you'd like to look at rather than read: \"make a deck from these notes\", \"draw the architecture on a whiteboard\", \"put these numbers in a spreadsheet\", \"turn this into a one-page report\". Artifacts open here when Nova finishes, keep every version, and stay on this Mac.")
                        .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(model.items) { a in
                            Button { model.open(a.id) } label: { card(a) }.buttonStyle(.plain)
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private func card(_ a: Artifact) -> some View {
        let kind = ArtifactKind.of(a)
        return HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(kind?.tint ?? Palette.lilac.opacity(0.6))
                Image(systemName: kind?.symbol ?? "doc.richtext").foregroundStyle(Palette.onPastel)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                if !a.summary.isEmpty { Text(a.summary).font(Typo.caption).foregroundStyle(Palette.ink2).lineLimit(2) }
                Text("\(kind?.title ?? "Page") · v\(a.version) · \(a.updated.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
        .contentShape(Rectangle())
    }

    // MARK: Viewer

    private func viewer(_ a: Artifact) -> some View {
        let kind = ArtifactKind.of(a)
        return VStack(spacing: 0) {
            LibraryHeader(title: a.title, subtitle: a.summary, onBack: { model.close() }) {
                HStack(spacing: 12) {
                    if kind == nil {
                        Button { model.pickElement(!model.picking) } label: { Image(systemName: "cursorarrow.rays") }
                            .buttonStyle(.plain).foregroundStyle(model.picking ? Palette.ink : Palette.ink2)
                            .padding(4).background(RoundedRectangle(cornerRadius: 6).fill(model.picking ? Palette.selection : .clear))
                            .help(model.picking ? "Click an element of the page (Esc to cancel)" : "Point at an element of the page to ask Nova about it")
                            .disabled(model.shownVersion != nil)
                    }
                    ArtifactAskField(artifact: a, kind: kind, model: model)
                    Button { model.historyShown.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("v\(model.shownVersion ?? a.version)").font(.system(size: 11, weight: .medium)).monospacedDigit()
                        }
                        .padding(.horizontal, 7).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(model.historyShown ? Palette.selection : Palette.sidebar))
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Version history")
                    Menu {
                        if let kind {
                            ForEach(kind.exports, id: \.self) { f in
                                Button("Export as \(ArtifactExport.label(f))…") { ArtifactExport.run(a, kind: kind, format: f, version: model.shownVersion) }
                            }
                        }
                        Button("Export as HTML…") { model.export(a) }
                        Button("Open in your browser") { NSWorkspace.shared.open(a.versionPage(model.shownVersion ?? a.version)) }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([a.page]) }
                        Button("Reload") { model.show(version: model.shownVersion) }
                        if let session = a.session.flatMap(UUID.init(uuidString:)).flatMap({ id in app.sessions.first { $0.id == id } }) {
                            Button("Go to the session that made it") { app.select(session.id); app.backToSession() }
                        }
                        Divider()
                        Button("Delete", role: .destructive) { confirmDelete = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                }
                .fixedSize()
            }
            if let v = model.shownVersion, v != a.version {
                ArtifactOldVersionBanner(artifact: a, version: v, model: model)
            }
            if let note = model.notice {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Palette.ink2)
                    Text(note).font(Typo.body).foregroundStyle(Palette.ink)
                    Spacer()
                    Button { model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink3)
                }
                .padding(.horizontal, 20).frame(height: 38)
                .background(Palette.sidebar)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
            }
            HStack(spacing: 0) {
                Group {
                    if let kind {
                        ArtifactKindView(artifact: a, kind: kind, version: model.shownVersion, model: model) { request in
                            ArtifactNova.send(request, about: a, app: app, model: model)
                        }
                    } else {
                        ArtifactWebView(model: model).background(Palette.surface)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.historyShown { ArtifactHistoryPanel(artifact: a, model: model) }
            }
        }
        .confirmationDialog("Delete \"\(a.title)\" and all its versions?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.delete(a) }
        }
    }
}

private struct ArtifactWebView: NSViewRepresentable {
    let model: ArtifactsModel
    func makeNSView(context: Context) -> NSView { model.webView }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: Images

/// An image from a session: generated by the image model, or pasted, dropped or attached by the user.
struct LibraryImage: Identifiable, Hashable {
    enum Source: String { case generated = "Generated", pasted = "Pasted", screenshot = "Screenshots" }
    var id: String { path }
    let path: String
    let source: Source
    let session: UUID
    let sessionTitle: String
    let date: Date
    /// Generated: where it was saved in the project. Pasted: the message it came with.
    let caption: String
    /// Set for images from a design (they live in the design's own folder).
    var design: UUID? = nil

    /// Every image in these sessions, newest first, skipping files that no longer exist.
    static func collect(_ records: [SessionRecord]) -> [LibraryImage] {
        var seen = Set<String>()
        var out: [LibraryImage] = []
        let fm = FileManager.default
        for r in records {
            for item in r.items {
                let source: Source
                if item.kind == .user { source = .pasted }
                else if item.kind == .tool, item.toolName == "generate_image" { source = .generated }
                else if item.kind == .tool, ["preview_screenshot", "ios_screenshot"].contains(item.toolName ?? "") { source = .screenshot }
                else { continue }
                for path in item.images ?? [] where !seen.contains(path) && fm.fileExists(atPath: path) {
                    seen.insert(path)
                    let caption = source == .pasted ? item.text.split(separator: "\n").first.map(String.init) ?? "" : (item.detail ?? item.title ?? "")
                    out.append(LibraryImage(path: path, source: source, session: r.id, sessionTitle: r.title, date: item.date, caption: caption))
                }
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp"]

    /// Images in every design: the ones the image model drew and the ones attached to the design (pasted, dropped,
    /// picked, or taken from an attached document). The design's own files are used, so nothing shows twice.
    static func collect(designs: [DesignProject]) -> [LibraryImage] {
        let fm = FileManager.default
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var out: [LibraryImage] = []
        for d in designs {
            let record = (try? Data(contentsOf: CodePaths.sessions.appendingPathComponent("\(d.sessionID.uuidString).json")))
                .flatMap { try? dec.decode(SessionRecord.self, from: $0) }
            var generated = Set<String>()
            for item in record?.items ?? [] where item.kind == .tool && item.toolName == "generate_image" {
                // Prefer the design's file; fall back to the transcript copy if it was removed.
                let file = item.detail.map { d.folder.appendingPathComponent($0).standardizedFileURL.path }
                let path = file.flatMap { fm.fileExists(atPath: $0) ? $0 : nil } ?? item.images?.first { fm.fileExists(atPath: $0) }
                guard let path, !generated.contains(path) else { continue }
                generated.insert(path)
                out.append(LibraryImage(path: path, source: .generated, session: d.sessionID, sessionTitle: d.title, date: item.date,
                                        caption: item.detail ?? URL(fileURLWithPath: path).lastPathComponent, design: d.id))
            }
            let assets = d.folder.appendingPathComponent("assets", isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: assets.path)) ?? [] {
                let url = assets.appendingPathComponent(name).standardizedFileURL
                guard imageExtensions.contains(url.pathExtension.lowercased()), !generated.contains(url.path) else { continue }
                let date = (try? fm.attributesOfItem(atPath: url.path)[.creationDate] as? Date) ?? d.created
                out.append(LibraryImage(path: url.path, source: .pasted, session: d.sessionID, sessionTitle: d.title, date: date,
                                        caption: "assets/" + name, design: d.id))
            }
        }
        return out
    }
}

struct ImagesLibrary: View {
    @EnvironmentObject var app: CodeApp
    @State private var filter: LibraryImage.Source?
    @State private var images: [LibraryImage] = []
    @State private var selected: LibraryImage?

    private var shown: [LibraryImage] { filter.map { f in images.filter { $0.source == f } } ?? images }

    var body: some View {
        Group {
            if let s = selected { detail(s) } else { grid }
        }
        .onAppear(perform: reload)
        .onChange(of: app.sessions.map(\.updated)) { _, _ in reload() }
        .onChange(of: app.designSession?.filesVersion) { _, _ in reload() }
    }

    private func reload() {
        images = (LibraryImage.collect(app.sessions) + LibraryImage.collect(designs: DesignStore.loadDesigns()))
            .sorted { $0.date > $1.date }
        if let s = selected, !images.contains(s) { selected = nil }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            LibraryHeader(title: "Images", subtitle: images.isEmpty ? "" : "\(images.count) from this project and your designs") {
                Picker("", selection: $filter) {
                    Text("All").tag(LibraryImage.Source?.none)
                    Text("Generated").tag(LibraryImage.Source?.some(.generated))
                    Text("Pasted").tag(LibraryImage.Source?.some(.pasted))
                    Text("Screenshots").tag(LibraryImage.Source?.some(.screenshot))
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if shown.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(Palette.lilacStrong)
                    Text(images.isEmpty ? "No images yet" : "No \(filter?.rawValue.lowercased() ?? "") images").font(Typo.title).foregroundStyle(Palette.ink)
                    Text("Images Nova generates (\"make a hero image for the landing page\") and images you paste or drop into a message collect here, from this project's sessions and from your designs.")
                        .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], alignment: .leading, spacing: 14) {
                        ForEach(shown) { img in
                            Button { selected = img } label: { tile(img) }.buttonStyle(.plain)
                                .contextMenu { actions(img) }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private func tile(_ img: LibraryImage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(maxWidth: .infinity).frame(height: 140)
                .overlay { Thumbnail(path: img.path, maxPixels: 480, fill: true) }
                .background(Palette.sidebar)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
                .overlay(alignment: .topLeading) { badge(img.source).padding(6) }
            Text(img.caption.isEmpty ? img.sessionTitle : img.caption).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink)
                .lineLimit(1).truncationMode(img.caption.contains("/") ? .middle : .tail)
            HStack(spacing: 4) {
                if img.design != nil {
                    Image(systemName: "paintpalette").font(.system(size: 9.5))
                    Text(img.sessionTitle).lineLimit(1).truncationMode(.tail)
                    Text("·")
                }
                Text(img.date.formatted(.relative(presentation: .named))).fixedSize()
            }
            .font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
            .help(img.design != nil ? "From the design \"\(img.sessionTitle)\"" : "From the session \"\(img.sessionTitle)\"")
        }
        .contentShape(Rectangle())
    }

    private func badge(_ s: LibraryImage.Source) -> some View {
        HStack(spacing: 4) {
            Image(systemName: s == .generated ? "sparkles" : s == .screenshot ? "camera.viewfinder" : "doc.on.clipboard")
            Text(s == .screenshot ? "Screenshot" : s.rawValue)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(s == .generated ? Palette.onPastel : Palette.ink)
        .padding(.horizontal, 7).frame(height: 20)
        .background(Capsule().fill(s == .generated ? Palette.lilac : Palette.surface.opacity(0.92)))
    }

    private func detail(_ img: LibraryImage) -> some View {
        VStack(spacing: 0) {
            LibraryHeader(title: img.caption.isEmpty ? img.source.rawValue + " image" : img.caption,
                          subtitle: "\(img.source.rawValue) in \(img.design != nil ? "the design " : "")“\(img.sessionTitle)” · \(img.date.formatted(date: .abbreviated, time: .shortened))",
                          onBack: { selected = nil }) {
                HStack(spacing: 12) {
                    if app.current != nil {
                        Button("Attach to message") { attach(img) }.buttonStyle(SecondaryButtonStyle(height: 26))
                            .help("Add the image to your next message in the current session")
                    }
                    Menu { actions(img) } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(Palette.ink2).fixedSize()
                }
                .fixedSize()
            }
            Thumbnail(path: img.path, maxPixels: 2400)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.sidebar.opacity(0.5))
        }
    }

    @ViewBuilder private func actions(_ img: LibraryImage) -> some View {
        Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: img.path)) }
        Button("Copy image") {
            if let i = NSImage(contentsOfFile: img.path) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([i]) }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: img.path)]) }
        if img.design == nil, img.source == .generated, let project = app.project, !img.caption.isEmpty,
           FileManager.default.fileExists(atPath: project.appendingPathComponent(img.caption).path) {
            Button("Show the project file") { NSWorkspace.shared.activateFileViewerSelecting([project.appendingPathComponent(img.caption)]) }
        }
        Divider()
        if app.current != nil { Button("Attach to message") { attach(img) } }
        if let id = img.design {
            Button("Open the design") {
                app.enterDesign()
                if let d = app.designs.first(where: { $0.id == id }) { app.open(design: d) }
            }
        } else {
            Button("Go to session") { app.select(img.session) }
        }
    }

    private func attach(_ img: LibraryImage) {
        guard let s = app.current else { return }
        // Images already in the attachments store go as they are; others (project and design files) are copied
        // there at a size the vision model reads well.
        let path = img.path.hasPrefix(Attachments.folder.path) ? img.path : NSImage(contentsOfFile: img.path).flatMap(Attachments.save)
        if let path, !s.attachments.contains(path) { s.attachments.append(path) }
        app.backToSession()
    }
}

/// An image file, decoded off the main thread at a size that fits, scaled to fit its frame.
struct Thumbnail: View {
    let path: String
    var maxPixels = 600
    /// Fill the frame (cropping) instead of fitting inside it.
    var fill = false
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                if fill { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }
                else { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: path) {
            let p = path, max = maxPixels
            let cg = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max,
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            }.value
            if let cg { image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) }
        }
    }
}
