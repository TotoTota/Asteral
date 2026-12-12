import AppKit
import Foundation
import WebKit

extension Notification.Name {
    /// object: the URL string; userInfo["session"]: the session's UUID.
    static let asteralOpenPreview = Notification.Name("asteral.openPreview")
    /// object: the artifact id.
    static let asteralOpenArtifact = Notification.Name("asteral.openArtifact")
    /// object: an absolute file path to open in the editor.
    static let asteralOpenFile = Notification.Name("asteral.openFile")
}

/// A standalone page the agent made for the user to look at: a report, dashboard, chart, diagram or small tool.
/// Kept privately on this Mac (nothing is published), with every earlier version.
struct Artifact: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var summary: String
    var project: String
    var created = Date()
    var updated = Date()
    var version = 1
    /// Where it lives (not saved; set on load).
    var folderPath: String = ""

    enum CodingKeys: String, CodingKey { case id, title, summary, project, created, updated, version }

    var folder: URL { URL(fileURLWithPath: folderPath) }
    var page: URL { folder.appendingPathComponent("index.html") }
    func versionPage(_ v: Int) -> URL { v == version ? page : folder.appendingPathComponent("versions/v\(v).html") }
}

enum ArtifactStore {
    /// Asteral Code's own store. A locked workspace keeps its artifacts inside the project instead.
    static var shared: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("artifacts", isDirectory: true)) }
    static func local(_ project: URL) -> URL { project.appendingPathComponent(".asteral/artifacts", isDirectory: true) }

    static func load(project: URL?) -> [Artifact] {
        var roots = [shared]
        if let project { roots.append(local(project)) }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var out: [Artifact] = []
        for root in roots {
            for dir in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                      var a = try? dec.decode(Artifact.self, from: data) else { continue }
                a.folderPath = dir.path
                out.append(a)
            }
        }
        return out.sorted { $0.updated > $1.updated }
    }

    static func find(_ id: String, project: URL?) -> Artifact? { load(project: project).first { $0.id == id } }

    /// Creates an artifact, or a new version of `id` when it exists.
    static func save(id: String?, title: String, summary: String, html: String, project: URL, locked: Bool) throws -> Artifact {
        let fm = FileManager.default
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let id, var a = find(id, project: project) {
            let versions = CodePaths.dir(a.folder.appendingPathComponent("versions", isDirectory: true))
            try? fm.copyItem(at: a.page, to: versions.appendingPathComponent("v\(a.version).html"))
            a.version += 1
            a.updated = Date()
            if !title.isEmpty { a.title = title }
            if !summary.isEmpty { a.summary = summary }
            try html.write(to: a.page, atomically: true, encoding: .utf8)
            try enc.encode(a).write(to: a.folder.appendingPathComponent("meta.json"))
            return a
        }
        let slug = title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").prefix(6).joined(separator: "-")
        let newID = (slug.isEmpty ? "artifact" : slug) + "-" + String(UUID().uuidString.prefix(4)).lowercased()
        let root = locked ? CodePaths.dir(local(project)) : shared
        let folder = CodePaths.dir(root.appendingPathComponent(newID, isDirectory: true))
        var a = Artifact(id: newID, title: title.isEmpty ? "Untitled" : title, summary: summary, project: project.path)
        a.folderPath = folder.path
        try html.write(to: a.page, atomically: true, encoding: .utf8)
        try enc.encode(a).write(to: folder.appendingPathComponent("meta.json"))
        return a
    }

    static func delete(_ a: Artifact) { try? FileManager.default.removeItem(at: a.folder) }
}

/// The Artifacts library page's state: the list for the open project and the page being viewed.
@MainActor
final class ArtifactsModel: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var items: [Artifact] = []
    @Published var selected: String?
    @Published var shownVersion: Int?
    let webView: WKWebView
    private var project: URL?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = PreviewModel.desktopAgent
        webView.setValue(false, forKey: "drawsBackground")
        super.init()
    }

    var current: Artifact? { items.first { $0.id == selected } }

    func reload(project: URL?) {
        self.project = project
        items = ArtifactStore.load(project: project)
        if let s = selected, !items.contains(where: { $0.id == s }) { selected = nil }
    }

    func open(_ id: String) {
        reload(project: project)
        selected = id
        shownVersion = nil
        show()
    }

    func show(version: Int? = nil) {
        guard let a = current else { return }
        shownVersion = version
        let page = a.versionPage(version ?? a.version)
        webView.loadFileURL(page, allowingReadAccessTo: a.folder)
    }

    func close() { selected = nil; webView.loadHTMLString("", baseURL: nil) }

    func export(_ a: Artifact) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = a.title.safeFileName + ".html"
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.copyItem(at: a.versionPage(shownVersion ?? a.version), to: url)
    }

    func delete(_ a: Artifact) {
        ArtifactStore.delete(a)
        close()
        reload(project: project)
    }
}
