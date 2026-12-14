import Foundation

/// The fresh-eyes review: a separate request to the local model that sees only the brief, the beat sheet, the
/// inspection report and pictures of the result, not the conversation that produced it. Models judge their own work
/// much better without their earlier reasoning in context. Returns the notes, "APPROVED", or nil if it failed.
enum MotionCritic {
    static func review(brief: String, folder: URL, report: String, images: [String]) async -> String? {
        let beats = ((try? String(contentsOf: folder.appendingPathComponent("beats.json"), encoding: .utf8)) ?? "(no beats.json)").trimmedMiddle(3500)
        let text = """
        # Brief
        \(brief.trimmedMiddle(1500))

        # Planned beat sheet (beats.json)
        \(beats)

        # Automatic inspection
        \(report.trimmedMiddle(3000))

        The pictures follow: contact sheets in time order, then the motion paths.
        """
        var parts: [[String: Any]] = [["type": "text", "text": text]]
        for path in images.prefix(4) {
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            parts.append(["type": "image_url", "image_url": ["url": "data:image/png;base64," + data.base64EncodedString()]])
        }
        let (base, key) = EngineConnection.endpoint()
        var request = URLRequest(url: base.appendingPathComponent("v1/chat/completions"), timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("low", forHTTPHeaderField: "X-Asteral-Effort")
        var fields: [String: Any] = [
            "model": "asteral", "stream": false, "max_tokens": 900, "reasoning_effort": "low",
            "messages": [["role": "system", "content": MotionPrompt.critic], ["role": "user", "content": parts]],
        ]
        if let server = InferenceEndpoint.current() { await server.adapt(&fields) }
        guard let body = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        request.httpBody = body
        guard let (data, response) = try? await Net.session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = (json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else { return nil }
        let out = content.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }
}
