import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Design systems, end to end: the setup form (NewSystemSheet), generation with a stage checklist, the review of
// each style-guide section, publishing, the default for new designs, and Remix, Download, Duplicate and Delete.

// MARK: Setup

/// What the user gave the setup form. Every source is optional; only the name is required.
struct SystemSetup {
    var name: String
    var blurb = ""
    /// A repository link (github.com/org/repo, https or ssh): shallow-cloned into the system's source/ folder.
    var github = ""
    /// A codebase on this Mac, read only.
    var folder: URL?
    /// A figma.com link, read through the Figma REST helper when a token is set.
    var figma = ""
    /// Fonts (copied to assets/fonts, with @font-face rules in tokens.css), logos, screenshots, PDFs and decks.
    var assets: [URL] = []
    var website = ""
    var notes = ""

    /// A clonable repository address, or nil. Bare "github.com/org/repo" gets https; GitHub links to a file or branch
    /// page are cut back to the repository. Local paths and file:// are refused.
    static func gitURL(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        if t.hasPrefix("git@"), t.contains(":"), t.count > 8 { return t }
        let u = t.contains("://") ? t : "https://" + t
        guard let url = URL(string: u), let scheme = url.scheme?.lowercased(), ["https", "http", "ssh"].contains(scheme),
              let host = url.host?.lowercased(), host.contains(".") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        if host == "github.com" || host == "www.github.com" { return "https://github.com/\(parts[0])/\(parts[1])" }
        return u
    }

    static func repoName(_ url: String) -> String {
        let last = url.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? "repo"
        let name = last.hasSuffix(".git") ? String(last.dropLast(4)) : last
        return name.isEmpty ? "repo" : name.safeFileName
    }

    /// `git clone --depth 1` into <folder>/source/<repo>. Returns the clone's path, or the reason it failed.
    static func clone(_ url: String, into folder: URL) async -> (path: String?, error: String?) {
        let dest = folder.appendingPathComponent("source/\(repoName(url))", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: dest)
        // No prompts (a private repo fails instead of hanging), no hooks, no local file transport.
        let env = ["PATH": "/usr/bin:/bin", "HOME": SafetyStore.realHome, "GIT_TERMINAL_PROMPT": "0", "LANG": "en_US.UTF-8"]
        let args = ["-c", "core.hooksPath=/dev/null", "-c", "protocol.file.allow=never",
                    "clone", "--depth", "1", "--single-branch", "--no-tags", "--", url, dest.path]
        let out = await Task.detached { try? Workspace.run("/usr/bin/git", args, env: env, timeout: 300) }.value
        guard let out else { return (nil, "git couldn't be started.") }
        if out.status == 0 {
            try? fm.removeItem(at: dest.appendingPathComponent(".git")) // only the files are needed
            return (dest.path, nil)
        }
        let line = out.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        return (nil, (line ?? "git stopped with status \(out.status).").replacingOccurrences(of: "fatal: ", with: ""))
    }
}

/// "Set up your design system": name and blurb, then every source Nova can learn from, then notes.
struct NewSystemSheet: View {
    @EnvironmentObject var app: CodeApp
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var blurb = ""
    @State private var github = ""
    @State private var folder: URL?
    @State private var figma = ""
    @State private var assets: [URL] = []
    @State private var website = ""
    @State private var notes = ""
    @State private var dropTargeted = false
    @State private var figmaConnected = Figma.connected
    @State private var figmaToken = ""
    @State private var figmaStatus: String?
    @State private var checkingFigma = false
    @FocusState private var nameFocused: Bool

    init() {}

    /// Filled in, for the snapshots.
    static func demo() -> NewSystemSheet {
        var s = NewSystemSheet()
        s._name = State(initialValue: "Acme")
        s._blurb = State(initialValue: "Invoicing for small design studios: calm, precise, a little warm.")
        s._github = State(initialValue: "github.com/acme/web")
        s._figma = State(initialValue: "https://www.figma.com/design/AbC123xyz/Acme-UI")
        s._figmaConnected = State(initialValue: false)
        s._assets = State(initialValue: ["AcmeGrotesk-Regular.woff2", "AcmeGrotesk-Bold.woff2", "logo.svg", "Brand book.pdf"].map { URL(fileURLWithPath: "/tmp/\($0)") })
        s._website = State(initialValue: "acme.com")
        s._notes = State(initialValue: "Keep the orange for one primary action per screen. No gradients.")
        return s
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var badGit: Bool { !github.trimmingCharacters(in: .whitespaces).isEmpty && SystemSetup.gitURL(github) == nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set up your design system")
                        .font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
                    Text("Give Nova whatever you have. Every source is optional, and more sources make a more faithful system.")
                        .font(Typo.body).foregroundStyle(Palette.ink2)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 24, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.ink3).keyboardShortcut(.cancelAction).help("Close")
            }
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 16)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    group("About") {
                        VStack(alignment: .leading, spacing: 12) {
                            field("Name") {
                                TextField("Acme", text: $name).textFieldStyle(.plain).font(.system(size: 14)).focused($nameFocused).fieldBox()
                            }
                            field("About the product or company") {
                                TextField("What it is, who it's for, how it should feel", text: $blurb, axis: .vertical)
                                    .lineLimit(2...4).textFieldStyle(.plain).font(Typo.body).fieldBox()
                            }
                        }
                        .padding(16).card()
                    }
                    group("Sources") {
                        VStack(spacing: 0) {
                            source("chevron.left.forwardslash.chevron.right", "Link code on GitHub",
                                   "Nova clones the latest commit and reads its theme, tokens, fonts and components.") {
                                TextField("github.com/acme/web", text: $github).textFieldStyle(.plain).font(Typo.body).fieldBox()
                                if badGit {
                                    Text("That doesn't look like a repository link, e.g. github.com/acme/web").font(Typo.caption).foregroundStyle(Palette.roseInk)
                                }
                            }
                            divider
                            source("folder", "Link code from your computer", "Read only. Nova never changes it.") {
                                HStack(spacing: 8) {
                                    Text(folder?.path ?? "No folder chosen").font(Typo.caption).foregroundStyle(folder == nil ? Palette.ink3 : Palette.ink)
                                        .lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    if folder != nil { Button("Clear") { folder = nil }.buttonStyle(PlainLinkStyle()) }
                                    Button(folder == nil ? "Choose folder…" : "Change…") { chooseFolder() }.buttonStyle(SecondaryButtonStyle(height: 26))
                                }
                            }
                            divider
                            source("square.grid.3x3.square", "Figma file", "Nova reads its pages, components and styles.") {
                                TextField("https://www.figma.com/design/…", text: $figma).textFieldStyle(.plain).font(Typo.body).fieldBox()
                                if !figma.trimmingCharacters(in: .whitespaces).isEmpty && !figmaConnected { figmaConnectBox }
                            }
                            divider
                            source("textformat", "Fonts, logos and assets", "Font files (.woff2, .ttf, .otf), logos (SVG, PNG), screenshots, PDFs and decks.") {
                                assetsBox
                            }
                            divider
                            source("globe", "Website", "Asteral measures the site's real colors, fonts and components.") {
                                TextField("acme.com", text: $website).textFieldStyle(.plain).font(Typo.body).fieldBox()
                            }
                        }
                        .card()
                    }
                    group("Any other notes?") {
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $notes).font(Typo.body).scrollContentBackground(.hidden).padding(.horizontal, 5).padding(.vertical, 8)
                            if notes.isEmpty {
                                Text("Palette, voice and tone, things to avoid, components to include…")
                                    .font(Typo.body).foregroundStyle(Palette.ink3).padding(.horizontal, 10).padding(.vertical, 8).allowsHitTesting(false)
                            }
                        }
                        .frame(height: 92).card()
                    }
                }
                .padding(28)
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            HStack(spacing: 10) {
                Text("Nova builds a draft you can review before you publish it.").font(Typo.caption).foregroundStyle(Palette.ink3)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 30))
                Button("Continue to generation →") { start() }
                    .buttonStyle(PrimaryButtonStyle(height: 30)).keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty || badGit)
                    .help(trimmedName.isEmpty ? "Give the system a name first" : "Create the system and start building it")
            }
            .padding(.horizontal, 28).frame(height: 62)
        }
        .frame(width: 720, height: 720)
        .background(Palette.canvas)
        .onAppear { nameFocused = true }
    }

    // MARK: Pieces

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Palette.ink3)
            content()
        }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(Typo.label).foregroundStyle(Palette.ink)
            content()
        }
    }

    private func source<C: View>(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2)
                .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Typo.label).foregroundStyle(Palette.ink)
                    Text(detail).font(Typo.caption).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
        }
        .padding(16)
    }

    private var divider: some View { Rectangle().fill(Palette.hairline).frame(height: 1).padding(.leading, 56) }

    private var figmaConnectBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Reading Figma needs a free personal access token (in Figma: Settings → Security → Personal access tokens, with file content read access).")
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SecureField("Personal access token", text: $figmaToken).textFieldStyle(.plain).font(Typo.body).fieldBox()
                Button(checkingFigma ? "Checking…" : "Connect") { Task { await connectFigma() } }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
                    .disabled(figmaToken.trimmingCharacters(in: .whitespaces).isEmpty || checkingFigma)
                Link("Create one", destination: URL(string: "https://help.figma.com/hc/en-us/articles/8085703771159-Manage-personal-access-tokens")!)
                    .font(Typo.caption).foregroundStyle(Palette.ink2)
            }
            Text(figmaStatus ?? "Without one, Nova works from your other sources. The token stays on this Mac and goes only to api.figma.com.")
                .font(Typo.caption).foregroundStyle(figmaStatus == nil ? Palette.ink3 : Palette.roseInk).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.butter.opacity(0.35)))
    }

    private var assetsBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !assets.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(assets, id: \.self) { url in
                        SetupChip(text: url.lastPathComponent, symbol: DesignFonts.isFont(url) ? "textformat" : DesignFileChip.symbol(for: url)) {
                            assets.removeAll { $0 == url }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.down").font(.system(size: 11)).foregroundStyle(Palette.ink3)
                Text(assets.isEmpty ? "Drop files here, or" : "Drop more, or").font(Typo.caption).foregroundStyle(Palette.ink3)
                Button("add files…") { addFiles() }.buttonStyle(PlainLinkStyle())
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(dropTargeted ? Palette.lilacStrong : Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in if !assets.contains(url) { assets.append(url) } }
                }
            }
            return true
        }
    }

    // MARK: Actions

    private func chooseFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.prompt = "Link folder"
        p.directoryURL = folder ?? app.project
        if p.runModal() == .OK { folder = p.url }
    }

    private func addFiles() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
        p.prompt = "Add"
        if p.runModal() == .OK { assets += p.urls.filter { !assets.contains($0) } }
    }

    private func connectFigma() async {
        checkingFigma = true
        defer { checkingFigma = false }
        let previous = Figma.token
        Figma.setToken(figmaToken)
        do {
            _ = try await Figma.get("/v1/me")
            figmaConnected = true
            figmaToken = ""
            figmaStatus = nil
        } catch {
            Figma.setToken(previous)
            figmaStatus = error.localizedDescription
        }
    }

    private func start() {
        guard !trimmedName.isEmpty, !badGit else { return }
        app.newSystem(SystemSetup(name: trimmedName, blurb: blurb, github: github, folder: folder, figma: figma,
                                  assets: assets, website: website, notes: notes))
        dismiss()
    }
}

private struct SetupChip: View {
    let text: String
    let symbol: String
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10))
            Text(text).font(Typo.caption).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Remove")
        }
        .foregroundStyle(Palette.ink2).padding(.horizontal, 9).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
    }
}

private extension View {
    func fieldBox() -> some View {
        padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
    }

    func card() -> some View {
        background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }
}

// MARK: Fonts

/// Brand font files in a system's assets/fonts: @font-face rules (appended to the generated tokens.css), the
/// families they provide, and the brand fonts the tokens name that neither a file nor this Mac provides.
enum DesignFonts {
    static let types = ["woff2", "woff", "ttf", "otf"]

    struct Face: Equatable {
        let family: String
        /// "400", or "100 900" for a variable font.
        let weight: String
        let italic: Bool
        /// Relative to the system folder (assets/fonts/…).
        let path: String
    }

    static func isFont(_ url: URL) -> Bool { types.contains(url.pathExtension.lowercased()) }

    private static let weights: [(String, String)] = [
        ("extralight", "200"), ("ultralight", "200"), ("semibold", "600"), ("demibold", "600"), ("extrabold", "800"),
        ("ultrabold", "800"), ("thin", "100"), ("hairline", "100"), ("light", "300"), ("regular", "400"), ("normal", "400"),
        ("book", "400"), ("roman", "400"), ("medium", "500"), ("bold", "700"), ("heavy", "800"), ("black", "900"),
    ]

    /// Family, weight and style from a file name: "AcmeGrotesk-SemiBoldItalic.woff2" → Acme Grotesk, 600, italic.
    static func face(fileName: String) -> (family: String, weight: String, italic: Bool) {
        var stem = (fileName as NSString).deletingPathExtension
        let variable = stem.contains("[") || stem.lowercased().contains("variable")
        if let b = stem.firstIndex(of: "[") { stem = String(stem[..<b]) }
        var lower = stem.lowercased()
        let italic = lower.contains("italic") || lower.contains("oblique")
        for word in ["italic", "oblique", "variablefont", "variable", "vf"] where lower.hasSuffix(word) {
            stem = String(stem.dropLast(word.count)); lower = stem.lowercased()
            stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: "-_ ")); lower = stem.lowercased()
        }
        var weight = variable ? "100 900" : "400"
        for (word, w) in weights where lower.hasSuffix(word) {
            if !variable { weight = w }
            stem = String(stem.dropLast(word.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
            break
        }
        // CamelCase and separators become spaces: "AcmeGrotesk" → "Acme Grotesk".
        var family = ""
        for (i, ch) in stem.enumerated() {
            if ch == "-" || ch == "_" { family.append(" "); continue }
            if i > 0, ch.isUppercase, let prev = family.last, prev.isLowercase { family.append(" ") }
            family.append(ch)
        }
        family = family.split(separator: " ").joined(separator: " ")
        return (family.isEmpty ? "Brand" : family, weight, italic)
    }

    static func faces(_ folder: URL) -> [Face] {
        let dir = folder.appendingPathComponent("assets/fonts", isDirectory: true)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { types.contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
        return files.map { f in
            let x = face(fileName: f)
            return Face(family: x.family, weight: x.weight, italic: x.italic, path: "assets/fonts/\(f)")
        }
    }

    /// @font-face rules for the folder's font files ("" when there are none).
    static func css(_ folder: URL) -> String {
        let list = faces(folder)
        guard !list.isEmpty else { return "" }
        func format(_ path: String) -> String {
            switch (path as NSString).pathExtension.lowercased() {
            case "woff2": return "woff2"
            case "woff": return "woff"
            case "otf": return "opentype"
            default: return "truetype"
            }
        }
        return "\n/* Brand fonts in assets/fonts */\n" + list.map {
            "@font-face { font-family: \"\($0.family)\"; src: url(\"\($0.path)\") format(\"\(format($0.path))\"); "
                + "font-weight: \($0.weight); font-style: \($0.italic ? "italic" : "normal"); font-display: swap; }"
        }.joined(separator: "\n") + "\n"
    }

    /// "Acme Grotesk (400, 700, 700 italic)" per family.
    static func summary(_ list: [Face]) -> [String] {
        var order: [String] = []
        var styles: [String: [String]] = [:]
        for f in list {
            if styles[f.family] == nil { order.append(f.family) }
            styles[f.family, default: []].append(f.weight + (f.italic ? " italic" : ""))
        }
        return order.map { "\"\($0)\" (\(styles[$0]!.joined(separator: ", ")))" }
    }

    /// Copies font files into assets/fonts (replacing ones with the same name). Returns the copies.
    @discardableResult
    static func importFonts(_ urls: [URL], into folder: URL) -> [URL] {
        let dir = CodePaths.dir(folder.appendingPathComponent("assets/fonts", isDirectory: true))
        return urls.filter(isFont).compactMap { url in
            let dest = dir.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            return (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil
        }
    }

    /// Gives a design the system's font files, which its design-system.css points at.
    static func copy(from system: URL, to design: URL) {
        let src = system.appendingPathComponent("assets/fonts", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: src.path)) ?? []
        guard files.contains(where: { types.contains(($0 as NSString).pathExtension.lowercased()) }) else { return }
        let dest = CodePaths.dir(design.appendingPathComponent("assets/fonts", isDirectory: true))
        for f in files where !FileManager.default.fileExists(atPath: dest.appendingPathComponent(f).path) {
            try? FileManager.default.copyItem(at: src.appendingPathComponent(f), to: dest.appendingPathComponent(f))
        }
    }

    /// Rewrites tokens.css from tokens.json and the font files (after fonts were added).
    static func refresh(_ folder: URL) {
        guard let tokens = DesignTokens.load(folder) else { return }
        try? (tokens.css() + css(folder)).write(to: folder.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
    }

    private static let generic: Set<String> = [
        "-apple-system", "system-ui", "blinkmacsystemfont", "sans-serif", "serif", "monospace", "cursive", "fantasy",
        "ui-sans-serif", "ui-serif", "ui-monospace", "ui-rounded", "inherit", "initial", "math", "emoji",
    ]

    /// Brand families the tokens put first in a stack that no font file and no font on this Mac provides: the
    /// style guide shows a substitute for them.
    static func missing(_ folder: URL, installed: Set<String> = installedFamilies) -> [String] {
        guard let tokens = DesignTokens.load(folder) else { return [] }
        let provided = Set(faces(folder).map { $0.family.lowercased() })
        var out: [String] = []
        for key in tokens.font.keys.sorted() {
            guard let first = tokens.font[key]?.split(separator: ",").first?
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'")), !first.isEmpty else { continue }
            let l = first.lowercased()
            if generic.contains(l) || l.hasPrefix("var(") || l.hasPrefix("sf ") || l.hasPrefix(".") || l == "new york"
                || provided.contains(l) || installed.contains(l) { continue }
            if !out.contains(first) { out.append(first) }
        }
        return out
    }

    static var installedFamilies: Set<String> { Set(NSFontManager.shared.availableFontFamilies.map { $0.lowercased() }) }
}

// MARK: Review, duplicate, download

/// The user's verdict on one style-guide section (system.json "review").
struct SectionReview: Equatable {
    enum State: String { case none, good, needsWork = "needs-work", sent }
    var state: State = .none
    var note = ""
}

extension DesignStore {
    static func review(_ s: DesignSystem) -> [String: SectionReview] {
        let raw = meta(s.folder)["review"] as? [String: [String: Any]] ?? [:]
        return raw.mapValues { SectionReview(state: SectionReview.State(rawValue: $0["state"] as? String ?? "") ?? .none, note: $0["note"] as? String ?? "") }
    }

    static func setReview(_ s: DesignSystem, key: String, _ r: SectionReview) {
        var m = meta(s.folder)
        guard !m.isEmpty else { return }
        var review = m["review"] as? [String: [String: Any]] ?? [:]
        review[key] = ["state": r.state.rawValue, "note": r.note]
        m["review"] = review
        writeMeta(m, s.folder)
    }

    /// Sources that failed during setup (shown on the system page).
    static func setupIssues(_ s: DesignSystem) -> [String] { meta(s.folder)["setupIssues"] as? [String] ?? [] }

    /// The bullets of README.md's Caveats section.
    static func caveats(_ s: DesignSystem) -> [String] {
        guard let text = try? String(contentsOf: s.folder.appendingPathComponent("README.md"), encoding: .utf8) else { return [] }
        var inside = false
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") { inside = t.lowercased().contains("caveat"); continue }
            if inside, t.hasPrefix("- ") || t.hasPrefix("* ") { out.append(String(t.dropFirst(2)).replacingOccurrences(of: "**", with: "")) }
        }
        return out
    }

    /// An editable copy: every file but system.json, a fresh chat, a draft that isn't the default.
    static func duplicateSystem(_ s: DesignSystem) -> DesignSystem {
        let copy = createSystem(name: "\(s.name) copy", source: s.source, blurb: s.blurb)
        let fm = FileManager.default
        for item in (try? fm.contentsOfDirectory(at: s.folder, includingPropertiesForKeys: nil)) ?? [] where item.lastPathComponent != "system.json" {
            try? fm.copyItem(at: item, to: copy.folder.appendingPathComponent(item.lastPathComponent))
        }
        return copy
    }

    /// Writes a SKILL.md when the system has none (built-in and older systems), so the folder works as a skill.
    static func ensureSkill(_ s: DesignSystem) {
        let file = s.folder.appendingPathComponent("SKILL.md")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let slug = s.name.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: "-")
        let text = """
        ---
        name: \(slug.isEmpty ? "design-system" : slug)-design-system
        description: Use the \(s.name) design system when designing or building UI that should look like \(s.name).
        ---
        # \(s.name) design system

        - Read system.md (the rules)\(FileManager.default.fileExists(atPath: s.folder.appendingPathComponent("README.md").path) ? " and README.md (context, voice and caveats)" : "") first.
        - Link tokens.css and use its CSS variables (--color-*, --font-*, --text-*, --space-*, --radius-*, --shadow) instead of raw values.
        - preview.html shows every token and component: copy its markup and treatments.
        - Fonts and logos, if any, are in assets/.

        """
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// The folder as a zip (without the cloned source and Asteral's own system.json), usable as a skill.
    static func zipSystem(_ s: DesignSystem, to dest: URL) async -> Bool {
        ensureSkill(s)
        try? FileManager.default.removeItem(at: dest)
        let folder = s.folder
        let r = await Task.detached {
            try? Workspace.run("/usr/bin/zip", ["-r", "-q", "-X", dest.path, ".", "-x", "source/*", "*.DS_Store", "system.json"], cwd: folder, timeout: 180)
        }.value
        return r?.status == 0 && FileManager.default.fileExists(atPath: dest.path)
    }
}

// MARK: App actions

extension CodeApp {
    /// Creates the system from the setup form, opens it, prepares every source, then starts the builder with its
    /// stage list (the checklist on the system page).
    func newSystem(_ setup: SystemSetup) {
        let name = setup.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "My design system" : setup.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let blurb = setup.blurb.trimmingCharacters(in: .whitespacesAndNewlines)
        let figmaLink = setup.figma.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawGit = setup.github.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSite = setup.website.trimmingCharacters(in: .whitespacesAndNewlines)
        let gitURL = SystemSetup.gitURL(rawGit)
        let siteURL = rawSite.isEmpty ? nil : SiteCapture.normalize(rawSite)
        var sources: [String: String] = [:]
        if let gitURL { sources["github"] = gitURL }
        if let f = setup.folder { sources["folder"] = f.path }
        if !figmaLink.isEmpty { sources["figma"] = figmaLink }
        if let siteURL { sources["website"] = siteURL.absoluteString }
        let s = DesignStore.createSystem(name: name, source: setup.folder?.path, blurb: blurb, sources: sources)
        systems = DesignStore.loadSystems()
        open(system: s)
        guard let session = designSession else { return }
        session.record.todos = DesignPrompt.systemStages.enumerated().map {
            TodoItem(content: $0.element.0, status: $0.offset == 0 ? "in_progress" : "pending")
        }
        session.save()
        session.preparing = "Getting your sources ready…"
        let canSee = engine.supportsImages
        Task {
            var issues: [String] = []
            var github: (url: String, path: String)?
            if let gitURL {
                session.preparing = "Cloning \(gitURL)…"
                let r = await SystemSetup.clone(gitURL, into: s.folder)
                if let path = r.path { github = (gitURL, path) } else { issues.append("The repository \(gitURL) couldn't be cloned: \(r.error ?? "unknown error")") }
            } else if !rawGit.isEmpty {
                issues.append("\"\(rawGit)\" isn't a repository link, so no code was cloned.")
            }
            var assetLines: [String] = []
            var images: [String] = []
            if !setup.assets.isEmpty { session.preparing = "Copying your files…" }
            DesignFonts.importFonts(setup.assets.filter(DesignFonts.isFont), into: s.folder)
            for url in setup.assets where !DesignFonts.isFont(url) {
                if DesignInputs.isSupported(url), let item = DesignInputs.importFile(url, into: s.folder, canSee: canSee) {
                    assetLines.append("\(item.path): \(item.kind.lowercased()) \"\(item.name)\" (\(item.detail))" + (item.isImage ? "" : ", converted to Markdown"))
                    images += item.visionImages
                } else {
                    let dest = DesignInputs.unique(CodePaths.dir(s.folder.appendingPathComponent("assets", isDirectory: true)).appendingPathComponent(url.lastPathComponent))
                    if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                        assetLines.append("\(DesignInputs.relative(dest, s.folder)): \"\(url.lastPathComponent)\" (copied as is)")
                    } else {
                        issues.append("\(url.lastPathComponent) couldn't be copied.")
                    }
                }
            }
            let faces = DesignFonts.faces(s.folder)
            assetLines += faces.map { "\($0.path): font \"\($0.family)\", weight \($0.weight)\($0.italic ? ", italic" : "")" }
            var figma: (url: String, path: String?)?
            if !figmaLink.isEmpty {
                if Figma.connected {
                    session.preparing = "Reading the Figma file…"
                    do {
                        let summary = try await Figma.file(figmaLink)
                        let file = CodePaths.dir(s.folder.appendingPathComponent("source", isDirectory: true)).appendingPathComponent("figma.md")
                        try? summary.write(to: file, atomically: true, encoding: .utf8)
                        figma = (figmaLink, "source/figma.md")
                    } catch {
                        figma = (figmaLink, nil)
                        issues.append("The Figma file couldn't be read: \(error.localizedDescription)")
                    }
                } else {
                    figma = (figmaLink, nil)
                    issues.append("The Figma link wasn't read: Figma needs a personal access token (Settings → Figma).")
                }
            }
            var look: (String, String)?
            var siteShot = false
            if let siteURL {
                session.preparing = "Capturing the website's look…"
                if let input = await SiteCapture.capture(siteURL, into: s.folder.appendingPathComponent("source"), root: s.folder, canSee: canSee) {
                    look = (input.name, (try? String(contentsOf: s.folder.appendingPathComponent(input.path), encoding: .utf8)) ?? "")
                    images += input.visionImages
                    siteShot = !input.visionImages.isEmpty
                } else {
                    issues.append("The website \(siteURL.host ?? rawSite) couldn't be loaded.")
                }
            } else if !rawSite.isEmpty {
                issues.append("\"\(rawSite)\" isn't a website address.")
            }
            var meta = DesignStore.meta(s.folder)
            meta["setupIssues"] = issues
            DesignStore.writeMeta(meta, s.folder)
            for issue in issues { session.notice(issue) }
            session.preparing = nil
            // The full brief goes to Nova; the chat shows a short request.
            session.attachContext(DesignPrompt.systemBuilder(
                name: name, source: setup.folder?.path, notes: setup.notes, site: look, screenshot: siteShot,
                blurb: blurb, folder: s.folder.path, github: github, figma: figma, assets: assetLines,
                fonts: DesignFonts.summary(faces), issues: issues))
            session.send(Self.systemRequest(name: name, github: github?.url, folder: setup.folder, figma: figma != nil,
                                            files: setup.assets.count, site: siteURL?.host, notes: setup.notes), images: images)
        }
    }

    /// The visible first message: what the system is built from.
    static func systemRequest(name: String, github: String?, folder: URL?, figma: Bool, files: Int, site: String?, notes: String) -> String {
        var from: [String] = []
        if let github { from.append("the repository \(github.replacingOccurrences(of: "https://", with: ""))") }
        if let folder { from.append("the code in \(folder.lastPathComponent)") }
        if figma { from.append("the Figma file") }
        if files > 0 { from.append(files == 1 ? "1 file" : "\(files) files") }
        if let site { from.append(site.replacingOccurrences(of: "www.", with: "")) }
        let list = from.count > 1 ? from.dropLast().joined(separator: ", ") + " and " + from.last! : from.first
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Create the design system \"\(name)\"" + (list.map { " from \($0)." } ?? ".") + (trimmed.isEmpty ? "" : "\n\n" + trimmed)
    }

    /// Reloads the systems and keeps the open one current (after its flags change).
    func refreshSystems() {
        systems = DesignStore.loadSystems()
        if let id = openSystem?.id { openSystem = systems.first { $0.id == id } }
    }

    func setPublished(_ s: DesignSystem, _ on: Bool) {
        DesignStore.setPublished(s.id, on)
        refreshSystems()
    }

    func setDefault(_ s: DesignSystem, _ on: Bool) {
        DesignStore.setDefault(on ? s.id : (s.isDefault ? nil : DesignStore.defaultSystemID))
        refreshSystems()
    }

    @discardableResult
    func duplicate(system s: DesignSystem, open show: Bool = true) -> DesignSystem {
        let copy = DesignStore.duplicateSystem(s)
        systems = DesignStore.loadSystems()
        if show { open(system: copy) }
        return copy
    }

    /// Remix: a change in the system's own chat. Built-in systems (no chat) are copied first.
    func remix(system s: DesignSystem, request: String) {
        var target = s
        if s.builtIn || s.sessionID == nil { target = duplicate(system: s, open: true) } else if openSystem?.id != s.id || designSession == nil { open(system: s) }
        guard let session = designSession, !session.running else { return }
        session.attachContext(DesignPrompt.systemRemix(target, request: request))
        session.send(request)
    }

    /// "Needs work" → Send: Nova redoes only that section.
    func redoSection(system s: DesignSystem, key: String, title: String, feedback: String) {
        DesignStore.setReview(s, key: key, SectionReview(state: .sent, note: feedback))
        if openSystem?.id != s.id || designSession == nil { open(system: s) }
        guard let session = designSession, !session.running else { return }
        session.attachContext(DesignPrompt.systemSectionRedo(key, title: title, feedback: feedback))
        session.send("\(title) needs work: \(feedback)")
    }

    /// Picks up a build that stopped before every stage was done (or never started).
    func continueSystem(_ s: DesignSystem) {
        if openSystem?.id != s.id || designSession == nil { open(system: s) }
        guard let session = designSession, !session.running else { return }
        if session.record.todos.isEmpty {
            session.record.todos = DesignPrompt.systemStages.map { TodoItem(content: $0.0, status: "pending") }
        }
        let remaining = session.record.todos.filter { $0.status != "completed" }.map(\.content)
        if !session.record.messages.contains(where: { $0.role == "user" }) {
            // Never started (the app quit while preparing): brief Nova from what is in the folder.
            let m = DesignStore.meta(s.folder)
            let sources = m["sources"] as? [String: String] ?? [:]
            let sourceDir = s.folder.appendingPathComponent("source", isDirectory: true)
            let clone = ((try? FileManager.default.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .first { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            let look = ((try? FileManager.default.contentsOfDirectory(atPath: sourceDir.path)) ?? []).first { $0.hasSuffix("-look.md") }
            let files = ["assets", "inputs"].flatMap { dir in
                ((try? FileManager.default.contentsOfDirectory(atPath: s.folder.appendingPathComponent(dir).path)) ?? []).filter { !$0.hasPrefix(".") }.map { "\(dir)/\($0)" }
            }
            session.attachContext(DesignPrompt.systemBuilder(
                name: s.name, source: s.source, notes: "", site: look.map { (sources["website"] ?? $0, (try? String(contentsOf: sourceDir.appendingPathComponent($0), encoding: .utf8)) ?? "") },
                blurb: s.blurb ?? "", folder: s.folder.path, github: clone.map { (sources["github"] ?? $0.lastPathComponent, $0.path) },
                figma: sources["figma"].map { ($0, FileManager.default.fileExists(atPath: sourceDir.appendingPathComponent("figma.md").path) ? "source/figma.md" : nil) },
                assets: files, fonts: DesignFonts.summary(DesignFonts.faces(s.folder)), issues: DesignStore.setupIssues(s)))
            session.send("Create the design system \"\(s.name)\".")
        } else {
            session.attachContext(DesignPrompt.systemContinue(remaining))
            session.send("Continue building the design system.")
        }
    }

    /// "Upload fonts…": copies the files into assets/fonts, adds @font-face rules, and asks Nova to wire them in.
    func uploadFonts(system s: DesignSystem) {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
        p.allowedContentTypes = DesignFonts.types.compactMap { UTType(filenameExtension: $0) }
        p.prompt = "Add fonts"
        guard p.runModal() == .OK, !p.urls.isEmpty else { return }
        let added = DesignFonts.importFonts(p.urls, into: s.folder)
        guard !added.isEmpty else { return }
        DesignFonts.refresh(s.folder)
        NotificationCenter.default.post(name: .asteralTokensChanged, object: s.id)
        let faces = DesignFonts.summary(DesignFonts.faces(s.folder))
        if openSystem?.id != s.id || designSession == nil { open(system: s) }
        guard let session = designSession else { return }
        let message = "I added the brand fonts: " + added.map(\.lastPathComponent).joined(separator: ", ") + "."
        if session.running {
            session.draft = message // sent when Nova is free; the fonts are already in place
        } else {
            session.attachContext(DesignPrompt.systemFonts(faces))
            session.send(message)
        }
    }

    func downloadZip(system s: DesignSystem) {
        let p = NSSavePanel()
        p.nameFieldStringValue = "\(s.name.safeFileName).zip"
        p.allowedContentTypes = [.zip]
        guard p.runModal() == .OK, let url = p.url else { return }
        Task {
            if await DesignStore.zipSystem(s, to: url) { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSSound.beep() }
        }
    }
}

// MARK: System page

/// A design system: while Nova builds it, a stage checklist; then the style guide with the review (per section),
/// the token editor, publishing, the default flag, Remix and the other actions.
struct DesignSystemPage: View {
    let system: DesignSystem
    let session: AgentSession?
    @EnvironmentObject var app: CodeApp
    @StateObject private var canvas = CanvasModel()
    @State private var running = false
    @State private var preparing: String?
    @State private var todos: [TodoItem] = []
    @State private var hasPreview = false
    @State private var stamp = ""
    @State private var panel = Panel.tokens
    @State private var missingFonts: [String] = []
    @State private var reviews: [String: SectionReview] = [:]
    @State private var showRemix = false
    @State private var editorDrag: CGFloat?
    enum Panel { case review, tokens }

    /// Snapshots open a panel directly; the Customize page's Remix opens the remix box.
    static var initialPanel: Panel?
    static var remixOnAppear: String?

    private var editorWidth: CGFloat {
        (editorDrag ?? CGFloat(app.settings.designPanelWidth)).clamped(to: PaneResizeHandle.sidePanelRange)
    }
    private var generating: Bool { running || preparing != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !hasPreview {
                ScrollView {
                    progressCard(compact: false).frame(width: 440).padding(.vertical, 40)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if showReadyBanner || !missingFonts.isEmpty {
                    VStack(spacing: 8) {
                        if showReadyBanner { readyBanner }
                        if !missingFonts.isEmpty {
                            Banner(text: "Missing brand fonts — substitutes are used for \(missingFonts.joined(separator: ", ")).", kind: .busy,
                                   action: system.builtIn ? nil : ("Upload fonts…", { app.uploadFonts(system: system) }))
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                }
                HStack(spacing: 0) {
                    CanvasWebView(webView: canvas.webView)
                        .overlay(alignment: .topTrailing) { if generating { progressCard(compact: true).frame(width: 260).padding(14) } }
                    PaneResizeHandle(width: editorWidth, range: PaneResizeHandle.sidePanelRange, paneOnLeft: false,
                                     onDrag: { editorDrag = $0 },
                                     onEnd: { app.settings.designPanelWidth = Double($0); editorDrag = nil },
                                     onReset: { app.settings.designPanelWidth = 280; editorDrag = nil })
                    sidePanel.frame(width: editorWidth).background(Palette.surface)
                }
            }
        }
        .onAppear {
            panel = Self.initialPanel ?? (system.builtIn || system.published ? .tokens : .review)
            refresh()
            if Self.remixOnAppear == system.id { Self.remixOnAppear = nil; showRemix = true }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .asteralTokensChanged)) { note in
            if note.object as? String == system.id { canvas.refreshStylesheets(); missingFonts = DesignFonts.missing(system.folder) }
        }
    }

    private var showReadyBanner: Bool { !generating && !system.builtIn && !system.published }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "swatchpalette").foregroundStyle(Palette.ink2)
            Text(system.name).font(Typo.title).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.tail)
            SystemStatusPills(system: system, generating: generating)
            Spacer(minLength: 12)
            if !system.builtIn && hasPreview {
                Picker("", selection: Binding(get: { system.published }, set: { app.setPublished(system, $0) })) {
                    Text("Draft").tag(false)
                    Text("Published").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150).disabled(generating)
                .help("Published systems are offered for new designs; drafts are marked Draft")
            }
            Toggle("Default for new designs", isOn: Binding(get: { system.isDefault }, set: { app.setDefault(system, $0) }))
                .toggleStyle(.checkbox).font(Typo.label).foregroundStyle(Palette.ink2).fixedSize()
                .help("New designs start with this system")
            SystemActionsMenu(system: system)
            Button("Remix") { showRemix = true }
                .buttonStyle(PrimaryButtonStyle(height: 28)).disabled(generating)
                .help(system.builtIn ? "Make an editable copy and change it with Nova" : "Change the system with Nova")
                .popover(isPresented: $showRemix, arrowEdge: .bottom) { RemixBox(system: system) { showRemix = false } }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .contentShape(Rectangle()).gesture(WindowDragGesture())
    }

    private var readyBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal").font(.system(size: 15))
            VStack(alignment: .leading, spacing: 1) {
                Text("Your design system is ready").font(Typo.label)
                Text("Review each section, then publish it to offer it for new designs.").font(Typo.caption)
            }
            Spacer(minLength: 8)
            if panel != .review { Button("Review draft") { panel = .review }.buttonStyle(SecondaryButtonStyle(height: 26)) }
            Button("Publish") { app.setPublished(system, true) }.buttonStyle(PrimaryButtonStyle(height: 26))
        }
        .foregroundStyle(Palette.aquaInk)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.aqua.opacity(0.55)))
    }

    // MARK: Progress

    /// The stages: the builder's task list when it has the usual stages, else the list as it is.
    private var rows: [TodoItem] {
        if !todos.isEmpty { return todos }
        return DesignPrompt.systemStages.enumerated().map { TodoItem(content: $0.element.0, status: generating && $0.offset == 0 ? "in_progress" : "pending") }
    }

    @ViewBuilder
    private func progressCard(compact: Bool) -> some View {
        let done = rows.filter { $0.status == "completed" }.count
        let updating = generating && !todos.isEmpty && done == todos.count
        VStack(alignment: .leading, spacing: compact ? 8 : 14) {
            if !compact { PetView(mood: generating ? .thinking : .ready, size: 64).frame(maxWidth: .infinity) }
            VStack(alignment: .leading, spacing: 3) {
                Text(updating ? "Nova is updating the system…" : generating ? "Creating your design system…" : "Generation stopped")
                    .font(compact ? Typo.label : Typo.title).foregroundStyle(Palette.ink)
                if let preparing {
                    Text(preparing).font(Typo.caption).foregroundStyle(Palette.ink2)
                } else if !updating {
                    Text(generating ? "\(done) of \(rows.count) stages done" + (compact ? "" : ". Follow along in the chat.")
                         : "\(done) of \(rows.count) stages done. Nova can pick up where it stopped.")
                        .font(Typo.caption).foregroundStyle(Palette.ink2)
                }
            }
            if !updating {
                VStack(alignment: .leading, spacing: compact ? 6 : 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, t in stageRow(t, compact: compact) }
                }
            }
            if !compact {
                let issues = DesignStore.setupIssues(system)
                if !issues.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(issues, id: \.self) { i in
                            Label(i, systemImage: "exclamationmark.triangle").font(Typo.caption).foregroundStyle(Palette.roseInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !generating && system.sessionID != nil {
                    HStack {
                        Spacer()
                        Button(session?.record.messages.contains { $0.role == "user" } == true ? "Continue" : "Start generation") { app.continueSystem(system) }
                            .buttonStyle(PrimaryButtonStyle(height: 28))
                    }
                }
            }
        }
        .padding(compact ? 14 : 22)
        .floatingCard()
    }

    private func stageRow(_ t: TodoItem, compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Group {
                switch t.status {
                case "completed": Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.aquaInk)
                case "in_progress": ProgressView().controlSize(.mini)
                default: Image(systemName: "circle").foregroundStyle(Palette.ink3)
                }
            }
            .font(.system(size: 12)).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.content).font(compact ? Typo.caption : Typo.body)
                    .foregroundStyle(t.status == "pending" ? Palette.ink2 : Palette.ink)
                    .fontWeight(t.status == "in_progress" ? .semibold : .regular)
                if !compact, let detail = DesignPrompt.systemStages.first(where: { $0.0.lowercased() == t.content.lowercased() })?.1 {
                    Text(detail).font(Typo.caption).foregroundStyle(Palette.ink3)
                }
            }
        }
    }

    // MARK: Side panel

    private var sidePanel: some View {
        VStack(spacing: 0) {
            if !system.builtIn {
                Picker("", selection: $panel) {
                    Text("Review").tag(Panel.review)
                    Text("Tokens").tag(Panel.tokens)
                }
                .pickerStyle(.segmented).labelsHidden().padding(12)
                Rectangle().fill(Palette.hairline).frame(height: 1)
            }
            if panel == .review && !system.builtIn {
                SystemReviewPanel(system: system, reviews: reviews, running: generating,
                                  look: { key in
                                      canvas.webView.evaluateJavaScript("document.querySelector('[data-section=\"\(key)\"]')?.scrollIntoView({behavior: 'smooth', block: 'start'})")
                                  },
                                  set: { key, r in DesignStore.setReview(system, key: key, r); reviews = DesignStore.review(system) },
                                  send: { key, title, text in app.redoSection(system: system, key: key, title: title, feedback: text); reviews = DesignStore.review(system) })
            } else if system.structuredTokens != nil {
                SystemTokenEditor(system: system)
            } else {
                Text("Tokens appear once Nova writes tokens.json.").font(Typo.caption).foregroundStyle(Palette.ink3)
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // MARK: State

    /// Reads the session's progress and reloads the style guide when its files changed.
    private func refresh() {
        let r = session?.running ?? false, p = session?.preparing, t = session?.record.todos ?? []
        if r != running { running = r }
        if p != preparing { preparing = p }
        if t != todos { todos = t }
        DesignTokens.sync(system.folder) // the builder writes tokens.json; tokens.css follows it
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: system.preview.path)
        if exists != hasPreview { hasPreview = exists }
        let mtime: (String) -> String = { name in
            ((try? fm.attributesOfItem(atPath: system.folder.appendingPathComponent(name).path)[.modificationDate]) as? Date)
                .map { "\($0.timeIntervalSince1970)" } ?? "-"
        }
        let now = ["preview.html", "tokens.css"].map(mtime).joined(separator: "|")
        if now != stamp {
            stamp = now
            if exists { canvas.webView.loadFileURL(system.preview, allowingReadAccessTo: system.folder) }
            missingFonts = DesignFonts.missing(system.folder)
        }
        let rv = DesignStore.review(system)
        if rv != reviews { reviews = rv }
    }
}

/// Draft, Published, Built in and Default, as pills.
struct SystemStatusPills: View {
    let system: DesignSystem
    var generating = false
    var body: some View {
        HStack(spacing: 6) {
            if system.builtIn { StatusPill(text: "Built in", kind: .neutral) }
            else if generating { StatusPill(text: "Generating", kind: .busy) }
            else { StatusPill(text: system.published ? "Published" : "Draft", kind: system.published ? .ready : .busy) }
            if system.isDefault { StatusPill(text: "Default", kind: .neutral) }
        }
        .fixedSize()
    }
}

/// Download as .zip, Duplicate, Show in Finder and Delete (plus Open and Remix in lists).
struct SystemActionsMenu: View {
    let system: DesignSystem
    /// In the Customize list: Open and Remix go to the system's page.
    var inList = false
    @EnvironmentObject var app: CodeApp
    @State private var confirmDelete = false

    var body: some View {
        Menu {
            if inList {
                Button("Open") { open() }
                Button("Remix…") { DesignSystemPage.remixOnAppear = system.id; open() }
                Divider()
            }
            Button("Download as .zip…") { app.downloadZip(system: system) }
            Button("Duplicate") { app.duplicate(system: system, open: !inList) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([system.folder]) }
            if !system.builtIn {
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = true }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2)
                .frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More actions")
        .confirmationDialog("Delete \(system.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { app.delete(system: system) }
        } message: {
            Text("Its folder and chat are removed. Designs made with it keep their copy of its tokens.")
        }
    }

    private func open() {
        app.switchMode(.design)
        app.open(system: system)
    }
}

/// Remix: what to change, sent to the system's chat.
private struct RemixBox: View {
    let system: DesignSystem
    let close: () -> Void
    @EnvironmentObject var app: CodeApp
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Remix \(system.name)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(system.builtIn ? "Nova makes an editable copy, then changes it." : "Tell Nova what to change. It updates the tokens, rules and style guide together.")
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text).font(Typo.body).scrollContentBackground(.hidden).padding(4)
                if text.isEmpty {
                    Text("Warmer neutrals, a bolder display face, tighter radii…").font(Typo.body).foregroundStyle(Palette.ink3)
                        .padding(.horizontal, 9).padding(.vertical, 4).allowsHitTesting(false)
                }
            }
            .frame(height: 76)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.canvas))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(SecondaryButtonStyle(height: 26))
                Button("Send") {
                    app.remix(system: system, request: text.trimmingCharacters(in: .whitespacesAndNewlines))
                    close()
                }
                .buttonStyle(PrimaryButtonStyle(height: 26)).keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16).frame(width: 320)
    }
}

// MARK: Review

/// "Review draft": each style-guide section gets Looks good or Needs work; Needs work sends Nova feedback for that
/// section only. Caveats from the README sit underneath.
struct SystemReviewPanel: View {
    let system: DesignSystem
    let reviews: [String: SectionReview]
    let running: Bool
    let look: (String) -> Void
    let set: (String, SectionReview) -> Void
    let send: (String, String, String) -> Void
    @EnvironmentObject var app: CodeApp

    private var good: Int { DesignPrompt.systemSections.filter { reviews[$0.0]?.state == .good }.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Review draft").font(Typo.label).foregroundStyle(Palette.ink)
                    Text("Check each section of the style guide. Nova redoes the ones that need work and leaves the rest alone.")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    Text("\(good) of \(DesignPrompt.systemSections.count) look good").font(Typo.caption).foregroundStyle(Palette.ink3).padding(.top, 2)
                }
                ForEach(DesignPrompt.systemSections, id: \.0) { key, title in
                    SectionReviewCard(key: key, title: title, review: reviews[key] ?? SectionReview(), running: running,
                                      look: { look(key) }, set: { set(key, $0) }, send: { send(key, title, $0) })
                }
                let caveats = DesignStore.caveats(system)
                if !caveats.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CAVEATS").font(.system(size: 10, weight: .semibold)).tracking(0.7).foregroundStyle(Palette.ink3)
                        ForEach(caveats, id: \.self) { c in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•").foregroundStyle(Palette.ink3)
                                Text(c).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                            }
                            .font(Typo.caption)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.canvas))
                }
                if !system.published {
                    Button(good == DesignPrompt.systemSections.count ? "Publish design system" : "Publish anyway") { app.setPublished(system, true) }
                        .buttonStyle(good == DesignPrompt.systemSections.count ? AnyButtonStyle(PrimaryButtonStyle(height: 28)) : AnyButtonStyle(SecondaryButtonStyle(height: 28)))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .disabled(running)
                }
            }
            .padding(12)
        }
    }
}

private struct SectionReviewCard: View {
    let key: String
    let title: String
    let review: SectionReview
    let running: Bool
    let look: () -> Void
    let set: (SectionReview) -> Void
    let send: (String) -> Void
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button(action: look) {
                    HStack(spacing: 4) {
                        Text(title).font(Typo.label).foregroundStyle(Palette.ink)
                        Image(systemName: "arrow.down.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
                    }
                }
                .buttonStyle(.plain).help("Show in the style guide")
                Spacer(minLength: 4)
                pill
            }
            if review.state != .sent || !running {
                HStack(spacing: 6) {
                    choice("Looks good", symbol: "hand.thumbsup", on: review.state == .good) { set(SectionReview(state: .good, note: review.note)) }
                    choice("Needs work", symbol: "pencil", on: review.state == .needsWork) { set(SectionReview(state: .needsWork, note: review.note)) }
                }
            }
            if review.state == .needsWork {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $note).font(Typo.caption).scrollContentBackground(.hidden).padding(3)
                    if note.isEmpty {
                        Text("What should change?").font(Typo.caption).foregroundStyle(Palette.ink3).padding(.horizontal, 8).padding(.vertical, 3).allowsHitTesting(false)
                    }
                }
                .frame(height: 58)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline))
                HStack {
                    Spacer()
                    Button("Send") { send(note.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .buttonStyle(PrimaryButtonStyle(height: 24))
                        .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || running)
                        .help(running ? "Nova is working; send when it's done" : "Ask Nova to redo only this section")
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(review.state == .needsWork ? Palette.lilacStrong : Palette.hairline))
        .onAppear { note = review.note }
        .onChange(of: review.note) { _, v in if note.isEmpty { note = v } }
    }

    @ViewBuilder private var pill: some View {
        // The chosen button already shows Looks good or Needs work; the pill only tracks a redo.
        if review.state == .sent { StatusPill(text: running ? "Redoing…" : "Updated · check again", kind: running ? .busy : .neutral) }
    }

    private func choice(_ label: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: on ? symbol + ".fill" : symbol).font(.system(size: 10))
                Text(label).font(Typo.caption.weight(.medium))
            }
            .foregroundStyle(on ? Palette.onPastel : Palette.ink2)
            .padding(.horizontal, 9).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(on ? Palette.lilac : Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(on ? Color.clear : Palette.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A type-erased button style (primary or secondary by state).
private struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

// MARK: Snapshots and self-test

/// `--snapshot <out> <project> --design --system-generating|--system-review`: the system page while Nova builds
/// it, and in review with a missing brand font.
@MainActor
enum DesignSystemShots {
    static func run(app: CodeApp, out: URL, dark: Bool, args: [String]) -> Never {
        let review = args.contains("--system-review")
        let s = DesignStore.createSystem(name: "Acme", source: nil, blurb: "Invoicing for small design studios.")
        if review { writeDemo(s) }
        app.systems = DesignStore.loadSystems()
        app.open(system: s)
        if let session = app.designSession {
            session.record.items = [
                TranscriptItem(kind: .user, text: CodeApp.systemRequest(name: "Acme", github: "https://github.com/acme/web", folder: nil, figma: true, files: 3, site: "acme.com", notes: "")),
                TranscriptItem(kind: .tool, toolName: "read_file", title: "Read", detail: "source/web/tailwind.config.js", status: .done),
                TranscriptItem(kind: .tool, toolName: "write_file", title: "Write", detail: "README.md", status: .done, added: 48),
                TranscriptItem(kind: .tool, toolName: "write_file", title: "Write", detail: "tokens.json", status: .done, added: 61),
            ]
            if review {
                session.record.items.append(TranscriptItem(kind: .assistant, text: "Acme is calm and precise: warm paper neutrals, one orange accent, and a grotesk display face. I substituted the system sans for Acme Grotesk and redrew the logo as an SVG wordmark; both are listed under Caveats."))
            }
            session.record.todos = DesignPrompt.systemStages.enumerated().map {
                TodoItem(content: $0.element.0, status: review || $0.offset < 3 ? "completed" : $0.offset == 3 ? "in_progress" : "pending")
            }
            if !review { session.running = true }
        }
        if review {
            DesignStore.setReview(s, key: "brand", SectionReview(state: .good))
            DesignStore.setReview(s, key: "colors", SectionReview(state: .good))
            DesignStore.setReview(s, key: "type", SectionReview(state: .needsWork, note: "Headings feel heavy; try semibold with a little more letter-spacing."))
            DesignSystemPage.initialPanel = .review
        }
        let view = CodeRootView().environmentObject(app).environmentObject(app.settings).environmentObject(app.engine)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 1440, height: 860)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        RunLoop.main.run(until: Date().addingTimeInterval(3))
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("system-\(review ? "review" : "generating")\(dark ? "-dark" : "").png"))
        }
        app.designSession?.running = false
        app.delete(system: s)
        print("wrote system shot")
        exit(0)
    }

    private static func writeDemo(_ s: DesignSystem) {
        var tokens = DesignTokens.parse(css: BuiltInSystems.neutral.tokens)
        tokens.color["accent"] = .init(light: "#FF5A1F", dark: nil)
        tokens.color["bg"] = .init(light: "#FBF8F3", dark: nil)
        tokens.font["display"] = "\"Acme Grotesk\", -apple-system, system-ui, sans-serif"
        try? tokens.json().write(to: DesignTokens.file(s.folder))
        DesignTokens.sync(s.folder)
        let card = "background:var(--color-surface);border:1px solid var(--color-border);border-radius:var(--radius-md);padding:20px"
        let html = """
        <!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="tokens.css"><style>
        body{margin:0;padding:40px;background:var(--color-bg);color:var(--color-text);font-family:var(--font-body)}
        section{margin-bottom:40px} h2{font-family:var(--font-display);font-size:var(--text-xl);margin:0 0 16px}
        .row{display:flex;gap:16px;flex-wrap:wrap} .card{\(card)} .sw{width:120px;height:64px;border-radius:var(--radius-sm)}
        </style></head><body>
        <section data-section="brand"><h2>Brand assets</h2><div class="row"><div class="card"><b style="font-family:var(--font-display);font-size:32px">acme</b></div></div></section>
        <section data-section="colors"><h2>Colors</h2><div class="row"><div class="card"><div class="sw" style="background:var(--color-accent)"></div>accent</div><div class="card"><div class="sw" style="background:var(--color-text)"></div>text</div></div></section>
        <section data-section="type"><h2>Typography</h2><div class="card"><div style="font-family:var(--font-display);font-size:var(--text-3xl)">Display</div></div></section>
        </body></html>
        """
        try? html.write(to: s.preview, atomically: true, encoding: .utf8)
        try? "# Acme\n\nInvoicing for small design studios.\n\n## Caveats\n- Acme Grotesk wasn't provided: the system sans stands in.\n- The logo is a redrawn SVG wordmark.\n"
            .write(to: s.folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    }
}

enum DesignSystemFlow {
    /// Self-test checks: flags on new systems, a unique default, review state, fonts and repository links.
    static func selfTest(_ check: (Bool, String) -> Void) {
        MainActor.assumeIsolated {
            let previousDefault = DesignStore.defaultSystemID
            let a = DesignStore.createSystem(name: "Selftest A", source: nil, blurb: "A test.")
            let b = DesignStore.createSystem(name: "Selftest B", source: nil)
            defer { DesignStore.deleteSystem(a); DesignStore.deleteSystem(b); DesignStore.setDefault(previousDefault) }
            let meta = DesignStore.meta(a.folder)
            check(meta["published"] as? Bool == false && meta["default"] as? Bool == false && meta["blurb"] as? String == "A test.",
                  "design systems: a new system is an unpublished draft, not the default, with its blurb")
            DesignStore.setDefault(a.id)
            DesignStore.setDefault(b.id)
            let defaults = DesignStore.loadSystems().filter(\.isDefault).map(\.id)
            check(defaults == [b.id] && DesignStore.defaultSystemID == b.id, "design systems: only one system is the default")
            DesignStore.setPublished(b.id, true)
            check(DesignStore.loadSystems().first { $0.id == b.id }?.published == true
                  && DesignStore.loadSystems().first { $0.id == a.id }?.pickerLabel == "Selftest A · Draft", "design systems: publishing, and drafts marked in the picker")
            DesignStore.setReview(a, key: "colors", SectionReview(state: .needsWork, note: "Warmer"))
            DesignStore.setReview(a, key: "type", SectionReview(state: .good))
            let r = DesignStore.review(a)
            check(r["colors"] == SectionReview(state: .needsWork, note: "Warmer") && r["type"]?.state == .good && r["brand"] == nil,
                  "design systems: review state round-trips through system.json")
            let copy = DesignStore.duplicateSystem(a)
            check(copy.sessionID != a.sessionID && DesignStore.review(copy).isEmpty && DesignStore.meta(copy.folder)["published"] as? Bool == false,
                  "design systems: a duplicate is a fresh draft with its own chat")
            DesignStore.deleteSystem(copy)
            let f = DesignFonts.face(fileName: "AcmeGrotesk-SemiBoldItalic.woff2")
            check(f.family == "Acme Grotesk" && f.weight == "600" && f.italic && DesignFonts.face(fileName: "Inter[wght].ttf").weight == "100 900",
                  "design systems: font family, weight and style from file names")
            let fonts = CodePaths.dir(a.folder.appendingPathComponent("assets/fonts"))
            try? Data([0]).write(to: fonts.appendingPathComponent("AcmeGrotesk-Bold.woff2"))
            var tokens = DesignTokens()
            tokens.font = ["display": "\"Acme Grotesk\", sans-serif", "body": "\"Brand Serif\", Georgia, serif", "mono": "ui-monospace, monospace"]
            try? tokens.json().write(to: DesignTokens.file(a.folder))
            DesignFonts.refresh(a.folder)
            let css = (try? String(contentsOf: a.folder.appendingPathComponent("tokens.css"), encoding: .utf8)) ?? ""
            check(css.contains("font-family: \"Acme Grotesk\"") && css.contains("assets/fonts/AcmeGrotesk-Bold.woff2") && css.contains("font-weight: 700"),
                  "design systems: font files get @font-face rules in tokens.css")
            check(DesignFonts.missing(a.folder, installed: []) == ["Brand Serif"], "design systems: brand fonts without a file are reported missing")
            check(SystemSetup.gitURL("github.com/acme/web/tree/main/src") == "https://github.com/acme/web"
                  && SystemSetup.gitURL("git@github.com:acme/web.git") != nil && SystemSetup.gitURL("/Users/me/code") == nil
                  && SystemSetup.gitURL("file:///tmp/repo") == nil && SystemSetup.repoName("https://github.com/acme/web.git") == "web",
                  "design systems: repository links are normalized, local paths refused")
            let prompt = DesignPrompt.systemBuilder(name: "Acme", source: nil, notes: "", folder: "/x", assets: ["assets/logo.svg: image"], fonts: ["\"Acme Grotesk\" (700)"])
            check(DesignPrompt.systemStages.allSatisfy { prompt.contains($0.0) } && prompt.contains("data-section=\"brand\"") && prompt.contains("SKILL.md")
                  && prompt.contains("## Caveats") && prompt.contains("todo_write"), "design systems: the builder prompt names every stage, section and file")
        }
    }
}
