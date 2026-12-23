import Foundation

/// What a design is for. Each kind has a frame contract the runtime, renderer and exports understand.
enum DesignKind: String, Codable, CaseIterable, Identifiable {
    case prototype, slides, onepager, landing, wireframe, social, motion
    var id: String { rawValue }

    var title: String {
        switch self {
        case .prototype: return "Prototype"
        case .slides: return "Slides"
        case .onepager: return "One-pager"
        case .landing: return "Landing page"
        case .wireframe: return "Wireframe"
        case .social: return "Social post"
        case .motion: return "Motion"
        }
    }

    var symbol: String {
        switch self {
        case .prototype: return "cursorarrow.click.2"
        case .slides: return "rectangle.on.rectangle"
        case .onepager: return "doc.richtext"
        case .landing: return "macwindow"
        case .wireframe: return "square.dashed"
        case .social: return "square.and.arrow.up.on.square"
        case .motion: return "film"
        }
    }

    var blurb: String {
        switch self {
        case .prototype: return "Clickable app or product flow"
        case .slides: return "A presentation, 16:9"
        case .onepager: return "A printable A4 page or two"
        case .landing: return "A marketing web page"
        case .wireframe: return "Low-fidelity layout to explore structure"
        case .social: return "Posts for social media"
        case .motion: return "Pixel-art or dithered motion video"
        }
    }

    /// Frames are the units the renderer captures and exports: one per slide or page, or the whole page.
    var frameSelector: String? {
        switch self {
        case .slides: return ".slide"
        case .onepager: return ".page"
        case .social: return ".frame"
        case .motion: return ".stage"
        default: return nil
        }
    }

    var frameSize: (Int, Int) {
        switch self {
        case .slides: return (1920, 1080)
        case .onepager: return (794, 1123)
        case .social: return (1080, 1080)
        case .motion: return (1920, 1080)
        default: return (1440, 900)
        }
    }

    var isScrollingPage: Bool { frameSelector == nil }

    /// The kind a prompt most likely asks for, from its words ("a pitch deck…" → slides). Prototype when nothing
    /// points elsewhere. The new-design box uses this unless the kind was picked in its options.
    static func infer(from prompt: String) -> DesignKind {
        let text = prompt.lowercased()
        func has(_ words: [String]) -> Bool {
            words.contains { text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: $0) + "\\b", options: .regularExpression) != nil }
        }
        if has(["motion", "animation", "animated", "animate", "video", "sting", "loop", "gif", "title sequence", "lower third", "kinetic"]) { return .motion }
        if has(["deck", "decks", "slide", "slides", "presentation", "keynote", "pitch", "powerpoint", "pptx"]) { return .slides }
        if has(["wireframe", "wireframes", "low-fi", "lo-fi", "low fidelity", "low-fidelity", "sketch out"]) { return .wireframe }
        if has(["social", "instagram", "linkedin", "tweet", "twitter", "x post", "carousel", "story", "stories", "thumbnail", "quote card", "post", "posts"]) { return .social }
        if has(["one-pager", "one pager", "onepager", "brief", "flyer", "poster", "printable", "a4", "resume", "cv", "case study", "datasheet", "data sheet", "newsletter", "invoice"]) { return .onepager }
        if has(["landing", "homepage", "home page", "website", "web page", "webpage", "marketing page", "launch page", "pricing page", "site"]) { return .landing }
        return .prototype
    }
}

/// A design: its own folder (index.html, styles.css, script.js, assets/) and the chat that builds it.
struct DesignProject: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var kind: DesignKind
    var systemID: String
    var sessionID: UUID
    var created = Date()
    var updated = Date()
    /// Slide decks: Nova writes speaker notes in each slide (`<aside class="notes">`), from the new-design panel.
    var speakerNotes: Bool?

    /// Set only on a frame's view of the design (`at(_:on:)`), never saved: its folder under frames/ and page width.
    var sub: String?
    var frameWidth: Int?

    /// The design's own folder, which is also its first frame's.
    var rootFolder: URL { DesignStore.designsRoot.appendingPathComponent(id.uuidString, isDirectory: true) }
    var folder: URL { sub.map { rootFolder.appendingPathComponent("frames/\($0)", isDirectory: true) } ?? rootFolder }
    var entry: URL { folder.appendingPathComponent("index.html") }
}

/// A design system: written rules (system.md), CSS tokens (tokens.css) and a style-guide page (preview.html).
struct DesignSystem: Identifiable, Equatable {
    let id: String
    var name: String
    var folder: URL
    var builtIn: Bool
    var sessionID: UUID?
    var source: String?
    /// Publishing and the default (flags in system.json, read by the new-design flow):
    /// - `published`: finished and offered in the new-design picker as is; a draft is still listed, marked "Draft"
    ///   (`pickerLabel`). Built-in systems are always published.
    /// - `isDefault`: preselected for new designs. At most one system has it; `DesignStore.defaultSystemID` finds
    ///   it and `DesignStore.setDefault` moves it.
    var published = false
    var isDefault = false
    /// A sentence or two about the product or company, from the setup form.
    var blurb: String?

    /// The name as the new-design picker shows it ("Acme · Draft" for drafts).
    var pickerLabel: String { published ? name : "\(name) · Draft" }

    var rules: String { (try? String(contentsOf: folder.appendingPathComponent("system.md"), encoding: .utf8)) ?? "" }
    var tokens: String { (try? String(contentsOf: folder.appendingPathComponent("tokens.css"), encoding: .utf8)) ?? "" }
    var preview: URL { folder.appendingPathComponent("preview.html") }
    var structuredTokens: DesignTokens? { DesignTokens.load(folder) }
}

/// Designs live in `designs/` at the top of the Asteral folder; design systems in data/code/design-systems.
@MainActor
enum DesignStore {
    nonisolated static var designsRoot: URL { CodePaths.dir(CodePaths.root.appendingPathComponent("designs", isDirectory: true)) }
    /// Where designs were kept before they moved to `designs/`.
    nonisolated static var legacyDesignsRoot: URL { CodePaths.data.appendingPathComponent("designs", isDirectory: true) }

    /// Moves designs from the old folder into `designs/` (once, at launch) and points their sessions at the new
    /// place. A design already in the new folder is left alone. Returns how many designs moved.
    @discardableResult
    nonisolated static func migrateLegacyDesigns(from old: URL = legacyDesignsRoot, to new: URL = designsRoot,
                                                 sessions: URL = CodePaths.sessions) -> Int {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: [.isDirectoryKey]) else { return 0 }
        var moved = 0
        for dir in dirs where (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let dest = new.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
            guard !fm.fileExists(atPath: dest.path) else { continue }
            if (try? fm.moveItem(at: dir, to: dest)) != nil { moved += 1 }
        }
        if moved > 0 {
            // Session files store the design folder's absolute path (JSON escapes the slashes).
            let pairs = [(old.path + "/", new.path + "/"), (old.path, new.path)].flatMap { a, b in
                [(a, b), (a.replacingOccurrences(of: "/", with: "\\/"), b.replacingOccurrences(of: "/", with: "\\/"))]
            }
            for file in (try? fm.contentsOfDirectory(at: sessions, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "json" {
                guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let before = text
                for (a, b) in pairs { text = text.replacingOccurrences(of: a, with: b) }
                if text != before { try? text.write(to: file, atomically: true, encoding: .utf8) }
            }
        }
        // Remove the old folder once nothing but Finder litter is left in it.
        let left = ((try? fm.contentsOfDirectory(atPath: old.path)) ?? []).filter { $0 != ".DS_Store" }
        if left.isEmpty { try? fm.removeItem(at: old) }
        return moved
    }
    nonisolated static var systemsRoot: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("design-systems", isDirectory: true)) }

    static func loadDesigns() -> [DesignProject] {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: designsRoot, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { try? dec.decode(DesignProject.self, from: Data(contentsOf: $0.appendingPathComponent("design.json"))) }
            .sorted { $0.updated > $1.updated }
    }

    static func save(_ d: DesignProject) {
        guard d.sub == nil, d.frameWidth == nil else { return } // a frame's view: the design's record isn't its to change
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: d.folder, withIntermediateDirectories: true)
        try? enc.encode(d).write(to: d.folder.appendingPathComponent("design.json"), options: .atomic)
    }

    static func delete(_ d: DesignProject) {
        try? FileManager.default.removeItem(at: d.folder)
        SessionStore.delete(d.sessionID)
    }

    /// Creates the folder with the runtime, the chosen system's tokens and a starter file the agent replaces.
    static func create(title: String, kind: DesignKind, system: DesignSystem) -> DesignProject {
        let d = DesignProject(title: title, kind: kind, systemID: system.id, sessionID: UUID())
        let fm = FileManager.default
        try? fm.createDirectory(at: d.folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        installRuntime(in: d.folder, system: system)
        writeStarter(in: d.folder, title: title, kind: kind)
        save(d)
        return d
    }

    /// The placeholder page of a new frame, which Nova replaces.
    static func writeStarter(in folder: URL, title: String, kind: DesignKind) {
        let starter = kind == .motion ? motionStarter(title) : """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(title)</title>
          <link rel="stylesheet" href="design-system.css">
          <link rel="stylesheet" href="asteral-runtime.css">
          <link rel="stylesheet" href="styles.css">
        </head>
        <body data-kind="\(kind.rawValue)">
          <main class="asteral-empty">Nova is designing…</main>
          <script src="asteral-runtime.js"></script>
          <script src="script.js"></script>
        </body>
        </html>
        """
        try? starter.write(to: folder.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        if kind == .motion {
            // A motion piece is one self-contained index.html (the motion-design skill); the player sits beside it.
            try? MotionKit.js.write(to: folder.appendingPathComponent(MotionKit.fileName), atomically: true, encoding: .utf8)
        } else {
            try? "/* Design styles */\n".write(to: folder.appendingPathComponent("styles.css"), atomically: true, encoding: .utf8)
            try? "// Design behaviour\n".write(to: folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
        }
    }

    /// The starting index.html of a motion design: an empty 1920×1080 stage, the runtime and the motion player. Nova
    /// replaces it with one self-contained piece (window.MOTION and window.renderAt) after the two scripts.
    static func motionStarter(_ title: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(title)</title>
          <link rel="stylesheet" href="asteral-runtime.css">
        </head>
        <body data-kind="motion">
          <div class="stage" data-size="1920x1080">
            <main class="asteral-empty">Nova is animating…</main>
          </div>
          <script src="asteral-runtime.js"></script>
          <script src="\(MotionKit.fileName)"></script>
        </body>
        </html>
        """
    }

    /// Copies the runtime and the design system's tokens into a design folder (refreshed on open).
    static func installRuntime(in folder: URL, system: DesignSystem?) {
        try? DesignRuntime.css.write(to: folder.appendingPathComponent("asteral-runtime.css"), atomically: true, encoding: .utf8)
        try? DesignRuntime.js.write(to: folder.appendingPathComponent("asteral-runtime.js"), atomically: true, encoding: .utf8)
        // Motion designs carry the motion kit (refreshed like the runtime).
        let kit = folder.appendingPathComponent(MotionKit.fileName)
        if FileManager.default.fileExists(atPath: kit.path) || isMotion(folder) {
            try? MotionKit.js.write(to: kit, atomically: true, encoding: .utf8)
        }
        if let system {
            DesignTokens.sync(system.folder)
            try? system.tokens.write(to: folder.appendingPathComponent("design-system.css"), atomically: true, encoding: .utf8)
            DesignFonts.copy(from: system.folder, to: folder) // the @font-face rules in the tokens point at assets/fonts
        }
    }

    nonisolated static func isMotion(_ folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("design.json")),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return meta["kind"] as? String == DesignKind.motion.rawValue
    }

    // MARK: Systems

    static func loadSystems() -> [DesignSystem] {
        installBuiltIns()
        let dirs = (try? FileManager.default.contentsOfDirectory(at: systemsRoot, includingPropertiesForKeys: nil)) ?? []
        // tokens.json is the source of truth; older systems get one from their tokens.css.
        for dir in dirs { DesignTokens.sync(dir) }
        return dirs.compactMap { dir -> DesignSystem? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("system.json")),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = meta["name"] as? String else { return nil }
            let builtIn = meta["builtIn"] as? Bool ?? false
            return DesignSystem(id: dir.lastPathComponent, name: name, folder: dir, builtIn: builtIn,
                                sessionID: (meta["session"] as? String).flatMap(UUID.init), source: meta["source"] as? String,
                                published: builtIn || meta["published"] as? Bool == true, isDefault: meta["default"] as? Bool == true,
                                blurb: meta["blurb"] as? String)
        }
        .sorted { ($0.builtIn ? 1 : 0, $0.name) < ($1.builtIn ? 1 : 0, $1.name) }
    }

    /// A new system starts as an unpublished draft that isn't the default. `sources` records what it was built from
    /// ("github", "folder", "figma", "website").
    static func createSystem(name: String, source: String?, blurb: String? = nil, sources: [String: String] = [:]) -> DesignSystem {
        let slug = name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.replacingOccurrences(of: " ", with: "-")
        let id = (slug.isEmpty ? "system" : slug) + "-" + UUID().uuidString.prefix(4).lowercased()
        let folder = systemsRoot.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let session = UUID()
        var meta: [String: Any] = ["name": name, "builtIn": false, "session": session.uuidString, "published": false, "default": false]
        if let source { meta["source"] = source }
        if let blurb, !blurb.isEmpty { meta["blurb"] = blurb }
        if !sources.isEmpty { meta["sources"] = sources }
        writeMeta(meta, folder)
        return DesignSystem(id: id, name: name, folder: folder, builtIn: false, sessionID: session, source: source, blurb: blurb)
    }

    /// system.json as a dictionary (empty when missing).
    static func meta(_ folder: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("system.json")),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return meta
    }

    static func writeMeta(_ meta: [String: Any], _ folder: URL) {
        try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("system.json"), options: .atomic)
    }

    /// The system new designs start with: the one marked default, or nil when none is (callers then use the first
    /// published system).
    static var defaultSystemID: String? {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: systemsRoot, includingPropertiesForKeys: nil)) ?? []
        return dirs.sorted { $0.lastPathComponent < $1.lastPathComponent }.first { meta($0)["default"] as? Bool == true }?.lastPathComponent
    }

    /// Makes `id` the only default system (nil: none is).
    static func setDefault(_ id: String?) {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: systemsRoot, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            var m = meta(dir)
            guard !m.isEmpty else { continue }
            let want = dir.lastPathComponent == id
            if (m["default"] as? Bool ?? false) != want { m["default"] = want; writeMeta(m, dir) }
        }
    }

    static func setPublished(_ id: String, _ published: Bool) {
        let folder = systemsRoot.appendingPathComponent(id, isDirectory: true)
        var m = meta(folder)
        guard !m.isEmpty, m["builtIn"] as? Bool != true else { return }
        m["published"] = published
        writeMeta(m, folder)
    }

    static func deleteSystem(_ s: DesignSystem) {
        guard !s.builtIn else { return }
        try? FileManager.default.removeItem(at: s.folder)
        if let sid = s.sessionID { SessionStore.delete(sid) }
    }

    private static func installBuiltIns() {
        for b in BuiltInSystems.all {
            let folder = systemsRoot.appendingPathComponent(b.id, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The default flag is the user's choice; keep it when the built-in files are refreshed.
            let meta: [String: Any] = ["name": b.name, "builtIn": true, "published": true, "default": Self.meta(folder)["default"] as? Bool ?? false]
            try? JSONSerialization.data(withJSONObject: meta).write(to: folder.appendingPathComponent("system.json"))
            try? b.tokens.write(to: folder.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
            try? b.rules.write(to: folder.appendingPathComponent("system.md"), atomically: true, encoding: .utf8)
            try? BuiltInSystems.preview(name: b.name).write(to: folder.appendingPathComponent("preview.html"), atomically: true, encoding: .utf8)
        }
    }
}

/// Two systems ship with the app: Asteral's own Nebula, and a neutral one for client work.
enum BuiltInSystems {
    struct Spec { let id, name, tokens, rules: String }

    static let all = [nebula, neutral]

    static let nebula = Spec(id: "builtin-nebula", name: "Asteral Nebula", tokens: """
    :root {
      --color-bg: #FBFAF7; --color-surface: #FFFFFF; --color-subtle: #F4F1EA; --color-border: #E9E3D6;
      --color-text: #3A2F5E; --color-text-muted: #736C86; --color-accent: #D6C8F4; --color-accent-strong: #C9B8F0;
      --color-warm: #F7E7AE; --color-cool: #B9E4E8; --color-cool-ink: #1B4A50; --color-danger: #F4C6CF; --color-danger-ink: #6B2737;
      --font-display: ui-rounded, "SF Pro Rounded", -apple-system, system-ui, sans-serif;
      --font-body: -apple-system, "SF Pro Text", system-ui, sans-serif;
      --font-mono: ui-monospace, "SF Mono", Menlo, monospace;
      --space-1: 4px; --space-2: 8px; --space-3: 12px; --space-4: 16px; --space-5: 24px; --space-6: 32px; --space-7: 48px; --space-8: 64px; --space-9: 96px;
      --radius-sm: 8px; --radius-md: 12px; --radius-lg: 20px; --shadow: 0 8px 24px rgba(58, 47, 94, 0.10);
      --text-xs: 12px; --text-sm: 14px; --text-md: 16px; --text-lg: 20px; --text-xl: 28px; --text-2xl: 40px; --text-3xl: 56px; --text-4xl: 80px;
    }
    @media (prefers-color-scheme: dark) {
      :root { --color-bg: #17151C; --color-surface: #24212D; --color-subtle: #1F1C26; --color-border: rgba(255,255,255,0.08);
              --color-text: #EFEAFB; --color-text-muted: #ADA6C2; }
    }
    """, rules: """
    # Asteral Nebula

    Calm, capable, a little charming. Triadic pastels (lilac, butter, aqua) on warm neutrals; text is always deep ink.

    ## Color
    - Pastels are surfaces and highlights only; text on any pastel uses `--color-text` (#3A2F5E) in both modes.
    - One accent-filled (lilac) primary action per screen. Status: aqua = good, butter = busy/attention, rose = error.
    - No gradients, glows or heavy shadows. Use `--shadow` only for floating elements.
    ## Type
    - Headings: `--font-display` semibold. Body: `--font-body` 16px, line-height 1.5. Numbers: tabular figures.
    - Sentence case everywhere; verb-first buttons; no exclamation marks.
    ## Layout
    - 8-point spacing scale (`--space-*`). Cards: `--radius-md`, 1px `--color-border`, 20–24px padding.
    - Generous whitespace; max text width ~70 characters.
    ## Components
    - Buttons: primary = lilac fill + ink text; secondary = subtle fill + border. Pills for status.
    - Mascot Nova (a soft lilac five-point star with a small face) may appear as a friendly accent, never as decoration filler.
    """)

    static let neutral = Spec(id: "builtin-neutral", name: "Clean neutral", tokens: """
    :root {
      --color-bg: #FFFFFF; --color-surface: #FFFFFF; --color-subtle: #F5F5F4; --color-border: #E7E5E4;
      --color-text: #1C1917; --color-text-muted: #57534E; --color-accent: #2563EB; --color-accent-strong: #1D4ED8;
      --color-warm: #FEF3C7; --color-cool: #DBEAFE; --color-cool-ink: #1E3A8A; --color-danger: #FEE2E2; --color-danger-ink: #991B1B;
      --font-display: -apple-system, "SF Pro Display", "Inter", system-ui, sans-serif;
      --font-body: -apple-system, "SF Pro Text", "Inter", system-ui, sans-serif;
      --font-mono: ui-monospace, "SF Mono", Menlo, monospace;
      --space-1: 4px; --space-2: 8px; --space-3: 12px; --space-4: 16px; --space-5: 24px; --space-6: 32px; --space-7: 48px; --space-8: 64px; --space-9: 96px;
      --radius-sm: 6px; --radius-md: 10px; --radius-lg: 16px; --shadow: 0 6px 20px rgba(0, 0, 0, 0.08);
      --text-xs: 12px; --text-sm: 14px; --text-md: 16px; --text-lg: 20px; --text-xl: 28px; --text-2xl: 40px; --text-3xl: 56px; --text-4xl: 80px;
    }
    """, rules: """
    # Clean neutral

    A restrained, professional system for client work: warm grays, one blue accent, strong typographic hierarchy.

    ## Color
    - Text `--color-text` on white; muted text `--color-text-muted` (still ≥ 4.5:1). One accent color for primary actions and links.
    ## Type
    - System sans. Display sizes tight (line-height 1.1, letter-spacing -0.01em); body 16px / 1.5.
    ## Layout
    - 8-point spacing; 12-column grid for pages; cards with 1px border, no heavy shadows.
    """)

    static func preview(name: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="tokens.css">
        <style>
        body{margin:0;padding:48px;background:var(--color-bg);color:var(--color-text);font-family:var(--font-body)}
        h1{font-family:var(--font-display);font-size:var(--text-2xl);margin:0 0 8px} p{color:var(--color-text-muted);max-width:60ch}
        .row{display:flex;gap:16px;flex-wrap:wrap;margin:24px 0}
        .sw{width:120px;border-radius:var(--radius-md);border:1px solid var(--color-border);overflow:hidden;background:var(--color-surface)}
        .sw div{height:64px}.sw span{display:block;padding:8px;font:12px var(--font-mono)}
        .btn{padding:10px 16px;border-radius:var(--radius-sm);font:600 14px var(--font-body);border:1px solid var(--color-border)}
        .primary{background:var(--color-accent);color:var(--color-text);border-color:transparent}
        .card{background:var(--color-surface);border:1px solid var(--color-border);border-radius:var(--radius-md);padding:24px;max-width:360px}
        </style></head><body>
        <h1>\(name)</h1><p>Colors, type and components from this design system.</p>
        <div class="row">
        \(["--color-bg", "--color-surface", "--color-subtle", "--color-text", "--color-accent", "--color-warm", "--color-cool", "--color-danger"]
            .map { "<div class=\"sw\"><div style=\"background:var(\($0))\"></div><span>\($0.dropFirst(8))</span></div>" }.joined())
        </div>
        <div style="font-family:var(--font-display);font-size:var(--text-3xl);font-weight:600">Display heading</div>
        <div style="font-size:var(--text-lg);margin:8px 0 24px">A comfortable paragraph size for reading longer text.</div>
        <div class="row"><button class="btn primary">Primary action</button><button class="btn">Secondary</button></div>
        <div class="card"><strong>Card title</strong><p>Cards use the surface color, a hairline border and medium radius.</p></div>
        </body></html>
        """
    }
}
