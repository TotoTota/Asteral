import Foundation

/// Your own OpenAI-compatible server (llama-server, mlx_lm.server, vLLM, LM Studio…), used instead of Asteral's engine.
/// Set in Settings → General → Model server; kept in data/code/settings.json.
struct InferenceEndpoint {
    /// The server's address without the trailing `/v1` (every request path adds it).
    let base: URL
    /// The model to ask for; empty = the first one the server lists.
    let model: String
    let apiKey: String
    /// The server's context window in tokens; 0 = what the server reports, else `fallbackContext`.
    let context: Int

    static let fallbackContext = 32_768

    /// nil when no inference link is set: Asteral's engine is used.
    static func current() -> InferenceEndpoint? {
        let file = CodePaths.data.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: file),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = parse(d["inferenceURL"] as? String ?? "") else { return nil }
        let key = (d["inferenceKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return InferenceEndpoint(base: base, model: (d["inferenceModel"] as? String ?? "").trimmingCharacters(in: .whitespaces),
                                 apiKey: key.isEmpty ? "none" : key, context: max(0, d["inferenceContext"] as? Int ?? 0))
    }

    /// Accepts "127.0.0.1:8000", "http://127.0.0.1:8000/v1" or a pasted ".../v1/chat/completions".
    static func parse(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        for suffix in ["/", "/chat/completions", "/models", "/v1"] {
            while s.hasSuffix(suffix) { s.removeLast(suffix.count) }
        }
        guard let url = URL(string: s), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              !(url.host ?? "").isEmpty else { return nil }
        return url
    }

    /// The server's /v1/models entries; nil when it doesn't answer.
    func listedModels(timeout: TimeInterval = 3) async -> [[String: Any]]? {
        var r = URLRequest(url: base.appendingPathComponent("v1/models"), timeoutInterval: timeout)
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await Net.session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["data"] as? [[String: Any]]
    }

    /// The entry for the chosen model (or the first one) among the server's models.
    func entry(in models: [[String: Any]]) -> [String: Any]? {
        model.isEmpty ? models.first : models.first { $0["id"] as? String == model }
    }

    func contextWindow(_ entry: [String: Any]?) -> Int {
        if context > 0 { return context }
        return entry?["context_length"] as? Int ?? entry?["max_model_len"] as? Int ?? Self.fallbackContext
    }

    /// Turns a request written for Asteral's gateway into one a plain OpenAI-compatible server accepts.
    func adapt(_ body: inout [String: Any]) async {
        let models = model.isEmpty || context == 0 ? await listedModels() : nil
        let listed = models.flatMap { entry(in: $0) }
        body["model"] = model.isEmpty ? (listed?["id"] as? String ?? "default") : model

        // Asteral- and llama.cpp-only fields; stricter servers reject unknown ones.
        for key in ["preserve_thinking", "chat_template_kwargs", "thinking_budget_tokens", "reasoning_budget_message",
                    "dry_multiplier", "dry_base", "dry_allowed_length"] { body[key] = nil }

        // Without the gateway there is no Auto, and "xhigh" is Asteral's own name: the usual scale tops out at "high".
        switch body["reasoning_effort"] as? String {
        case "none":
            body["reasoning_effort"] = nil
            body["chat_template_kwargs"] = ["enable_thinking": false]
        case "xhigh", "auto": body["reasoning_effort"] = "high"
        default: break
        }

        // Asking for more output than the window holds is an error on some servers (vLLM).
        if let wanted = body["max_tokens"] as? Int {
            body["max_tokens"] = min(wanted, max(1_024, contextWindow(listed) / 4))
        }
    }
}
