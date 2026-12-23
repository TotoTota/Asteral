import AsteralBrand
import SwiftUI

/// What Asteral learned about how you like to work: Asteral keeps the list (data/learning) and adds it to every
/// request; here you can read, correct, switch off, add and forget.
struct MemoryClient {
    struct Item: Codable, Identifiable, Equatable { var id: String; var text: String; var evidence: String; var enabled: Bool }
    struct Answer: Codable { var on: Bool; var preferences: [Item] }
    let engine: EngineConnection

    @MainActor private func call(_ body: [String: Any]?) async throws -> Answer {
        var r = engine.authorized(engine.base.appendingPathComponent("asteral/learning"))
        r.timeoutInterval = 5
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, res) = try await Net.session.data(for: r)
        guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Answer.self, from: data)
    }
    @MainActor func load() async throws -> Answer { try await call(nil) }
    @MainActor func save(_ i: Item) async throws -> Answer { try await call(["action": "save", "id": i.id, "text": i.text, "enabled": i.enabled]) }
    @MainActor func add(_ text: String) async throws -> Answer { try await call(["action": "add", "text": text]) }
    @MainActor func remove(_ id: String) async throws -> Answer { try await call(["action": "remove", "id": id]) }
}

struct MemorySettings: View {
    @EnvironmentObject var engine: EngineConnection
    @State private var answer: MemoryClient.Answer?
    @State private var problem: String?
    @State private var new = ""

    var body: some View {
        Form {
            if let answer {
                Section {
                    if answer.preferences.isEmpty { Text("Nothing yet. When Asteral notices something you prefer, it shows up here.").foregroundStyle(Palette.ink2) }
                    ForEach(answer.preferences) { p in
                        MemoryRow(item: p, save: { i in act { try await $0.save(i) } }, remove: { act { try await $0.remove(p.id) } })
                    }
                    HStack {
                        TextField("Add something to remember", text: $new, prompt: Text("Answer in French when I write in French")).onSubmit(add)
                        Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("What Nova knows about how you work") } footer: {
                    Text(answer.on ? "Every chat gets the ones that are on. They stay on this Mac, in Asteral's folder." : "Learning is off in Asteral's Settings, so none of these are used right now.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Text(problem ?? "Reading…").foregroundStyle(Palette.ink2)
                    if problem != nil, !engine.asteralRunning { Button("Start Asteral") { engine.startAsteral() } }
                }
            }
            Section("For one project") {
                Text("Write lasting instructions for a project in its ASTERAL.md: type # and a note in any code session.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .task(id: engine.asteralRunning) { act { try await $0.load() } }
    }

    private func add() {
        let t = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        new = ""
        act { try await $0.add(t) }
    }

    private func act(_ f: @escaping @MainActor (MemoryClient) async throws -> MemoryClient.Answer) {
        Task {
            do { answer = try await f(MemoryClient(engine: engine)); problem = nil }
            catch { answer = nil; problem = engine.asteralRunning ? "This version of Asteral can't show its memory here. Update Asteral, or open its Settings." : "Asteral keeps the memory, and it isn't open." }
        }
    }
}

private struct MemoryRow: View {
    @State var item: MemoryClient.Item
    let save: (MemoryClient.Item) -> Void
    let remove: () -> Void
    @State private var editing = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Toggle("", isOn: Binding(get: { item.enabled }, set: { item.enabled = $0; save(item) })).labelsHidden().accessibilityLabel("Use this")
            VStack(alignment: .leading, spacing: 2) {
                if editing { TextField("", text: $item.text).labelsHidden().onSubmit { editing = false; save(item) } }
                else { Text(item.text).foregroundStyle(item.enabled ? Palette.ink : Palette.ink3) }
                if !item.evidence.isEmpty { Text(item.evidence).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 6)
            Button { if editing { save(item) }; editing.toggle() } label: { Image(systemName: editing ? "checkmark" : "pencil") }.buttonStyle(.plain).help(editing ? "Save" : "Edit")
            Button(action: remove) { Image(systemName: "trash") }.buttonStyle(.plain).help("Forget this")
        }
    }
}
