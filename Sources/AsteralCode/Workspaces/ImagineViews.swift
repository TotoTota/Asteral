import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

// Imagine, laid out like Duo: one screen at a time under a header with the open imagination (a switcher for the
// others) and a tab pill, Imaginations · Chat · Images.

struct ImagineMain: View {
    @EnvironmentObject var app: CodeApp
    /// Snapshots open the switcher.
    nonisolated(unsafe) static var snapshotSwitcher = false
    var body: some View { Inner(model: app.imagine) }

    private struct Inner: View {
        @ObservedObject var model: ImagineModel
        @State private var switcher = false

        var body: some View {
            VStack(spacing: 0) {
                ImagineHeader(model: model, switcher: $switcher)
                Group {
                    switch model.tab {
                    case .chats: ImagineChatsGrid(model: model)
                    case .chat:
                        if let c = model.chat(model.selected) {
                            ImagineChatView(model: model, chatID: c.id).id(c.id)
                        } else {
                            ImagineStart(model: model)
                        }
                    case .images: ImagineGallery(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .topLeading) {
                if switcher {
                    Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { switcher = false }
                        .overlay(alignment: .topLeading) {
                            ImagineSwitcherPanel(model: model, close: { switcher = false }).padding(.leading, 14).padding(.top, 50)
                        }
                }
            }
            .onAppear { model.reload(); if ImagineMain.snapshotSwitcher { switcher = true } }
        }
    }
}

// MARK: Header

/// The open imagination on the left (click for the others), the tab pill in the middle, settings and New on the right.
private struct ImagineHeader: View {
    @ObservedObject var model: ImagineModel
    @Binding var switcher: Bool
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    private var chat: ImagineChat? { model.chat(model.selected) }

    var body: some View {
        GeometryReader { geo in
            // The two sides share what the pill leaves equally, so the pill stays centred and the title truncates.
            HStack(spacing: 12) {
                current.frame(maxWidth: .infinity, alignment: .leading)
                ImagineTabPill(tab: $model.tab, compact: geo.size.width < 720, badge: badge).layoutPriority(1)
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: geo.size.height)
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .onChange(of: model.renaming) { _, id in
            if let id, let c = model.chat(id) { title = c.title; titleFocused = true }
        }
    }

    private func badge(_ t: ImagineTab) -> Int {
        t == .images ? 0 : t == .chats ? model.chats.filter { c in c.items.contains { $0.status == .generating } && c.id != model.selected }.count : 0
    }

    @ViewBuilder private var current: some View {
        if let chat, model.renaming == chat.id {
            HStack(spacing: 8) {
                ImagineCover(chat: chat, size: 30, radius: 8)
                TextField("Title", text: $title)
                    .textFieldStyle(.plain).font(Typo.label).foregroundStyle(Palette.ink)
                    .focused($titleFocused)
                    .onSubmit(commitTitle)
                    .onExitCommand { model.renaming = nil }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.lilacStrong))
                    .frame(maxWidth: 260)
                Button(action: commitTitle) { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink2).help("Save title")
            }
            .padding(.leading, 4)
        } else {
            Button { switcher.toggle() } label: {
                HStack(spacing: 8) {
                    if let chat {
                        ImagineCover(chat: chat, size: 30, radius: 8)
                    } else {
                        Image(systemName: "photo.badge.plus").font(.system(size: 13)).foregroundStyle(Palette.lilacStrong)
                            .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.selection))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(chat?.title ?? "Imagine").font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
                        Text(status).font(.system(size: 10.5)).foregroundStyle(busy ? Palette.lilacStrong : Palette.ink3).lineLimit(1)
                    }
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.ink3)
                }
                .padding(.leading, 4).padding(.trailing, 10).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(switcher ? Palette.selection : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Your imaginations")
            .contextMenu {
                if let chat {
                    Button("Rename") { model.renaming = chat.id }
                    Button("Delete imagination", role: .destructive) { model.delete(chat.id) }
                }
            }
        }
    }

    private var busy: Bool { chat?.items.contains { $0.status == .generating } ?? false }

    private var status: String {
        guard let chat else { return model.chats.isEmpty ? "No imaginations yet" : "\(model.chats.count) imaginations" }
        if busy { return "Drawing…" }
        return imagineSummary(chat)
    }

    private var trailing: some View {
        HStack(spacing: 2) {
            if model.tab == .chat, chat != nil {
                HeaderIconButton(symbol: "slider.horizontal.3", active: model.showParams, help: "Image settings: style, size, reference, PNG or GIF") {
                    withAnimation(.snappy(duration: 0.2)) { model.showParams.toggle() }
                }
            }
            HeaderIconButton(symbol: "square.and.pencil", help: "New imagination") { model.newChat() }
        }
    }

    private func commitTitle() {
        let t = title.trimmingCharacters(in: .whitespaces)
        if let id = model.renaming, !t.isEmpty { model.update(id) { $0.title = t } }
        model.renaming = nil
    }
}

/// "3 images · 2h ago", "No images yet".
func imagineSummary(_ c: ImagineChat) -> String {
    let n = c.items.filter { $0.status == .done && $0.image != nil }.count
    let count = n == 0 ? "No images yet" : n == 1 ? "1 image" : "\(n) images"
    let age = shortAge(c.updated)
    return count + " · " + (age == "now" ? "just now" : "\(age) ago")
}

/// Imaginations · Chat · Images, as a pill (the same look as Duo's tabs). Icons only when the header is narrow.
private struct ImagineTabPill: View {
    @Binding var tab: ImagineTab
    var compact = false
    var badge: (ImagineTab) -> Int = { _ in 0 }
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ImagineTab.allCases) { t in
                let on = tab == t
                Button { withAnimation(.snappy(duration: 0.2)) { tab = t } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.symbol).font(.system(size: 11.5, weight: .medium))
                        if !compact { Text(t.title).font(Typo.caption.weight(.medium)) }
                        if badge(t) > 0 {
                            ProgressView().controlSize(.mini).help("Drawing in another imagination")
                        }
                    }
                    .foregroundStyle(on ? Palette.ink : Palette.ink2)
                    .padding(.horizontal, compact ? 10 : 12).frame(height: 28)
                    .background {
                        if on {
                            Capsule().fill(Palette.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(t.title)
            }
        }
        .fixedSize()
        .padding(3)
        // The hairline is a filled capsule under an inset one: a stroked capsule renders flat ticks at its ends.
        .background(Capsule().fill(Palette.sidebar).padding(1).background(Capsule().fill(Palette.hairline)))
    }
}

/// The switcher's panel: recent imaginations, All imaginations, and New imagination. An Asteral panel, like Duo's.
private struct ImagineSwitcherPanel: View {
    @ObservedObject var model: ImagineModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !model.chats.isEmpty {
                Text("Recent").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 4)
                ForEach(model.chats.prefix(7)) { c in
                    SidebarListRow(title: c.title, subtitle: imagineSummary(c), selected: model.selected == c.id,
                                   busy: c.items.contains { $0.status == .generating },
                                   action: { model.open(c.id); close() }) {
                        ImagineCover(chat: c, size: 28, radius: 7)
                    }
                    .contextMenu {
                        Button("Rename") { model.selected = c.id; model.renaming = c.id; close() }
                        Button("Delete imagination", role: .destructive) { model.delete(c.id) }
                    }
                }
                Rectangle().fill(Palette.hairline).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
                row(symbol: "square.grid.2x2", title: model.chats.count > 7 ? "All \(model.chats.count) imaginations" : "All imaginations") {
                    model.tab = .chats; close()
                }
            }
            row(symbol: "plus", title: "New imagination") { model.newChat(); close() }
        }
        .padding(5)
        .frame(width: 290)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: Palette.onPastel.opacity(0.14), radius: 16, y: 6)
    }

    private func row(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        SidebarListRow(title: title, selected: false, action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2).frame(width: 28, height: 28)
        }
    }
}

/// An imagination's latest image as a small rounded square, or sparkles before it has one.
private struct ImagineCover: View {
    let chat: ImagineChat
    var size: CGFloat
    var radius: CGFloat

    var body: some View {
        Group {
            if let img = chat.lastImage {
                Thumbnail(path: ImagineStore.image(img).path, maxPixels: Int(size * 3), fill: true)
            } else {
                Image(systemName: "sparkles").font(.system(size: size * 0.4)).foregroundStyle(Palette.lilacStrong)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.selection)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.hairline))
    }
}

// MARK: Imaginations

/// Every imagination as a card: its latest images, title and age. Search, and a tile to start a new one.
private struct ImagineChatsGrid: View {
    @ObservedObject var model: ImagineModel
    @State private var query = ""

    private var filtered: [ImagineChat] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.chats }
        return model.chats.filter { c in c.title.localizedCaseInsensitiveContains(q) || c.items.contains { $0.prompt.localizedCaseInsensitiveContains(q) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ImaginePageTitle(title: "Imaginations", detail: detail) {
                    if !model.chats.isEmpty { ImagineSearchField(text: $query, prompt: "Search imaginations") }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 14)], spacing: 14) {
                    if query.isEmpty { ImagineNewTile { model.newChat() } }
                    ForEach(filtered) { c in ImagineChatCard(model: model, chat: c) }
                }
                if filtered.isEmpty && !query.isEmpty {
                    Text("No imagination matches “\(query)”.").font(Typo.body).foregroundStyle(Palette.ink3)
                        .frame(maxWidth: .infinity).padding(.top, 30)
                } else if model.chats.isEmpty {
                    Text("Each imagination is a chat of images: describe one, then refine it with the next message.")
                        .font(Typo.body).foregroundStyle(Palette.ink3)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
        }
    }

    private var detail: String {
        let images = model.gallery.count
        let chats = model.chats.count
        return "\(chats) imagination\(chats == 1 ? "" : "s") · \(images) image\(images == 1 ? "" : "s")"
    }
}

/// A page's heading row: the title with a caption under it, and controls on the right.
private struct ImaginePageTitle<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.title).foregroundStyle(Palette.ink)
                Text(detail).font(Typo.caption).foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

private struct ImagineSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(Palette.ink3)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Clear")
            }
        }
        .padding(.horizontal, 10).frame(width: 240, height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
    }
}

private enum CardMetrics {
    static let cover: CGFloat = 148
    static let caption: CGFloat = 54
}

private struct ImagineNewTile: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.onPastel)
                    .frame(width: 40, height: 40).background(Circle().fill(Palette.lilac))
                VStack(spacing: 2) {
                    Text("New imagination").font(Typo.label).foregroundStyle(Palette.ink)
                    Text("Describe a picture to start").font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
            .frame(maxWidth: .infinity).frame(height: CardMetrics.cover + CardMetrics.caption)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovered ? Palette.surface : Palette.surface.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovered ? Palette.lilacStrong : Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct ImagineChatCard: View {
    @ObservedObject var model: ImagineModel
    let chat: ImagineChat
    @State private var hovered = false

    private var images: [ImagineItem] { chat.items.filter { $0.status == .done && $0.image != nil }.reversed() }
    private var busy: Bool { chat.items.contains { $0.status == .generating } }
    private var selected: Bool { model.selected == chat.id }

    var body: some View {
        Button { model.open(chat.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                cover
                    .frame(maxWidth: .infinity).frame(height: CardMetrics.cover)
                    .clipped()
                    .overlay(alignment: .topTrailing) { badges.padding(8) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(chat.title).font(Typo.label).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(busy ? "Drawing…" : imagineSummary(chat)).font(Typo.caption).foregroundStyle(busy ? Palette.lilacStrong : Palette.ink3).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: CardMetrics.caption)
            }
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Palette.lilacStrong : Palette.hairline, lineWidth: selected ? 1.5 : 1))
            .shadow(color: Palette.onPastel.opacity(hovered ? 0.12 : 0), radius: 10, y: 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovered = h } }
        .help(chat.title)
        .contextMenu {
            Button("Open") { model.open(chat.id) }
            Button("Rename") { model.selected = chat.id; model.renaming = chat.id }
            Divider()
            Button("Delete imagination", role: .destructive) { model.delete(chat.id) }
        }
    }

    /// The latest image large, with the two before it stacked beside it when there are three or more.
    @ViewBuilder private var cover: some View {
        if images.count >= 3 {
            HStack(spacing: 2) {
                thumb(images[0])
                VStack(spacing: 2) { thumb(images[1]); thumb(images[2]) }.frame(width: 70)
            }
        } else if let first = images.first {
            thumb(first)
        } else if busy {
            ImagineLoadingView(size: CGSize(width: 640, height: CardMetrics.cover), label: nil, framed: false)
        } else {
            ZStack {
                LinearGradient(colors: [Palette.selection, Palette.sidebar], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 20)).foregroundStyle(Palette.lilacStrong)
                    Text("No images yet").font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
        }
    }

    private func thumb(_ item: ImagineItem) -> some View {
        Color.clear.overlay { Thumbnail(path: ImagineStore.image(item.image ?? "").path, maxPixels: 520, fill: true) }.clipped()
    }

    @ViewBuilder private var badges: some View {
        HStack(spacing: 4) {
            if busy {
                HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Drawing").font(.system(size: 10, weight: .semibold)) }
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 7).frame(height: 20).background(Capsule().fill(Palette.surface.opacity(0.92)))
            }
            if images.first?.gif == true {
                Text("GIF").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Palette.onPastel)
                    .padding(.horizontal, 6).frame(height: 18).background(Capsule().fill(Palette.butter))
            }
        }
    }
}

private struct ImagineStart: View {
    @ObservedObject var model: ImagineModel
    var body: some View {
        VStack(spacing: 14) {
            ImagineLoadingView(size: CGSize(width: 220, height: 150), label: nil)
            Text("Imagine anything").font(Typo.largeTitle).foregroundStyle(Palette.ink)
            Text("Describe a picture and Nova draws it with Qwen-Image-2.1-Turbo, on this Mac. Pick a style and size, start from a reference, make a GIF, and brush over a part to change just that.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center).frame(maxWidth: 500)
            HStack(spacing: 8) {
                Button("New imagination") { model.newChat() }.buttonStyle(PrimaryButtonStyle(height: 30))
                if !model.chats.isEmpty {
                    Button("All imaginations") { model.tab = .chats }.buttonStyle(SecondaryButtonStyle(height: 30))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Chat

private struct ImagineChatView: View {
    @ObservedObject var model: ImagineModel
    let chatID: UUID
    @EnvironmentObject var engine: EngineConnection
    @State private var draft = ""
    @State private var editing: ImagineItem?
    @FocusState private var focused: Bool

    private var chat: ImagineChat? { model.chat(chatID) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if !engine.canGenerateImages || engine.state != .ready {
                    banner.frame(maxWidth: 760).padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 2)
                }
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
                    .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                    .onChange(of: chat?.items.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                }
                composer
            }
            .frame(minWidth: 380, maxWidth: .infinity)
            if model.showParams, let chat {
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

    private var banner: some View {
        Banner(text: engine.state != .ready ? "Asteral's engine is off. Imagine draws through it."
               : "The image model isn't installed. Download Qwen-Image-2.1-Turbo in Asteral's settings (about 10 GB).",
               kind: .busy,
               action: engine.state == .offline && !engine.launching ? ("Start engine", { engine.startAsteral() }) : nil)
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
        VStack(alignment: .leading, spacing: 8) {
            TextField(chat?.params.type == "gif" ? "Describe an animation…" : "Describe an image…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(1...6).focused($focused)
                .onSubmit(send)
                .shiftReturnAddsLine($draft)
            HStack(spacing: 8) {
                // The current settings, one click from the panel that changes them.
                if let p = chat?.params {
                    Button { withAnimation(.snappy(duration: 0.2)) { model.showParams.toggle() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 10.5))
                            Text(verbatim: "\(p.styleTitle) · \(p.pixels.0)×\(p.pixels.1) · \(p.type.uppercased())").font(Typo.caption).lineLimit(1)
                            if p.reference != nil { Image(systemName: "photo").font(.system(size: 10)).help("Starts from a reference image") }
                        }
                        .foregroundStyle(model.showParams ? Palette.onPastel : Palette.ink2)
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(Capsule().fill(model.showParams ? Palette.lilac : Palette.sidebar))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Image settings: style, size, reference, PNG or GIF")
                }
                Spacer(minLength: 8)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(ready ? Palette.onPastel : Palette.ink3)
                        .frame(width: 30, height: 30).background(Circle().fill(ready ? Palette.lilac : Palette.sidebar))
                }
                .buttonStyle(.plain).disabled(!ready)
                .help("Draw it. The text model pauses for about a minute while the image is drawn.")
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.hairline))
        .frame(maxWidth: 760)
        .padding(.horizontal, 24).padding(.bottom, 16).padding(.top, 6)
        .frame(maxWidth: .infinity)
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
    /// Rounded corners and a hairline; off where the container already clips (an imagination's card).
    var framed = true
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
        .clipShape(RoundedRectangle(cornerRadius: framed ? 14 : 0, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(framed ? Palette.hairline : .clear))
        .overlay(alignment: .bottomLeading) {
            if let label {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    TimelineView(.periodic(from: start, by: 1)) { tl in
                        Text("\(label) \(Elapsed.text(tl.date.timeIntervalSince(start)))").font(Typo.caption.weight(.medium)).monospacedDigit()
                    }
                }
                .foregroundStyle(Palette.ink)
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

/// Every image from every imagination, newest first; click one to see it large.
private struct ImagineGallery: View {
    @ObservedObject var model: ImagineModel
    @State private var open: ImagineItem?

    var body: some View {
        let items = model.gallery
        if let open, let name = open.image, let entry = items.first(where: { $0.item.id == open.id }) {
            VStack(spacing: 12) {
                HStack {
                    Button { self.open = nil } label: { Label("All images", systemImage: "chevron.left") }
                        .buttonStyle(SecondaryButtonStyle(height: 26))
                    Spacer()
                    Text("\(entry.chat.title) · \(shortAge(open.date))").font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1)
                }
                ImageFileView(url: ImagineStore.image(name)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(open.prompt).font(Typo.body).foregroundStyle(Palette.ink).lineLimit(3).multilineTextAlignment(.center)
                HStack {
                    ShareLink(item: ImagineStore.image(name)) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(SecondaryButtonStyle(height: 28))
                    Button { ImageSaving.save(ImagineStore.image(name)) } label: { Label("Download", systemImage: "arrow.down.circle") }.buttonStyle(SecondaryButtonStyle(height: 28))
                    Button { model.open(entry.chat.id) } label: { Label("Open chat", systemImage: "bubble.left") }.buttonStyle(PrimaryButtonStyle(height: 28))
                }
            }
            .padding(20)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ImaginePageTitle(title: "Images", detail: items.isEmpty ? "Nothing yet" : "\(items.count) generated in Imagine") { EmptyView() }
                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 26)).foregroundStyle(Palette.lilacStrong)
                            Text("Images you generate collect here.").font(Typo.body).foregroundStyle(Palette.ink2)
                        }
                        .frame(maxWidth: .infinity).padding(.top, 80)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        ForEach(items, id: \.item.id) { e in
                            Button { open = e.item } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.clear.overlay { Thumbnail(path: ImagineStore.image(e.item.image ?? "").path, maxPixels: 500, fill: true) }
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
                            .contextMenu { Button("Open chat") { model.open(e.chat.id) } }
                        }
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 22)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
