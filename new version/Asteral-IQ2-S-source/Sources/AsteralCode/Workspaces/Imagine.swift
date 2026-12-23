import AppKit
import AsteralBrand
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Asteral Imagine: image chats on Qwen-Image-2.1-Turbo through Asteral's /v1/images/generations. Chats and images
/// live in `data/code/imagine`.
struct ImagineParams: Codable, Equatable {
    var style = "none"
    var size = "default"
    var width = 1024
    var height = 1024
    /// A reference image (file name in the images folder): new images start from it.
    var reference: String?
    /// "png" or "gif".
    var type = "png"
    var frames = 6

    static let styles: [(id: String, title: String, prompt: String)] = [
        ("none", "None", ""),
        ("photo", "Photo", "photorealistic photograph, natural light, sharp focus, rich detail"),
        ("illustration", "Illustration", "flat vector illustration, clean shapes, soft harmonious colors"),
        ("anime", "Anime", "anime style, cel shading, expressive, vibrant colors"),
        ("3d", "3D render", "3D render, soft studio lighting, smooth materials, gentle shadows"),
        ("watercolor", "Watercolor", "watercolor painting, soft washes, visible paper texture"),
        ("pixel", "Pixel art", "pixel art, 16-bit, crisp pixels, limited palette"),
        ("lineart", "Line art", "black ink line art, clean outlines, white background"),
        ("cinematic", "Cinematic", "cinematic film still, dramatic lighting, shallow depth of field"),
    ]

    static let sizes: [(id: String, title: String, w: Int, h: Int)] = [
        ("default", "Default", 1024, 1024),
        ("square", "Square HD", 1328, 1328),
        ("portrait", "Portrait 3:4", 960, 1280),
        ("landscape", "Landscape 4:3", 1280, 960),
        ("wide", "Wide 16:9", 1344, 768),
        ("tall", "Tall 9:16", 768, 1344),
        ("custom", "Custom", 0, 0),
    ]

    var styleTitle: String { Self.styles.first { $0.id == style }?.title ?? "None" }
    var stylePrompt: String { Self.styles.first { $0.id == style }?.prompt ?? "" }

    /// The size to draw, as the engine will clamp it (multiples of 32, at most about 2.4 megapixels).
    var pixels: (Int, Int) {
        let preset = Self.sizes.first { $0.id == size }
        var w = Double(size == "custom" ? width : preset?.w ?? 1024), h = Double(size == "custom" ? height : preset?.h ?? 1024)
        w = min(max(w, 256), 2752); h = min(max(h, 256), 2752)
        if w * h > 2_400_000 { let s = (2_400_000 / (w * h)).squareRoot(); w *= s; h *= s }
        return (max(256, Int(w) / 32 * 32), max(256, Int(h) / 32 * 32))
    }
}

struct ImagineItem: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case generating, done, failed }
    var id = UUID()
    var prompt: String
    var date = Date()
    var status: Status = .generating
    var error: String?
    /// The result's file name in the images folder (.png or .gif).
    var image: String?
    var width = 0
    var height = 0
    var seconds: Double?
    var seed: Int?
    var style = "none"
    var gif = false
    /// An edit of another item (brush selection + instruction).
    var editOf: UUID?
}

struct ImagineChat: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "New imagination"
    var created = Date()
    var updated = Date()
    var params = ImagineParams()
    var items: [ImagineItem] = []

    var lastImage: String? { items.last { $0.status == .done }?.image }
}

enum ImagineStore {
    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("imagine", isDirectory: true)) }
    static var chats: URL { CodePaths.dir(folder.appendingPathComponent("chats", isDirectory: true)) }
    static var images: URL { imagesOverride ?? CodePaths.dir(folder.appendingPathComponent("images", isDirectory: true)) }
    /// Snapshots point this at their own folder of demo images, so nothing is written to the user's data.
    nonisolated(unsafe) static var imagesOverride: URL?
    static func image(_ name: String) -> URL { images.appendingPathComponent(name) }

    static func loadAll() -> [ImagineChat] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: chats, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(ImagineChat.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
    }

    static func save(_ c: ImagineChat) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
        try? enc.encode(c).write(to: chats.appendingPathComponent("\(c.id.uuidString).json"), options: .atomic)
    }

    static func delete(_ c: ImagineChat) {
        try? FileManager.default.removeItem(at: chats.appendingPathComponent("\(c.id.uuidString).json"))
        for name in c.items.compactMap(\.image) + [c.params.reference].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: image(name))
        }
    }
}

/// One request to Asteral's image endpoint (with Asteral's edit extension: image, mask, strength).
enum ImagineEngine {
    struct Result { var png: Data; var width: Int; var height: Int; var seed: Int; var seconds: Double }

    @MainActor
    static func draw(engine: EngineConnection, prompt: String, width: Int, height: Int, seed: Int? = nil,
                     image: Data? = nil, mask: Data? = nil, strength: Double? = nil) async throws -> Result {
        var body: [String: Any] = ["prompt": prompt, "width": width, "height": height]
        if let seed { body["seed"] = seed }
        if let image { body["image"] = image.base64EncodedString() }
        if let mask { body["mask"] = mask.base64EncodedString() }
        if let strength { body["strength"] = strength }
        var request = engine.authorized(engine.base.appendingPathComponent("v1/images/generations"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 1800
        let (data, response) = try await Net.session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let b64 = ((json["data"] as? [[String: Any]])?.first)?["b64_json"] as? String, let png = Data(base64Encoded: b64) else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "The image model didn't return an image."
            throw NSError(domain: "imagine", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let info = json["asteral"] as? [String: Any] ?? [:]
        return Result(png: png, width: info["width"] as? Int ?? width, height: info["height"] as? Int ?? height,
                      seed: info["seed"] as? Int ?? seed ?? 0, seconds: info["seconds"] as? Double ?? 0)
    }

    /// Frames into a looping GIF (played forward, then back, so the loop has no jump), at most 640 px wide.
    static func gif(_ frames: [Data], to url: URL, delay: Double = 0.22) -> Bool {
        let images = frames.compactMap { d -> CGImage? in
            guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        }
        guard !images.isEmpty else { return false }
        let sequence = images + images.dropFirst().dropLast().reversed()
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, sequence.count, nil) else { return false }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        for img in sequence { CGImageDestinationAddImage(dest, img, frameProps) }
        return CGImageDestinationFinalize(dest)
    }
}

/// What the brush editor hands over: the image to change, the mask (white = change) and what to do there.
struct ImagineEdit {
    var source: ImagineItem
    var mask: Data
    var instruction: String
}

/// Imagine's screens, switched from the pill in its header (like Duo's tabs): every imagination, the open one, and
/// every image.
enum ImagineTab: String, CaseIterable, Identifiable {
    case chats, chat, images
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chats: return "Imaginations"
        case .chat: return "Chat"
        case .images: return "Images"
        }
    }
    var symbol: String {
        switch self {
        case .chats: return "square.grid.2x2"
        case .chat: return "bubble.left"
        case .images: return "photo.on.rectangle.angled"
        }
    }
}

@MainActor
final class ImagineModel: ObservableObject {
    @Published var chats: [ImagineChat] = []
    @Published var selected: UUID?
    @Published var tab: ImagineTab = .chat
    /// The image settings panel beside the open chat.
    @Published var showParams = false
    /// The chat whose title is being edited in the header.
    @Published var renaming: UUID?
    /// Images being drawn right now (shown in the sidebar and on Nova).
    @Published var generating = 0
    /// Live progress per item ("Frame 2 of 6"), not saved.
    @Published var progress: [UUID: String] = [:]
    private var loaded = false

    func reload() {
        guard !loaded else { return }
        loaded = true
        chats = ImagineStore.loadAll()
        // Anything left "generating" by a quit didn't finish.
        for i in chats.indices {
            var changed = false
            for j in chats[i].items.indices where chats[i].items[j].status == .generating {
                chats[i].items[j].status = .failed
                chats[i].items[j].error = "Stopped when Asteral Code quit."
                changed = true
            }
            if changed { ImagineStore.save(chats[i]) }
        }
        if selected == nil { selected = chats.first?.id }
    }

    /// Snapshots: shows these chats without reading or saving anything.
    func useDemo(_ demo: [ImagineChat], tab: ImagineTab) {
        loaded = true
        chats = demo
        selected = demo.first?.id
        self.tab = tab
    }

    /// Opens a chat on the Chat tab.
    func open(_ id: UUID) {
        selected = id
        tab = .chat
    }

    func chat(_ id: UUID?) -> ImagineChat? { chats.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout ImagineChat) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        change(&chats[i])
        ImagineStore.save(chats[i])
    }

    @discardableResult
    func newChat() -> ImagineChat {
        var c = ImagineChat()
        if let last = chats.first { c.params = last.params; c.params.reference = nil }
        chats.insert(c, at: 0)
        ImagineStore.save(c)
        selected = c.id
        tab = .chat
        return c
    }

    func delete(_ id: UUID) {
        guard let c = chat(id) else { return }
        ImagineStore.delete(c)
        chats.removeAll { $0.id == id }
        if selected == id { selected = chats.first?.id }
        if renaming == id { renaming = nil }
    }

    /// Sets the reference image from a file the user picked or dropped (copied into Imagine's folder).
    func setReference(_ chatID: UUID, from url: URL?) {
        update(chatID) { c in
            if let old = c.params.reference { try? FileManager.default.removeItem(at: ImagineStore.image(old)) }
            c.params.reference = nil
            guard let url else { return }
            let name = "ref-\(UUID().uuidString.prefix(8)).\(url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased())"
            if (try? FileManager.default.copyItem(at: url, to: ImagineStore.image(name))) != nil { c.params.reference = name }
        }
    }

    /// Draws for a prompt (or an edit) in a chat: one PNG, or a GIF from a short sequence of frames.
    func generate(chatID: UUID, prompt raw: String, engine: EngineConnection, edit: ImagineEdit? = nil) {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, let chat = chat(chatID) else { return }
        let params = chat.params
        var item = ImagineItem(prompt: prompt, style: params.style, gif: edit == nil && params.type == "gif")
        item.editOf = edit?.source.id
        update(chatID) { c in
            c.items.append(item)
            c.updated = Date()
            if c.title == "New imagination" { c.title = String(prompt.split(separator: " ").prefix(6).joined(separator: " ").prefix(48)) }
        }
        chats.sort { $0.updated > $1.updated }
        generating += 1
        let itemID = item.id
        Task {
            let started = Date()
            do {
                let full = [prompt, params.stylePrompt].filter { !$0.isEmpty }.joined(separator: ", ")
                if let edit, let name = edit.source.image, let source = FileManager.default.contents(atPath: ImagineStore.image(name).path) {
                    // Edits redraw only the brushed part, guided by the instruction.
                    progress[itemID] = "Changing the selection…"
                    let r = try await ImagineEngine.draw(engine: engine, prompt: [edit.instruction, params.stylePrompt].filter { !$0.isEmpty }.joined(separator: ", "),
                                                         width: edit.source.width, height: edit.source.height,
                                                         image: source, mask: edit.mask, strength: 0.9)
                    finish(chatID, itemID, png: r, started: started)
                } else {
                    let (w, h) = params.pixels
                    let reference = params.reference.flatMap { FileManager.default.contents(atPath: ImagineStore.image($0).path) }
                    if params.type == "gif" {
                        let n = max(2, min(params.frames, 12))
                        var frames: [Data] = []
                        var last: ImagineEngine.Result?
                        let seed = Int.random(in: 1...2_000_000_000)
                        for k in 0..<n {
                            progress[itemID] = "Frame \(k + 1) of \(n)…"
                            // Each frame starts from the one before, so the motion stays coherent.
                            let start = frames.last ?? reference
                            let r = try await ImagineEngine.draw(engine: engine, prompt: k == 0 ? full : "\(full), the next moment of a smooth looping animation, slight motion",
                                                                 width: w, height: h, seed: seed + k, image: start,
                                                                 strength: start == nil ? nil : (k == 0 ? 0.75 : 0.42))
                            frames.append(r.png)
                            last = r
                        }
                        let name = "\(itemID.uuidString).gif"
                        guard ImagineEngine.gif(frames, to: ImagineStore.image(name)), let last else {
                            throw NSError(domain: "imagine", code: 2, userInfo: [NSLocalizedDescriptionKey: "Couldn't put the frames together."])
                        }
                        update(chatID) { c in
                            guard let i = c.items.firstIndex(where: { $0.id == itemID }) else { return }
                            c.items[i].status = .done
                            c.items[i].image = name
                            c.items[i].width = last.width; c.items[i].height = last.height
                            c.items[i].seed = seed
                            c.items[i].seconds = Date().timeIntervalSince(started)
                        }
                    } else {
                        progress[itemID] = "Drawing…"
                        let r = try await ImagineEngine.draw(engine: engine, prompt: full, width: w, height: h,
                                                             image: reference, strength: reference == nil ? nil : 0.75)
                        finish(chatID, itemID, png: r, started: started)
                    }
                }
            } catch {
                update(chatID) { c in
                    guard let i = c.items.firstIndex(where: { $0.id == itemID }) else { return }
                    c.items[i].status = .failed
                    c.items[i].error = error.localizedDescription
                }
            }
            progress[itemID] = nil
            generating -= 1
        }
    }

    private func finish(_ chatID: UUID, _ itemID: UUID, png r: ImagineEngine.Result, started: Date) {
        let name = "\(itemID.uuidString).png"
        try? r.png.write(to: ImagineStore.image(name))
        update(chatID) { c in
            guard let i = c.items.firstIndex(where: { $0.id == itemID }) else { return }
            c.items[i].status = .done
            c.items[i].image = name
            c.items[i].width = r.width; c.items[i].height = r.height
            c.items[i].seed = r.seed
            c.items[i].seconds = Date().timeIntervalSince(started)
        }
    }

    /// Every finished image, newest first.
    var gallery: [(chat: ImagineChat, item: ImagineItem)] {
        chats.flatMap { c in c.items.filter { $0.status == .done && $0.image != nil }.map { (c, $0) } }
            .sorted { $0.item.date > $1.item.date }
    }
}
