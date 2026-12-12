import Foundation

/// Motion pieces the user liked, saved as references for later ones. Everything in it is the local model's own work
/// (nothing is seeded), so it only ever reflects what the model already knows, shaped by the user's taste.
/// Kept in data/code/motion-library/<id>/: index.html, styles.css, script.js, beats.json and meta.json.
enum MotionLibrary {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let saved: Date
        let folder: URL
    }

    static var root: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("motion-library", isDirectory: true)) }

    static func entries(in root: URL = root) -> [Entry] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> Entry? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let title = meta["title"] as? String else { return nil }
            let saved = (meta["saved"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
            return Entry(id: dir.lastPathComponent, title: title, saved: saved, folder: dir)
        }
        .sorted { $0.saved > $1.saved }
    }

    /// Copies the design's motion files into the library. Returns the entry's folder.
    @discardableResult
    static func save(_ design: DesignProject, title: String? = nil, in root: URL = root) -> URL? {
        let fm = FileManager.default
        let id = design.id.uuidString.prefix(8).lowercased() + "-" + String(Int(Date().timeIntervalSince1970))
        let dest = root.appendingPathComponent(id, isDirectory: true)
        guard (try? fm.createDirectory(at: dest, withIntermediateDirectories: true)) != nil else { return nil }
        var copied = 0
        for name in ["index.html", "styles.css", "script.js", "beats.json"] {
            let src = design.folder.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            if (try? fm.copyItem(at: src, to: dest.appendingPathComponent(name))) != nil { copied += 1 }
        }
        guard copied > 0 else { try? fm.removeItem(at: dest); return nil }
        let meta: [String: Any] = ["title": title ?? design.title, "design": design.id.uuidString, "saved": Date().timeIntervalSince1970]
        try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]).write(to: dest.appendingPathComponent("meta.json"))
        return dest
    }

    static func delete(_ entry: Entry) { try? FileManager.default.removeItem(at: entry.folder) }

    /// The saved piece closest to this design (by shared title words, then the newest), as a prompt section.
    /// The design's own saves are skipped so a piece never copies itself.
    static func reference(for design: DesignProject, in root: URL = root) -> String? {
        let all = entries(in: root).filter { entry in
            guard let data = try? Data(contentsOf: entry.folder.appendingPathComponent("meta.json")),
                  let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
            return meta["design"] as? String != design.id.uuidString
        }
        guard !all.isEmpty else { return nil }
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        }
        let want = words(design.title)
        let best = all.max { a, b in
            let x = words(a.title).intersection(want).count, y = words(b.title).intersection(want).count
            return x != y ? x < y : a.saved < b.saved
        }!
        func read(_ name: String, _ limit: Int) -> String {
            ((try? String(contentsOf: best.folder.appendingPathComponent(name), encoding: .utf8)) ?? "").trimmedMiddle(limit)
        }
        let beats = read("beats.json", 2500), script = read("script.js", 7000), html = read("index.html", 3000), css = read("styles.css", 2500)
        guard !script.isEmpty else { return nil }
        return """
        # A piece the user liked: "\(best.title)"
        The user saved this earlier piece of yours as a reference for quality and motion language. Learn from its \
        timing, easing and structure; don't copy its content, layout or look unless asked.

        ## beats.json
        ```json
        \(beats)
        ```

        ## index.html
        ```html
        \(html)
        ```

        ## styles.css
        ```css
        \(css)
        ```

        ## script.js
        ```js
        \(script)
        ```
        """
    }
}
