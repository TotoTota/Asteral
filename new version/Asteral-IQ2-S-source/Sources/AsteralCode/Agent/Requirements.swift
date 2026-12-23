import Foundation

/// A pinned requirement from older versions. The feature was removed (December 2026); the type stays only so
/// sessions saved with pins still open.
struct Requirement: Codable, Equatable, Identifiable, Hashable {
    var id: Int
    var text: String
    var kind: String = "general"
    var paths: [String]?
    var pattern: String?
    /// The last review: "pass", "fail" or nil (not checked yet).
    var status: String?
    var note: String?

    var enforced: Bool { kind != "general" }

    var symbol: String {
        switch kind {
        case "protect": return "lock"
        case "no_new_dependencies": return "shippingbox"
        case "forbid_text": return "nosign"
        case "require_file": return "doc.badge.plus"
        default: return "checkmark.circle"
        }
    }

    var kindLabel: String {
        switch kind {
        case "protect": return "Enforced: these paths are read-only"
        case "no_new_dependencies": return "Checked: no new dependencies"
        case "forbid_text": return "Checked: text must not be added"
        case "require_file": return "Checked: file must exist"
        default: return "A reminder for the agent"
        }
    }
}
