import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

/// The canvas's Tokens panel: values that bypass the design system, each with a one-click swap to its token.
struct CanvasTokensPanel: View {
    let design: DesignProject
    let issues: [TokenLint.Issue]
    @ObservedObject var session: AgentSession
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Tokens").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                if issues.contains(where: { $0.suggestion != nil }) {
                    Button("Swap all") { swap(issues.filter { $0.suggestion != nil }) }.buttonStyle(SecondaryButtonStyle(height: 22))
                        .help("Replace every value with its closest token")
                }
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink3).help("Close")
                }
            }
            .padding(.leading, 14).padding(.trailing, 10).frame(height: 44)
            Divider().overlay(Palette.hairline)
            if issues.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal").font(.system(size: 22)).foregroundStyle(Palette.lilacStrong)
                    Text("Every color, spacing and font size uses the design system's tokens.")
                        .font(Typo.caption).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
                }
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(issues) { i in row(i) }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func row(_ i: TokenLint.Issue) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if i.kind == .color, let c = TokenLint.rgb(i.value) {
                RoundedRectangle(cornerRadius: 4).fill(Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255))
                    .frame(width: 16, height: 16).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.hairline))
            } else {
                Image(systemName: i.kind == .fontSize ? "textformat.size" : "arrow.left.and.right").font(.system(size: 11)).foregroundStyle(Palette.ink2).frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(i.property): \(i.value)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1)
                Text("\(i.kind.rawValue) · \(i.file):\(i.line)").font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
                if let s = i.suggestion {
                    Text("→ \(s)\(i.exact ? "" : " (closest)")").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.ink2).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if i.suggestion != nil {
                Button("Swap") { swap([i]) }.buttonStyle(SecondaryButtonStyle(height: 22)).help("Use the token instead of this value")
            }
        }
    }

    /// Edits go through the session, so they show in Changes, can be rewound, and the agent hears about them.
    private func swap(_ list: [TokenLint.Issue]) {
        for (file, group) in Dictionary(grouping: list, by: \.file) {
            let url = design.folder.appendingPathComponent(file)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let new = TokenLint.applied(group, to: text)
            guard new != text else { continue }
            session.userEdit(url, content: new, note: "The user replaced \(group.count) raw value\(group.count == 1 ? "" : "s") in \(file) with design tokens.")
        }
    }
}

/// The style guide's token editor: edit a value and every open design using the system updates live; exports
/// as CSS variables, JSON or a Tailwind config.
struct SystemTokenEditor: View {
    let system: DesignSystem
    @EnvironmentObject var app: CodeApp
    @State private var tokens = DesignTokens()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tokens").font(Typo.label).foregroundStyle(Palette.ink)
                Spacer()
                Menu {
                    Button("CSS variables (tokens.css)…") { export("tokens.css", tokens.css()) }
                    Button("JSON (tokens.json)…") { export("tokens.json", String(decoding: tokens.json(), as: UTF8.self)) }
                    Button("Tailwind config…") { export("tailwind.config.js", tokens.tailwind()) }
                } label: { Label("Export", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon).font(Typo.caption) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(Palette.ink2)
            }
            .padding(12)
            if system.builtIn {
                Text("Built-in systems are read-only. Make a new design system from this one to change its tokens.")
                    .font(.system(size: 10.5)).foregroundStyle(Palette.ink3).padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider().overlay(Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !tokens.color.isEmpty {
                        section("Color") {
                            ForEach(tokens.color.keys.sorted(by: DesignTokens.order), id: \.self) { k in colorRow(k) }
                        }
                    }
                    ForEach(["font", "text", "space", "radius", "shadow", "motion"], id: \.self) { g in
                        let map = values(g)
                        if !map.isEmpty {
                            section(g == "text" ? "Type scale" : g.capitalized) {
                                ForEach(map.keys.sorted(by: DesignTokens.order), id: \.self) { k in valueRow(g, k) }
                            }
                        }
                    }
                }
                .padding(12)
            }
            .disabled(system.builtIn)
        }
        .onAppear { tokens = DesignTokens.sync(system.folder) ?? DesignTokens() }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Typo.caption.weight(.semibold)).foregroundStyle(Palette.ink2)
            c()
        }
    }

    private func values(_ g: String) -> [String: String] {
        switch g {
        case "font": return tokens.font
        case "text": return tokens.text
        case "space": return tokens.space
        case "radius": return tokens.radius
        case "shadow": return tokens.shadow
        default: return tokens.motion
        }
    }

    private func colorRow(_ k: String) -> some View {
        HStack(spacing: 8) {
            ColorPicker("", selection: Binding(
                get: { Self.color(tokens.color[k]?.light ?? "#000000") },
                set: { c in tokens.color[k]?.light = Self.hex(c); save() }), supportsOpacity: false)
                .labelsHidden().help("Light")
            if tokens.color[k]?.dark != nil {
                ColorPicker("", selection: Binding(
                    get: { Self.color(tokens.color[k]?.dark ?? "#000000") },
                    set: { c in tokens.color[k]?.dark = Self.hex(c); save() }), supportsOpacity: false)
                    .labelsHidden().help("Dark")
            }
            Text(DesignTokens.variable("color", k)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink).lineLimit(1)
            Spacer(minLength: 4)
            Text(tokens.color[k]?.light ?? "").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.ink3)
        }
    }

    private func valueRow(_ g: String, _ k: String) -> some View {
        HStack(spacing: 8) {
            Text(DesignTokens.variable(g, k)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.ink).frame(width: 110, alignment: .leading).lineLimit(1)
            TextField("", text: Binding(get: { values(g)[k] ?? "" }, set: { v in setValue(g, k, v) }))
                .textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced))
                .onSubmit(save)
        }
    }

    private func setValue(_ g: String, _ k: String, _ v: String) {
        switch g {
        case "font": tokens.font[k] = v
        case "text": tokens.text[k] = v
        case "space": tokens.space[k] = v
        case "radius": tokens.radius[k] = v
        case "shadow": tokens.shadow[k] = v
        default: tokens.motion[k] = v
        }
    }

    private func save() {
        guard !system.builtIn else { return }
        DesignTokens.save(tokens, system: system, designs: DesignStore.loadDesigns())
    }

    private func export(_ name: String, _ text: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func color(_ hex: String) -> Color {
        guard let c = TokenLint.rgb(hex) else { return .black }
        return Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(round(n.redComponent * 255)), Int(round(n.greenComponent * 255)), Int(round(n.blueComponent * 255)))
    }
}
