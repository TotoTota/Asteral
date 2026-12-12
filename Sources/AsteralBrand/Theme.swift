import AppKit
import SwiftUI

/// Nebula palette and type scale from BRAND.md. Neutrals adapt to light/dark; pastels never change.
public enum Palette {
    public static let canvas = dynamic(0xFBFAF7, 0x17151C)
    public static let sidebar = dynamic(0xF4F1EA, 0x1F1C26)
    public static let surface = dynamic(0xFFFFFF, 0x24212D)
    public static let hairline = dynamic(0xE9E3D6, 0xFFFFFF, darkAlpha: 0.08)
    public static let ink = dynamic(0x3A2F5E, 0xEFEAFB)
    public static let ink2 = dynamic(0x736C86, 0xADA6C2)
    public static let ink3 = dynamic(0xA59FB5, 0x7D7790)
    public static let selection = dynamic(0xE9E1F7, 0x312A45)

    public static let lilac = hex(0xD6C8F4)
    public static let lilacStrong = hex(0xC9B8F0)
    public static let butter = hex(0xF7E7AE)
    public static let aqua = hex(0xB9E4E8)
    public static let aquaInk = hex(0x1B4A50)
    public static let rose = hex(0xF4C6CF)
    public static let roseInk = hex(0x6B2737)
    /// Text on any pastel fill, in both modes.
    public static let onPastel = hex(0x3A2F5E)

    public static func hex(_ v: UInt32, alpha: Double = 1) -> Color {
        Color(nsColor: nsHex(v, alpha))
    }

    public static func nsHex(_ v: UInt32, _ alpha: Double = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
    }

    public static func dynamic(_ light: UInt32, _ dark: UInt32, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? nsHex(dark, darkAlpha) : nsHex(light)
        })
    }
}

public enum Typo {
    public static let largeTitle = Font.system(size: 26, weight: .semibold, design: .rounded)
    public static let title = Font.system(size: 17, weight: .semibold, design: .rounded)
    public static let body = Font.system(size: 13)
    public static let label = Font.system(size: 12, weight: .medium)
    public static let caption = Font.system(size: 11)
    public static let mono = Font.system(size: 12, design: .monospaced)
    public static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded).monospacedDigit() }
}

// MARK: Components

public struct Card<Content: View>: View {
    var title: String?
    var accessory: AnyView?
    @ViewBuilder var content: Content

    public init(_ title: String? = nil, accessory: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || accessory != nil {
                HStack(alignment: .firstTextBaseline) {
                    if let title { Text(title).font(Typo.title).foregroundStyle(Palette.ink) }
                    Spacer(minLength: 8)
                    accessory
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// The one lilac button on a screen.
public struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat? = nil
    public init(height: CGFloat? = nil) { self.height = height }
    @Environment(\.isEnabled) private var enabled
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .padding(.horizontal, 14).padding(.vertical, height == nil ? 7 : 0)
            .frame(height: height)
            .foregroundStyle(Palette.onPastel.opacity(enabled ? 1 : 0.45))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(configuration.isPressed ? Palette.lilacStrong : Palette.lilac).opacity(enabled ? 1 : 0.55))
            .contentShape(Rectangle())
    }
}

public struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat? = nil
    public init(height: CGFloat? = nil) { self.height = height }
    @Environment(\.isEnabled) private var enabled
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .padding(.horizontal, 12).padding(.vertical, height == nil ? 6 : 0)
            .frame(height: height)
            .foregroundStyle(enabled ? Palette.ink : Palette.ink3)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.sidebar).brightness(configuration.isPressed ? -0.04 : 0))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            .contentShape(Rectangle())
    }
}

public struct PlainLinkStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Typo.label).foregroundStyle(Palette.ink2.opacity(configuration.isPressed ? 0.6 : 1))
    }
}

public enum PillKind { case ready, busy, error, neutral }

public struct StatusPill: View {
    let text: String
    let kind: PillKind
    public init(text: String, kind: PillKind) { self.text = text; self.kind = kind }

    public var body: some View {
        let (bg, fg): (Color, Color) = {
            switch kind {
            case .ready: return (Palette.aqua, Palette.aquaInk)
            case .busy: return (Palette.butter, Palette.onPastel)
            case .error: return (Palette.rose, Palette.roseInk)
            case .neutral: return (Palette.sidebar, Palette.ink2)
            }
        }()
        HStack(spacing: 5) {
            Circle().fill(fg).frame(width: 6, height: 6)
            Text(text).font(Typo.caption.weight(.medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(fg)
        .background(Capsule().fill(bg))
    }
}

public struct Banner: View {
    let text: String
    var kind: PillKind = .busy
    var action: (String, () -> Void)?
    var dismiss: (() -> Void)?
    public init(text: String, kind: PillKind = .busy, action: (String, () -> Void)? = nil, dismiss: (() -> Void)? = nil) {
        self.text = text; self.kind = kind; self.action = action; self.dismiss = dismiss
    }

    public var body: some View {
        let (bg, fg): (Color, Color) = kind == .error ? (Palette.rose, Palette.roseInk)
            : kind == .ready ? (Palette.aqua, Palette.aquaInk) : (Palette.butter, Palette.onPastel)
        HStack(spacing: 10) {
            Image(systemName: kind == .error ? "exclamationmark.triangle" : "info.circle")
            Text(text).font(Typo.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                Button(action.0, action: action.1).buttonStyle(.plain).font(Typo.label).underline()
            }
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.plain).help("Dismiss")
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(bg))
    }
}

/// Lilac-selected segmented control for the three effort levels.
public struct EffortControl: View {
    @Binding var effort: Effort
    var showsDescription = true
    /// Fixed outer height, to line up with neighbouring buttons.
    var height: CGFloat? = nil
    /// False for models without Auto: the Auto segment is hidden and Auto shows as XHigh.
    var allowsAuto = true

    public init(effort: Binding<Effort>, showsDescription: Bool = true, height: CGFloat? = nil, allowsAuto: Bool = true) {
        _effort = effort; self.showsDescription = showsDescription; self.height = height; self.allowsAuto = allowsAuto
    }

    private var shown: Effort { !allowsAuto && effort.isAuto ? .xhigh : effort }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                ForEach(Effort.allCases.filter { allowsAuto || !$0.isAuto }) { e in
                    Button { withAnimation(.snappy(duration: 0.2)) { effort = e } } label: {
                        Text(e.title)
                            .font(Typo.label)
                            .frame(maxWidth: .infinity)
                            .frame(maxHeight: height == nil ? nil : .infinity)
                            .padding(.vertical, height == nil ? 6 : 0)
                            .foregroundStyle(shown == e ? Palette.onPastel : Palette.ink2)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(shown == e ? Palette.lilac : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(e.blurb)
                }
            }
            .padding(2)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
            if showsDescription {
                Text(shown.blurb).font(Typo.caption).foregroundStyle(Palette.ink2)
            }
        }
    }
}

public struct Stat: View {
    let label: String
    let value: String
    var unit: String = ""
    public init(label: String, value: String, unit: String = "") { self.label = label; self.value = value; self.unit = unit }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Typo.caption).foregroundStyle(Palette.ink2)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(Typo.number(22)).foregroundStyle(Palette.ink)
                if !unit.isEmpty { Text(unit).font(Typo.caption).foregroundStyle(Palette.ink2) }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }
}

public func formatBytes(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}
