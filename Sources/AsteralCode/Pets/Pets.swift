import AppKit
import AsteralBrand
import ImageIO
import SwiftUI

/// What a pet shows. Built from Nova's mood (real engine and agent events), plus "waiting" for a question to you.
enum PetState: String, CaseIterable, Codable, Identifiable {
    case idle, thinking, working, waiting, sleeping, error
    var id: String { rawValue }

    var title: String {
        switch self {
        case .idle: return "Idle"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .sleeping: return "Sleeping"
        case .error: return "Error"
        }
    }

    init(_ mood: NovaMood, waiting: Bool) {
        if waiting { self = .waiting; return }
        switch mood {
        case .napping: self = .sleeping
        case .waking, .ready: self = .idle
        case .thinking: self = .thinking
        case .answering, .fetching, .tidying: self = .working
        case .error: self = .error
        }
    }

    var duoMood: DuoMood {
        switch self {
        case .idle: return .idle
        case .thinking: return .thinking
        case .working: return .working
        case .error: return .error
        case .waiting: return .waiting
        case .sleeping: return .sleeping
        }
    }
}

/// An imported pet: an animation sheet (a grid of equal frames, one row per state) and how to read it.
///
/// `pet.json`, next to `sheet.png` in `data/code/pets/<id>/` (and accepted when importing a folder):
/// ```json
/// { "name": "Fox", "frameWidth": 64, "frameHeight": 64, "fps": 8, "pixelArt": true,
///   "animations": { "idle": { "row": 0, "frames": 4 }, "thinking": { "row": 1, "frames": 6, "fps": 10 },
///                   "working": { "row": 2, "frames": 6 }, "waiting": { "row": 3, "frames": 2 },
///                   "sleeping": { "row": 4, "frames": 2, "fps": 2 }, "error": { "row": 5, "frames": 1 } } }
/// ```
/// Only `idle` is required; a missing state uses idle. `column` (default 0) starts a strip mid-row.
struct PetManifest: Codable, Equatable {
    struct Strip: Codable, Equatable {
        var row: Int
        var frames: Int
        var column: Int?
        var fps: Double?
    }
    var name: String
    var frameWidth: Int
    var frameHeight: Int
    var fps: Double
    var pixelArt: Bool?
    var animations: [String: Strip]
}

/// Which pet is chosen and which are installed. Imported pets live in `data/code/pets` inside the Asteral folder.
@MainActor
final class PetStore: ObservableObject {
    static let shared = PetStore()

    /// "nova", "duo:kitty" … or "custom:<id>".
    @Published var selection: String { didSet { save() } }
    @Published private(set) var custom: [(id: String, manifest: PetManifest)] = []

    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("pets", isDirectory: true)) }
    private static var file: URL { folder.appendingPathComponent("selection.json") }

    private init() {
        selection = (try? Data(contentsOf: Self.file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }?["pet"] ?? "nova"
        reload()
    }

    private func save() {
        if let d = try? JSONSerialization.data(withJSONObject: ["pet": selection]) { try? d.write(to: Self.file, options: .atomic) }
    }

    func reload() {
        let fm = FileManager.default
        custom = ((try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.hasDirectoryPath }
            .compactMap { dir in
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("pet.json")),
                      let m = try? JSONDecoder().decode(PetManifest.self, from: data),
                      fm.fileExists(atPath: dir.appendingPathComponent("sheet.png").path) else { return nil }
                return (dir.lastPathComponent, m)
            }
            .sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
        if selection.hasPrefix("custom:"), !custom.contains(where: { "custom:" + $0.id == selection }) { selection = "nova" }
    }

    func manifest(_ id: String) -> PetManifest? { custom.first { $0.id == id }?.manifest }

    /// The pet's display name (for accessibility and status lines).
    var name: String {
        if selection.hasPrefix("duo:"), let c = DuoCharacter(rawValue: String(selection.dropFirst(4))) { return c.title }
        if selection.hasPrefix("custom:"), let m = manifest(String(selection.dropFirst(7))) { return m.name }
        return "Nova"
    }

    /// Saves an imported pet (the sheet is re-encoded as PNG, so nothing but pixels is kept) and selects it.
    @discardableResult
    func install(sheet: CGImage, manifest: PetManifest) throws -> String {
        let id = UUID().uuidString.prefix(8).lowercased()
        let dir = Self.folder.appendingPathComponent(String(id), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: sheet)
        guard let png = rep.representation(using: .png, properties: [:]) else { throw PetImport.Failure("Couldn't save the sheet as PNG.") }
        try png.write(to: dir.appendingPathComponent("sheet.png"))
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(manifest).write(to: dir.appendingPathComponent("pet.json"))
        SpriteCache.shared.forget(String(id))
        reload()
        selection = "custom:" + id
        return String(id)
    }

    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id, isDirectory: true))
        SpriteCache.shared.forget(id)
        reload()
    }
}

/// Decoded frames of imported sheets, cut once and kept in memory.
@MainActor
final class SpriteCache {
    static let shared = SpriteCache()
    private var frames: [String: [PetState: [CGImage]]] = [:]

    func forget(_ id: String) { frames.removeValue(forKey: id) }

    func frames(_ id: String, manifest: PetManifest, state: PetState) -> [CGImage] {
        if frames[id] == nil {
            let url = PetStore.folder.appendingPathComponent("\(id)/sheet.png")
            frames[id] = PetImport.loadImage(url).map { PetImport.cut($0, manifest) } ?? [:]
        }
        let set = frames[id] ?? [:]
        return set[state] ?? set[.idle] ?? []
    }
}

enum PetImport {
    struct Failure: LocalizedError {
        let message: String
        init(_ m: String) { message = m }
        var errorDescription: String? { message }
    }

    static let maxPixels = 8192
    static let maxBytes = 40 * 1024 * 1024

    static func loadImage(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Reads a sheet the user picked: a PNG/JPEG/WebP/GIF image, or a folder with `sheet.png` (any image) and `pet.json`.
    static func open(_ url: URL) throws -> (CGImage, PetManifest?) {
        var imageURL = url
        var manifest: PetManifest?
        if url.hasDirectoryPath {
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            if let j = files.first(where: { $0.pathExtension.lowercased() == "json" }), let data = try? Data(contentsOf: j) {
                manifest = try? JSONDecoder().decode(PetManifest.self, from: data)
            }
            guard let img = files.first(where: { ["png", "jpg", "jpeg", "webp", "gif"].contains($0.pathExtension.lowercased()) }) else {
                throw Failure("That folder has no image in it.")
            }
            imageURL = img
        } else if let sibling = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")) {
            manifest = try? JSONDecoder().decode(PetManifest.self, from: sibling)
        }
        let size = (try? imageURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw Failure("The image is larger than 40 MB.") }
        guard let cg = loadImage(imageURL) else { throw Failure("That file isn't an image macOS can read.") }
        guard cg.width <= maxPixels, cg.height <= maxPixels else { throw Failure("The sheet is larger than \(maxPixels) × \(maxPixels) pixels.") }
        return (cg, manifest)
    }

    /// A first guess at the layout: square frames sized by the row count, one row per state in PetState's order.
    static func guess(_ cg: CGImage, name: String) -> PetManifest {
        let rows = max(1, min(PetState.allCases.count, Int((Double(cg.height) / Double(max(1, min(cg.width, cg.height)))).rounded())))
        let fh = cg.height / rows
        let fw = fh
        let cols = max(1, cg.width / max(1, fw))
        var anims: [String: PetManifest.Strip] = [:]
        for (i, s) in PetState.allCases.enumerated() where i < rows { anims[s.rawValue] = .init(row: i, frames: cols, column: nil, fps: nil) }
        return PetManifest(name: name, frameWidth: fw, frameHeight: fh, fps: 8, pixelArt: fw <= 128, animations: anims)
    }

    /// Problems that would make the manifest read outside the sheet.
    static func problem(_ m: PetManifest, _ cg: CGImage) -> String? {
        guard m.frameWidth > 0, m.frameHeight > 0 else { return "Frame size must be at least 1 pixel." }
        guard m.fps > 0, m.fps <= 60 else { return "Speed must be between 1 and 60 frames per second." }
        guard m.animations["idle"] != nil else { return "The sheet needs an idle animation." }
        for (name, s) in m.animations {
            if s.row < 0 || (s.row + 1) * m.frameHeight > cg.height { return "\(name): row \(s.row + 1) is below the bottom of the sheet." }
            if s.frames < 1 || ((s.column ?? 0) + s.frames) * m.frameWidth > cg.width { return "\(name): \(s.frames) frames don't fit in the row." }
        }
        return nil
    }

    static func cut(_ cg: CGImage, _ m: PetManifest) -> [PetState: [CGImage]] {
        var out: [PetState: [CGImage]] = [:]
        for state in PetState.allCases {
            guard let s = m.animations[state.rawValue] else { continue }
            out[state] = (0..<s.frames).compactMap { i in
                cg.cropping(to: CGRect(x: ((s.column ?? 0) + i) * m.frameWidth, y: s.row * m.frameHeight, width: m.frameWidth, height: m.frameHeight))
            }
        }
        return out
    }
}

/// Plays one strip of an imported sheet.
struct SpritePlayer: View {
    let frames: [CGImage]
    let fps: Double
    let pixelArt: Bool
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / max(1, fps), paused: reduceMotion || frames.count < 2)) { tl in
            let i = frames.isEmpty ? 0 : (reduceMotion ? 0 : Int(tl.date.timeIntervalSinceReferenceDate * fps) % frames.count)
            if frames.indices.contains(i) {
                Image(decorative: frames[i], scale: 1)
                    .interpolation(pixelArt ? .none : .high)
                    .resizable().scaledToFit()
            } else {
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().foregroundStyle(Palette.ink3)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The companion wherever Nova appeared: Nova herself, a Duo character, or an imported pet.
struct PetView: View {
    var mood: NovaMood
    var effort: Effort = .medium
    var size: CGFloat = 120
    /// The agent is waiting for your answer (a permission card or a pause).
    var waiting = false
    /// Show this pet instead of the chosen one (pickers and previews).
    var override: String?
    @ObservedObject private var store = PetStore.shared

    var body: some View {
        let pick = override ?? store.selection
        let state = PetState(mood, waiting: waiting)
        Group {
            if pick.hasPrefix("duo:"), let c = DuoCharacter(rawValue: String(pick.dropFirst(4))) {
                DuoAvatar(character: c, mood: state.duoMood, size: size)
            } else if pick.hasPrefix("custom:"), let m = store.manifest(String(pick.dropFirst(7))) {
                let id = String(pick.dropFirst(7))
                let strip = m.animations[state.rawValue] ?? m.animations["idle"]
                SpritePlayer(frames: SpriteCache.shared.frames(id, manifest: m, state: state), fps: strip?.fps ?? m.fps,
                             pixelArt: m.pixelArt ?? false, size: size)
            } else {
                Nova(mood: mood, effort: effort, size: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(override == nil ? store.name : "Pet"))
        .accessibilityValue(Text(Nova.status(for: mood)))
    }
}

/// The chosen pet's name, for the label beside it (updates when you pick another).
struct PetName: View {
    @ObservedObject private var store = PetStore.shared
    var body: some View { Text(store.name) }
}
