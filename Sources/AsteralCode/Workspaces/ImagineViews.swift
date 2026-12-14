import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// MARK: Sidebar

struct ImagineSidebarContent: View {
    @EnvironmentObject var app: CodeApp
    var body: some View { Inner(model: app.imagine) }

    private struct Inner: View {
        @ObservedObject var model: ImagineModel

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                // The gallery sits on top, like the main sidebar's fixed rows; the imaginations follow.
                SidebarPageRow(symbol: "photo.on.rectangle.angled", title: "Images", count: model.gallery.count, selected: model.showGallery,
                               help: "Every image you generated") { model.showGallery = true }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                SidebarSectionHeader(title: "Imaginations", addHelp: "New imagination") { model.newChat() }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if model.chats.isEmpty {
                            Text("Start one with +.").font(Typo.caption).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 4)
                        }
                        ForEach(model.chats) { c in
                            SidebarListRow(title: c.title, subtitle: nil, trailing: shortAge(c.updated),
                                           selected: model.selected == c.id && !model.showGallery,
                                           busy: c.items.contains { $0.status == .generating },
                                           action: { model.selected = c.id; model.showGallery = false }) {
                                Group {
                                    if let img = c.lastImage {
                                        Thumbnail(path: ImagineStore.image(img).path, maxPixels: 80, fill: true)
                                    } else {
                                        Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Palette.ink2)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.selection)
                                    }
                                }
                                .frame(width: 26, height: 26)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .contextMenu { Button("Delete imagination", role: .destructive) { model.delete(c.id) } }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                Spacer(minLength: 0)
                NovaFooter(session: nil, status: model.generating > 0 ? "Drawing…" : nil, mood: model.generating > 0 ? .thinking : nil)
            }
            .onAppear { model.reload() }
        }
    }
}

// MARK: Main

struct ImagineMain: View {
    @EnvironmentObject var app: CodeApp
    var body: some View { Inner(model: app.imagine) }

    private struct Inner: View {
        @ObservedObject var model: ImagineModel
        var body: some View {
            Group {
                if model.showGallery {
                    ImagineGallery(model: model)
                } else if let c = model.chat(model.selected) {
                    ImagineChatView(model: model, chatID: c.id).id(c.id)
                } else {
                    ImagineStart(model: model)
                }
            }
            .onAppear { model.reload() }
        }
    }
}

private struct ImagineStart: View {
    @ObservedObject var model: ImagineModel
    @EnvironmentObject var engine: EngineConnection
    var body: some View {
        VStack(spacing: 14) {
            ImagineLoadingView(size: CGSize(width: 220, height: 150), label: nil)
            Text("Imagine anything").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("Describe a picture and Nova draws it with Qwen-Image-2.1-Turbo, on this Mac. Pick a style and size, start from a reference, make a GIF, and brush over a part to change just that.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 500)
            Button("New imagination") { model.newChat() }.buttonStyle(PrimaryButtonStyle(height: 30))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { Color.clear.frame(height: 40).contentShape(Rectangle()).gesture(WindowDragGesture()) }
    }
}

// MARK: Chat

private struct ImagineChatView: View {
    @ObservedObject var model: ImagineModel
    let chatID: UUID
    @EnvironmentObject var engine: EngineConnection
    @State private var draft = ""
    @State private var showParams = false
    @State private var editingTitle = false
    @State private var title = ""
    @State private var editing: ImagineItem?
    @FocusState private var focused: Bool

    private var chat: ImagineChat? { model.chat(chatID) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                if !engine.canGenerateImages || engine.state != .ready { banner.padding(.horizontal, 20).padding(.top, 12) }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if chat?.items.isEmpty ?? true { empty }
                            ForEach(chat?.items ?? []) { item in
                                promptBubble(item)
                                ImagineResultCard(model: model, item: item, chat: chat, onEdit: { editing = item }, onRetry: { retry(item) })
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24).padding(.vertical, 18)
                    }
                    .onChange(of: chat?.items.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                }
                composer
            }
            .frame(minWidth: 420, maxWidth: .infinity)
            if showParams, let chat {
                Rectangle().fill(Palette.hairline).frame(width: 1)
                ImagineParamsPanel(model: model, chat: chat).frame(width: 290).background(Palette.sidebar)
                    .transition(.move(edge: .trailing))
            }
        }
        .sheet(item: $editing) { item in
            ImageEditSheet(item: item) { mask, instruction in
                model.generate(chatID: chatID, prompt: instruction, engine: engine, edit: ImagineEdit(source: item, mask: mask, instruction: instruction))
            }
        }
        .onAppear { focused = true }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "photo.badge.plus").font(.system(size: 15)).foregroundStyle(Palette.lilacStrong)
            if editingTitle {
                TextField("Title", text: $title)
                    .textFieldStyle(.plain).font(Typo.title).foregroundStyle(Palette.ink)
                    .onSubmit(commitTitle)
                    .onExitCommand { editingTitle = false }
            } else {
                Text(chat?.title ?? "").font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1)
                    .onTapGesture(count: 2) { startTitle() }
            }
            Button { editingTitle ? commitTitle() : startTitle() } label: { Image(systemName: editingTitle ? "checkmark" : "pencil").font(.system(size: 12)) }
                .buttonStyle(.plain).foregroundStyle(Palette.ink2).help(editingTitle ? "Save title" : "Rename")
            Spacer(minLength: 8)
            if let p = chat?.params {
                Text("\(p.styleTitle) · \(p.pixels.0)×\(p.pixels.1) · \(p.type.uppercased())").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            HeaderIconButton(symbol: "gearshape", active: showParams, help: "Image settings: style, size, reference, PNG or GIF") {
                withAnimation(.snappy(duration: 0.2)) { showParams.toggle() }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
    }

    private func startTitle() { title = chat?.title ?? ""; editingTitle = true }
    private func commitTitle() {
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { model.update(chatID) { $0.title = t } }
        editingTitle = false
    }

    private var banner: some View {
        Banner(text: engine.external ? "Imagine needs Asteral's engine. Clear the inference link in Settings to use it."
               : engine.state != .ready ? "Asteral's engine is off. Imagine draws through it."
               : "The image model isn't installed. Download Qwen-Image-2.1-Turbo in Asteral's settings (about 10 GB).",
               kind: .busy,
               action: !engine.external && engine.state == .offline && !engine.launching ? ("Start engine", { engine.startAsteral() }) : nil)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What should I draw?").font(Typo.title).foregroundStyle(Palette.ink)
            ForEach(["A fox curled up in a snowy forest at dawn", "A cozy reading nook with plants, warm afternoon light", "A tiny robot watering a sprout, pastel colors"], id: \.self) { idea in
                Button { draft = idea; focused = true } label: {
                    Text(idea).font(Typo.body).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 20)
    }

    private func promptBubble(_ item: ImagineItem) -> some View {
        HStack {
            Spacer(minLength: 80)
            HStack(spacing: 6) {
                if item.editOf != nil { Image(systemName: "paintbrush.pointed").font(.system(size: 11)) }
                Text(item.prompt).font(Typo.body).textSelection(.enabled)
            }
            .foregroundStyle(Palette.onPastel)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.lilac))
        }
    }

    private var ready: Bool { engine.state == .ready && engine.canGenerateImages && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField(chat?.params.type == "gif" ? "Describe an animation…" : "Describe an image…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1...6).focused($focused)
                .onSubmit(send)
                .shiftReturnAddsLine($draft)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(ready ? Palette.onPastel : Palette.ink3)
                    .frame(width: 30, height: 30).background(Circle().fill(ready ? Palette.lilac : Palette.sidebar))
            }
            .buttonStyle(.plain).disabled(!ready)
            .help("Draw it. The text model pauses for about a minute while the image is drawn.")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        .padding(.horizontal, 20).padding(.bottom, 16).padding(.top, 6)
        .frame(maxWidth: 800)
    }

    private func send() {
        guard ready else { return }
        model.generate(chatID: chatID, prompt: draft, engine: engine)
        draft = ""
    }

    private func retry(_ item: ImagineItem) {
        model.update(chatID) { c in c.items.removeAll { $0.id == item.id } }
        if item.editOf == nil { model.generate(chatID: chatID, prompt: item.prompt, engine: engine) } else { draft = item.prompt }
    }
}

/// A generated image (or its loading animation) with Share, Edit and Download under it.
private struct ImagineResultCard: View {
    @ObservedObject var model: ImagineModel
    let item: ImagineItem
    let chat: ImagineChat?
    let onEdit: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch item.status {
            case .generating:
                ImagineLoadingView(size: displaySize(maxWidth: 440), label: model.progress[item.id] ?? "Drawing…")
            case .failed:
                Banner(text: item.error ?? "Couldn't draw it.", kind: .error, action: ("Try again", onRetry))
                    .frame(maxWidth: 440)
            case .done:
                if let name = item.image {
                    let url = ImagineStore.image(name)
                    ImageFileView(url: url).frame(width: displaySize(maxWidth: 480).width, height: displaySize(maxWidth: 480).height)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
                    HStack(spacing: 4) {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.plain).frame(width: 30, height: 28).help("Share")
                        Button(action: onEdit) { Image(systemName: "paintbrush.pointed") }
                            .buttonStyle(.plain).frame(width: 30, height: 28).help(item.gif ? "Brush edits work on still images" : "Edit: brush over a part and say what to change")
                            .disabled(item.gif)
                        Button { ImageSaving.save(url) } label: { Image(systemName: "arrow.down.circle") }
                            .buttonStyle(.plain).frame(width: 30, height: 28).help("Download")
                        Text(meta).font(Typo.caption).foregroundStyle(Palette.ink3).padding(.leading, 6)
                    }
                    .foregroundStyle(Palette.ink2)
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(Palette.surface))
                    .overlay(Capsule().strokeBorder(Palette.hairline))
                }
            }
        }
    }

    private var meta: String {
        var parts = ["\(item.width)×\(item.height)"]
        if let s = item.seconds { parts.append(Elapsed.text(s)) }
        if item.style != "none" { parts.append(ImagineParams.styles.first { $0.id == item.style }?.title ?? "") }
        if item.gif { parts.append("GIF") }
        return parts.joined(separator: " · ")
    }

    private func displaySize(maxWidth: CGFloat) -> CGSize {
        let (w, h): (Int, Int) = item.width > 0 ? (item.width, item.height) : (chat?.params.pixels ?? (1024, 1024))
        let scale = min(maxWidth / CGFloat(w), 420 / CGFloat(h))
        return CGSize(width: CGFloat(w) * scale, height: CGFloat(h) * scale)
    }
}

/// An image file, animated when it's a GIF.
struct ImageFileView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> NSImageView {
        let v = NSImageView()
        v.imageScaling = .scaleProportionallyUpOrDown
        v.animates = true
        v.image = NSImage(contentsOf: url)
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return v
    }
    func updateNSView(_ v: NSImageView, context: Context) {}
}

enum ImageSaving {
    static func save(_ url: URL) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "Imagine-" + Date().formatted(.iso8601.year().month().day()) + "." + url.pathExtension
        p.allowedContentTypes = [url.pathExtension.lowercased() == "gif" ? .gif : .png]
        if p.runModal() == .OK, let dest = p.url {
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: url, to: dest)
        }
    }
}

/// While an image is drawn: a field of pastel dots that drifts and slowly gathers, under a soft moving glow.
struct ImagineLoadingView: View {
    let size: CGSize
    let label: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSince(start)
            Canvas { ctx, s in
                ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Palette.selection.opacity(0.55)))
                // Two soft glows drifting across.
                for (i, c) in [Palette.lilac, Palette.aqua, Palette.butter].enumerated() {
                    let x = s.width * (0.5 + 0.35 * sin(t * 0.5 + Double(i) * 2.1))
                    let y = s.height * (0.5 + 0.3 * cos(t * 0.4 + Double(i) * 1.7))
                    let r = min(s.width, s.height) * 0.55
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                             with: .radialGradient(Gradient(colors: [c.opacity(0.75), c.opacity(0)]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
                }
                // Dots that pulse in waves.
                let step: CGFloat = 14
                var y: CGFloat = step / 2
                while y < s.height {
                    var x: CGFloat = step / 2
                    while x < s.width {
                        let wave = sin(Double(x) * 0.045 + Double(y) * 0.03 - t * 2.2) * 0.5 + 0.5
                        let r = 1.2 + 2.2 * wave
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                                 with: .color(Palette.onPastel.opacity(0.08 + 0.22 * wave)))
                        x += step
                    }
                    y += step
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        .overlay(alignment: .bottomLeading) {
            if let label {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    TimelineView(.periodic(from: start, by: 1)) { tl in
                        Text("\(label) \(Elapsed.text(tl.date.timeIntervalSince(start)))").font(Typo.caption.weight(.medium)).monospacedDigit()
                    }
                }
                .foregroundStyle(Palette.onPastel)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Capsule().fill(Palette.surface.opacity(0.9)))
                .padding(10)
            }
        }
        .accessibilityLabel(Text(label ?? "Drawing"))
    }
}

// MARK: Settings panel

/// The gear panel: style, size, reference image, and PNG or GIF.
private struct ImagineParamsPanel: View {
    @ObservedObject var model: ImagineModel
    let chat: ImagineChat
    @State private var dropping = false

    private func set(_ change: @escaping (inout ImagineParams) -> Void) { model.update(chat.id) { change(&$0.params) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Image settings").font(Typo.title).foregroundStyle(Palette.ink)
                row("Style") {
                    Picker("", selection: Binding(get: { chat.params.style }, set: { v in set { $0.style = v } })) {
                        ForEach(ImagineParams.styles, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    .labelsHidden()
                }
                row("Size") {
                    Picker("", selection: Binding(get: { chat.params.size }, set: { v in set { $0.size = v } })) {
                        ForEach(ImagineParams.sizes, id: \.id) { s in
                            Text(s.id == "custom" ? "Custom…" : "\(s.title) · \(s.w)×\(s.h)").tag(s.id)
                        }
                    }
                    .labelsHidden()
                }
                if chat.params.size == "custom" {
                    HStack(spacing: 6) {
                        number(Binding(get: { chat.params.width }, set: { v in set { $0.width = v } }))
                        Text("×").foregroundStyle(Palette.ink3)
                        number(Binding(get: { chat.params.height }, set: { v in set { $0.height = v } }))
                    }
                    Text("Any size from 256 to 2752 px; drawn at \(chat.params.pixels.0)×\(chat.params.pixels.1) (multiples of 32, at most about 2.4 megapixels).")
                        .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Reference").font(Typo.label).foregroundStyle(Palette.ink)
                    reference
                    Text("New images start from it, keeping its colors and composition.")
                        .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                }
                row("Type") {
                    Picker("", selection: Binding(get: { chat.params.type }, set: { v in set { $0.type = v } })) {
                        Text("PNG").tag("png")
                        Text("GIF").tag("gif")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if chat.params.type == "gif" {
                    Stepper("\(chat.params.frames) frames", value: Binding(get: { chat.params.frames }, set: { v in set { $0.frames = v } }), in: 3...12)
                        .font(Typo.body)
                    Text("Each frame is drawn from the one before (about a minute each) and the GIF loops back and forth. Expect a gentle, dreamy motion rather than video.")
                        .font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack {
            Text(label).font(Typo.label).foregroundStyle(Palette.ink).frame(width: 52, alignment: .leading)
            c().frame(maxWidth: .infinity)
        }
    }

    private func number(_ value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number.grouping(.never))
            .textFieldStyle(.plain).font(Typo.body).multilineTextAlignment(.center)
            .frame(width: 70, height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
    }

    @ViewBuilder private var reference: some View {
        if let ref = chat.params.reference {
            ZStack(alignment: .topTrailing) {
                Thumbnail(path: ImagineStore.image(ref).path, maxPixels: 600, fill: true)
                    .frame(height: 130).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button { model.setReference(chat.id, from: nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.onPastel)
                        .frame(width: 22, height: 22).background(Circle().fill(Palette.surface))
                }
                .buttonStyle(.plain).padding(6).help("Remove the reference")
            }
        } else {
            Button(action: pick) {
                VStack(spacing: 6) {
                    Image(systemName: "icloud.and.arrow.up").font(.system(size: 22)).foregroundStyle(Palette.lilacStrong)
                    Text("Upload").font(Typo.label).foregroundStyle(Palette.ink)
                    Text("or drop an image").font(Typo.caption).foregroundStyle(Palette.ink3)
                }
                .frame(maxWidth: .infinity).frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(dropping ? Palette.lilacStrong : Palette.hairline, style: StrokeStyle(lineWidth: dropping ? 2 : 1, dash: [5, 4])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, NSImage(contentsOf: url) != nil else { return }
                    DispatchQueue.main.async { model.setReference(chat.id, from: url) }
                }
                return true
            }
        }
    }

    private func pick() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.canChooseDirectories = false
        if p.runModal() == .OK, let url = p.url { model.setReference(chat.id, from: url) }
    }
}

// MARK: Gallery

private struct ImagineGallery: View {
    @ObservedObject var model: ImagineModel
    @State private var open: ImagineItem?

    var body: some View {
        let items = model.gallery
        VStack(spacing: 0) {
            WorkspaceChatHeader(title: "Images", status: "\(items.count) generated in Imagine") {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 15)).foregroundStyle(Palette.lilacStrong)
            } trailing: {
                if open != nil { Button("All images") { open = nil }.buttonStyle(SecondaryButtonStyle(height: 26)) }
            }
            if let open, let name = open.image, let entry = items.first(where: { $0.item.id == open.id }) {
                VStack(spacing: 12) {
                    ImageFileView(url: ImagineStore.image(name)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text(open.prompt).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(3).multilineTextAlignment(.center)
                    HStack {
                        ShareLink(item: ImagineStore.image(name)) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(SecondaryButtonStyle(height: 28))
                        Button { ImageSaving.save(ImagineStore.image(name)) } label: { Label("Download", systemImage: "arrow.down.circle") }.buttonStyle(SecondaryButtonStyle(height: 28))
                        Button { model.selected = entry.chat.id; model.showGallery = false } label: { Label("Open chat", systemImage: "bubble.left") }.buttonStyle(PrimaryButtonStyle(height: 28))
                    }
                }
                .padding(20)
            } else if items.isEmpty {
                Text("Images you generate collect here.").font(Typo.body).foregroundStyle(Palette.ink2).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        ForEach(items, id: \.item.id) { e in
                            Button { open = e.item } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Thumbnail(path: ImagineStore.image(e.item.image ?? "").path, maxPixels: 500, fill: true)
                                        .frame(height: 150).frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(alignment: .topTrailing) {
                                            if e.item.gif {
                                                Text("GIF").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Palette.onPastel)
                                                    .padding(.horizontal, 6).frame(height: 18).background(Capsule().fill(Palette.butter)).padding(6)
                                            }
                                        }
                                    Text(e.item.prompt).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
                                    Text("\(e.chat.title) · \(shortAge(e.item.date))").font(.system(size: 10.5)).foregroundStyle(Palette.ink3).lineLimit(1)
                                }
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
        }
    }
}
