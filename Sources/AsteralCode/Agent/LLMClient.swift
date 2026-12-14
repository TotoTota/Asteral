import Foundation

/// Streams one model turn from Asteral's OpenAI-compatible endpoint, with native tool calling.
struct LLMClient {
    let base: URL
    let apiKey: String
    /// Set when an inference link replaces Asteral's engine.
    var server: InferenceEndpoint? = InferenceEndpoint.current()

    struct TurnResult {
        var content = ""
        var reasoning = ""
        var toolCalls: [APIMessage.ToolCall] = []
        var finishReason: String?
        var promptTokens: Int?
        var completionTokens: Int?
        var decodeRate: Double?
        /// The level the gateway used (Auto's choice for this turn) and why.
        var effort: String?
        var effortReason: String?
    }

    enum Delta {
        case reasoning(String)
        case content(String)
        case toolStarted(index: Int, name: String)
        /// A tool call's arguments so far (cumulative), while the model is still writing them.
        case toolArguments(index: Int, name: String, arguments: String)
    }

    enum Failure: LocalizedError {
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case .http(let code, let message): return message.isEmpty ? "The endpoint returned HTTP \(code)." : message
            }
        }
    }

    /// Runs on the main actor so deltas reach the UI in order.
    @MainActor
    func stream(messages: [APIMessage], tools: [[String: Any]], effort: String, maxTokens: Int = 32_768,
                override: String? = nil, thinkingBudget: Int? = nil, extra: [String: Any] = [:],
                onDelta: @escaping (Delta) -> Void) async throws -> TurnResult {
        var body: [String: Any] = [
            "model": "asteral",
            "messages": messages.map(\.json),
            "stream": true,
            "stream_options": ["include_usage": true],
            "reasoning_effort": effort,
            "max_tokens": maxTokens,
            // Older turns' reasoning is dropped from the prompt; the current turn keeps its own.
            "preserve_thinking": false,
            "chat_template_kwargs": ["preserve_thinking": false],
        ]
        if let thinkingBudget, effort != "none" {
            // llama.cpp ends the thinking block when this runs out.
            body["thinking_budget_tokens"] = thinkingBudget
            body["reasoning_budget_message"] = ThinkingLength.budgetMessage
        }
        // Request-specific sampler settings (e.g. llama.cpp's DRY repetition penalty for one retry).
        for (k, v) in extra { body[k] = v }
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
            body["parallel_tool_calls"] = true
        }
        if let server { await server.adapt(&body) }
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("client", forHTTPHeaderField: "X-Asteral-Effort")
        // Auto: a one-turn choice the user clicked; the gateway applies it to this turn only.
        if let override { request.setValue(override, forHTTPHeaderField: "X-Asteral-Effort-Override") }
        request.timeoutInterval = 3600

        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await Net.session.bytes(for: request)
        } catch let e as URLError where e.code == .networkConnectionLost {
            // A kept-alive connection the server had just closed: nothing was sent yet, so asking again is safe.
            (bytes, response) = try await Net.session.bytes(for: request)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            var text = ""
            for try await line in bytes.lines { text += line }
            let message = ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? text
            throw Failure.http(http.statusCode, message)
        }

        var result = TurnResult()
        if let http = response as? HTTPURLResponse, let e = http.value(forHTTPHeaderField: "X-Asteral-Effort") {
            result.effort = e.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) }
            result.effortReason = http.value(forHTTPHeaderField: "X-Asteral-Effort-Reason")
        }
        var calls: [Int: (id: String, name: String, args: String)] = [:]
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
            if let usage = obj["usage"] as? [String: Any] {
                result.promptTokens = usage["prompt_tokens"] as? Int ?? result.promptTokens
                result.completionTokens = usage["completion_tokens"] as? Int ?? result.completionTokens
            }
            if let timings = obj["timings"] as? [String: Any], let rate = timings["predicted_per_second"] as? Double {
                result.decodeRate = rate
            }
            guard let choice = (obj["choices"] as? [[String: Any]])?.first else { continue }
            if let reason = choice["finish_reason"] as? String { result.finishReason = reason }
            guard let delta = choice["delta"] as? [String: Any] else { continue }
            if let r = (delta["reasoning_content"] ?? delta["reasoning"]) as? String, !r.isEmpty {
                result.reasoning += r
                onDelta(.reasoning(r))
            }
            if let c = delta["content"] as? String, !c.isEmpty {
                result.content += c
                onDelta(.content(c))
            }
            for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let index = call["index"] as? Int ?? calls.count
                var entry = calls[index] ?? (id: "", name: "", args: "")
                if let id = call["id"] as? String, !id.isEmpty { entry.id = id }
                if let fn = call["function"] as? [String: Any] {
                    if let name = fn["name"] as? String, !name.isEmpty {
                        if entry.name.isEmpty { onDelta(.toolStarted(index: index, name: name)) }
                        entry.name = name
                    }
                    if let args = fn["arguments"] as? String {
                        entry.args += args
                        if !args.isEmpty, !entry.name.isEmpty { onDelta(.toolArguments(index: index, name: entry.name, arguments: entry.args)) }
                    }
                    else if let obj = fn["arguments"], JSONSerialization.isValidJSONObject(obj),
                            let data = try? JSONSerialization.data(withJSONObject: obj) {
                        entry.args = String(decoding: data, as: UTF8.self)
                    }
                }
                calls[index] = entry
            }
        }
        result.toolCalls = calls.sorted { $0.key < $1.key }.map { _, v in
            APIMessage.ToolCall(id: v.id.isEmpty ? "call_\(UUID().uuidString.prefix(8))" : v.id, name: v.name,
                                arguments: v.args.isEmpty ? "{}" : v.args)
        }
        return result
    }

    /// A plain, non-streaming completion without tools (titles, summaries, commit messages).
    @MainActor
    /// A completion from given messages (images allowed), without tools, thinking off by default.
    func complete(messages: [APIMessage], effort: String = "none", maxTokens: Int = 2048) async throws -> String {
        var collected = ""
        let r = try await stream(messages: messages, tools: [], effort: effort, maxTokens: maxTokens) { d in
            if case .content(let c) = d { collected += c }
        }
        return (r.content.isEmpty ? collected : r.content).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func complete(system: String, user: String, effort: String = "none", maxTokens: Int = 2048) async throws -> String {
        var collected = ""
        let r = try await stream(messages: [APIMessage(role: "system", content: system), APIMessage(role: "user", content: user)],
                                 tools: [], effort: effort, maxTokens: maxTokens) { d in
            if case .content(let c) = d { collected += c }
        }
        return (r.content.isEmpty ? collected : r.content).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
