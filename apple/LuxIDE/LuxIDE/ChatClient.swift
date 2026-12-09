import Foundation

/// OpenAI-compatible `POST /chat/completions` client with optional SSE streaming.
enum ChatClient {
    struct Message: Codable, Sendable {
        var role: String
        var content: String
    }

    struct RequestBody: Codable {
        var model: String
        var messages: [Message]
        var stream: Bool
    }

    enum StreamEvent: Sendable {
        case delta(String)
        case finished
        case failed(String)
    }

    /// Stream assistant tokens. Calls `onEvent` on the cooperative task's executor;
    /// callers should hop to MainActor as needed.
    static func streamChat(
        baseURL: String,
        apiKey: String,
        model: String,
        messages: [Message],
        onEvent: @escaping @Sendable (StreamEvent) -> Void
    ) async {
        let root = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: root + "/chat/completions") else {
            onEvent(.failed("Invalid base URL."))
            return
        }
        if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onEvent(.failed("API key is empty — open Chat settings."))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120

        let body = RequestBody(model: model, messages: messages, stream: true)
        do {
            request.httpBody = try JSONEncoder().encode(body)
        } catch {
            onEvent(.failed("Could not encode request."))
            return
        }

        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                var errBody = ""
                for try await line in bytes.lines {
                    errBody += line
                    if errBody.count > 2000 { break }
                }
                let snippet = errBody.isEmpty ? "HTTP \(http.statusCode)" : errBody
                onEvent(.failed(snippet))
                return
            }

            var sawDelta = false
            for try await line in bytes.lines {
                if Task.isCancelled {
                    onEvent(.finished)
                    return
                }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("data:") else { continue }
                let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" {
                    onEvent(.finished)
                    return
                }
                if let delta = parseDelta(payload), !delta.isEmpty {
                    sawDelta = true
                    onEvent(.delta(delta))
                }
            }
            if !sawDelta {
                // Some proxies ignore stream=true; fall back to a one-shot request.
                await nonStreamingFallback(
                    baseURL: baseURL,
                    apiKey: apiKey,
                    model: model,
                    messages: messages,
                    onEvent: onEvent
                )
                return
            }
            onEvent(.finished)
        } catch is CancellationError {
            onEvent(.finished)
        } catch {
            onEvent(.failed(error.localizedDescription))
        }
    }

    private static func nonStreamingFallback(
        baseURL: String,
        apiKey: String,
        model: String,
        messages: [Message],
        onEvent: @escaping @Sendable (StreamEvent) -> Void
    ) async {
        let root = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: root + "/chat/completions") else {
            onEvent(.failed("Invalid base URL."))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 120
        do {
            request.httpBody = try JSONEncoder().encode(
                RequestBody(model: model, messages: messages, stream: false)
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                onEvent(.failed(text))
                return
            }
            if let content = parseMessageContent(data), !content.isEmpty {
                onEvent(.delta(content))
                onEvent(.finished)
            } else {
                onEvent(.failed("Empty response from provider."))
            }
        } catch {
            onEvent(.failed(error.localizedDescription))
        }
    }

    private static func parseDelta(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        return nil
    }

    private static func parseMessageContent(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return nil
        }
        return content
    }
}
