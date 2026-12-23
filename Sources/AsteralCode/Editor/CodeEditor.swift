import AppKit
import AsteralBrand
import SwiftUI

/// An open file: its text, whether it has unsaved edits, and whether the disk copy changed underneath.
@MainActor
final class EditorDocument: ObservableObject {
    let url: URL
    @Published var text: String = ""
    @Published private(set) var saved: String = ""
    @Published var conflict = false
    @Published var error: String?
    /// The last save didn't work: the text stays in the editor.
    @Published var saveError: String?
    let controller = EditorController()
    private var diskDate: Date?

    var dirty: Bool { text != saved }
    var language: Highlighter.Language? { Highlighter.language(for: url) }

    init(url: URL) {
        self.url = url
        load()
    }

    func load() {
        do {
            let data = try Data(contentsOf: url)
            if data.prefix(8192).contains(0) { error = "Binary file"; return }
            // Shown with replacement characters and saved again, the file would lose its original bytes.
            guard let t = String(data: data, encoding: .utf8) else { error = "This file isn't UTF-8 text, so it can't be edited here."; return }
            text = t; saved = t
            diskDate = Self.mtime(url)
            conflict = false
            error = nil
            saveError = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Called when the agent (or anything) may have changed files.
    func refreshFromDisk() {
        guard let now = Self.mtime(url), now != diskDate else { return }
        if dirty { conflict = true } else { load() }
    }

    /// Saves the text; false when it didn't. A file that changed on disk since it was read is only replaced when asked.
    @discardableResult
    func save(overwrite: Bool = false) -> Bool {
        guard error == nil else { return false }
        if !overwrite, let now = Self.mtime(url), now != diskDate { conflict = true; return false }
        do {
            // Through a link to the real file, keeping its permissions (an executable script stays one).
            let data = Data(text.utf8), target = url.resolvingSymlinksInPath()
            let mode = (try? FileManager.default.attributesOfItem(atPath: target.path))?[.posixPermissions]
            try data.write(to: target, options: .atomic)
            if let mode { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
            saved = text
            diskDate = Self.mtime(url)
            conflict = false
            saveError = nil
            return true
        } catch {
            saveError = "Couldn't save: \(error.localizedDescription)"
            return false
        }
    }

    static func mtime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}

/// Native code editor: NSTextView with line numbers, syntax highlighting, find bar, undo,
/// ghost-text autocomplete and ⌘K inline edit.
struct CodeEditor: NSViewRepresentable {
    /// Fully flexible: take whatever width and height the layout offers (otherwise AppKit reports the content's
    /// width as a minimum and the side pane grows wider than the window).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: proposal.height ?? 240)
    }

    @ObservedObject var document: EditorDocument
    var fontSize: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 stack, built by hand so the view can draw ghost text.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let tv = GhostTextView(frame: .zero, textContainer: container)
        tv.controller = document.controller
        document.controller.textView = tv
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = true
        tv.backgroundColor = NSColor(Palette.surface)
        tv.insertionPointColor = NSColor(Palette.lilacStrong)
        tv.selectedTextAttributes = [.backgroundColor: NSColor(Palette.selection)]
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.font = font
        tv.string = document.text
        context.coordinator.highlight(tv)

        let scroll = NSScrollView()
        // Since macOS 14 views don't clip by default; without this the gutter's edge line draws up through the tabs.
        scroll.clipsToBounds = true
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        let ruler = LineNumberRuler(textView: tv)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? GhostTextView else { return }
        context.coordinator.parent = self
        if tv.string != document.text {
            let selection = tv.selectedRanges
            tv.string = document.text
            tv.selectedRanges = selection.filter { NSMaxRange($0.rangeValue) <= (tv.string as NSString).length }
            context.coordinator.highlight(tv)
        }
        if tv.font?.pointSize != fontSize { tv.font = font; context.coordinator.highlight(tv) }
        scroll.verticalRulerView?.needsDisplay = true
    }

    private var font: NSFont { NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        private var pending: DispatchWorkItem?

        init(_ parent: CodeEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? GhostTextView else { return }
            parent.document.text = tv.string
            tv.ghost = nil
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak tv] in
                guard let self, let tv else { return }
                MainActor.assumeIsolated { self.highlight(tv) }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
            tv.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            parent.document.controller.textChanged()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = notification.object as? GhostTextView else { return }
            if tv.ghost != nil, !tv.ghostAnchorValid { tv.ghost = nil }
        }

        /// Return keeps indentation, Tab accepts a suggestion (or indents), Escape dismisses it.
        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            let gv = tv as? GhostTextView
            if selector == #selector(NSResponder.insertTab(_:)) {
                if let ghost = gv?.ghost, !ghost.isEmpty {
                    gv?.ghost = nil
                    tv.insertText(ghost, replacementRange: tv.selectedRange())
                    return true
                }
                tv.insertText("    ", replacementRange: tv.selectedRange())
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)), gv?.ghost != nil {
                gv?.ghost = nil
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                gv?.ghost = nil
                let ns = tv.string as NSString
                let lineRange = ns.lineRange(for: NSRange(location: tv.selectedRange().location, length: 0))
                let line = ns.substring(with: lineRange)
                var indent = String(line.prefix { $0 == " " || $0 == "\t" })
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasSuffix("{") || trimmed.hasSuffix("(") || trimmed.hasSuffix("[") || trimmed.hasSuffix(":") { indent += "    " }
                tv.insertText("\n" + indent, replacementRange: tv.selectedRange())
                return true
            }
            return false
        }

        func highlight(_ tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let font = NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            Highlighter.apply(to: storage, language: parent.document.language, font: font)
            tv.typingAttributes = [.font: font, .foregroundColor: Highlighter.plain]
        }
    }
}

/// Lets SwiftUI talk to the AppKit editor: selection, edits, navigation and suggestions.
@MainActor
final class EditorController: ObservableObject {
    weak var textView: GhostTextView?
    /// Set by ⌘K; the editor area shows the inline-edit bar for this range.
    @Published var inlineEditRange: NSRange?
    var onTextChanged: (() -> Void)?

    func textChanged() { onTextChanged?() }

    /// The selection, or the current line when nothing is selected.
    func targetRange() -> NSRange {
        guard let tv = textView else { return NSRange(location: 0, length: 0) }
        let sel = tv.selectedRange()
        if sel.length > 0 { return (tv.string as NSString).lineRange(for: sel) }
        return (tv.string as NSString).lineRange(for: NSRange(location: sel.location, length: 0))
    }

    func text(in range: NSRange) -> String {
        guard let tv = textView, NSMaxRange(range) <= (tv.string as NSString).length else { return "" }
        return (tv.string as NSString).substring(with: range)
    }

    /// An undoable replacement, as if typed.
    func replace(_ range: NSRange, with text: String) {
        guard let tv = textView, NSMaxRange(range) <= (tv.string as NSString).length else { return }
        if tv.shouldChangeText(in: range, replacementString: text) {
            tv.textStorage?.replaceCharacters(in: range, with: text)
            tv.didChangeText()
            tv.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
        }
    }

    func requestInlineEdit() { inlineEditRange = targetRange() }

    func goTo(line: Int) {
        guard let tv = textView else { return }
        let ns = tv.string as NSString
        var location = 0
        var current = 1
        while current < line, location < ns.length {
            location = NSMaxRange(ns.lineRange(for: NSRange(location: location, length: 0)))
            current += 1
        }
        let range = ns.lineRange(for: NSRange(location: min(location, ns.length), length: 0))
        tv.setSelectedRange(range)
        tv.scrollRangeToVisible(range)
        tv.window?.makeFirstResponder(tv)
    }

    /// Text before and after the caret, for completions.
    func caretContext(before: Int, after: Int) -> (prefix: String, suffix: String, lineRest: String)? {
        guard let tv = textView else { return nil }
        let sel = tv.selectedRange()
        guard sel.length == 0 else { return nil }
        let ns = tv.string as NSString
        let start = max(0, sel.location - before)
        let end = min(ns.length, sel.location + after)
        let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let rest = ns.substring(with: NSRange(location: sel.location, length: NSMaxRange(line) - sel.location))
        return (ns.substring(with: NSRange(location: start, length: sel.location - start)),
                ns.substring(with: NSRange(location: sel.location, length: end - sel.location)), rest)
    }

    func showGhost(_ text: String?, at location: Int) {
        guard let tv = textView, tv.selectedRange() == NSRange(location: location, length: 0) else { return }
        tv.ghostAnchor = location
        tv.ghost = (text?.isEmpty ?? true) ? nil : text
    }
}

/// NSTextView that draws an inline suggestion after the caret and opens inline edit on ⌘K.
final class GhostTextView: NSTextView {
    weak var controller: EditorController?
    var ghostAnchor = 0
    var ghost: String? { didSet { needsDisplay = true } }

    var ghostAnchorValid: Bool { selectedRange() == NSRange(location: ghostAnchor, length: 0) }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "k" {
            ghost = nil
            MainActor.assumeIsolated { controller?.requestInlineEdit() }
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ghost, ghostAnchorValid, let lm = layoutManager, let tc = textContainer else { return }
        let ns = string as NSString
        let origin = textContainerOrigin
        var caret = NSRect.zero
        if ghostAnchor < ns.length {
            let glyph = lm.glyphIndexForCharacter(at: ghostAnchor)
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let loc = lm.location(forGlyphAt: glyph)
            caret = NSRect(x: line.minX + loc.x, y: line.minY, width: 0, height: line.height)
        } else if !lm.extraLineFragmentRect.isEmpty {
            caret = lm.extraLineFragmentRect
            caret.size.width = 0
        } else if ns.length > 0 {
            let glyph = lm.glyphIndexForCharacter(at: ns.length - 1)
            let line = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let used = lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc)
            caret = NSRect(x: used.maxX, y: line.minY, width: 0, height: line.height)
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: Highlighter.comment.withAlphaComponent(0.85),
        ]
        let lineHeight = max(caret.height, lm.defaultLineHeight(for: font ?? .systemFont(ofSize: 12)))
        for (i, line) in ghost.components(separatedBy: "\n").enumerated() {
            let x = i == 0 ? origin.x + caret.minX : origin.x + tc.lineFragmentPadding
            let y = origin.y + caret.minY + CGFloat(i) * lineHeight
            (line as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
    }
}

/// Gutter with line numbers for a TextKit 1 text view.
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
        clipsToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(redraw), name: NSView.boundsDidChangeNotification,
                                               object: textView.enclosingScrollView?.contentView)
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func redraw() { needsDisplay = true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        NSColor(Palette.surface).setFill()
        bounds.fill()
        let ns = tv.string as NSString
        let visible = tv.visibleRect
        let glyphRange = lm.glyphRange(forBoundingRect: visible, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        var line = ns.substring(to: charRange.location).reduce(into: 1) { if $1 == "\n" { $0 += 1 } }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: max(9, (tv.font?.pointSize ?? 12) - 1.5), weight: .regular),
            .foregroundColor: Highlighter.lineNumber,
        ]
        let inset = tv.textContainerInset.height
        var index = charRange.location
        while index <= NSMaxRange(charRange) {
            let lineRange = ns.lineRange(for: NSRange(location: min(index, ns.length), length: 0))
            let glyph = lm.glyphIndexForCharacter(at: min(lineRange.location, max(0, ns.length - 1)))
            var rect = ns.length == 0 ? .zero : lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            rect.origin.y += inset - visible.minY
            let label = "\(line)" as NSString
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: rect.minY + (rect.height - size.height) / 2), withAttributes: attrs)
            line += 1
            if NSMaxRange(lineRange) <= index || NSMaxRange(lineRange) >= ns.length { break }
            index = NSMaxRange(lineRange)
        }
    }
}
