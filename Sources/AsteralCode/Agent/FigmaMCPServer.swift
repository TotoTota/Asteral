import Foundation

/// A local MCP server for Figma on its free REST API: `AsteralCode --figma-mcp` speaks MCP over stdio
/// (newline-delimited JSON-RPC 2.0, protocol 2025-06-18). It needs only a personal access token, which every Figma
/// plan can create, so it replaces Figma's own MCP servers (the remote one accepts only Figma's catalog clients, the
/// desktop one needs a paid Dev or Full seat). Asteral Code installs it from Settings → MCP servers, and any other
/// MCP client on this Mac can run the same command.
///
/// The token comes from FIGMA_TOKEN or from data/code/figma-token (Settings → Figma). It is sent only to api.figma.com.
/// Nothing but protocol messages goes to stdout; logs go to stderr.
enum FigmaMCPServer {
    static let protocolVersion = "2025-06-18"
    private static let out = FileHandle.standardOutput
    private static let lock = NSLock()

    /// The tools, with the same names and arguments as Asteral Code's built-in Figma tools.
    static var tools: [[String: Any]] {
        [ToolCatalog.figmaFile, ToolCatalog.figmaNode, ToolCatalog.figmaImage].compactMap { def in
            guard let f = def["function"] as? [String: Any], let name = f["name"] as? String else { return nil }
            return ["name": name, "description": f["description"] ?? "", "inputSchema": f["parameters"] ?? ["type": "object"],
                    "annotations": ["readOnlyHint": true, "openWorldHint": true, "title": title(name)]]
        }
    }

    static func title(_ name: String) -> String {
        switch name {
        case "figma_file": return "Open a Figma file"
        case "figma_node": return "Read a frame's specs"
        default: return "Render a frame"
        }
    }

    static func run() -> Never {
        if let t = ProcessInfo.processInfo.environment["FIGMA_TOKEN"], !t.trimmingCharacters(in: .whitespaces).isEmpty {
            Figma.overrideToken = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        log("Asteral Figma MCP server ready (token \(Figma.token == nil ? "missing" : "found"))")
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8), !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            handle(msg)
        }
        exit(0)
    }

    static func handle(_ msg: [String: Any]) {
        let method = msg["method"] as? String ?? ""
        guard let id = msg["id"] else { return } // notifications (initialized, cancelled) need no answer
        let params = msg["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            reply(id, ["protocolVersion": (params["protocolVersion"] as? String).map { $0 <= protocolVersion ? $0 : protocolVersion } ?? protocolVersion,
                       "capabilities": ["tools": ["listChanged": false]],
                       "serverInfo": ["name": "asteral-figma", "title": "Figma (free API, Asteral)", "version": "1.0.0"],
                       "instructions": "Read Figma files with a personal access token: figma_file for pages and frames, figma_node for exact specs, figma_image to see a frame."])
        case "ping":
            reply(id, [:])
        case "tools/list":
            reply(id, ["tools": tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            reply(id, call(name, args))
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    /// Runs one tool and returns an MCP tool result (errors come back as `isError` results the model can read).
    static func call(_ name: String, _ a: [String: Any]) -> [String: Any] {
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                guard Figma.token != nil else {
                    throw NSError(domain: "figma", code: 401, userInfo: [NSLocalizedDescriptionKey:
                        "No Figma token. Create a personal access token in Figma (Settings → Security → Personal access tokens, File content: read) and paste it in Asteral Code → Settings → Figma, or set FIGMA_TOKEN."])
                }
                let file = a["file"] as? String ?? ""
                let node = a["node_id"] as? String
                switch name {
                case "figma_file":
                    box.value = text(try await Figma.file(file))
                case "figma_node":
                    let depth = (a["depth"] as? Int) ?? (a["depth"] as? String).flatMap(Int.init) ?? 6
                    box.value = text(try await Figma.node(file, id: node, depth: depth))
                case "figma_image":
                    let scale = (a["scale"] as? Double) ?? (a["scale"] as? String).flatMap(Double.init) ?? 1
                    let png = try await Figma.image(file, id: node, scale: scale)
                    box.value = ["content": [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"],
                                             ["type": "text", "text": "Rendered \(node ?? "the file's first frame") at \(scale)x (\(png.count / 1024) KB)."]]]
                default:
                    box.value = ["content": [["type": "text", "text": "Unknown tool \(name)."]], "isError": true]
                }
            } catch {
                box.value = ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
            }
            done.signal()
        }
        done.wait()
        return box.value
    }

    private final class ResultBox: @unchecked Sendable { var value: [String: Any] = [:] }

    private static func text(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]]] }

    private static func reply(_ id: Any, _ result: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": result]) }

    private static func send(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        lock.withLock { out.write(data) }
    }

    static func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
}
