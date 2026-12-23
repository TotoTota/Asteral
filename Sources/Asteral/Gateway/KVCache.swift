import CryptoKit
import Foundation

/// The KV cache on disk, in data/kvcache, so a long session resumes quickly after an engine restart, an app
/// relaunch or a reboot.
///
/// llama.cpp saves and restores its slot (`--slot-save-path`); Asteral decides when: the slot is saved when the
///   conversation goes idle or the engine stops, and restored when its session is opened again.
///
/// Folders are keyed by engine, engine version, KV quantization and model hash; anything with another key is
/// deleted silently. Files are evicted least-recently-used beyond the cap.
enum KVStore {
    /// Tests use their own folder.
    nonisolated(unsafe) static var rootOverride: URL?
    static var root: URL {
        let url = rootOverride ?? Paths.data.appendingPathComponent("kvcache", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The model's hash, from the checksum recorded when it was verified.
    static var modelHash: String { modelHash(Catalog.model) }

    static func modelHash(_ model: ModelSpec) -> String {
        let verified = Paths.modelFile(model.target).path + ".verified"
        let text = (try? String(contentsOfFile: verified, encoding: .utf8)) ?? ""
        return text.split(separator: "-").last.map { String($0.prefix(12)) } ?? "unverified"
    }

    static func key(_ kind: EngineKind, for model: ModelSpec = Catalog.model) -> String {
        if kind == .splash { return "splash-\(SplashEngine.version)-\(modelHash(model))" }
        return "llama-\(model.llamaBuild.version)-\(model.llamaKVTag)-\(modelHash(model))"
    }

    /// The folder for this engine's cache; other keys for the same engine are discarded.
    static func folder(_ kind: EngineKind) -> URL {
        let k = key(kind)
        let fm = FileManager.default
        let prefix = kind == .splash ? "splash-" : "llama-" // each engine discards only its own old keys
        // The other downloaded models' caches are kept for when the user switches back (two of them share a file and
        // differ only in the engine build); any other key goes.
        let keep = Set(ModelChoice.allCases.map(\.spec).filter { modelHash($0) != "unverified" }.map { key(kind, for: $0) })
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        where name.hasPrefix(prefix) && name != k && !keep.contains(name) {
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
        let url = root.appendingPathComponent(k, isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func files(_ dir: URL = root) -> [(url: URL, size: Int64, used: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) else { return [] }
        var out: [(URL, Int64, Date)] = []
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true else { continue }
            out.append((u, Int64(v?.fileSize ?? 0), v?.contentModificationDate ?? .distantPast))
        }
        return out
    }

    static func size() -> Int64 { files().reduce(0) { $0 + $1.size } }

    /// Least-recently-used files go first until the folder fits the cap.
    @discardableResult
    static func evict(in dir: URL, cap: Int64) -> Int {
        var all = files(dir).sorted { $0.used < $1.used }
        var total = all.reduce(0) { $0 + $1.size }
        var removed = 0
        while total > cap, let oldest = all.first {
            try? FileManager.default.removeItem(at: oldest.url)
            total -= oldest.size
            all.removeFirst()
            removed += 1
        }
        return removed
    }

    static func clear() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Identifies a conversation: its system prompt, first user message and tool names.
    static func fingerprint(system: String, firstUser: String, tools: [String]) -> String {
        let s = system + "\u{1}" + firstUser + "\u{1}" + tools.sorted().joined(separator: ",")
        return SHA256.hash(data: Data(s.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// The fingerprint of a client request, before Asteral changes anything in it.
    static func fingerprint(_ proto: WireProtocol, _ body: [String: Any]) -> String? {
        func text(_ c: Any?) -> String { AutoEffort.contentText(c).0 }
        var system = "", first = ""
        var tools: [String] = []
        switch proto {
        case .chat:
            let m = body["messages"] as? [[String: Any]] ?? []
            system = m.first { ["system", "developer"].contains($0["role"] as? String ?? "") }.map { text($0["content"]) } ?? ""
            first = m.first { $0["role"] as? String == "user" }.map { text($0["content"]) } ?? ""
            tools = (body["tools"] as? [[String: Any]] ?? []).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        case .messages:
            system = (body["system"] as? String) ?? text(body["system"])
            first = (body["messages"] as? [[String: Any]] ?? []).first { $0["role"] as? String == "user" }.map { text($0["content"]) } ?? ""
            tools = (body["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        case .responses:
            system = body["instructions"] as? String ?? ""
            if let s = body["input"] as? String { first = s }
            else { first = (body["input"] as? [[String: Any]] ?? []).first { $0["role"] as? String == "user" }.map { text($0["content"]) } ?? "" }
            tools = (body["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        guard !first.isEmpty else { return nil }
        return fingerprint(system: system, firstUser: first, tools: tools)
    }
}

/// llama.cpp's slot on disk: one file per conversation, saved when it goes idle, restored when it comes back.
final class SlotCache {
    struct Event { var kind: String; var fingerprint: String; var tokens: Int; var milliseconds: Double; var ok: Bool }

    let folder: URL
    var cap: Int64
    /// Called after every save, restore and eviction (dashboard, Activity).
    var onEvent: ((Event) -> Void)?
    private let lock = NSLock()
    /// The conversation whose KV is in slot 0 now, and whether it has grown since it was last saved.
    private var inSlot: String?
    private var dirty = false
    private var idleSave: DispatchWorkItem?
    /// Is a request on the engine right now? (Slots can't be saved mid-request.)
    var busy: () -> Bool = { false }
    /// Seconds without requests before the slot is saved.
    var idleDelay: TimeInterval = 15

    init(folder: URL, cap: Int64) { self.folder = folder; self.cap = cap }

    private func file(_ fp: String) -> String { fp + ".bin" }
    func hasFile(_ fp: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(file(fp)).path) }

    /// A fresh engine has an empty slot.
    func engineStarted() { lock.withLock { inSlot = nil; dirty = false } }

    /// Before a request: if another conversation is in the slot, save it (when it changed); if this one has a
    /// file and isn't loaded, restore it.
    func before(_ fp: String, link: EngineLink) async {
        let (current, changed) = lock.withLock { (inSlot, dirty) }
        guard current != fp else { return }
        if let current, changed { await save(current, link: link) }
        if hasFile(fp) { await restore(fp, link: link) }
        lock.withLock { inSlot = fp; dirty = false }
    }

    /// After a request: the slot holds this conversation and has grown; save it once things go quiet.
    func after(_ fp: String, link: EngineLink) {
        lock.withLock { inSlot = fp; dirty = true }
        idleSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.busy() else { return }
            Task { await self.saveNow(link: link) }
        }
        idleSave = work
        DispatchQueue.global().asyncAfter(deadline: .now() + idleDelay, execute: work)
    }

    /// Saves the conversation in the slot if it changed (before the engine stops, and when idle).
    func saveNow(link: EngineLink) async {
        let (current, changed) = lock.withLock { (inSlot, dirty) }
        guard let current, changed else { return }
        await save(current, link: link)
        lock.withLock { if inSlot == current { dirty = false } }
    }

    /// When a session is opened: put its KV back in the slot ahead of the first message.
    @discardableResult
    func warm(_ fp: String, link: EngineLink) async -> Bool {
        guard lock.withLock({ inSlot }) != fp, hasFile(fp), !busy() else { return false }
        await before(fp, link: link)
        return true
    }

    private func slot(_ action: String, _ fp: String, link: EngineLink) async -> (ok: Bool, tokens: Int, ms: Double, refused: Bool) {
        var request = URLRequest(url: URL(string: link.base.absoluteString + "/slots/0?action=\(action)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["filename": file(fp)])
        let start = Date()
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return (false, 0, Date().timeIntervalSince(start) * 1000, false) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { return (false, 0, Date().timeIntervalSince(start) * 1000, (400..<500).contains(status)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let tokens = (json["n_saved"] ?? json["n_restored"]) as? Int ?? 0
        return (true, tokens, Date().timeIntervalSince(start) * 1000, false)
    }

    private func save(_ fp: String, link: EngineLink) async {
        let (ok, tokens, ms, _) = await slot("save", fp, link: link)
        // Keep the newest file; evict the least recently used beyond the cap.
        let evicted = KVStore.evict(in: folder, cap: cap)
        onEvent?(Event(kind: "save", fingerprint: fp, tokens: tokens, milliseconds: ms, ok: ok))
        if evicted > 0 { onEvent?(Event(kind: "evict", fingerprint: fp, tokens: evicted, milliseconds: 0, ok: true)) }
    }

    private func restore(_ fp: String, link: EngineLink) async {
        let (ok, tokens, ms, refused) = await slot("restore", fp, link: link)
        // Mark it used, for least-recently-used eviction.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.appendingPathComponent(file(fp)).path)
        // Incompatible: discard silently. Not when the engine just didn't answer (it was stopping): the file is fine.
        if refused { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file(fp))) }
        onEvent?(Event(kind: "restore", fingerprint: fp, tokens: tokens, milliseconds: ms, ok: ok))
    }
}
