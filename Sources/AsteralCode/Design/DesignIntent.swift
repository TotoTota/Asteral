import Foundation

/// Whether a message asks for something to be designed on the Design board: "design a landing page", "mock up a login
/// screen". Decks, documents and technical design ("design a database schema") stay in the chat.
enum DesignIntent {
    static func matches(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        func find(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        let ask = #"^((please|hey|hi)[, ]+)?((can|could|would) you |i want you to |i'd like you to |help me |let's )?(please )?"#
        guard find(ask + #"(re)?(design|mock ?up|wireframe|prototype|sketch) "#) else { return false }
        // Only the thing asked for decides, not what comes after "for", "with" or "that".
        let head = t.components(separatedBy: CharacterSet(charactersIn: ".,:;\n")).first ?? t
        let thing = [" for ", " with ", " that ", " which ", " to ", " about "].reduce(head) { $0.components(separatedBy: $1).first ?? $0 }
        func has(_ words: String) -> Bool { thing.range(of: "\\b(\(words))s?\\b", options: .regularExpression) != nil }
        if has("schema|database|api|architecture|algorithm|pipeline|experiment|study|protocol|class|module|function|process|strategy|curriculum|course|diet|workout|test|system") && !has("design system") { return false }
        return has("app|page|site|website|homepage|screen|ui|interface|dashboard|landing|poster|flyer|banner|card|post|onboarding|form|menu|widget|logo|icon|animation|wireframe|mockup|mock-up|prototype|one-pager|newsletter|invitation|portfolio|store|shop")
    }
}

extension CodeApp {
    /// Opens a new design from a chat's message. False when there's no design system to start from.
    @discardableResult
    func startDesign(_ prompt: String, files: [URL] = [], options: Int = 1) -> Bool {
        if systems.isEmpty { systems = DesignStore.loadSystems() }
        guard let system = NewDesignPanel.defaultSystem(systems) else { return false }
        switchMode(.design)
        newDesign(title: "", kind: DesignKind.infer(from: prompt), system: system, prompt: prompt, files: files, options: options)
        shell.reload(self)
        return true
    }
}
