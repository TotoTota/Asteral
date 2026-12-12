import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

/// Settings → General → Companion: pick a pet, or import one from an animation sheet.
struct PetPickerSection: View {
    @ObservedObject private var store = PetStore.shared
    @EnvironmentObject var settings: CodeSettings
    @State private var importing: PetDraft?
    @State private var error: String?

    private var builtIns: [(String, String)] {
        [("nova", "Nova")] + DuoCharacter.allCases.map { ("duo:" + $0.rawValue, $0.title) }
    }

    var body: some View {
        Section {
            Toggle("Floating companion: stays on top of every app and Space, so you see what the agent is doing while you're away", isOn: $settings.floatingCompanion)
            if settings.floatingCompanion {
                HStack {
                    Text("Size")
                    Slider(value: $settings.floatingSize, in: 36...200)
                    Text("\(Int(settings.floatingSize)) pt").font(Typo.caption.monospacedDigit()).foregroundStyle(Palette.ink2).frame(width: 46, alignment: .trailing)
                }
                Toggle("Show what it's doing beside it", isOn: $settings.floatingStatus)
                Toggle("Only while Asteral Code is in the background", isOn: $settings.floatingOnlyInBackground)
                Button("Put it back in the corner") { FloatingCompanion.shared.resetPosition() }.buttonStyle(PlainLinkStyle())
            }
            Toggle("Also show it inside the app (conversation, sidebar)", isOn: $settings.showNova)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(builtIns, id: \.0) { id, name in tile(id: id, name: name, removable: false) }
                ForEach(store.custom, id: \.id) { p in tile(id: "custom:" + p.id, name: p.manifest.name, removable: true) }
            }
            .padding(.vertical, 4)
            HStack {
                Button("Import animation sheet…") { pick() }.buttonStyle(SecondaryButtonStyle(height: 26))
                if let error { Text(error).font(Typo.caption).foregroundStyle(Palette.roseInk) }
            }
        } header: { Text("Companion") } footer: {
            Text("The companion shows what the agent is doing across all open sessions: thinking, working, needs you, done, errors, and sleeping while the engine is off. Drag the floating one anywhere, click it to jump to the session, right-click for size and options. Import a PNG sheet of equal frames with one row per state (any order; you map the rows), or a folder with the image and a pet.json. Imported pets are kept in data/code/pets.")
                .font(Typo.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(item: $importing) { draft in PetImportSheet(draft: draft) }
    }

    private func tile(id: String, name: String, removable: Bool) -> some View {
        let selected = store.selection == id
        return Button { store.selection = id } label: {
            VStack(spacing: 6) {
                PetView(mood: .ready, size: 48, override: id)
                Text(name).font(Typo.caption).foregroundStyle(Palette.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Palette.selection : Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Palette.lilacStrong : Palette.hairline, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if removable {
                Button("Remove \(name)", role: .destructive) { store.remove(String(id.dropFirst(7))) }
            }
        }
        .help(removable ? "\(name) · right-click to remove" : name)
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP, .folder]
        panel.message = "Choose an animation sheet (or a folder with the sheet and pet.json)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let (cg, manifest) = try PetImport.open(url)
            let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " ").capitalized
            error = nil
            importing = PetDraft(image: cg, manifest: manifest ?? PetImport.guess(cg, name: name))
        } catch let e {
            error = e.localizedDescription
        }
    }
}

struct PetDraft: Identifiable {
    let id = UUID()
    let image: CGImage
    var manifest: PetManifest
}

/// Map the sheet's rows to states, check the frames, preview, and save.
struct PetImportSheet: View {
    @State var draft: PetDraft
    @Environment(\.dismiss) private var dismiss
    @State private var previewState: PetState = .idle
    @State private var saveError: String?

    private var m: PetManifest { draft.manifest }
    private var problem: String? { PetImport.problem(m, draft.image) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import a pet").font(Typo.title).foregroundStyle(Palette.ink)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 10) {
                    preview
                    Picker("", selection: $previewState) {
                        ForEach(PetState.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 180)
                    sheetThumbnail
                }
                Form {
                    TextField("Name", text: $draft.manifest.name)
                    Stepper("Frame width: \(m.frameWidth) px", value: $draft.manifest.frameWidth, in: 1...PetImport.maxPixels)
                    Stepper("Frame height: \(m.frameHeight) px", value: $draft.manifest.frameHeight, in: 1...PetImport.maxPixels)
                    Stepper("Speed: \(Int(m.fps)) frames/s", value: $draft.manifest.fps, in: 1...60)
                    Toggle("Pixel art (sharp scaling)", isOn: Binding(get: { m.pixelArt ?? false }, set: { draft.manifest.pixelArt = $0 }))
                    Section("Rows") {
                        ForEach(PetState.allCases) { state in stripRow(state) }
                    }
                }
                .formStyle(.grouped).scrollContentBackground(.hidden)
                .frame(width: 420, height: 420)
            }
            HStack {
                if let p = problem ?? saveError { Text(p).font(Typo.caption).foregroundStyle(Palette.roseInk) }
                else { Text("Sheet: \(draft.image.width) × \(draft.image.height) px").font(Typo.caption).foregroundStyle(Palette.ink3) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle(height: 28)).keyboardShortcut(.cancelAction)
                Button("Use this pet") { save() }.buttonStyle(PrimaryButtonStyle(height: 28)).keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || m.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 700)
        .background(Palette.canvas)
    }

    @ViewBuilder private var preview: some View {
        let frames = problem == nil ? (PetImport.cut(draft.image, m)[previewState] ?? PetImport.cut(draft.image, m)[.idle] ?? []) : []
        let strip = m.animations[previewState.rawValue] ?? m.animations["idle"]
        SpritePlayer(frames: frames, fps: strip?.fps ?? m.fps, pixelArt: m.pixelArt ?? false, size: 150)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline))
    }

    private var sheetThumbnail: some View {
        Image(decorative: draft.image, scale: 1).interpolation(m.pixelArt ?? false ? .none : .high)
            .resizable().scaledToFit().frame(maxWidth: 180, maxHeight: 140)
            .overlay(GeometryReader { g in
                // The frame grid, so you can see how the sheet will be cut.
                let sx = g.size.width / CGFloat(draft.image.width), sy = g.size.height / CGFloat(draft.image.height)
                Path { p in
                    var x = 0
                    while x <= draft.image.width { p.move(to: CGPoint(x: CGFloat(x) * sx, y: 0)); p.addLine(to: CGPoint(x: CGFloat(x) * sx, y: g.size.height)); x += max(1, m.frameWidth) }
                    var y = 0
                    while y <= draft.image.height { p.move(to: CGPoint(x: 0, y: CGFloat(y) * sy)); p.addLine(to: CGPoint(x: g.size.width, y: CGFloat(y) * sy)); y += max(1, m.frameHeight) }
                }
                .stroke(Palette.lilacStrong.opacity(0.8), lineWidth: 0.5)
            })
            .background(Palette.sidebar)
    }

    private func stripRow(_ state: PetState) -> some View {
        let on = Binding<Bool>(
            get: { draft.manifest.animations[state.rawValue] != nil },
            set: { v in draft.manifest.animations[state.rawValue] = v ? .init(row: 0, frames: max(1, draft.image.width / max(1, m.frameWidth)), column: nil, fps: nil) : nil })
        let row = Binding<Int>(get: { (draft.manifest.animations[state.rawValue]?.row ?? 0) + 1 },
                               set: { draft.manifest.animations[state.rawValue]?.row = max(0, $0 - 1) })
        let frames = Binding<Int>(get: { draft.manifest.animations[state.rawValue]?.frames ?? 1 },
                                  set: { draft.manifest.animations[state.rawValue]?.frames = max(1, $0) })
        return HStack {
            Toggle(state.title, isOn: on).disabled(state == .idle).frame(width: 150, alignment: .leading)
            if on.wrappedValue {
                Stepper("Row \(row.wrappedValue)", value: row, in: 1...max(1, draft.image.height / max(1, m.frameHeight)))
                Stepper("\(frames.wrappedValue) frames", value: frames, in: 1...max(1, draft.image.width / max(1, m.frameWidth)))
            } else {
                Text("uses Idle").font(Typo.caption).foregroundStyle(Palette.ink3)
            }
        }
    }

    private func save() {
        var manifest = m
        manifest.name = manifest.name.trimmingCharacters(in: .whitespaces)
        do {
            try PetStore.shared.install(sheet: draft.image, manifest: manifest)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
