import AsteralBrand
import SwiftUI

@MainActor
final class ChatModel: ObservableObject {
    struct Turn: Identifiable {
        let id = UUID()
        let role: String
        var content: String
        var reasoning: String = ""
        var stats: String?
    }

    @Published var turns: [Turn] = []
    @Published var draft = ""
    @Published var streaming = false
    private var task: Task<Void, Never>?

    func send(base: String, key: String) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !streaming else { return }
        draft = ""
        turns.append(Turn(role: "user", content: text))
        turns.append(Turn(role: "assistant", content: ""))
        // Found again for each change: "Clear" can empty the list while an answer is still coming in.
        let id = turns[turns.count - 1].id
        func update(_ change: (inout Turn) -> Void) {
            if let i = turns.lastIndex(where: { $0.id == id }) { change(&turns[i]) }
        }
        let history: [[String: Any]] = turns.dropLast().map { ["role": $0.role, "content": $0.content] }
        streaming = true
        task = Task {
            defer { streaming = false }
            var request = URLRequest.json(URL(string: base + "/v1/chat/completions")!, body: [
                "model": Catalog.servedName, "messages": history, "stream": true,
                "stream_options": ["include_usage": true],
            ], headers: ["Authorization": "Bearer \(key)"])
            request.timeoutInterval = 3600
            let started = Date()
            var first: Date?
            var tokens = 0
            do {
                let (bytes, response) = try await Upstream.shared.bytesSession.bytes(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    var body = ""
                    for try await line in bytes.lines { body += line }
                    update { $0.content = "⚠︎ " + (Self.errorMessage(body) ?? "HTTP \(http.statusCode)") }
                    return
                }
                for try await line in bytes.lines {
                    guard line.hasPrefix("data: ") else { continue }
                    let payload = line.dropFirst(6)
                    if payload == "[DONE]" { break }
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
                    if let delta = ((obj["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any] {
                        if let r = delta["reasoning_content"] as? String, !r.isEmpty {
                            first = first ?? Date(); tokens += 1
                            update { $0.reasoning += r }
                        }
                        if let c = delta["content"] as? String, !c.isEmpty {
                            first = first ?? Date(); tokens += 1
                            update { $0.content += c }
                        }
                    }
                    if let timings = obj["timings"] as? [String: Any], let rate = timings["predicted_per_second"] as? Double {
                        update { $0.stats = String(format: "%.0f tok/s", rate) }
                    }
                }
                if let first, tokens > 1 {
                    let rate = String(format: "%.0f tok/s", Double(tokens) / max(0.01, Date().timeIntervalSince(first)))
                    update { if $0.stats == nil { $0.stats = rate } }
                }
                let ttft = first.map { String(format: " · first token %.1fs", $0.timeIntervalSince(started)) } ?? ""
                update { $0.stats = ($0.stats ?? "") + ttft }
            } catch {
                if !Task.isCancelled { update { $0.content += "\n⚠︎ \(error.localizedDescription)" } }
            }
        }
    }

    func stop() { task?.cancel() }
    func clear() { stop(); turns.removeAll() }

    private static func errorMessage(_ body: String) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let e = obj["error"] as? [String: Any] else { return nil }
        return e["message"] as? String
    }
}

struct ChatPage: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var settings: AppSettings
    @StateObject private var chat = ChatModel()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if chat.turns.isEmpty { emptyState }
                        ForEach(chat.turns) { turn in
                            TurnView(turn: turn, mood: moodFor(turn), effort: app.displayEffort, showNova: settings.showNova).id(turn.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                }
                .onChange(of: chat.turns.last?.content) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: chat.turns.last?.reasoning) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }

            Divider().overlay(Palette.hairline)
            HStack(alignment: .bottom, spacing: 10) {
                TextField(app.isReady ? "Message \(Catalog.displayName)" : "Start the engine to chat", text: $chat.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1...8)
                    .focused($focused)
                    .onSubmit { chat.send(base: settings.gatewayBase, key: settings.clientKey) }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(focused ? Palette.lilacStrong : Palette.hairline))
                if chat.streaming {
                    Button("Stop") { chat.stop() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Button("Send") { chat.send(base: settings.gatewayBase, key: settings.clientKey) }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!app.isReady || chat.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button { chat.clear() } label: { Image(systemName: "trash") }
                    .buttonStyle(SecondaryButtonStyle()).help("Clear conversation")
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.vertical, 14)
            .background(Palette.canvas)
        }
        .onAppear { focused = true }
    }

    private func moodFor(_ turn: ChatModel.Turn) -> NovaMood {
        guard chat.streaming, turn.id == chat.turns.last?.id else { return .ready }
        return turn.content.isEmpty ? .thinking : .answering(app.decodeRate ?? 40)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if settings.showNova { Nova(mood: app.isReady ? .ready : .napping, effort: app.displayEffort, size: 96) }
            Text(app.isReady ? "What should we work on?" : "Nova is napping").font(Typo.title).foregroundStyle(Palette.ink)
            Text(app.isReady ? "Chats go through the same gateway as your harnesses, with \(settings.effort.title) effort and auto-compaction."
                             : "Start the engine from the toolbar to begin.")
                .font(Typo.body).foregroundStyle(Palette.ink2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }
}

private struct TurnView: View {
    let turn: ChatModel.Turn
    let mood: NovaMood
    let effort: Effort
    let showNova: Bool
    @State private var showThinking = false

    var body: some View {
        if turn.role == "user" {
            HStack {
                Spacer(minLength: 120)
                Text(turn.content)
                    .font(Typo.body).foregroundStyle(Palette.onPastel).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.lilac))
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                if showNova { Nova(mood: mood, effort: effort, size: 30) }
                VStack(alignment: .leading, spacing: 8) {
                    if !turn.reasoning.isEmpty {
                        Button { showThinking.toggle() } label: {
                            Label(turn.content.isEmpty ? "Thinking…" : "Thought for \(turn.reasoning.split(separator: " ").count) words",
                                  systemImage: showThinking ? "chevron.down" : "chevron.right")
                                .font(Typo.caption.weight(.medium)).foregroundStyle(Palette.ink2)
                        }
                        .buttonStyle(.plain)
                        if showThinking {
                            Text(turn.reasoning).font(Typo.caption).foregroundStyle(Palette.ink2).textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.sidebar))
                        }
                    }
                    Text(markdown(turn.content.isEmpty && turn.reasoning.isEmpty ? "…" : turn.content))
                        .font(Typo.body).foregroundStyle(Palette.ink).textSelection(.enabled).lineSpacing(3)
                    if let stats = turn.stats {
                        Text(stats).font(Typo.caption).foregroundStyle(Palette.ink3).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
