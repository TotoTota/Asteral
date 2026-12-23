import AppKit
import AsteralBrand
import SwiftUI

// A design is a board of frames: three directions side by side, a phone view next to the desktop one, or a whole set
// (app, site, post). Each frame is a page of its own (index.html, styles.css, script.js, assets/): the first is the
// design folder itself, the others live in frames/<id>/. A design without board.json is a board with one frame, so
// designs from before the board open unchanged.

// MARK: Model

struct BoardFrame: Codable, Identifiable, Equatable {
    static let main = "main"

    /// "main", or a short id (its folder name under frames/, unless `view` is set).
    var id: String
    var name: String
    var kind: DesignKind
    /// Scrolling pages: the width the page is shown at (nil: 1440).
    var width: Int?
    /// Shows another frame's page at this frame's width (a phone view of the same page); it has no files of its own.
    var view: String?
    /// Where it sits on the board, in points at 100 %.
    var x: Double = 0
    var y: Double = 0
    /// One of several quick directions, not finished yet.
    var option: Bool?
    var picked: Bool?

    /// The frame's page size, and its size on the board.
    var page: CGSize {
        let (w, h) = kind.frameSize
        guard kind.isScrollingPage, let width else { return CGSize(width: w, height: h) }
        return CGSize(width: width, height: width < 600 ? 844 : width < 1000 ? 1112 : 900)
    }
    var size: CGSize {
        let w: Double
        switch page.width {
        case ..<600: w = 190
        case ..<900: w = 300
        case ..<1200: w = 340
        default: w = 520
        }
        return CGSize(width: w, height: (w * page.height / page.width).rounded())
    }

    var device: String? {
        guard kind.isScrollingPage, let width else { return nil }
        return width < 600 ? "Phone" : width < 1000 ? "Tablet" : "Desktop"
    }

    /// The board's filter groups kinds the way people talk about them.
    var group: String {
        switch kind {
        case .prototype, .wireframe: return "App"
        case .landing: return "Web"
        case .social: return "Social"
        case .slides: return "Slides"
        case .onepager: return "Print"
        case .motion: return "Motion"
        }
    }
}

extension Notification.Name {
    /// A board got, lost or renamed a frame (object: the design's id as text).
    static let asteralBoardChanged = Notification.Name("asteralBoardChanged")
}

extension DesignProject {
    /// This design's page in one frame: the same design and chat, with that frame's folder, kind and width.
    func at(_ f: BoardFrame, on board: DesignBoard) -> DesignProject {
        let source = f.view.flatMap { id in board.frames.first { $0.id == id } } ?? f
        var d = self
        d.sub = source.id == BoardFrame.main ? nil : source.id
        d.kind = f.kind
        d.frameWidth = f.width
        if board.frames.count > 1 { d.title = "\(title) \(f.name)" }
        return d
    }

    /// Whether a file belongs to this page (the first frame's folder also holds the others).
    func owns(_ file: URL) -> Bool {
        let path = file.standardizedFileURL.path, dir = folder.standardizedFileURL.path
        guard path.hasPrefix(dir + "/") else { return false }
        return sub != nil || !path.hasPrefix(dir + "/frames/")
    }
}

struct DesignBoard: Codable, Equatable {
    var frames: [BoardFrame]

    static func url(_ d: DesignProject) -> URL { d.rootFolder.appendingPathComponent("board.json") }

    static func load(_ d: DesignProject) -> DesignBoard {
        if let data = try? Data(contentsOf: url(d)), var b = try? JSONDecoder().decode(DesignBoard.self, from: data), !b.frames.isEmpty {
            // Frames whose folder is gone (deleted in Finder) don't show, nor do views of them.
            let fm = FileManager.default
            func exists(_ id: String) -> Bool { id == BoardFrame.main || fm.fileExists(atPath: folder(id, d).appendingPathComponent("index.html").path) }
            b.frames.removeAll { !exists($0.view ?? $0.id) }
            if !b.frames.isEmpty { return b }
        }
        return DesignBoard(frames: [BoardFrame(id: BoardFrame.main, name: d.kind.title, kind: d.kind)])
    }

    func save(_ d: DesignProject) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: Self.url(d), options: .atomic)
        NotificationCenter.default.post(name: .asteralBoardChanged, object: d.id.uuidString)
    }

    static func folder(_ id: String, _ d: DesignProject) -> URL {
        id == BoardFrame.main ? d.rootFolder : d.rootFolder.appendingPathComponent("frames/\(id)", isDirectory: true)
    }

    /// The path Nova uses for a frame's files, from the design folder.
    static func path(_ f: BoardFrame) -> String {
        let id = f.view ?? f.id
        return id == BoardFrame.main ? "" : "frames/\(id)/"
    }

    /// The frame a file belongs to (never a view).
    func frame(of file: URL, in d: DesignProject) -> BoardFrame? {
        let root = d.rootFolder.standardizedFileURL.path + "/", path = file.standardizedFileURL.path
        guard path.hasPrefix(root) else { return nil }
        let parts = path.dropFirst(root.count).split(separator: "/")
        let id = parts.count > 2 && parts[0] == "frames" ? String(parts[1]) : BoardFrame.main
        return frames.first { $0.id == id && $0.view == nil }
    }

    /// A frame by id or name, as Nova writes it.
    func named(_ s: String) -> BoardFrame? {
        let q = s.trimmingCharacters(in: CharacterSet(charactersIn: " /\"“”")).lowercased()
        let id = q.hasPrefix("frames/") ? String(q.dropFirst(7).prefix { $0 != "/" }) : q
        return frames.first { $0.id == id } ?? frames.first { $0.name.lowercased() == q }
            ?? frames.first { $0.option == true && $0.name.lowercased().hasPrefix(q + " ") }
    }

    /// The frame to open first: the picked one, else the only one; nil shows the board.
    var start: String? { frames.first { $0.picked == true }?.id ?? (frames.count == 1 ? frames[0].id : nil) }
    /// Options are waiting for a choice.
    var choosing: Bool { frames.contains { $0.option == true } && !frames.contains { $0.picked == true } }

    // MARK: Changes

    /// A new, empty frame with its starter files, placed after the others.
    @MainActor
    @discardableResult
    mutating func add(_ d: DesignProject, name: String, kind: DesignKind, width: Int? = nil, system: DesignSystem?) -> BoardFrame {
        let f = BoardFrame(id: freeID(name, d), name: freeName(name), kind: kind, width: width)
        let dir = Self.folder(f.id, d)
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("assets"), withIntermediateDirectories: true)
        DesignStore.installRuntime(in: dir, system: system)
        DesignStore.writeStarter(in: dir, title: f.name, kind: kind)
        place(f)
        return frames.last!
    }

    /// The same page at another width: no files, no model.
    @discardableResult
    mutating func addView(of f: BoardFrame, width: Int) -> BoardFrame {
        let source = f.view ?? f.id
        if let old = frames.first(where: { ($0.view ?? $0.id) == source && $0.page.width == CGFloat(width) }) { return old }
        var v = BoardFrame(id: "\(source)-\(width)", name: "", kind: f.kind, width: width, view: source)
        v.name = freeName("\(f.name) · \(v.device ?? "")")
        // Beside the page it shows.
        v.x = f.x + f.size.width + Self.gap
        v.y = f.y
        for i in frames.indices where frames[i].y < v.y + v.size.height && frames[i].y + frames[i].size.height > v.y && frames[i].x >= v.x {
            frames[i].x += v.size.width + Self.gap
        }
        frames.append(v)
        return v
    }

    /// A copy of a frame with its files.
    mutating func duplicate(_ f: BoardFrame, _ d: DesignProject) -> BoardFrame? {
        var c = f
        c.id = freeID(f.name, d); c.name = freeName("\(f.name) copy"); c.view = nil; c.picked = nil; c.option = nil
        let from = Self.folder(f.view ?? f.id, d), to = Self.folder(c.id, d), fm = FileManager.default
        guard (try? fm.createDirectory(at: to, withIntermediateDirectories: true)) != nil else { return nil }
        for name in (try? fm.contentsOfDirectory(atPath: from.path)) ?? [] where !["frames", "board.json", "design.json", ".asteral"].contains(name) {
            try? fm.copyItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
        }
        place(c)
        return frames.last
    }

    /// Takes a frame off the board; its own files go too. The first frame is the design itself, so it stays.
    mutating func remove(_ f: BoardFrame, _ d: DesignProject) {
        guard f.id != BoardFrame.main else { return }
        frames.removeAll { $0.id == f.id || $0.view == f.id }
        guard f.view == nil else { return }
        let dir = Self.folder(f.id, d)
        guard dir.deletingLastPathComponent().lastPathComponent == "frames", !f.id.isEmpty else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    static let gap = 56.0
    static let rowWidth = 1760.0

    private mutating func place(_ f: BoardFrame) {
        // Beside the last row, or in a new one once that's about 1700 points long.
        var f = f
        let top = frames.map(\.y).max() ?? 0, row = frames.filter { $0.y == top }
        let x = (row.map { $0.x + $0.size.width }.max() ?? -Self.gap) + Self.gap
        if x + f.size.width <= Self.rowWidth { f.x = x; f.y = top } else {
            f.x = 0
            f.y = (frames.map { $0.y + $0.size.height }.max() ?? 0) + Self.gap + 30
        }
        frames.append(f)
    }

    /// Rows of at most about 1700 points, in the board's order.
    mutating func arrange() {
        var x = 0.0, y = 0.0, row = 0.0
        for i in frames.indices {
            let s = frames[i].size
            if x > 0, x + s.width > Self.rowWidth { x = 0; y += row + Self.gap + 30; row = 0 }
            frames[i].x = x; frames[i].y = y
            x += s.width + Self.gap
            row = max(row, s.height)
        }
    }

    private func freeName(_ name: String) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Frame" : String(name.prefix(60))
        var out = base, n = 2
        while frames.contains(where: { $0.name.lowercased() == out.lowercased() }) { out = "\(base) \(n)"; n += 1 }
        return out
    }

    private func freeID(_ name: String, _ d: DesignProject) -> String {
        let slug = String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }).split(separator: "-").joined(separator: "-")
        let base = slug.isEmpty || slug == BoardFrame.main ? "frame" : String(slug.prefix(24))
        var out = base, n = 2
        while frames.contains(where: { $0.id == out }) || FileManager.default.fileExists(atPath: Self.folder(out, d).path) { out = "\(base)-\(n)"; n += 1 }
        return out
    }

    // MARK: Options

    static let letters = ["A", "B", "C", "D", "E"]

    /// Frames for `count` quick directions: the design's own page is the first when it's still empty.
    @MainActor
    mutating func addOptions(_ count: Int, _ d: DesignProject, kind: DesignKind, system: DesignSystem?) -> [BoardFrame] {
        var out: [BoardFrame] = []
        // An earlier round stays on the board, as plain frames.
        for i in frames.indices { frames[i].option = nil; frames[i].picked = nil }
        for i in 0..<min(max(2, count), Self.letters.count) {
            if i == 0, frames.count == 1, frames[0].id == BoardFrame.main, Self.isEmpty(d.rootFolder) {
                frames[0].name = Self.letters[0]; frames[0].option = true
                out.append(frames[0])
            } else {
                let f = add(d, name: Self.letters[i], kind: kind, system: system)
                frames[frames.count - 1].option = true
                out.append(frames.first { $0.id == f.id } ?? f)
            }
        }
        return out
    }

    /// Still the starter page.
    static func isEmpty(_ folder: URL) -> Bool {
        guard let html = try? String(contentsOf: folder.appendingPathComponent("index.html"), encoding: .utf8) else { return true }
        return html.contains("asteral-empty")
    }

    /// Options take their names from their pages' titles once they're drawn: "A" becomes "A · Night harbour".
    mutating func nameOptions(_ d: DesignProject) -> Bool {
        var changed = false
        for i in frames.indices where frames[i].option == true && frames[i].name.count == 1 {
            let dir = Self.folder(frames[i].id, d)
            guard !Self.isEmpty(dir), let html = try? String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8),
                  let a = html.range(of: "<title>", options: .caseInsensitive), let b = html.range(of: "</title>", options: .caseInsensitive, range: a.upperBound..<html.endIndex)
            else { continue }
            let t = html[a.upperBound..<b.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
            guard !t.isEmpty else { continue }
            frames[i].name += " · " + t.prefix(40)
            changed = true
        }
        return changed
    }

    // MARK: What Nova is told

    /// The prompt's part about the board (only when there's more than one frame, or to say that frames exist).
    func prompt(_ d: DesignProject) -> String {
        var s = """
        # The board
        This design is a board of frames. Each frame is a page of its own with its own index.html, styles.css, script.js and \
        assets/. The first is the design folder itself; others are in frames/<id>/. A frame's page only uses files in its own \
        folder. Use add_frame when the user wants something next to what's there: another screen size of a different layout, \
        an alternative, or another piece of a set (app, site, social post). Slides, pages and posts of one piece stay in one frame.
        """
        if frames.count > 1 {
            s += "\nFrames now:\n" + frames.map { f in
                var line = "- \(f.name): "
                if let v = f.view { return line + "\(frames.first { $0.id == v }?.name ?? v) shown at \(Int(f.page.width)) wide (the same files)" }
                line += Self.path(f) + "index.html (\(f.kind.title.lowercased())"
                if let w = f.width { line += ", \(w) wide" }
                line += ")"
                if f.picked == true { line += ", picked by the user" } else if f.option == true { line += ", a quick option" }
                return line
            }.joined(separator: "\n")
        }
        return s
    }

    /// Goes with the brief when the user asked for options.
    static func optionsNote(_ frames: [BoardFrame], kind: DesignKind) -> String {
        """
        (Draw \(frames.count) quick, clearly different directions for this brief, one per frame, so I can pick one: \
        \(frames.map { "\($0.name) in \(path($0))index.html" }.joined(separator: ", ")). They are \(kind.title.lowercased()) frames. \
        Draw them one after another and finish each before starting the next. Make them differ in idea, layout and type, not only \
        in colour. Keep each one small: \(kind.isScrollingPage ? "the first screen and one section below it" : kind.frameSelector == ".slide" ? "two slides" : "one \(kind == .motion ? "scene" : "page")"), \
        about 60 lines of HTML and 80 lines of CSS in that frame's styles.css, no script, no tweaks. Give each page's <title> \
        a name for its direction in 2 to 4 words. Don't inspect or refine them. End with one line per direction.)
        """
    }

    static func pickNote(_ f: BoardFrame) -> String {
        """
        (Finish only this frame (\(path(f))index.html): the full content, every section it needs, details and states, \
        \(f.kind.isScrollingPage ? "good at 1440 and 390 wide, " : "")and tweaks. Keep the direction the user liked. Leave the other frames as they are.)
        """
    }
}

// MARK: Quiet checks

/// The layout check that runs by itself after Nova changes a frame. What it finds shows as a small badge on the frame.
struct FrameCheck: Codable, Equatable {
    var issues: [String]
    var date = Date()

    static func url(_ folder: URL) -> URL { folder.appendingPathComponent(".asteral/check.json") }

    static func load(_ folder: URL) -> FrameCheck? {
        (try? Data(contentsOf: url(folder))).flatMap { try? JSONDecoder().decode(FrameCheck.self, from: $0) }
    }

    func save(_ folder: URL) {
        let u = Self.url(folder)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: u, options: .atomic)
    }

    /// The problems in an inspection report, one per line.
    static func issues(in report: String) -> [String] {
        guard !report.contains("No layout issues found") else { return [] }
        var out: [String] = [], title = ""
        for line in report.components(separatedBy: "\n") {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("Frames:") { continue }
            if l.hasSuffix(":") { title = String(l.dropLast()); continue }
            out.append(l.hasPrefix("- ") ? (title.isEmpty ? "" : title + ": ") + l.dropFirst(2) : l)
        }
        return out
    }
}

/// Runs the quiet checks one frame at a time, away from the screen.
@MainActor
final class FrameChecker {
    static let shared = FrameChecker()
    private var renderer: DesignRenderer?
    private var queue: [DesignProject] = []
    private var running = false

    func check(_ pages: [DesignProject]) {
        queue += pages.filter { p in p.kind != .motion && !DesignBoard.isEmpty(p.folder) && !queue.contains { $0.folder == p.folder } }
        guard !running, !queue.isEmpty else { return }
        running = true
        Task {
            while !queue.isEmpty {
                let d = queue.removeFirst()
                let r = renderer ?? DesignRenderer()
                renderer = r
                let report = await r.inspect(d)
                FrameCheck(issues: FrameCheck.issues(in: report)).save(d.folder)
                NotificationCenter.default.post(name: .asteralBoardChanged, object: d.id.uuidString)
            }
            running = false
            renderer = nil
        }
    }
}

// MARK: Actions

extension CodeApp {
    /// Opens a frame (nil: the board).
    func show(frame id: String?) {
        openFrame = id
        designSession?.design?.open = id
    }

    /// "Show me 3 directions": adds the frames and asks Nova to draw them, one after another.
    func drawOptions(_ d: DesignProject, brief: String, count: Int = 3) {
        guard let s = designSession, !s.running else { return }
        DesignHistory.snapshot(d, prompt: brief)
        s.attachContext(prepareOptions(d, count: count))
        s.send(brief)
    }

    /// The frames for the options and the note that goes with the brief.
    func prepareOptions(_ d: DesignProject, count: Int) -> String {
        var board = DesignBoard.load(d)
        let frames = board.addOptions(count, d, kind: d.kind, system: systems.first { $0.id == d.systemID })
        board.save(d)
        markFrames(d, frames)
        show(frame: nil)
        return DesignBoard.optionsNote(frames, kind: d.kind)
    }

    /// Nova may replace a new frame's starter files without reading them first.
    func markFrames(_ d: DesignProject, _ frames: [BoardFrame]) {
        liveSession(id: d.sessionID)?.markRead(frames.flatMap { f in
            ["index.html", "styles.css", "script.js", "design-system.css"].map { DesignBoard.folder(f.id, d).appendingPathComponent($0) }
        })
    }

    /// The user picked an option: only that one gets finished.
    func pick(_ f: BoardFrame, of d: DesignProject) {
        guard let s = designSession, !s.running else { return }
        var board = DesignBoard.load(d)
        for i in board.frames.indices {
            board.frames[i].picked = board.frames[i].id == f.id ? true : nil
            if board.frames[i].id == f.id { board.frames[i].option = nil }
        }
        board.save(d)
        s.attachContext(DesignBoard.pickNote(f))
        s.send("I pick \(f.name). Finish it.")
        show(frame: f.id)
    }
}
