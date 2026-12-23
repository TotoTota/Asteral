import Foundation

/// What a design session needs beyond a code session: the design, its system, a renderer, and whether the model can see.
@MainActor
final class DesignContext {
    var design: DesignProject
    var system: DesignSystem?
    let renderer = DesignRenderer()
    var canSee: () -> Bool
    /// The frame open on the canvas (nil: the board), and the one Nova was last told about.
    var open: String?
    var told: String?
    /// Frames whose files Nova changed in this turn, latest last.
    var touched: [String] = []

    init(design: DesignProject, system: DesignSystem?, canSee: @escaping () -> Bool) {
        self.design = design
        self.system = system
        self.canSee = canSee
    }

    /// The page a check is about: the frame Nova names, else the one it changed last, else the one on screen.
    func page(_ name: String?) -> DesignProject? {
        let board = DesignBoard.load(design)
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return board.named(name).map { design.at($0, on: board) } }
        let id = touched.last ?? open
        return design.at(board.frames.first { $0.id == id } ?? board.frames[0], on: board)
    }

    func wrote(_ file: URL) {
        guard let f = DesignBoard.load(design).frame(of: file, in: design) else { return }
        touched.removeAll { $0 == f.id }
        touched.append(f.id)
    }

    /// The pages to review after a turn: what changed, without quick options (they're only for choosing).
    func pagesToReview() -> [DesignProject] {
        let board = DesignBoard.load(design)
        return touched.reversed().compactMap { id in board.frames.first { $0.id == id && $0.option != true } }.prefix(2).map { design.at($0, on: board) }
    }

    /// Said once whenever the user moves to another frame of a board with several.
    func whereNote() -> String? {
        let board = DesignBoard.load(design)
        guard board.frames.count > 1, let open, open != told, let f = board.frames.first(where: { $0.id == open }) else { return nil }
        told = open
        return "(The user is looking at the frame “\(f.name)”: \(DesignBoard.path(f))index.html. The message is about that frame unless it says otherwise.)"
    }
}
