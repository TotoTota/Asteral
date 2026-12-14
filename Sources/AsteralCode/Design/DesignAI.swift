import Foundation
import WebKit

/// Lets a prototype call the local model: `await asteral.complete("…")` in the design's script reaches this
/// handler, which asks Asteral's endpoint and replies with the text. Nothing leaves the Mac.
@MainActor
final class DesignAIBridge: NSObject, WKScriptMessageHandlerWithReply {
    /// A fixed answer instead of a model call (offscreen renders).
    let stub: String?
    private var inFlight = 0

    init(stub: String? = nil) { self.stub = stub }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        let body = message.body as? [String: Any] ?? [:]
        if let stub { replyHandler(stub, nil); return }
        guard inFlight < 3 else { replyHandler(nil, "Too many model requests at once; wait for the previous answers."); return }
        let messages = (body["messages"] as? [[String: Any]] ?? []).compactMap { m -> [String: String]? in
            guard let role = m["role"] as? String, ["system", "user", "assistant"].contains(role) else { return nil }
            return ["role": role, "content": "\(m["content"] ?? "")"]
        }
        guard !messages.isEmpty else { replyHandler(nil, "asteral.complete needs a prompt."); return }
        let maxTokens = min(4096, max(16, body["maxTokens"] as? Int ?? 1024))
        inFlight += 1
        Task {
            defer { inFlight -= 1 }
            do { replyHandler(try await Self.complete(messages, maxTokens: maxTokens), nil) }
            catch { replyHandler(nil, error.localizedDescription) }
        }
    }

    static func complete(_ messages: [[String: String]], maxTokens: Int) async throws -> String {
        let (base, key) = EngineConnection.endpoint()
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"), timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        // Prototype features should feel quick: low effort, whatever Asteral's default is.
        request.setValue("client", forHTTPHeaderField: "X-Asteral-Effort")
        var body: [String: Any] = [
            "model": "asteral", "messages": messages, "max_tokens": maxTokens, "stream": false, "reasoning_effort": "low",
        ]
        if let server = InferenceEndpoint.current() { await server.adapt(&body) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Net.session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "asteral", code: code, userInfo: [NSLocalizedDescriptionKey: code == 0 || code == 503
                ? "Asteral's engine isn't running. Start it in Asteral." : "The model returned HTTP \(code)."])
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])
        let text = msg?["content"] as? String ?? ""
        return text.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
