import AsteralBrand
import SwiftUI

/// How much of Nova's work a chat shows.
enum TranscriptView: String, CaseIterable, Identifiable {
    case normal, thinking, verbose
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .thinking: return "Normal, with thinking"
        case .verbose: return "Every step"
        }
    }
}

/// Folds runs of reading and searching into one line: "Read 5 files, searched twice".
enum TranscriptRows {
    enum Row: Identifiable {
        case item(TranscriptItem), fold(UUID, [TranscriptItem])
        var id: UUID { switch self { case .item(let i): return i.id; case .fold(let id, _): return id } }
        var last: TranscriptItem? { switch self { case .item(let i): return i; case .fold(_, let l): return l.last } }
    }

    private static let reads: Set<String> = ["read_file", "read_document", "look_at"]
    private static let lists: Set<String> = ["list_dir"]
    private static let searches: Set<String> = ["grep", "glob", "find", "search_documents", "codebase_search"]
    private static let web: Set<String> = ["web_search", "web_fetch", "fetch_url"]
    /// Kept in the fold without a mention: the checklist shows what they did.
    private static let silent: Set<String> = ["todo_write", "note"]

    private static func folds(_ i: TranscriptItem) -> Bool {
        if i.kind == .assistant { return i.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard i.kind == .tool, let t = i.toolName, i.images?.isEmpty != false else { return false }
        guard i.status == .done || i.status == .running || i.status == .pending else { return false }
        return reads.contains(t) || lists.contains(t) || searches.contains(t) || web.contains(t) || silent.contains(t)
    }

    static func rows(_ items: [TranscriptItem], view: TranscriptView) -> [Row] {
        guard view != .verbose else { return items.map(Row.item) }
        var out: [Row] = [], run: [TranscriptItem] = []
        func flush() {
            let steps = run.filter { $0.kind == .tool }
            // One step reads as well by itself; thinking alone keeps its own line.
            if steps.count >= 2, let first = run.first { out.append(.fold(first.id, run)) } else { out += run.map(Row.item) }
            run = []
        }
        for i in items {
            // With thinking shown, a thought ends the run, so it can be read in its place.
            if folds(i), !(view == .thinking && i.kind == .assistant && !i.thinking.isEmpty) { run.append(i) } else { flush(); out.append(.item(i)) }
        }
        flush()
        return out
    }

    static func summary(_ items: [TranscriptItem]) -> String {
        func n(_ s: Set<String>) -> Int { items.filter { s.contains($0.toolName ?? "") }.count }
        func times(_ v: Int) -> String { v == 1 ? "once" : v == 2 ? "twice" : "\(v) times" }
        // The same file read in two parts is one file.
        let files = Set(items.filter { reads.contains($0.toolName ?? "") }.map { $0.detail?.components(separatedBy: " · ").first ?? $0.id.uuidString }).count
        var parts: [String] = []
        if files > 0 { parts.append("read \(files) file\(files == 1 ? "" : "s")") }
        let l = n(lists); if l > 0 { parts.append("looked in \(l) folder\(l == 1 ? "" : "s")") }
        let s = n(searches); if s > 0 { parts.append("searched \(times(s))") }
        let w = n(web); if w > 0 { parts.append("used the web \(times(w))") }
        if parts.isEmpty { parts = ["updated the plan"] }
        let t = parts.joined(separator: ", ")
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

/// A folded run: its line, and every step under it once opened.
struct FoldedSteps<Content: View>: View {
    let items: [TranscriptItem]
    let live: Bool
    @ViewBuilder let row: (TranscriptItem) -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    if live { ProgressView().controlSize(.mini) }
                    Text(TranscriptRows.summary(items)).font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                    if live, let d = items.last(where: { $0.kind == .tool })?.detail {
                        Text(d).font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                    }
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(Palette.ink3)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { ForEach(items) { i in row(i) }.padding(.leading, 12) }
        }
    }
}

private struct TranscriptViewKey: EnvironmentKey { static let defaultValue = TranscriptView.normal }
extension EnvironmentValues {
    var transcriptView: TranscriptView {
        get { self[TranscriptViewKey.self] }
        set { self[TranscriptViewKey.self] = newValue }
    }
}

// MARK: Waiting for the engine

/// The engine answers one request at a time. This knows whose request is being answered, so a chat that waits can say
/// for what ("Waiting for Login fix") instead of looking stuck.
@MainActor
final class EngineLine: ObservableObject {
    static let shared = EngineLine()
    struct Entry: Equatable { let id: UUID; let title: String }
    /// Requests sent and not finished, oldest first.
    @Published private(set) var line: [Entry] = []

    func enter(_ id: UUID, title: String) { leave(id); line.append(Entry(id: id, title: title)) }
    func leave(_ id: UUID) { if line.contains(where: { $0.id == id }) { line.removeAll { $0.id == id } } }

    /// The chat this one waits behind; nil when it's first, or not waiting.
    func ahead(of id: UUID) -> String? {
        guard let i = line.firstIndex(where: { $0.id == id }), i > 0 else { return nil }
        return line[0].title
    }
}
