import AppKit
import AsteralBrand
import SwiftUI
import UniformTypeIdentifiers

/// Customize > Skills: every skill with an On/Off switch, Open, Show in Finder and Remove; Import… a folder or .zip
/// with a SKILL.md, a blank New skill, or Create with Nova (the skill-creator skill interviews you, then writes it).
struct SkillsSettings: View {
    @EnvironmentObject var app: CodeApp
    @State private var skills: [CoworkSkill] = []
    @State private var disabled: Set<String> = []
    @State private var removing: CoworkSkill?
    @State private var askIdea = false
    @State private var idea = ""
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text("How Nova does a kind of work, in Code, Cowork and Design. It loads a skill when a request needs it, or use one yourself: type / and its name in the box (or pick it from the book button), then what to do. Turn a skill off to hide it from Nova and the / menu.")
                    .font(Typo.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Menu {
                    Button("Create with Nova…") { idea = ""; askIdea = true }
                    Button("Blank skill") {
                        let file = CoworkSkills.create(named: "my-skill")
                        reload()
                        NSWorkspace.shared.open(file)
                    }
                } label: {
                    Text("New skill").font(Typo.label).foregroundStyle(Palette.onPastel)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.lilac))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                Button("Import…") { importSkill() }.buttonStyle(SecondaryButtonStyle(height: 28))
                    .help("A folder with a SKILL.md, or a .zip containing one")
            }
            if let message {
                HStack(spacing: 8) {
                    Text(message).font(Typo.caption).foregroundStyle(Palette.ink2)
                    Spacer()
                    Button { self.message = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.ink3)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.sidebar))
            }
            VStack(spacing: 0) {
                ForEach(skills) { k in row(k) }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 6) {
                Text("Skills are in data/code/cowork/skills. The deck theme (colors and font) is skills/pptx/theme.json.")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([CoworkSkills.folder]) }
                    .buttonStyle(PlainLinkStyle()).font(Typo.caption)
            }
        }
        .onAppear(perform: reload)
        .alert("Create a skill with Nova", isPresented: $askIdea) {
            TextField("For example: weekly status reports", text: $idea)
            Button("Start") { app.startSkillCreator(idea: idea) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Say what the skill is for. Nova asks a few questions, then writes it to your skills.")
        }
        .confirmationDialog("Remove \(removing?.name ?? "this skill")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let k = removing {
                    do { try CoworkSkills.remove(k); message = "\(k.name) is in the Trash." } catch { message = error.localizedDescription }
                }
                removing = nil
                reload()
            }
        } message: {
            Text("Its folder goes to the Trash, so you can put it back from there.")
        }
    }

    private func row(_ k: CoworkSkill) -> some View {
        let on = !disabled.contains(k.name.lowercased())
        return HStack(spacing: 10) {
            Image(systemName: k.builtIn ? "book.closed" : "book.closed.fill").foregroundStyle(on ? Palette.ink2 : Palette.ink3).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(k.name).font(Typo.label).foregroundStyle(on ? Palette.ink : Palette.ink3)
                    Text(k.builtIn ? "Built in" : "Yours").font(.system(size: 10.5)).foregroundStyle(Palette.ink3)
                }
                Text(k.description.isEmpty ? "No description: add one to its SKILL.md so Nova knows when to load it." : k.description)
                    .font(Typo.caption).foregroundStyle(Palette.ink3).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Open") { NSWorkspace.shared.open(k.folder.appendingPathComponent("SKILL.md")) }
                .buttonStyle(SecondaryButtonStyle(height: 24)).help("Edit its SKILL.md")
            Menu {
                Button("Use in a new message") { use(k) }.disabled(!on)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([k.folder]) }
                if !k.builtIn {
                    Divider()
                    Button("Remove…", role: .destructive) { removing = k }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink2)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More")
            Toggle("", isOn: Binding(get: { on }, set: { v in SkillPrefs.setEnabled(k.name, v); disabled = SkillPrefs.disabled }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .help(on ? "On: Nova can load it, and it's in the / menu" : "Off: hidden from Nova and the / menu")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func reload() {
        skills = CoworkSkills.all()
        disabled = SkillPrefs.disabled
    }

    /// Opens Code with `/name ` in the box of the current session.
    private func use(_ k: CoworkSkill) {
        app.switchMode(.code)
        if let s = app.current { s.draft = "/\(k.name) " + s.draft }
        else { message = "Open a project in Code, then type /\(k.name) in the box." }
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, .zip, UTType(filenameExtension: "skill") ?? .zip]
        panel.prompt = "Import"
        panel.message = "Choose a skill folder (with a SKILL.md) or a .zip containing one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = try CoworkSkills.importSkill(from: url)
            message = "Imported \(name). It's on: type /\(name) in the box to use it."
        } catch {
            message = error.localizedDescription
        }
        reload()
    }
}

extension CodeApp {
    /// "Create with Nova": a Cowork chat in the skills folder that runs the skill-creator skill.
    func startSkillCreator(idea: String) {
        switchMode(.cowork)
        var r = SessionRecord(project: CoworkSkills.folder.path)
        r.purpose = "cowork"
        r.mode = .acceptEdits // it writes only its own SKILL.md, inside the skills folder
        r.effort = settings.defaultEffort
        r.title = "New skill"
        r.cowork = CoworkOptions()
        SessionStore.save(r)
        let s = liveSession(r)
        coworkCurrent = s
        coworkPage = nil
        let t = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        s.send("/\(SkillCreator.name) " + (t.isEmpty ? "Help me create a new skill." : "I want a skill for: \(t)"))
        reloadCowork()
    }
}
