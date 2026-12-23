import AppKit
import CryptoKit
import Foundation
import PDFKit
import WebKit

/// Cowork: knowledge work on the user's files (documents, spreadsheets, decks), on the same model and agent core.
/// The user describes an outcome and picks a folder; the agent plans, works through it, and every change it makes
/// is listed for review with Keep and Undo.
struct CoworkOptions: Codable, Equatable {
    /// Full web access for this task: search, connectors (MCP) and Nova's browser; off by default.
    var web = false
    /// Web search, reading pages and connectors, without the browser (nil: a chat from before there was search).
    var search: Bool?
    /// The work type an older chat was made from (only its icon is still used); nil for tasks.
    var template: String?
    /// Results the user hasn't looked at yet.
    var unseen = false
    /// Changes the user kept (by time); they leave the review list.
    var kept: [Double] = []
    /// Older work chats: what the user described when creating the chat.
    var brief: String?
    /// A task (plan, approval, steps in fresh contexts, notes) rather than an older work chat.
    var staged = false
    /// The user approved the plan.
    var approved = false
    /// The task's text while it waits for the engine (queued behind another task).
    var queued: String?
    /// Routine steps run at Medium (planning and the check stay at the task's effort).
    var fasterSteps = false
    /// "Just start": the plan is approved as soon as it's written (deleting still asks).
    var autoApprove = false

    /// One conversation for questions and work: Nova decides whether a message needs steps.
    var flow = false
    /// The user agreed to changes in files they already had (a plan they approved, or "Just start").
    var consent = false

    init(web: Bool = false, search: Bool? = nil, template: String? = nil, unseen: Bool = false, brief: String? = nil, staged: Bool = false, flow: Bool = false) {
        self.search = search; self.flow = flow
        self.web = web; self.template = template; self.unseen = unseen; self.brief = brief; self.staged = staged
    }

    enum CodingKeys: String, CodingKey { case web, search, flow, consent, template, unseen, kept, brief, staged, approved, queued, fasterSteps, autoApprove }

    /// Every field may be missing (records from older versions).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        web = (try? c.decodeIfPresent(Bool.self, forKey: .web)) ?? false
        search = try? c.decodeIfPresent(Bool.self, forKey: .search)
        flow = (try? c.decodeIfPresent(Bool.self, forKey: .flow)) ?? false
        consent = (try? c.decodeIfPresent(Bool.self, forKey: .consent)) ?? false
        template = try? c.decodeIfPresent(String.self, forKey: .template)
        unseen = (try? c.decodeIfPresent(Bool.self, forKey: .unseen)) ?? false
        kept = (try? c.decodeIfPresent([Double].self, forKey: .kept)) ?? []
        brief = try? c.decodeIfPresent(String.self, forKey: .brief)
        staged = (try? c.decodeIfPresent(Bool.self, forKey: .staged)) ?? false
        approved = (try? c.decodeIfPresent(Bool.self, forKey: .approved)) ?? false
        queued = try? c.decodeIfPresent(String.self, forKey: .queued)
        fasterSteps = (try? c.decodeIfPresent(Bool.self, forKey: .fasterSteps)) ?? false
        autoApprove = (try? c.decodeIfPresent(Bool.self, forKey: .autoApprove)) ?? false
    }
}

enum CoworkPrompt {
    static func build(folder: URL, web: Bool, brief: String? = nil, staged: Bool = false, chat: Bool = false, flow: Bool = false) -> String {
        let ws = Workspace(root: folder)
        if chat {
            return """
            You are Nova, chatting with the user on their Mac. Answer directly and conversationally: short when the \
            question is short, structured when it needs it, in the user's language. When the user adds a document, \
            its text is in their message under "[Attached document: name]"; images come as images. Use what's there and \
            say when something isn't. Never invent facts. You can't change files in a chat: for work on files (sorting, \
            writing documents, several steps) suggest a Cowork task.
            """
        }
        let look = staged
            ? "List and search the folder with find (its layout, file names, or words inside documents) and read with read_document (Word, Excel, PowerPoint, PDF, Markdown, CSV and text, in chunks)."
            : "List the folder and read the documents that matter (read_document converts Word, Excel, PowerPoint, PDF, Markdown and CSV to text in chunks; search_documents finds things across all files)."
        let edit = staged ? " edit_document changes part of a Markdown, CSV or text file." : ""
        var parts = ["""
        You are Asteral Cowork, a careful assistant for knowledge work on the user's files on their Mac: documents, \
        spreadsheets, presentations, PDFs and notes in one folder. You finish tasks end to end.

        \(flow ? """
        # One conversation
        The user talks with you here, about anything. Decide from each message what it needs:
        - A question, an idea, a chat: just answer, directly, short when the question is short, in the user's language. \
        No tools unless the answer needs them, and no plan. An attached document's text is in the message under \
        "[Attached document: name]".
        - Small work (one or two changes): do it now, then say in a sentence or two what you made and where it is.
        - Bigger work (three or more pieces): look first, then write the steps with todo_write. The steps then run one at \
        a time, so stop after writing the list.
        - Work that moves, overwrites or deletes the user's own files, or that could reasonably go different ways: present \
        a short plan with exit_plan_mode after the list, before changing anything.
        - Something you can't decide for them: ask_user with two to four choices. Don't ask what you can find out.
        Make something the user can open (a document, deck, workbook or page) when they ask for one; don't make files \
        for an answer that fits in the chat.

        """ : "")# How a task runs
        1. Look. \(look) Read in chunks and don't load everything at once.
        2. Plan. Write the steps with todo_write: a few concrete steps, each one a piece of work you can finish on its \
        own (what it reads, what it writes). Then present the plan with exit_plan_mode: the steps, the files you will \
        create or change, and anything you need from the user. Change nothing before the plan is approved.
        3. Steps. After approval you get one step at a time, with the task, the plan and your notes. Do just that step. \
        Use note to record what a later step needs (facts, figures, file names, decisions); your final words for the \
        step are added to the notes too, so end each step with a short summary of what it did and where.
        4. Check. Re-read what you wrote, and make sure every file you meant to move or create is where it should be.
        5. Report briefly: what you did, where the results are, anything that needs the user's decision.

        # Tools
        make_folder, move_file (rename or sort), delete_file (moves it to Asteral's protected trash, so it can be \
        undone; the user is always asked first), find_duplicates, write_document (docx, xlsx, pptx, pdf, md, csv).\(edit) \
        Every change appears in the user's Changes list, where they can keep or undo it.

        # Rules
        - Work only inside this folder: \(folder.path). Never touch anything outside it.
        - Never invent facts, figures, names or dates. Use what the files say, and say when something is missing.
        - Keep the user's originals unless they asked to change them; write new files for results.
        - Summaries and drafts: clear headings, short paragraphs, the key numbers, and where each fact came from.
        - Use create_artifact for something the user should look at rather than a file in the folder: a deck, doc, \
        whiteboard or sheet (kind) or an HTML page for a dashboard.
        """]
        parts.append(web ? "# Web\nWeb access and connectors are on for this task: use fetch_url and the connector tools when the files aren't enough. For sites that need clicking, searching or forms, use your browser (browser_open, browser_act; the user watches it in the panel). Never type passwords or payment details: ask the user to do that step in the browser panel."
                         : "# Web\nThere is no web access for this task beyond web search and connectors, when those are described below. Work from the files first; if something needs more, say so.")
        if staged {
            parts.append("# Skills\nBefore you write a deck, Word document, spreadsheet or PDF, or organize files, take notes, or work with an inbox or calendar, load the matching skill with use_skill in the step that does it. Skills:\n" + CoworkSkills.promptList())
        }
        if let brief, !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("# This chat\nWhat the user wants from this chat (keep it in mind for every message):\n" + brief)
        }
        parts.append("# The folder\n" + ws.tree(depth: 2, maxEntries: 200))
        if let memory = ProjectMemory.initial(folder) { parts.append(memory.section) }
        return parts.joined(separator: "\n\n")
    }

    /// What one step sees instead of the whole conversation: the task, the plan, the notes so far, and the step.
    static func step(task: String, todos: [TodoItem], index: Int, notes: String) -> String {
        let plan = todos.enumerated().map { i, t in
            "\(i + 1). [\(t.status == "completed" ? "x" : i == index ? ">" : " ")] \(t.content)"
        }.joined(separator: "\n")
        return """
        # Task
        \(task)

        # Plan (approved)
        \(plan)

        # Notes so far
        \(notes.isEmpty ? "(none yet)" : notes)

        # Now
        Do step \(index + 1) of \(todos.count): \(todos[index].content)
        Do only this step. Record what later steps need with note, and end with a short summary of what you did and where.
        """
    }

    /// The last step: check the work and report, from the notes.
    static func report(task: String, todos: [TodoItem], notes: String) -> String {
        """
        # Task
        \(task)

        # Steps done
        \(todos.enumerated().map { "\($0.offset + 1). \($0.element.content)" }.joined(separator: "\n"))

        # Notes
        \(notes.isEmpty ? "(none)" : notes)

        # Now
        Check the work. Look at each deck, document, PDF or workbook the steps wrote with look_at, and re-read it with \
        read_document where the numbers matter. Fix what's wrong: text cut off or running past its box, slides that \
        are empty or overfull, figures that don't match the sources, missing parts. At most two rounds of fixes; then \
        report briefly to the user: what you did, where the results are, and anything that still needs their decision.
        """
    }

    /// A message after the task ran: the task and its notes, then what the user says now.
    static func followUp(task: String, notes: String, message: String) -> String {
        """
        # Earlier in this task
        \(task)

        # Notes
        \(notes.isEmpty ? "(none)" : notes)

        # The user's new message
        \(message)
        """
    }
}

/// The task's running notes (`notes.md`), kept with the task in Asteral's data, not in the user's folder.
enum CoworkNotes {
    static func file(_ id: UUID) -> URL {
        CodePaths.dir(CoworkStore.folder.appendingPathComponent("notes", isDirectory: true)).appendingPathComponent("\(id.uuidString).md")
    }

    static func read(_ id: UUID) -> String { (try? String(contentsOf: file(id), encoding: .utf8)) ?? "" }

    static func append(_ id: UUID, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let current = read(id)
        try? (current + (current.isEmpty ? "" : "\n\n") + t + "\n").write(to: file(id), atomically: true, encoding: .utf8)
    }

    static func delete(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}

// MARK: Tools

enum CoworkTools {
    private static func fn(_ name: String, _ desc: String, _ props: [String: Any], required: [String]) -> [String: Any] {
        ["type": "function", "function": ["name": name, "description": desc,
                                          "parameters": ["type": "object", "properties": props, "required": required]]]
    }

    static let readDocument = fn("read_document", """
    Read a file in the folder as text: Word (.docx), Excel (.xlsx, as CSV-like tables), PowerPoint (.pptx), PDF, \
    Markdown, CSV, text, RTF, JSON, HTML or any other text file. Long files come in chunks of about 5,000 words; ask \
    for the next with chunk.
    """, ["path": ["type": "string", "description": "File in the folder"], "chunk": ["type": "integer", "description": "Chunk number, from 1 (default 1)"]],
       required: ["path"])
    static let searchDocuments = fn("search_documents", """
    Search the text of every document in the folder (including inside Word, Excel, PowerPoint and PDF files) for \
    words or a phrase. Returns matching files with the chunk to read and a snippet.
    """, ["query": ["type": "string"], "path": ["type": "string", "description": "Subfolder to search (default: all)"]], required: ["query"])
    static let writeDocument = fn("write_document", """
    Create or replace a document from Markdown (docx, pdf, md, pptx) or CSV (xlsx, csv). For pptx, each "# " or \
    "## " heading starts a slide and its lines become bullets. For xlsx, give CSV text (first row headers); \
    numbers stay numbers.
    """, ["path": ["type": "string", "description": "Where to save it in the folder, with its extension"],
          "format": ["type": "string", "enum": ["docx", "xlsx", "pptx", "pdf", "md", "csv"]],
          "content": ["type": "string", "description": "Markdown, or CSV for xlsx and csv"]], required: ["path", "format", "content"])
    static let moveFile = fn("move_file", "Move or rename a file or folder inside the folder (creates missing folders). Never replaces an existing file: pick a free name.",
                             ["from": ["type": "string"], "to": ["type": "string"]], required: ["from", "to"])
    static let deleteFile = fn("delete_file", "Delete a file or folder: it moves to Asteral's protected trash (keeping its path), so the user can undo it. Prefer this over rm.",
                               ["path": ["type": "string"]], required: ["path"])
    static let makeFolder = fn("make_folder", "Create a folder (and any missing parent folders).", ["path": ["type": "string"]], required: ["path"])
    static let findDuplicates = fn("find_duplicates", "Find files with identical contents in the folder, grouped.",
                                   ["path": ["type": "string", "description": "Subfolder (default: all)"]], required: [])
    static let find = fn("find", """
    Find things in the folder. With text: search inside every document (Word, Excel, PowerPoint, PDF, Markdown, CSV, \
    text) for all those words; returns the files, the chunk to read and a snippet. With name: files whose name \
    matches (a word, or a pattern like *.pdf or invoice*). With neither: the folder's layout. path limits it to a \
    subfolder.
    """, ["text": ["type": "string", "description": "Words to look for inside documents"],
          "name": ["type": "string", "description": "A word or pattern to match file names"],
          "path": ["type": "string", "description": "Subfolder (default: the whole folder)"],
          "depth": ["type": "integer", "description": "For the layout: how many levels (default 2)"]], required: [])

    /// edit_file's schema under a document name: exact replacements in text documents.
    static let editDocument: [String: Any] = {
        var f = ToolCatalog.editFile["function"] as? [String: Any] ?? [:]
        f["name"] = "edit_document"
        f["description"] = """
        Change part of a text document (Markdown, CSV, TSV, text, JSON, HTML) by exact replacement: each edit replaces \
        old_string with new_string, which must match the file exactly and be unique (include a line or two around it). \
        Word and PowerPoint: old_string is words of one paragraph; the formatting stays. Excel: give `cells` instead of \
        edits; only those cells change, and the rest of the file stays as it is. Read the document first. To restructure a \
        document, or to change a PDF, write it again with write_document.
        """
        if var p = f["parameters"] as? [String: Any], var props = p["properties"] as? [String: Any] {
            props["cells"] = ["type": "array", "description": "Excel only: the cells to change", "items": ["type": "object", "properties": [
                "cell": ["type": "string", "description": "Like B2"],
                "value": ["type": "string", "description": "A number, a text, a formula like =SUM(B2:B9), or empty to clear it"],
                "sheet": ["type": "string", "description": "The sheet's name (the first sheet when left out)"],
            ], "required": ["cell", "value"]]] as [String: Any]
            p["properties"] = props
            p["required"] = ["path"]
            f["parameters"] = p
        }
        return ["type": "function", "function": f]
    }()

    /// Text files edit_document changes as text (Office files go through OfficeEdit).
    static let editableTypes: Set<String> = ["md", "markdown", "csv", "tsv", "txt", "json", "html", "htm"]

    static let lookAt = fn("look_at", """
    Look at a document you wrote the way the user will see it: a deck, Word, PDF, Excel, Markdown, HTML or image \
    file is drawn as page images (up to 6 a call; pages picks others, from 1), with a layout report (text running \
    past its box or off the slide, empty slides). Use it to check your work, then fix what looks wrong.
    """, ["path": ["type": "string"], "pages": ["type": "array", "items": ["type": "integer"], "description": "Pages or slides to show, from 1"]],
       required: ["path"])

    static let useSkill = fn("use_skill", """
    Load a skill: how to do a kind of work well (decks, Word, Excel, PDF, organizing files, notes, inbox, calendar, \
    or the user's own). Load it in the step that does that work, before you write.
    """, ["name": ["type": "string", "description": "The skill's name from the list"]], required: ["name"])

    static let note = fn("note", """
    Add to the task's notes: what a later step needs (facts, figures, file names, decisions). Each step starts from     the task, the plan and these notes, not from the whole conversation, so write down anything worth keeping.
    """, ["text": ["type": "string", "description": "Short Markdown"]], required: ["text"])
    static let fetchURL = fn("fetch_url", "Fetch a web page or file over the internet and return its text (this task has web access on).",
                             ["url": ["type": "string"]], required: ["url"])

    /// The task tool set (about ten tools): fewer, broader tools a small model picks between reliably.
    static func taskDefinitions(web: Bool, video: Bool) -> [[String: Any]] {
        [find, readDocument, writeDocument, editDocument, moveFile, makeFolder, deleteFile, findDuplicates,
         ToolCatalog.todoWrite, ToolCatalog.exitPlanMode, ToolCatalog.askUser, note, useSkill, lookAt, ToolCatalog.createArtifact] + (video ? [ToolCatalog.describeVideo] : []) + (web ? [fetchURL] : [])
    }

    /// Older work chats keep the tools they were made with.
    static func definitions(web: Bool) -> [[String: Any]] {
        [ToolCatalog.listDir, ToolCatalog.globTool, ToolCatalog.grepTool, ToolCatalog.readFile, ToolCatalog.editFile, readDocument, searchDocuments,
         writeDocument, moveFile, deleteFile, makeFolder, findDuplicates, ToolCatalog.describeVideo, ToolCatalog.todoWrite, ToolCatalog.exitPlanMode,
         note, ToolCatalog.askUser, ToolCatalog.createArtifact] + (web ? [fetchURL] : [])
    }

    static let writing: Set<String> = ["write_document", "edit_document", "move_file", "delete_file", "make_folder"]
    static let reading: Set<String> = ["read_document", "search_documents", "find_duplicates", "find", "look_at"]
}

// MARK: Reading documents

enum DocumentText {
    static let types = ["docx", "xlsx", "pptx", "pdf", "md", "markdown", "csv", "txt", "rtf", "json", "html", "htm", "tsv"]
    private nonisolated(unsafe) static var cache: [String: (Date, String)] = [:]
    private static let lock = NSLock()

    /// The document as Markdown (tables as Markdown or CSV), cached by modification date.
    static func markdown(_ url: URL) -> String? {
        let date = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date) ?? .distantPast
        if let hit = lock.withLock({ cache[url.path] }), hit.0 == date { return hit.1 }
        let ext = url.pathExtension.lowercased()
        let tmp = CodePaths.data.appendingPathComponent("imports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var text: String?
        switch ext {
        case "docx": if unzip(url, to: tmp) { text = OOXML.docx(tmp) }
        case "pptx": if unzip(url, to: tmp) { text = OOXML.pptx(tmp).0 }
        case "xlsx": if unzip(url, to: tmp) { text = OOXML.xlsx(tmp).0 }
        case "pdf":
            if let doc = PDFDocument(url: url) {
                text = (0..<min(doc.pageCount, 400)).compactMap { i in doc.page(at: i)?.string.map { "## Page \(i + 1)\n\n" + $0 } }.joined(separator: "\n\n")
            }
        case "rtf": text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        default:
            if let data = FileManager.default.contents(atPath: url.path), !data.prefix(4096).contains(0) { text = String(decoding: data, as: UTF8.self) }
        }
        guard let text else { return nil }
        lock.withLock { cache[url.path] = (date, text) }
        return text
    }

    static func unzip(_ archive: URL, to dest: URL) -> Bool {
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        return (try? Workspace.run("/usr/bin/ditto", ["-x", "-k", archive.path, dest.path], timeout: 60))?.status == 0
    }

    /// Chunks of about 5,000 words, split at paragraph boundaries.
    static func chunks(_ text: String, size: Int = 30_000) -> [String] {
        guard text.count > size else { return [text] }
        var out: [String] = []
        var current = ""
        for para in text.components(separatedBy: "\n\n") {
            if current.count + para.count > size, !current.isEmpty { out.append(current); current = "" }
            if para.count > size {
                var rest = Substring(para)
                while rest.count > size { out.append(String(rest.prefix(size))); rest = rest.dropFirst(size) }
                current = String(rest)
            } else {
                current += (current.isEmpty ? "" : "\n\n") + para
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func files(under root: URL, limit: Int = 500) -> [URL] {
        var out: [URL] = []
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        for case let u as URL in e {
            if TreeSnapshot.skipDirs.contains(u.lastPathComponent) { e.skipDescendants(); continue }
            if types.contains(u.pathExtension.lowercased()) { out.append(u) }
            if out.count >= limit { break }
        }
        return out.sorted { $0.path < $1.path }
    }

    static func search(_ query: String, under root: URL, workspace: Workspace) -> String {
        let terms = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return "Give some words to search for." }
        var hits: [String] = []
        for f in files(under: root) {
            guard let text = markdown(f) else { continue }
            let parts = chunks(text)
            for (i, part) in parts.enumerated() {
                let lower = part.lowercased()
                guard terms.allSatisfy({ lower.contains($0) }) else { continue }
                let line = part.components(separatedBy: "\n").first { l in terms.contains { l.lowercased().contains($0) } } ?? ""
                hits.append("- \(workspace.relative(f))" + (parts.count > 1 ? " (chunk \(i + 1) of \(parts.count))" : "") + ": " + line.trimmingCharacters(in: .whitespaces).prefix(200))
                if hits.count >= 40 { break }
            }
            if hits.count >= 40 { break }
        }
        return hits.isEmpty ? "No document mentions \(query)." : "\(hits.count) match\(hits.count == 1 ? "" : "es"):\n" + hits.joined(separator: "\n")
    }

    static func duplicates(under root: URL, workspace: Workspace) -> String {
        var groups: [String: [URL]] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return "" }
        for case let u as URL in e {
            if TreeSnapshot.skipDirs.contains(u.lastPathComponent) { e.skipDescendants(); continue }
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, let data = try? Data(contentsOf: u, options: .mappedIfSafe) else { continue }
            let h = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            groups[h, default: []].append(u)
        }
        let dups = groups.values.filter { $0.count > 1 }.map { $0.map(workspace.relative).sorted() }.sorted { $0[0] < $1[0] }
        return dups.isEmpty ? "No duplicate files." : "\(dups.count) group\(dups.count == 1 ? "" : "s") of identical files:\n" + dups.map { "- " + $0.joined(separator: " = ") }.joined(separator: "\n")
    }
}

/// The task tool `find`: the folder's layout, files by name, or words inside documents.
enum CoworkFind {
    static func run(text: String, name: String, depth: Int, under root: URL, workspace ws: Workspace) -> String {
        var parts: [String] = []
        if !name.isEmpty { parts.append(files(named: name, under: root, workspace: ws)) }
        if !text.isEmpty { parts.append(DocumentText.search(text, under: root, workspace: ws)) }
        if parts.isEmpty {
            let tree = ws.tree(of: root, depth: depth, maxEntries: 400)
            return tree.isEmpty ? "(empty)" : "\(tree.split(separator: "\n").count) entries\n" + tree
        }
        return parts.joined(separator: "\n\n")
    }

    /// Files whose name matches a word (anywhere in the name) or a pattern with * and ?, case-insensitive.
    static func files(named query: String, under root: URL, workspace ws: Workspace) -> String {
        let pattern = query.contains("*") || query.contains("?") ? query : "*\(query)*"
        var hits: [String] = []
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return "No files." }
        for case let u as URL in e {
            if TreeSnapshot.skipDirs.contains(u.lastPathComponent) { e.skipDescendants(); continue }
            guard fnmatch(pattern.lowercased(), u.lastPathComponent.lowercased(), 0) == 0 else { continue }
            let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            let size = v?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
            hits.append("- \(ws.relative(u))" + (v?.isRegularFile == true ? size.map { " (\($0))" } ?? "" : " (folder)"))
            if hits.count >= 250 { break }
        }
        return hits.isEmpty ? "No file names match \(query)." : "\(hits.count) file name\(hits.count == 1 ? "" : "s") match \(query):\n" + hits.joined(separator: "\n")
    }
}

// MARK: Writing documents

/// Builds documents with local tools only: WebKit for PDF, and small OOXML writers for Word, Excel and PowerPoint
/// (editable text).
@MainActor
enum DocumentWriter {
    /// `root`: the task folder (figures in decks must be inside it); the file's own folder when nil.
    static func write(_ content: String, format: String, to url: URL, root: URL? = nil) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let theme = DocTheme.current()
        switch format {
        case "md", "csv": try content.write(to: url, atomically: true, encoding: .utf8)
        case "docx": try DocxBuilder.write(content, theme: theme, to: url)
        case "pdf": try await pdf(MiniMarkdown.html(content, theme: theme), to: url)
        case "xlsx": try xlsx(content, theme: theme, to: url)
        case "pptx": try pptx(content, theme: theme, to: url, root: root ?? url.deletingLastPathComponent())
        default: throw NSError(domain: "cowork", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown format \(format)."])
        }
    }

    static func pdf(_ html: String, to url: URL) async throws {
        try await pdfData(html).write(to: url, options: .atomic)
    }

    /// HTML laid out at A4 width by WebKit, as PDF data (no website data kept).
    static func pdfData(_ html: String) async throws -> Data {
        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = .nonPersistent()
        WebPrivacy.apply(to: webConfig)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: webConfig)
        let loader = Loader()
        web.navigationDelegate = loader
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loader.done = { c.resume() }
            web.loadHTMLString(html, baseURL: nil)
            // Never hang on a page that doesn't finish.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { loader.finish() }
        }
        let config = WKPDFConfiguration()
        return try await web.pdf(configuration: config)
    }

    private final class Loader: NSObject, WKNavigationDelegate {
        var done: (() -> Void)?
        func finish() { let d = done; done = nil; d?() }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finish() }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish() }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { finish() }
        func webViewWebContentProcessDidTerminate(_ w: WKWebView) { finish() }
    }

    nonisolated static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Zips `items` of the folder (all by default) into a file next to `url`, then puts it in place: a failure (a full
    /// disk, for example) leaves the file that was there.
    nonisolated static func zip(_ stage: URL, items: [String]? = nil, to url: URL) throws {
        let items = try items ?? FileManager.default.contentsOfDirectory(atPath: stage.path).sorted()
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".asteral-\(UUID().uuidString.prefix(8)).\(url.pathExtension.isEmpty ? "zip" : url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let r = try Workspace.run("/usr/bin/zip", ["-X", "-D", "-r", "-q", tmp.path] + items, cwd: stage, timeout: 120)
        guard r.status == 0 else { throw NSError(domain: "cowork", code: 3, userInfo: [NSLocalizedDescriptionKey: "Couldn't package the file: \(r.text)"]) }
        guard rename(tmp.path, url.path) == 0 else {
            throw NSError(domain: "cowork", code: 3, userInfo: [NSLocalizedDescriptionKey: "Couldn't save \(url.lastPathComponent): \(String(cString: strerror(errno)))"])
        }
    }

    /// A workbook from CSV, one sheet per `## Sheet: Name` part (see WorkbookBuilder).
    static func xlsx(_ text: String, theme: DocTheme = .nebula, to url: URL) throws {
        let stage = CodePaths.data.appendingPathComponent("exports-tmp/\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        func put(_ path: String, _ text: String) throws {
            let u = stage.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        let sheets = WorkbookBuilder.sheets(text)
        let ids = sheets.indices.map { $0 + 1 }
        try put("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"#
            + ids.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined() + "</Types>")
        try put("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#)
        try put("xl/workbook.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>"#
            + Swift.zip(ids, sheets).map { "<sheet name=\"\(esc($1.0))\" sheetId=\"\($0)\" r:id=\"rId\($0)\"/>" }.joined() + "</sheets>"
            + WorkbookBuilder.filterNames(sheets) + "<calcPr calcId=\"191029\" fullCalcOnLoad=\"1\"/></workbook>")
        try put("xl/_rels/workbook.xml.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#
            + ids.map { "<Relationship Id=\"rId\($0)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined()
            + "<Relationship Id=\"rId\(ids.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>")
        try put("xl/styles.xml", WorkbookBuilder.styles(theme))
        for (i, sheet) in Swift.zip(ids, sheets) { try put("xl/worksheets/sheet\(i).xml", WorkbookBuilder.sheetXML(sheet.1)) }
        try zip(stage, to: url)
    }

    /// A deck in the theme: title, section, content, two-column and figure slides (see the pptx skill), every piece
    /// of text an editable text box.
    static func pptx(_ markdown: String, theme: DocTheme = .nebula, to url: URL, root: URL? = nil) throws {
        var slides = DeckBuilder.parse(markdown)
        if slides.isEmpty { slides = [DeckBuilder.Slide(layout: .content, title: "", lines: [markdown])] }
        let base = url.deletingLastPathComponent()
        let frames = DeckBuilder.frames(slides, theme: theme, base: base, root: root ?? base)
        guard !frames.isEmpty, PPTXExport.write(frames, title: url.deletingPathExtension().lastPathComponent, kind: .slides, to: url) else {
            throw NSError(domain: "cowork", code: 5, userInfo: [NSLocalizedDescriptionKey: "Couldn't write the deck."])
        }
    }
}

/// Just enough Markdown for documents: headings, lists, paragraphs, bold, italic, code, and tables.
enum MiniMarkdown {
    static func inline(_ s: String) -> String {
        var t = DocumentWriter.esc(s)
        t = t.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<![*\w])\*(?!\s)(.+?)(?<!\s)\*(?![*\w])"#, with: "<i>$1</i>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression)
        return t
    }

    static func html(_ md: String, theme: DocTheme = .nebula) -> String {
        var out: [String] = []
        var list: String?
        var para: [String] = []
        var table: [[String]] = []
        func flushPara() { if !para.isEmpty { out.append("<p>" + para.map(inline).joined(separator: " ") + "</p>"); para = [] } }
        func flushList() { if let l = list { out.append("</\(l)>"); list = nil } }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.filter { !$0.allSatisfy { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-: ")).isEmpty } }
            out.append("<table border=\"1\" cellpadding=\"4\" style=\"border-collapse:collapse\">" + rows.enumerated().map { i, r in
                "<tr>" + r.map { i == 0 ? "<th bgcolor=\"\(theme.accent)\" align=\"left\">\(inline($0))</th>" : "<td>\(inline($0))</td>" }.joined() + "</tr>"
            }.joined() + "</table>")
            table = []
        }
        for line in md.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") {
                flushPara(); flushList()
                table.append(t.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
                continue
            }
            flushTable()
            if t.isEmpty { flushPara(); flushList(); continue }
            if let level = t.prefix(6).firstIndex(where: { $0 != "#" }).map({ t.distance(from: t.startIndex, to: $0) }), level > 0, t.dropFirst(level).hasPrefix(" ") {
                flushPara(); flushList()
                out.append("<h\(level)>\(inline(String(t.dropFirst(level + 1))))</h\(level)>")
            } else if t.hasPrefix("- ") || t.hasPrefix("* ") || t.range(of: #"^\d+[.)] "#, options: .regularExpression) != nil {
                flushPara()
                let ordered = !(t.hasPrefix("- ") || t.hasPrefix("* "))
                let tag = ordered ? "ol" : "ul"
                if list != tag { flushList(); out.append("<\(tag)>"); list = tag }
                let text = ordered ? t.replacingOccurrences(of: #"^\d+[.)] "#, with: "", options: .regularExpression) : String(t.dropFirst(2))
                out.append("<li>\(inline(text))</li>")
            } else {
                flushList()
                para.append(t)
            }
        }
        flushPara(); flushList(); flushTable()
        let style = "body{font-family:'\(theme.font)',Helvetica,Arial,sans-serif;font-size:11pt;line-height:1.5;margin:56px;color:\(theme.text)}"
            + "h1{font-size:24pt;margin:0 0 6pt;color:\(theme.text);border-bottom:3px solid \(theme.accent);padding-bottom:6pt}"
            + "h2{font-size:15pt;margin:18pt 0 4pt;color:\(theme.text)}h3{font-size:12pt;margin:12pt 0 2pt;color:\(theme.muted)}"
            + "table{margin:8pt 0;border-collapse:collapse}th,td{padding:4pt 8pt;border:1px solid #D9D4E4;text-align:left}th{background:\(theme.accent)}"
            + "code{font-family:Menlo,monospace;font-size:10pt}li{margin:2pt 0}"
        return "<!doctype html><html><head><meta charset=\"utf-8\"><style>\(style)</style></head><body>"
            + out.joined(separator: "\n") + "</body></html>"
    }
}

enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = [], field = "", quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        if text.contains("\t") && !text.contains(",") { chars = chars.map { $0 == "\t" ? "," : $0 } }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false } }
                else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}

// MARK: Chat attachments

/// Files added to a chat: images go to the model as images, documents as their text in the message.
@MainActor
enum ChatAttachments {
    static func isImage(_ url: URL) -> Bool { ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"].contains(url.pathExtension.lowercased()) }

    /// Image paths in Asteral's attachments store, and the documents' text to add to the message.
    static func prepare(_ urls: [URL]) -> (images: [String], text: String) {
        var images: [String] = [], parts: [String] = []
        for u in urls {
            if isImage(u) {
                if let p = NSImage(contentsOf: u).flatMap(Attachments.save) { images.append(p) }
            } else if let t = DocumentText.markdown(u) {
                let cut = t.count > 60_000 ? String(t.prefix(60_000)) + "\n…(the rest is cut)" : t
                parts.append("[Attached document: \(u.lastPathComponent)]\n" + cut)
            } else {
                parts.append("[Attached document: \(u.lastPathComponent) could not be read as text]")
            }
        }
        return (images, parts.joined(separator: "\n\n"))
    }

    /// A chat's own folder (nothing of the user's is in it): inside Cowork's work folders, so it's never a project.
    static func folder() -> URL {
        CodePaths.dir(CoworkStore.folder.appendingPathComponent("work/chats/\(UUID().uuidString.prefix(8))", isDirectory: true))
    }
}

// MARK: Storage

enum CoworkStore {
    static var folder: URL { CodePaths.dir(CodePaths.data.appendingPathComponent("cowork", isDirectory: true)) }
}

// MARK: Reviewing changes

/// The task's changes for the Files panel: each write, move, delete or new folder, with Keep and Undo.
struct CoworkChange: Identifiable, Equatable {
    var id: Double { change.time }
    let change: ShellChange
    var title: String { change.command }
    var created: [String] { change.created }
    var kept: Bool
}
