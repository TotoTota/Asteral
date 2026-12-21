import Foundation

/// Figma through its REST API with the user's personal access token (Settings → Figma). Figma's MCP servers don't
/// work here: the remote one only accepts the clients in Figma's MCP catalog (others get HTTP 403), and the desktop
/// one needs a paid Dev or Full seat. The REST API works on every plan, Starter included.
/// The token lives in data/code/figma-token (owner-only), never in ~/Library or the keychain, and goes only to
/// api.figma.com.
enum Figma {
    static var tokenFile: URL { CodePaths.data.appendingPathComponent("figma-token") }

    /// Set by the MCP server when FIGMA_TOKEN is given.
    nonisolated(unsafe) static var overrideToken: String?

    static var token: String? {
        if let overrideToken { return overrideToken }
        let t = (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }

    static var connected: Bool { token != nil }

    static func setToken(_ value: String?) {
        let t = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty { try? FileManager.default.removeItem(at: tokenFile); return }
        FileManager.default.createFile(atPath: tokenFile.path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600])
    }

    enum Failure: LocalizedError {
        case noToken, badReference(String), http(Int, String)
        var errorDescription: String? {
            switch self {
            case .noToken: return "Figma isn't connected. Ask the user to add a personal access token in Settings → Figma."
            case .badReference(let s): return "\"\(s)\" isn't a Figma file link or key. Pass a figma.com/design/… or /file/… link, or the file key."
            case .http(let code, let m):
                switch code {
                case 403: return "Figma refused the token (403): it may be expired, or lack the file_content:read scope, or the file isn't shared with this account. \(m)"
                case 404: return "Figma found no such file or node (404). Check the link and that the account can open it."
                case 429: return "Figma's rate limit was hit (429). Wait a minute and try once more."
                default: return "Figma answered \(code): \(m)"
                }
            }
        }
    }

    /// The file key and node id from a link (figma.com/design/KEY/Name?node-id=12-34), or a bare key.
    static func parse(_ ref: String) throws -> (key: String, node: String?) {
        let s = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: s), let host = url.host, host.hasSuffix("figma.com") {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard let i = parts.firstIndex(where: { ["design", "file", "proto", "board", "slides"].contains($0) }), i + 1 < parts.count else {
                throw Failure.badReference(s)
            }
            // A branch link (/design/KEY/branch/BRANCHKEY/…) addresses the branch.
            var key = parts[i + 1]
            if i + 3 < parts.count, parts[i + 2] == "branch" { key = parts[i + 3] }
            let node = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "node-id" }?.value
            return (key, node.map { $0.replacingOccurrences(of: "-", with: ":") })
        }
        guard s.range(of: #"^[A-Za-z0-9]{10,64}$"#, options: .regularExpression) != nil else { throw Failure.badReference(s) }
        return (s, nil)
    }

    static func get(_ path: String, query: [URLQueryItem] = []) async throws -> [String: Any] {
        guard let token else { throw Failure.noToken }
        var c = URLComponents(string: "https://api.figma.com" + path)!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!, timeoutInterval: 60)
        r.setValue(token, forHTTPHeaderField: "X-Figma-Token")
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200, let json else {
            throw Failure.http(code, (json?["err"] as? String) ?? (json?["message"] as? String) ?? String(decoding: data.prefix(200), as: UTF8.self))
        }
        return json
    }

    // MARK: Tools

    /// The file's pages and top-level frames (with node ids), its components and styles.
    static func file(_ ref: String) async throws -> String {
        let (key, _) = try parse(ref)
        let j = try await get("/v1/files/\(key)", query: [URLQueryItem(name: "depth", value: "2")])
        var lines = ["# \(j["name"] as? String ?? "Untitled") (file \(key))"]
        if let modified = j["lastModified"] as? String { lines.append("Last modified \(modified)") }
        let pages = ((j["document"] as? [String: Any])?["children"] as? [[String: Any]]) ?? []
        for page in pages {
            lines.append("\n## Page \"\(page["name"] as? String ?? "")\" [id \(page["id"] as? String ?? "")]")
            for child in (page["children"] as? [[String: Any]] ?? []).prefix(80) {
                lines.append("- " + summary(child))
            }
        }
        if let comps = j["components"] as? [String: [String: Any]], !comps.isEmpty {
            lines.append("\n## Components (\(comps.count))")
            for (id, c) in comps.sorted(by: { ($0.value["name"] as? String ?? "") < ($1.value["name"] as? String ?? "") }).prefix(60) {
                lines.append("- \(c["name"] as? String ?? "") [id \(id)]" + ((c["description"] as? String).flatMap { $0.isEmpty ? nil : " — \($0.prefix(120))" } ?? ""))
            }
        }
        if let styles = j["styles"] as? [String: [String: Any]], !styles.isEmpty {
            lines.append("\n## Styles (\(styles.count))")
            for (id, st) in styles.prefix(80) { lines.append("- \(st["styleType"] as? String ?? "") \"\(st["name"] as? String ?? "")\" [id \(id)]") }
        }
        lines.append("\nRead a frame's layout with figma_node (its id), and see it with figma_image.")
        return lines.joined(separator: "\n").trimmedMiddle(24_000)
    }

    /// A node's subtree as compact lines: type, name, size, auto layout, fills, strokes, radius, text and its style.
    static func node(_ ref: String, id: String?, depth: Int) async throws -> String {
        let (key, linked) = try parse(ref)
        guard let id = id ?? linked else { return "Pass node_id (from figma_file), or a link that has ?node-id=." }
        let j = try await get("/v1/files/\(key)/nodes", query: [URLQueryItem(name: "ids", value: id),
                                                              URLQueryItem(name: "depth", value: "\(min(max(depth, 1), 12))")])
        guard let entry = (j["nodes"] as? [String: Any])?[id] as? [String: Any], let doc = entry["document"] as? [String: Any] else {
            throw Failure.http(404, "no node \(id)")
        }
        var lines: [String] = []
        func walk(_ n: [String: Any], _ level: Int) {
            guard lines.count < 700 else { return }
            if n["visible"] as? Bool == false { return }
            lines.append(String(repeating: "  ", count: level) + "- " + summary(n))
            for c in n["children"] as? [[String: Any]] ?? [] { walk(c, level + 1) }
        }
        walk(doc, 0)
        if lines.count >= 700 { lines.append("… (more children; call figma_node on a child id)") }
        return lines.joined(separator: "\n").trimmedMiddle(30_000)
    }

    /// Renders a node to PNG (Figma's image API) and returns the image data.
    static func image(_ ref: String, id: String?, scale: Double) async throws -> Data {
        let (key, linked) = try parse(ref)
        guard let id = id ?? linked else { throw Failure.badReference("missing node_id") }
        let j = try await get("/v1/images/\(key)", query: [URLQueryItem(name: "ids", value: id), URLQueryItem(name: "format", value: "png"),
                                                         URLQueryItem(name: "scale", value: String(format: "%.2g", min(max(scale, 0.5), 3)))])
        guard let link = (j["images"] as? [String: Any])?[id] as? String, let url = URL(string: link),
              url.host?.hasSuffix("amazonaws.com") == true || url.host?.hasSuffix("figma.com") == true else {
            throw Failure.http(404, "Figma rendered no image for \(id)")
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        return data
    }

    static func summary(_ n: [String: Any]) -> String {
        var s = "\(n["type"] as? String ?? "?") \"\(n["name"] as? String ?? "")\""
        if let b = n["absoluteBoundingBox"] as? [String: Any], let w = b["width"] as? Double, let h = b["height"] as? Double {
            s += " \(Int(w.rounded()))×\(Int(h.rounded()))"
        }
        if let mode = n["layoutMode"] as? String, mode != "NONE" {
            s += " auto-layout \(mode.lowercased())"
            if let g = n["itemSpacing"] as? Double, g > 0 { s += " gap \(fmt(g))" }
            let pads = ["paddingTop", "paddingRight", "paddingBottom", "paddingLeft"].map { n[$0] as? Double ?? 0 }
            if pads.contains(where: { $0 > 0 }) { s += " pad " + pads.map(fmt).joined(separator: "/") }
            if let a = n["primaryAxisAlignItems"] as? String { s += " main \(a.lowercased())" }
            if let a = n["counterAxisAlignItems"] as? String { s += " cross \(a.lowercased())" }
        }
        if let fills = n["fills"] as? [[String: Any]] {
            let list = fills.filter { $0["visible"] as? Bool != false }.compactMap(paint)
            if !list.isEmpty { s += " fill " + list.joined(separator: ", ") }
        }
        if let strokes = n["strokes"] as? [[String: Any]], let first = strokes.compactMap(paint).first {
            s += " stroke \(first) \(fmt(n["strokeWeight"] as? Double ?? 1))"
        }
        if let r = n["cornerRadius"] as? Double, r > 0 { s += " radius \(fmt(r))" }
        if let o = n["opacity"] as? Double, o < 1 { s += " opacity \(fmt(o))" }
        if let effects = n["effects"] as? [[String: Any]], !effects.isEmpty {
            s += " effects " + effects.compactMap { $0["type"] as? String }.map { $0.lowercased() }.joined(separator: ",")
        }
        if n["type"] as? String == "TEXT" {
            if let t = n["characters"] as? String { s += " text \"\(t.prefix(300))\"" }
            if let st = n["style"] as? [String: Any] {
                let family = st["fontFamily"] as? String ?? ""
                let weight = (st["fontWeight"] as? Double).map { fmt($0) } ?? ""
                let size = (st["fontSize"] as? Double).map(fmt) ?? ""
                let line = (st["lineHeightPx"] as? Double).map { "/" + fmt($0) } ?? ""
                s += " font \(family) \(weight) \(size)\(line)"
                if let ls = st["letterSpacing"] as? Double, ls != 0 { s += " tracking \(fmt(ls))" }
                if let a = st["textAlignHorizontal"] as? String, a != "LEFT" { s += " align \(a.lowercased())" }
            }
        }
        if let comp = n["componentId"] as? String { s += " instance of \(comp)" }
        s += " [id \(n["id"] as? String ?? "")]"
        return s
    }

    private static func paint(_ p: [String: Any]) -> String? {
        switch p["type"] as? String {
        case "SOLID":
            guard let c = p["color"] as? [String: Any] else { return nil }
            let hex = ["r", "g", "b"].map { String(format: "%02X", Int(((c[$0] as? Double ?? 0) * 255).rounded())) }.joined()
            let a = (p["opacity"] as? Double ?? 1) * (c["a"] as? Double ?? 1)
            return "#" + hex + (a < 1 ? " \(Int((a * 100).rounded()))%" : "")
        case "IMAGE": return "image"
        case let t?: return t.lowercased().replacingOccurrences(of: "_", with: "-")
        default: return nil
        }
    }

    private static func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
}
