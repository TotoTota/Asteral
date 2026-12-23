import AsteralBrand
import SwiftUI

/// The looks a Duo agent can have: five small, original companions in Nova's pastel family.
enum DuoCharacter: String, CaseIterable, Codable, Identifiable {
    case kitty, cloud, bunny, robot, sprout
    var id: String { rawValue }

    var title: String {
        switch self {
        case .kitty: return "Kitty"
        case .cloud: return "Cloud"
        case .bunny: return "Bunny"
        case .robot: return "Robot"
        case .sprout: return "Sprout"
        }
    }

    /// The body colour, also used to tint the agent's rows and badges.
    var tint: Color {
        switch self {
        case .kitty: return Palette.lilac
        case .cloud: return Palette.aqua
        case .bunny: return Palette.rose
        case .robot: return Palette.butter
        case .sprout: return DuoCharacter.mint
        }
    }

    static let mint = Palette.hex(0xCFEBCB)
    static let leaf = Palette.hex(0x9FD39B)
}

/// What a Duo agent is doing, shown on its face.
enum DuoMood: Hashable { case idle, working, thinking, waiting, sleeping, error }

/// A Duo agent's character, as pixel art (the pictures are in DuoSprites).
struct DuoAvatar: View {
    var character: DuoCharacter
    var mood: DuoMood = .idle
    var size: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// Reduce Motion holds the first pose. So do tiny characters that aren't busy, to save power.
    private var still: Bool { reduceMotion || size < 30 && mood != .working && mood != .thinking }

    var body: some View {
        let clip = DuoSprites.clip(mood)
        let images = DuoSprites.images(character, mood)
        let fit = DuoSprites.layout(size: size, displayScale: displayScale)
        TimelineView(.animation(minimumInterval: 1 / clip.fps, paused: still)) { tl in
            let pose = still ? 0 : clip.pose(at: tl.date.timeIntervalSinceReferenceDate)
            if images.indices.contains(pose) {
                Image(decorative: images[pose], scale: 1)
                    .resizable()
                    .interpolation(fit.crisp ? .none : .high)
                    .antialiased(!fit.crisp)
                    .frame(width: fit.side, height: fit.side)
                    .offset(x: fit.origin, y: fit.origin)
            }
        }
        // From the top left corner, which is on a whole pixel; the centre may not be.
        .frame(width: size, height: size, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel(Text("\(character.title) character"))
    }
}
