import Foundation

/// Fragt Claude oder OpenAI mit dem eigenen API-Key des Nutzers und liefert die Antwort gestreamt.
/// Jeder Wert des Streams ist der bisher empfangene Gesamttext.
enum CloudChat {
    struct Turn: Sendable {
        let question: String
        let answer: String
    }

    enum Failure: LocalizedError {
        case missingKey
        case http(Int, String)
        case refused

        var errorDescription: String? {
            switch self {
            case .missingKey: "Kein API-Key eingetragen (Mehr → Einstellungen)."
            case .http(401, _), .http(403, _): "Der API-Key wird nicht akzeptiert."
            case .http(429, _): "Zu viele Anfragen oder Guthaben aufgebraucht. Später erneut versuchen."
            case .http(let code, let message): message.isEmpty ? "Fehler \(code) vom Server." : message
            case .refused: "Das Modell hat diese Frage abgelehnt."
            }
        }
    }

    static func stream(provider: AIProvider, key: String, model: String, system: String,
                       history: [Turn], prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !key.isEmpty else { throw Failure.missingKey }
                    let request = try makeRequest(provider: provider, key: key, model: model,
                                                  system: system, history: history, prompt: prompt)
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = Data()
                        for try await byte in bytes { body.append(byte) }
                        throw Failure.http(status, errorMessage(body))
                    }
                    var text = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
                        else { continue }
                        if let piece = try delta(provider: provider, json) {
                            text += piece
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Anfrage

    private static func makeRequest(provider: AIProvider, key: String, model: String, system: String,
                                    history: [Turn], prompt: String) throws -> URLRequest {
        var messages: [[String: String]] = []
        for turn in history.suffix(10) {
            messages.append(["role": "user", "content": turn.question])
            messages.append(["role": "assistant", "content": turn.answer])
        }
        messages.append(["role": "user", "content": prompt])

        var request: URLRequest
        var body: [String: Any]
        switch provider {
        case .claude:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            body = ["model": model, "max_tokens": 16000, "stream": true, "system": system, "messages": messages]
            // Kurze Antworten für die Brille: niedriger Aufwand reicht und ist schneller.
            if model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-sonnet-5")
                || model.hasPrefix("claude-fable-5") || model.hasPrefix("claude-haiku-5") {
                body["output_config"] = ["effort": "low"]
            }
            // Lehnt das Modell ab, beantwortet der Server die Frage mit einem passenden Ersatzmodell.
            if ["claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5", "claude-fable-5-1", "claude-fable-5-2"]
                .contains(model) {
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
                body["fallbacks"] = "default"
            }
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            body = ["model": model, "stream": true,
                    "messages": [["role": "system", "content": system]] + messages]
        case .apple:
            throw Failure.missingKey
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: - Antwort

    /// Textstück aus einem SSE-Ereignis, oder nil, wenn das Ereignis keinen Text trägt.
    private static func delta(provider: AIProvider, _ json: [String: Any]) throws -> String? {
        switch provider {
        case .claude:
            switch json["type"] as? String {
            case "content_block_delta":
                let delta = json["delta"] as? [String: Any]
                return delta?["type"] as? String == "text_delta" ? delta?["text"] as? String : nil
            case "message_delta":
                let delta = json["delta"] as? [String: Any]
                if delta?["stop_reason"] as? String == "refusal" { throw Failure.refused }
                return nil
            case "error":
                let error = json["error"] as? [String: Any]
                throw Failure.http(0, error?["message"] as? String ?? "")
            default:
                return nil
            }
        case .openai:
            let choice = (json["choices"] as? [[String: Any]])?.first
            return (choice?["delta"] as? [String: Any])?["content"] as? String
        case .apple:
            return nil
        }
    }

    /// Fehlermeldung aus dem JSON-Körper beider Anbieter ({"error": {"message": …}}).
    private static func errorMessage(_ data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = json?["error"] as? [String: Any]
        return error?["message"] as? String ?? ""
    }
}
