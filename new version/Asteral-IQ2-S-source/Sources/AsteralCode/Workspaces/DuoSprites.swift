import CoreGraphics
import Foundation

/// The Duo characters as pixel art: 32 × 32 cells, one character per pixel, `.` is transparent.
///
/// How a picture is put together:
/// - `looks` holds what makes a character: its body, what's on its head, its mouth and its colours.
/// - Everything else (eyes, hands, laptop, bubbles) is a small `Part` that all five share.
/// - A `Pose` picks the parts for one frame, and a `Clip` is a mood: its poses, their order and the speed.
///
/// To touch up a character, edit its rows. Letters are looked up in the character's colours first, then in `shared`.
enum DuoSprites {
    static let grid = 32
    /// The middle columns that hold a body and its face; the outer 3 on each side are for tails, hands, props and a cloud's edge.
    static let core = 26

    struct Part {
        var x = 0, y = 0
        let rows: [String]
    }

    struct Look {
        let body: Part
        /// Ears, antenna or leaves; `droop` is the sad and sleepy version.
        var top, droop: Part?
        /// Drawn behind the body.
        var tail: Part?
        let smile: Part
        var blush = Part(x: 6, y: 19, rows: ["ppp", "ppp"])
        /// How far the face sits below the usual height.
        var faceY = 0
        /// Where the hand rests while thinking, and how high it waves while waiting.
        var chin = (x: 17, y: 22), wave = 13
        /// b body, l lighter, d darker; the rest are the character's own.
        let colors: [Character: UInt32]
    }

    enum Eyes { case open, blink, up, down, asleep, dizzy }
    enum Mouth { case smile, small, open, sad }

    /// One frame. Positions are in cells from the top left.
    struct Pose {
        var eyes: Eyes = .open
        var mouth: Mouth = .smile
        /// Eyes and mouth moved sideways.
        var look = 0
        /// The body settles by one row (bobbing and breathing) while the feet stay put.
        var squash = false
        /// The whole character moved sideways.
        var shift = 0
        var droop = false
        /// The face keeps its usual height, to look over the laptop.
        var peek = false
        var hands: [(x: Int, y: Int)] = []
        /// The hand on the chin, and the raised one with how far it has come down; both sit where the character has them.
        var chin = false
        var wave: Int?
        var props: [Part] = []
    }

    struct Clip {
        let fps: Double
        let poses: [Pose]
        /// Which pose to show at each tick; a pose can stay for several.
        let steps: [Int]

        func pose(at time: TimeInterval) -> Int { steps[Int(time * fps) % steps.count] }
    }

    // MARK: Colours

    static let shared: [Character: UInt32] = [
        "K": 0x3A2F5E, // outline and eyes: Palette.onPastel
        "e": 0x3A2F5E, "h": 0xFFFFFF, // eyes and mouth, and the glint in them
        "p": 0xEE9DB0, // blush
        "n": 0xD9798F, // nose
        "w": 0xFBFAF7, "x": 0xDDD6EA, // laptop
        "S": 0xC9B8F0, // lilacStrong
        "Y": 0xF7E7AE, // butter
        "R": 0xF4C6CF, // rose
        "m": 0x9382C9, // dots and z: a mid lilac that shows on light and dark windows
    ]

    // MARK: Characters

    static let looks: [DuoCharacter: Look] = [
        .kitty: Look(
            body: Part(y: 10, rows: [
                ".........KKKKKKKKKKKKKK.........",
                ".......KKllllllllllllllKK.......",
                "......KlllbbbbbbbbbbbbbblK......",
                ".....KllbbbbbbbbbbbbbbbbbbK.....",
                "....KllbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbddK....",
                ".....KbbbbbbbbbbbbbbbbbbbdK.....",
                ".....KdbbbbbddddddbbbbbdddK.....",
                "......KKdddddKKKKKKdddddKK......",
                "........KKKKK......KKKKK........",
            ]),
            top: Part(x: 4, y: 4, rows: [
                "..KK................KK..",
                ".KllK..............KldK.",
                ".KlbbK............KlldK.",
                ".KlabbK..........KllabK.",
                "KllaabbK........KllaabdK",
                "KlbaaabbK......KllaaabdK",
                "Klbaaabbb......llbaaabdK",
                "Klbbbbbbbb......bbbbbbdK",
                "Klbbbb..............bbdK",
                "Klbb..................dK",
                "..b.....................",
            ]),
            droop: Part(x: 2, y: 8, rows: [
                "......KKK..........KKK......",
                "....KKlllK........KlllKK....",
                "..KKlllbbb........llbbblKK..",
                "KKllaaabbbb........bbaaablKK",
                "Klaaaabb..............aaaadK",
                ".Kbbbb..................ddK.",
                "...bb.......................",
            ]),
            tail: Part(x: 25, y: 14, rows: [
                "....KK.",
                "...KllK",
                "...KllK",
                "....KlK",
                "....KbK",
                "....KbK",
                "....KbK",
                "...KbbK",
                "..KbbbK",
                ".KbbbbK",
                ".KbbbK.",
                "KbbbK..",
                "KKKK...",
            ]),
            smile: Part(x: 13, y: 19, rows: ["..nn..", "e.ee.e", ".e..e."]),
            colors: ["b": 0xD6C8F4, "l": 0xEBE3FB, "d": 0xB7A3E6, "a": 0xF2B8C6]
        ),
        .cloud: Look(
            body: Part(y: 5, rows: [
                "................KKKKK...........",
                "..............KKlllllKK.........",
                ".............KlllbbbbblK........",
                "............KllbbbbbbbbdK.......",
                "........KKKKllbbbbbbbbbbK.......",
                ".......KlllllbbbbbbbbbbbdK......",
                "......KllbbbbbbbbbbbbbbbdK......",
                ".....KllbbbbbbbbbbbbbbbbbK......",
                ".....KlbbbbbbbbbbbbbbbbbbbK.....",
                "....KllbbbbbbbbbbbbbbbbbbbbK....",
                "....KlbbbbbbbbbbbbbbbbbbbbbdK...",
                "....KlbbbbbbbbbbbbbbbbbbbbbbK...",
                "....KlbbbbbbbbbbbbbbbbbbbbbbdK..",
                "...KllbbbbbbbbbbbbbbbbbbbbbbdK..",
                "..KllbbbbbbbbbbbbbbbbbbbbbbbdK..",
                "..KlbbbbbbbbbbbbbbbbbbbbbbbbdK..",
                "..KlbbbbbbbbbbbbbbbbbbbbbbbbdK..",
                "..KlbbbbbbbbbbbbbbbbbbbbbbbddK..",
                "..KlbbbbbbbbbbbbbbbbbbbbbbddK...",
                "...KdbbbbbbbbbbbbbbbbbbbdddK....",
                "....KKdddddddddddddddddddKK.....",
                "......KKKKKKKKKKKKKKKKKKK.......",
            ]),
            smile: Part(x: 14, y: 19, rows: ["e..e", ".ee."]),
            chin: (17, 21),
            colors: ["b": 0xB9E4E8, "l": 0xE0F5F7, "d": 0x8CCAD3]
        ),
        .bunny: Look(
            body: Part(y: 11, rows: [
                "...........KKKKKKKKKK...........",
                "........KKKllllllllllKKK........",
                ".......KllllbbbbbbbbbbllK.......",
                "......KllbbbbbbbbbbbbbbbbK......",
                ".....KllbbbbbbbbbbbbbbbbbbK.....",
                "....KllbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbddK....",
                ".....KbbbbbbbbbbbbbbbbbbddK.....",
                "......KbbbbbddddddbbbbbddK......",
                ".......KdddddKKKKKKdddddK.......",
                "........KKKKK......KKKKK........",
            ]),
            top: Part(x: 7, y: 1, rows: [
                "..KK..........KK..",
                ".KllK........KllK.",
                "KllbdK......KllbdK",
                "KlaadK......KlaadK",
                "KlaadK......KlaadK",
                "KlaadK......KlaadK",
                "KlaabK......KlaadK",
                ".KbaadK....KlaadK.",
                ".KlaadK....KlaadK.",
                ".KlaabK....KlaadK.",
                ".Klbbbb....llbbdK.",
                "..lbbbbb....bbbb..",
                "...bb..........bb.",
            ]),
            droop: Part(x: 2, y: 9, rows: [
                "......KKKK........KKKK......",
                "....KKllddK......KllllKK....",
                "..KKlldddKK......KKdbbblKK..",
                ".KlllddKK..........KKbbbblK.",
                "KllbddK..............KbbbbdK",
                "KladdK................KbbadK",
                "KladK..................KbadK",
                "KladK..................KladK",
                "KladK..................KladK",
                "KladK..................KladK",
                "KladK..................KladK",
                "KdddK..................KdddK",
                ".KKK....................KKK.",
            ]),
            smile: Part(x: 13, y: 19, rows: ["..nn..", ".e..e.", "..ee.."]),
            faceY: 1,
            colors: ["b": 0xF4C6CF, "l": 0xFBE4E8, "d": 0xE3A1B0, "a": 0xFFF6F4, "p": 0xE88FA4]
        ),
        .robot: Look(
            body: Part(y: 9, rows: [
                "......KKKKKKKKKKKKKKKKKKKK......",
                ".....KllllllllllllllllllllK.....",
                "....KllbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbssssssssssssssssbbdK....",
                "....KlbssssssssssssssssssbdK....",
                "..KKKlbssssssssssssssssssbdKKK..",
                "..KaKlbssssssssssssssssssbdKaK..",
                "..KaKlbssssssssssssssssssbdKaK..",
                "..KaKlbssssssssssssssssssbdKaK..",
                "..KaKlbssssssssssssssssssbdKaK..",
                "..KKKlbssssssssssssssssssbdKKK..",
                "....KlbssssssssssssssssssbdK....",
                "....KlbbssssssssssssssssbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbddK....",
                ".....KdbbbbbddddddbbbbbdddK.....",
                "......KKdddddKKKKKKdddddKK......",
                "........KKKKK......KKKKK........",
            ]),
            top: Part(x: 13, y: 2, rows: [
                "..KK..",
                ".KaaK.",
                "KhaaaK",
                "KaaaaK",
                ".KaaK.",
                "..KK..",
                "..KK..",
            ]),
            droop: Part(x: 15, y: 3, rows: [
                ".....KK..",
                "....KaaK.",
                "...KhaaaK",
                "..KKaaaaK",
                ".KK.KaaK.",
                "KK...KK..",
            ]),
            smile: Part(x: 14, y: 19, rows: ["e..e", ".ee."]),
            blush: Part(x: 8, y: 19, rows: ["ppp"]),
            chin: (23, 21), wave: 14,
            colors: ["b": 0xF7E7AE, "l": 0xFEF7DC, "d": 0xE3C97A, "a": 0xC9B8F0, "A": 0xA995DF, "s": 0x3A2F5E, "e": 0xB9E4E8, "h": 0xFFFFFF, "p": 0xD9798F]
        ),
        .sprout: Look(
            body: Part(y: 11, rows: [
                "............KKKKKKKK............",
                "..........KKllllllllKK..........",
                "........KKlllbbbbbbbblKK........",
                ".......KlllbbbbbbbbbbbblK.......",
                "......KllbbbbbbbbbbbbbbbbK......",
                ".....KllbbbbbbbbbbbbbbbbbbK.....",
                "....KllbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KlbbbbbbbbbbbbbbbbbbbbdK....",
                "....KdbbbbbbbbbbbbbbbbbbdddK....",
                ".....KKbbbbbddddddbbbbbddKK.....",
                ".......KdddddKKKKKKdddddK.......",
                "........KKKKK......KKKKK........",
            ]),
            top: Part(x: 5, y: 2, rows: [
                ".KKKK............KKKK.",
                "KvvvvKK........KKvvvAK",
                "KvaAaavKK....KKvvvAaAK",
                "KvaaAAaaAK..KvvvAAaAAK",
                ".KAaaaAaAKKKKvaAaAAAK.",
                "..KKAAAAAKaaKAAAAAKK..",
                "....KKKKKKaaKKKKKK....",
                ".........KaaK.........",
                ".........KaaK.........",
                "..........aa..........",
            ]),
            droop: Part(x: 2, y: 7, rows: [
                ".............KK.............",
                "......KKKKK.KaaK.KKKKK......",
                "....KKvvvvvKKaaKKvvvvvKK....",
                "..KKvvvaAAAAKaaKAvaAaaavKK..",
                ".KvvvaAAAAKK.aa.KKAAaAaaavK.",
                "KvvaAAAKKK........KKKAaAaaAK",
                "KvaAAKK..............KKaAaAK",
                "KAAAK..................KAAAK",
                ".KKK....................KKK.",
            ]),
            smile: Part(x: 14, y: 19, rows: ["e..e", ".ee."]),
            faceY: 2,
            colors: ["b": 0xCFEBCB, "l": 0xE8F7E5, "d": 0xA4D3A0, "a": 0x9FD39B, "v": 0xBFE5BA, "A": 0x74B374]
        ),
    ]

    // MARK: Face

    /// The left eye; the right one stands as far from the other edge.
    private static func eye(_ e: Eyes) -> Part {
        switch e {
        case .open: return Part(x: 8, y: 14, rows: [".ee.", "ehee", "eeee", "eeee", ".ee."])
        case .up: return Part(x: 8, y: 13, rows: [".ee.", "ehhe", "eeee", "eeee", ".ee."])
        case .down: return Part(x: 8, y: 15, rows: [".ee.", "ehee", "eeee", ".ee."])
        case .blink: return Part(x: 8, y: 17, rows: ["eeeee"])
        case .asleep: return Part(x: 8, y: 17, rows: ["e...e", ".eee."])
        case .dizzy: return Part(x: 8, y: 14, rows: ["e...e", ".e.e.", "..e..", ".e.e.", "e...e"])
        }
    }

    private static func mouth(_ m: Mouth, _ look: Look) -> Part {
        switch m {
        case .smile: return look.smile
        case .small: return Part(x: 14, y: 19, rows: ["eee"])
        case .open: return Part(x: 14, y: 19, rows: ["eeee", ".ee."])
        case .sad: return Part(x: 14, y: 19, rows: [".ee.", "e..e"])
        }
    }

    // MARK: Hands and props

    private static let hand = [
        ".KKK.",
        "KllbK",
        "KlbbK",
        "KbbdK",
        ".KKK.",
    ]

    private static let laptop = Part(x: 6, y: 21, rows: [
        "..KKKKKKKKKKKKKKKK..",
        "..KwwwwwwwwwwwwwwK..",
        "..KwwwwwwSSwwwwwwK..",
        "..KwwwwwSSSSwwwwwK..",
        "..KwwwwwwSSwwwwwwK..",
        "..KwwwwwwwwwwwwwwK..",
        "KKKKKKKKKKKKKKKKKKKK",
        "KxxxxxxxxxxxxxxxxxxK",
        ".KKKKKKKKKKKKKKKKKK.",
    ])

    /// A thought bubble with three dots; one of them can be lifted.
    private static func dots(_ lifted: Int?) -> [Part] {
        [Part(x: 19, y: 0, rows: [
            "..KKKKKKKKK..",
            ".KwwwwwwwwwK.",
            "KwwwwwwwwwwwK",
            "KwwwwwwwwwwwK",
            "KwwwwwwwwwwwK",
            ".KwwwwwwwwwK.",
            "..KwKKKKKKK..",
            "..KK.........",
        ])]
            + (0..<3).map { Part(x: 21 + $0 * 3, y: $0 == lifted ? 2 : 3, rows: ["mm", "mm"]) }
    }

    private static func ask(_ y: Int) -> Part {
        Part(x: 24, y: y, rows: [
            ".KKKKKK.",
            "KYYYYYYK",
            "KYYKKYYK",
            "KYYKKYYK",
            "KYYKKYYK",
            "KYYYYYYK",
            "KYYKKYYK",
            "KYYYYYYK",
            ".KYKKKK.",
            ".KK.....",
        ])
    }

    private static let oops = Part(x: 23, y: 0, rows: [
        "..KKKKK..",
        ".KRRRRRK.",
        "KRKRRRKRK",
        "KRRKRKRRK",
        "KRRRKRRRK",
        "KRRKRKRRK",
        "KRKRRRKRK",
        ".KRRRRRK.",
        "..KKKKK..",
    ])

    private static func z(_ x: Int, _ y: Int) -> Part { Part(x: x, y: y, rows: ["mmmm", "..m.", ".m..", "mmmm"]) }
    private static func bigZ(_ x: Int, _ y: Int) -> Part { Part(x: x, y: y, rows: ["mmmmm", "...m.", "..m..", ".m...", "mmmmm"]) }

    // MARK: Moods

    /// The first pose of each clip is the one shown when motion is off, so it has to tell the mood on its own.
    static func clip(_ mood: DuoMood) -> Clip {
        switch mood {
        case .idle:
            return Clip(fps: 4, poses: [Pose(), Pose(squash: true), Pose(eyes: .blink)],
                        steps: [0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 0, 0, 1, 1, 1, 1, 0, 0, 2, 0, 1, 1, 1, 1])
        case .working:
            func type(_ l: Int, _ r: Int, look: Int, _ eyes: Eyes = .down) -> Pose {
                Pose(eyes: eyes, mouth: .small, look: look, peek: true, hands: [(4, l), (23, r)], props: [laptop])
            }
            return Clip(fps: 8, poses: [type(21, 23, look: -1), type(23, 21, look: -1), type(21, 23, look: 1), type(23, 21, look: 1), type(21, 23, look: 0, .blink)],
                        steps: [0, 1, 0, 1, 0, 1, 2, 3, 2, 3, 2, 3, 4, 1])
        case .thinking:
            func think(_ dot: Int?) -> Pose {
                Pose(eyes: .up, mouth: .small, look: 1, shift: -2, chin: true, props: dots(dot))
            }
            return Clip(fps: 5, poses: [think(nil), think(0), think(1), think(2)], steps: [0, 0, 1, 2, 3])
        case .waiting:
            return Clip(fps: 5, poses: [
                Pose(mouth: .open, shift: -2, wave: 0, props: [ask(0)]),
                Pose(mouth: .open, squash: true, shift: -2, wave: 2, props: [ask(1)]),
            ], steps: [0, 0, 1, 0, 0, 1, 0, 0, 0, 0])
        case .sleeping:
            func sleep(_ breathe: Bool, _ zs: [Part]) -> Pose {
                Pose(eyes: .asleep, mouth: .small, squash: breathe, shift: -2, droop: true, props: zs)
            }
            return Clip(fps: 4, poses: [sleep(true, [z(23, 6), bigZ(27, 0)]), sleep(true, [z(23, 7)]), sleep(false, [z(24, 4)]), sleep(false, [z(22, 6), bigZ(27, 1)])],
                        steps: [1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 0, 0, 0, 0])
        case .error:
            func dizzy(_ shift: Int) -> Pose {
                Pose(eyes: .dizzy, mouth: .sad, shift: shift, droop: true, props: [oops])
            }
            return Clip(fps: 6, poses: [dizzy(-1), dizzy(-2), dizzy(0)],
                        steps: [1, 2, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        }
    }

    // MARK: Size

    /// How far, in points, ears and props may reach past the frame to win a larger whole-pixel size.
    static let bleed: CGFloat = 3

    /// Where the 32 × 32 picture goes in a square of `size` points: the side, and the offset of its top left corner.
    /// Every cell gets the same whole number of screen pixels, as many as fit. The next size up also counts when only
    /// the outer cells reach past the frame, by `bleed` points at most: at 26 to 30 points that is the difference
    /// between a 16 and a 32 point picture. On a 1x screen at 20 points a cell is less than a pixel, and
    /// the picture is scaled down smoothly (`crisp` is false).
    static func layout(size: CGFloat, displayScale: CGFloat) -> (side: CGFloat, origin: CGFloat, crisp: Bool) {
        let pixels = (size * displayScale).rounded(.down)
        let cells = CGFloat(grid)
        var k = (pixels / cells).rounded(.down)
        let next = k + 1
        if next * CGFloat(core) <= pixels, (next * cells - pixels) / 2 <= bleed * displayScale { k = next }
        guard k >= 1 else { return (size, 0, false) }
        let side = k * cells
        return (side / displayScale, ((pixels - side) / 2).rounded(.down) / displayScale, true)
    }

    // MARK: Pictures

    @MainActor private static var cache: [String: [CGImage]] = [:]

    /// One picture per pose of the mood's clip, 32 × 32 pixels, made once and kept.
    @MainActor static func images(_ character: DuoCharacter, _ mood: DuoMood) -> [CGImage] {
        let key = "\(character.rawValue).\(mood)"
        if let done = cache[key] { return done }
        let made = clip(mood).poses.compactMap { image(character, $0) }
        cache[key] = made
        return made
    }

    private static func image(_ character: DuoCharacter, _ pose: Pose) -> CGImage? {
        guard let look = looks[character] else { return nil }
        var cells = [UInt32?](repeating: nil, count: grid * grid)

        func paint(_ part: Part, dx: Int = 0, dy: Int = 0, mirrored: Bool = false) {
            for (r, row) in part.rows.enumerated() {
                for (c, letter) in row.enumerated() where letter != "." {
                    let x = (mirrored ? grid - 1 - part.x - c : part.x + c) + dx, y = part.y + r + dy
                    guard (0..<grid).contains(x), (0..<grid).contains(y) else { continue }
                    cells[y * grid + x] = look.colors[letter] ?? shared[letter]
                }
            }
        }

        let dx = pose.shift, dy = pose.squash ? 1 : 0
        let faceY = dy + (pose.peek ? 0 : look.faceY)
        if let tail = look.tail { paint(tail, dx: dx) }
        if pose.squash {
            // Leave out the row at the waist, so the body gets one row shorter without losing its feet.
            let waist = 23
            paint(Part(x: look.body.x, y: look.body.y, rows: Array(look.body.rows.prefix(waist - look.body.y))), dx: dx, dy: 1)
            paint(Part(x: look.body.x, y: waist + 1, rows: Array(look.body.rows.dropFirst(waist + 1 - look.body.y))), dx: dx)
        } else {
            paint(look.body, dx: dx)
        }
        paint(look.blush, dx: dx, dy: faceY)
        paint(look.blush, dx: dx, dy: faceY, mirrored: true)
        // After the blush, so hanging ears cover it.
        if let top = pose.droop ? look.droop : look.top { paint(top, dx: dx, dy: dy) }
        let left = eye(pose.eyes)
        paint(left, dx: dx + pose.look, dy: faceY)
        // Moved, not mirrored: the glint is on the same side in both eyes.
        paint(Part(x: grid - left.x - (left.rows.first?.count ?? 0), y: left.y, rows: left.rows), dx: dx + pose.look, dy: faceY)
        paint(mouth(pose.mouth, look), dx: dx + pose.look, dy: faceY)

        var hands = pose.hands
        if pose.chin { hands.append(look.chin) }
        if let down = pose.wave { hands.append((0, look.wave + down)) }
        for h in hands { paint(Part(x: h.x, y: h.y, rows: hand)) }
        for p in pose.props { paint(p) }

        var bytes = [UInt8](repeating: 0, count: grid * grid * 4)
        for (i, cell) in cells.enumerated() {
            guard let cell else { continue }
            bytes[i * 4] = UInt8(cell >> 16 & 0xFF)
            bytes[i * 4 + 1] = UInt8(cell >> 8 & 0xFF)
            bytes[i * 4 + 2] = UInt8(cell & 0xFF)
            bytes[i * 4 + 3] = 0xFF
        }
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: grid, height: grid, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: grid * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
