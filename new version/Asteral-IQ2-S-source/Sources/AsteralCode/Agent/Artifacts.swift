import AppKit
import Combine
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
    /// The session that made it: requests from the viewer ("Edit with Nova") go back there.
    var session: String?
    /// Versions the user saved in the viewer (edits, restores); the others are Nova's.
    var byUser: [Int]?
    /// Where it lives (not saved; set on load).
    var folderPath: String = ""

    enum CodingKeys: String, CodingKey { case id, title, summary, project, created, updated, version, session, byUser }

    var folder: URL { URL(fileURLWithPath: folderPath) }
    var page: URL { folder.appendingPathComponent("index.html") }
    func versionPage(_ v: Int) -> URL { v == version ? page : folder.appendingPathComponent("versions/v\(v).html") }

    func madeByUser(_ v: Int) -> Bool { byUser?.contains(v) == true }

    /// When a version was last saved (an earlier version's page keeps its own date).
    func versionDate(_ v: Int) -> Date {
        if v == version { return updated }
        return (try? FileManager.default.attributesOfItem(atPath: versionPage(v).path)[.modificationDate] as? Date) ?? created
    }
}

/// What the user pointed at in a viewer (cells, a slide, some text, board items, a page element), for a request to Nova.
struct ArtifactSelection: Equatable {
    /// Short, for the chip in the "Edit with Nova" field: "B2:C4", "Slide 3", "3 items".
    var label: String
    /// For the request: what it is and what it holds.
    var detail: String
    /// The cells, when that's what it is.
    var cells: CellArea?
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

    /// Changes the saved details of an artifact (not its content).
    @discardableResult
    static func update(_ a: Artifact, _ change: (inout Artifact) -> Void) -> Artifact {
        var copy = a
        change(&copy)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(copy).write(to: a.folder.appendingPathComponent("meta.json"))
        return copy
    }

    /// Remembers the session that made `id` (the first one only).
    static func link(_ id: String, session: UUID, project: URL?) {
        guard let a = find(id, project: project), a.session == nil else { return }
        update(a) { $0.session = session.uuidString }
    }

    static func markByUser(_ a: Artifact) -> Artifact {
        update(a) { $0.byUser = Array(Set(($0.byUser ?? []) + [$0.version])).sorted() }
    }

    /// Saves an earlier version again as the newest one (nothing is lost: the current one stays in the history).
    static func restore(_ a: Artifact, version v: Int) throws -> Artifact {
        let project = URL(fileURLWithPath: a.project)
        let saved: Artifact
        if let kind = ArtifactKind.of(a) {
            guard let src = ArtifactKinds.source(a, kind: kind, version: v) else { throw ArtifactKinds.err("Version \(v) has no source.") }
            saved = try ArtifactKinds.save(kind, id: a.id, title: "", summary: "", content: src, project: project, locked: false).artifact
        } else {
            let html = try String(contentsOf: a.versionPage(v), encoding: .utf8)
            saved = try save(id: a.id, title: "", summary: "", html: html, project: project, locked: false)
        }
        return markByUser(saved)
    }
}

/// The Artifacts library page's state: the list for the open project and the page being viewed.
@MainActor
final class ArtifactsModel: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler {
    @Published var items: [Artifact] = []
    @Published var selected: String?
    @Published var shownVersion: Int?
    /// Bumped when the content on screen changed outside the viewer (Nova saved a version, another version was
    /// picked), so the viewer loads it again. The viewer's own edits don't bump it.
    @Published var revision = 0
    /// What the user pointed at, for the next request to Nova.
    @Published var selection: ArtifactSelection?
    /// Bumped to put the cursor in the "Edit with Nova" field.
    @Published var askFocus = 0
    /// A request Nova is working on.
    @Published var asking: Ask?
    /// A short message under the header (Nova is busy, nothing to send to).
    @Published var notice: String?
    @Published var historyShown = false
    /// The page is waiting for a click on one of its elements.
    @Published var picking = false
    let webView: WKWebView
    private var project: URL?
    private var askWatch: AnyCancellable?

    struct Ask {
        let artifactID: String
        let session: AgentSession
        let request: String
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: config)
        webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = PreviewModel.desktopAgent
        webView.setValue(false, forKey: "drawsBackground")
        super.init()
        config.userContentController.add(self, name: "asteralPick")
        // The session that made an artifact is remembered when its turn ends, so later requests go back to it.
        NotificationCenter.default.addObserver(forName: .asteralOpenArtifact, object: nil, queue: .main) { note in
            guard let id = note.object as? String, let sid = note.userInfo?["session"] as? UUID else { return }
            MainActor.assumeIsolated { ArtifactStore.link(id, session: sid, project: Self.sessionProject(sid) ?? self.project) }
        }
    }

    /// A saved session's project folder.
    nonisolated static func sessionProject(_ id: UUID) -> URL? {
        guard let data = try? Data(contentsOf: CodePaths.sessions.appendingPathComponent("\(id.uuidString).json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let p = obj["project"] as? String else { return nil }
        return URL(fileURLWithPath: p)
    }

    var current: Artifact? { items.first { $0.id == selected } }

    func reload(project: URL?) {
        self.project = project
        items = ArtifactStore.load(project: project)
        if let s = selected, !items.contains(where: { $0.id == s }) { selected = nil }
    }

    func open(_ id: String) {
        reload(project: project)
        if selected != id { selection = nil; historyShown = false }
        selected = id
        shownVersion = nil
        show()
    }

    func show(version: Int? = nil) {
        guard let a = current else { return }
        shownVersion = version
        revision += 1
        picking = false
        let page = a.versionPage(version ?? a.version)
        webView.loadFileURL(page, allowingReadAccessTo: a.folder)
    }

    func close() { selected = nil; selection = nil; picking = false; webView.loadHTMLString("", baseURL: nil) }

    /// After an edit in the viewer saved a new version: the list catches up without reloading the viewer.
    func refreshQuietly() { items = ArtifactStore.load(project: project) }

    func restore(_ a: Artifact, version: Int) {
        do {
            _ = try ArtifactStore.restore(a, version: version)
            open(a.id)
        } catch { notice = "Couldn't restore version \(version): \(error.localizedDescription)" }
    }

    /// Points the next request at a selection and puts the cursor in the field.
    func ask(about s: ArtifactSelection) {
        selection = s
        askFocus += 1
    }

    /// Watches Nova's turn on a request: when it ends, the artifact is loaded again with what Nova saved.
    func started(_ ask: Ask) {
        asking = ask
        notice = nil
        var sawRunning = ask.session.running
        askWatch = ask.session.$running.sink { [weak self] running in
            if running { sawRunning = true; return }
            guard sawRunning else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.asking?.artifactID == ask.artifactID else { return }
                    self.asking = nil
                    self.askWatch = nil
                    if self.selected == ask.artifactID { self.open(ask.artifactID) } else { self.reload(project: self.project) }
                }
            }
        }
        if !ask.session.running { asking = nil; askWatch = nil; notice = "Nova didn't start on it. Open the session to see why." }
    }

    // MARK: Picking an element of a page

    func pickElement(_ on: Bool) {
        picking = on
        webView.evaluateJavaScript(on ? Self.pickScript : "window.__asteralPickOff && window.__asteralPickOff()", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let tag = (body["tag"] as? String ?? "element").lowercased()
        let text = (body["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let path = body["path"] as? String ?? ""
        picking = false
        guard body["cancel"] as? Bool != true else { return }
        let short = text.count > 24 ? String(text.prefix(24)) + "…" : text
        ask(about: ArtifactSelection(label: "<\(tag)>" + (short.isEmpty ? "" : " " + short),
                                     detail: "the <\(tag)> element at `\(path)`" + (text.isEmpty ? "" : " with the text “\(String(text.prefix(400)))”")))
    }

    /// Outlines the element under the pointer; a click sends it back (Esc cancels).
    static let pickScript = """
    (function(){
      if (window.__asteralPickOff) window.__asteralPickOff();
      var box = document.createElement('div');
      box.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;border:2px solid #8B6FD6;background:rgba(139,111,214,.12);border-radius:4px;transition:all .06s';
      document.body.appendChild(box);
      var cur = null;
      function path(el){ var p=[]; while(el && el.nodeType===1 && el!==document.body && p.length<5){ var s=el.tagName.toLowerCase(); if(el.id){ s+='#'+el.id; p.unshift(s); break; } var i=1, n=el; while((n=n.previousElementSibling)) if(n.tagName===el.tagName) i++; if(i>1) s+=':nth-of-type('+i+')'; p.unshift(s); el=el.parentElement; } return p.join(' > '); }
      function over(e){ cur=e.target; var r=cur.getBoundingClientRect(); box.style.left=r.left+'px'; box.style.top=r.top+'px'; box.style.width=r.width+'px'; box.style.height=r.height+'px'; }
      function click(e){ e.preventDefault(); e.stopPropagation(); var el=e.target; off(); window.webkit.messageHandlers.asteralPick.postMessage({tag:el.tagName, text:(el.innerText||el.alt||'').slice(0,600), path:path(el)}); }
      function key(e){ if(e.key==='Escape'){ off(); window.webkit.messageHandlers.asteralPick.postMessage({cancel:true}); } }
      function off(){ document.removeEventListener('mouseover',over,true); document.removeEventListener('click',click,true); document.removeEventListener('keydown',key,true); box.remove(); window.__asteralPickOff=null; }
      document.addEventListener('mouseover',over,true); document.addEventListener('click',click,true); document.addEventListener('keydown',key,true);
      window.__asteralPickOff=off;
    })();
    """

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
