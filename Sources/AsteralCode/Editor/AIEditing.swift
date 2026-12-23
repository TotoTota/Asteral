import AppKit
import AsteralBrand
import SwiftUI

/// ⌘K: rewrite the selected lines from an instruction, then review the change inline before keeping it.
@MainActor
final class InlineEditor: ObservableObject {
    enum Phase: Equatable { case composing, generating, review(String), failed(String) }

    @Published var phase: Phase = .composing
    @Published var instruction = ""
    @Published var effort: Effort = .low
    let range: NSRange
    let original: String
    private var task: Task<Void, Never>?

    /// Where the original lines are now: in place, or at the one other spot that has them.
    func currentRange(in text: String) -> NSRange? {
        let ns = text as NSString
        if NSMaxRange(range) <= ns.length, ns.substring(with: range) == original { return range }
        guard !original.isEmpty else { return nil }
        let first = ns.range(of: original)
        guard first.location != NSNotFound, ns.range(of: original, options: .backwards) == first else { return nil }
        return first
    }

    init(range: NSRange, original: String) {
        self.range = range
        self.original = original
    }

    static let system = """
    You edit one selected region of a source file. Reply with ONLY the replacement for the selection: complete lines, \
    the file's indentation style, no code fences, no explanation. Change only what the instruction asks; keep the rest of \
    the selection as it is. The result must fit with the code before and after it.
    """

    func generate(client: LLMClient, document: EditorDocument) {
        let text = document.text as NSString
        guard NSMaxRange(range) <= text.length, !instruction.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let before = Self.lastLines(text.substring(to: range.location), 80)
        let after = Self.firstLines(text.substring(from: NSMaxRange(range)), 40)
        let user = """
        File: \(document.url.lastPathComponent) (\(document.language?.name ?? "plain text"))

        Code before the selection:
        ```
        \(before)
        ```

        SELECTION (replace this):
        ```
        \(original)
        ```

        Code after the selection:
        ```
        \(after)
        ```

        Instruction: \(instruction)
        """
        phase = .generating
        let effort = effort.rawValue
        task = Task {
            do {
                var out = try await client.complete(system: Self.system, user: user, effort: effort, maxTokens: 4096)
                out = Self.stripFences(out)
                if original.hasSuffix("\n") && !out.hasSuffix("\n") { out += "\n" }
                phase = out.isEmpty ? .failed("The model returned nothing. Try rephrasing.") : .review(out)
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }

    func cancel() { task?.cancel() }

    nonisolated static func stripFences(_ s: String) -> String {
        var lines = s.components(separatedBy: "\n")
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeFirst() }
        if let last = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
           last.trimmingCharacters(in: .whitespaces) == "```", let i = lines.lastIndex(of: last) { lines.removeSubrange(i...) }
        return lines.joined(separator: "\n")
    }

    nonisolated static func lastLines(_ s: String, _ n: Int) -> String { s.components(separatedBy: "\n").suffix(n).joined(separator: "\n") }
    nonisolated static func firstLines(_ s: String, _ n: Int) -> String { s.components(separatedBy: "\n").prefix(n).joined(separator: "\n") }
}

/// The bar shown over the editor while an inline edit is open.
struct InlineEditBar: View {
    @ObservedObject var edit: InlineEditor
    let generate: () -> Void
    let accept: (String) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Palette.lilacStrong)
                TextField("Describe the change to the selected lines", text: $edit.instruction)
                    .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Palette.ink)
                    .focused($focused)
                    .onSubmit { if case .review(let r) = edit.phase { accept(r) } else { generate() } }
                Picker("", selection: $edit.effort) {
                    Text("Low").tag(Effort.low)
                    Text("Medium").tag(Effort.medium)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 120)
                Button { close() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Palette.ink3)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            switch edit.phase {
            case .composing:
                Text("⏎ generate · esc close · selection: \(edit.original.components(separatedBy: "\n").filter { !$0.isEmpty }.count) lines")
                    .font(Typo.caption).foregroundStyle(Palette.ink3)
            case .generating:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Writing…").font(Typo.caption).foregroundStyle(Palette.ink2) }
            case .failed(let message):
                Text(message).font(Typo.caption).foregroundStyle(Palette.roseInk)
            case .review(let result):
                ScrollView { DiffView(lines: LineDiff.diff(old: edit.original, new: result, context: 2)) }
                    .frame(maxHeight: 260)
                HStack(spacing: 8) {
                    Text("⏎ keep · esc discard").font(Typo.caption).foregroundStyle(Palette.ink3)
                    Spacer()
                    Button("Retry") { generate() }.buttonStyle(SecondaryButtonStyle(height: 24))
                    Button("Discard") { close() }.buttonStyle(SecondaryButtonStyle(height: 24))
                    Button("Keep") { accept(result) }.buttonStyle(PrimaryButtonStyle(height: 24))
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.lilacStrong))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .padding(10)
        .onAppear { focused = true }
    }
}

/// Tab autocomplete: after a short pause, asks the model for the rest of the line (or a few lines) and shows it as
/// ghost text. It never runs while an agent is working, so the two don't compete for the engine.
@MainActor
final class Autocompleter {
    private var task: Task<Void, Never>?

    static let system = """
    You are a code completion engine. The user's file is given with a <CURSOR> marker. Reply with only the text to insert \
    at <CURSOR>: usually the rest of the current line, at most a few lines when a block is obviously starting. No code \
    fences, no explanation, and never repeat text that is already before or after the cursor. If there is nothing useful \
    to add, reply with nothing.
    """

    func cancel() { task?.cancel(); task = nil }

    func schedule(document: EditorDocument, client: LLMClient, canRun: @escaping () -> Bool) {
        cancel()
        task = Task { [weak document] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, let document, canRun(),
                  let tv = document.controller.textView,
                  let ctx = document.controller.caretContext(before: 3000, after: 1200) else { return }
            // Only at the end of a line (or before closing brackets), where ghost text doesn't cover code.
            let rest = ctx.lineRest.trimmingCharacters(in: .whitespacesAndNewlines)
            guard rest.isEmpty || rest.allSatisfy({ ")]};,".contains($0) }) else { return }
            let currentLine = ctx.prefix.components(separatedBy: "\n").last ?? ""
            let previousLines = ctx.prefix.components(separatedBy: "\n").suffix(3).joined()
            guard !previousLines.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let anchor = tv.selectedRange().location
            let user = "File: \(document.url.lastPathComponent) (\(document.language?.name ?? "text"))\n\n\(ctx.prefix)<CURSOR>\(ctx.suffix)"
            guard let raw = try? await client.complete(system: Self.system, user: user, effort: "none", maxTokens: 96),
                  !Task.isCancelled, canRun() else { return }
            let suggestion = Self.clean(raw, currentLine: currentLine, suffix: ctx.suffix)
            document.controller.showGhost(suggestion, at: anchor)
        }
    }

    nonisolated static func clean(_ raw: String, currentLine: String, suffix: String) -> String {
        var s = InlineEditor.stripFences(raw).replacingOccurrences(of: "<CURSOR>", with: "")
        // Models sometimes repeat the line typed so far.
        let typed = currentLine.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, s.trimmingCharacters(in: .whitespaces).hasPrefix(typed) {
            s = String(s.trimmingCharacters(in: .whitespaces).dropFirst(typed.count))
        }
        // Drop trailing text that already follows the cursor.
        let next = suffix.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? ""
        if !next.isEmpty, s.hasSuffix(next) { s = String(s.dropLast(next.count)) }
        let lines = s.components(separatedBy: "\n").prefix(6)
        s = lines.joined(separator: "\n")
        while s.hasSuffix("\n") { s.removeLast() }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : s
    }
}
