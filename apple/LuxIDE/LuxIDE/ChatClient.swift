import Foundation

/// OpenAI-compatible `POST /chat/completions` client with optional SSE streaming.
enum ChatClient {
    struct Message: Codable, Sendable {
        var role: String
        var content: String
    }

    struct GenerationOptions: Sendable {
        /// Cap on completion tokens (OpenAI-compatible). Nil = provider default.
        var maxTokens: Int?
        /// Ollama-style context window (`options.num_ctx`). Nil = omit.
        var numCtx: Int?
    }

    struct TokenUsage: Sendable, Equatable {
        var promptTokens: Int?
        var completionTokens: Int?
        var totalTokens: Int?

        var summary: String {
            var parts: [String] = []
            if let p = promptTokens { parts.append("in \(p)") }
            if let c = completionTokens { parts.append("out \(c)") }
            if let t = totalTokens, promptTokens == nil || completionTokens == nil {
                parts.append("total \(t)")
            } else if let t = totalTokens, promptTokens != nil, completionTokens != nil {
                // keep total only if it adds info beyond in+out
                if t != (promptTokens ?? 0) + (completionTokens ?? 0) {
                    parts.append("total \(t)")
                }
            }
            return parts.isEmpty ? "" : parts.joined(separator: " · ")
        }
    }

    struct RequestBody: Encodable {
        var model: String
        var messages: [Message]
        var stream: Bool
        var max_tokens: Int?
        var options: OllamaOptions?
        var stream_options: StreamOptions?

        struct OllamaOptions: Encodable {
            var num_ctx: Int?
        }

        struct StreamOptions: Encodable {
            var include_usage: Bool
        }

        init(model: String, messages: [Message], stream: Bool, generation: GenerationOptions = .init()) {
            self.model = model
            self.messages = messages
            self.stream = stream
            self.max_tokens = generation.maxTokens.flatMap { $0 > 0 ? $0 : nil }
            if let n = generation.numCtx, n > 0 {
                self.options = OllamaOptions(num_ctx: n)
            } else {
                self.options = nil
            }
            // OpenAI-compatible: ask for usage on the final SSE chunk.
            self.stream_options = stream ? StreamOptions(include_usage: true) : nil
        }
    }

    enum StreamEvent: Sendable {
        case delta(String)
        case usage(TokenUsage)
        case finished
        case failed(String)
    }

    /// Keep newest messages under an approximate character budget (history trim).
    static func trimMessages(_ messages: [Message], budgetChars: Int) -> (messages: [Message], trimmed: Bool) {
        guard budgetChars > 0 else { return (messages, false) }
        var total = 0
        var kept: [Message] = []
        for msg in messages.reversed() {
            let cost = msg.content.count + 16
            if !kept.isEmpty, total + cost > budgetChars {
                break
            }
            // Always keep at least the latest message; truncate if it alone exceeds budget.
            if kept.isEmpty, cost > budgetChars {
                let prefix = String(msg.content.prefix(max(256, budgetChars - 80)))
                kept.append(Message(
                    role: msg.role,
                    content: prefix + "\n\n…[truncated to fit context budget]"
                ))
                total = budgetChars
                break
            }
            kept.append(msg)
            total += cost
        }
        kept.reverse()
        return (kept, kept.count < messages.count)
    }

    /// `GET {baseURL}/models` — OpenAI-compatible (Ollama `/v1/models` works).
    static func listModels(baseURL: String, apiKey: String) async throws -> [String] {
        let root = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: root + "/models") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        applyAuth(&request, apiKey: apiKey)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "ChatClient", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: text,
            ])
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        // OpenAI / Ollama v1: { "data": [ { "id": "…" }, … ] }
        if let dataArr = obj["data"] as? [[String: Any]] {
            return dataArr.compactMap { $0["id"] as? String }.sorted()
        }
        // Native Ollama /api/tags shape if someone points baseURL at :11434 without /v1
        if let models = obj["models"] as? [[String: Any]] {
            return models.compactMap { $0["name"] as? String }.sorted()
        }
        return []
    }

    private static func applyAuth(_ request: inout URLRequest, apiKey: String) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Ollama ignores auth; cloud providers need Bearer. Empty key is OK for LAN Ollama.
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Stream assistant tokens. Calls `onEvent` on the cooperative task's executor;
    /// callers should hop to MainActor as needed.
    static func streamChat(
        baseURL: String,
        apiKey: String,
        model: String,
        messages: [Message],
        generation: GenerationOptions = .init(),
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
        applyAuth(&request, apiKey: apiKey)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 120

        let body = RequestBody(model: model, messages: messages, stream: true, generation: generation)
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
                if let usage = parseUsageJSON(payload) {
                    onEvent(.usage(usage))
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
                    generation: generation,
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
        generation: GenerationOptions = .init(),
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
        applyAuth(&request, apiKey: apiKey)
        request.timeoutInterval = 120
        do {
            request.httpBody = try JSONEncoder().encode(
                RequestBody(model: model, messages: messages, stream: false, generation: generation)
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
                onEvent(.failed(text))
                return
            }
            if let usage = parseUsageData(data) {
                onEvent(.usage(usage))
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

    private static func parseUsageJSON(_ json: String) -> TokenUsage? {
        guard let data = json.data(using: .utf8) else { return nil }
        return parseUsageData(data)
    }

    private static func parseUsageData(_ data: Data) -> TokenUsage? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let usage = obj["usage"] as? [String: Any] {
            let prompt = intValue(usage["prompt_tokens"]) ?? intValue(usage["input_tokens"])
            let completion = intValue(usage["completion_tokens"]) ?? intValue(usage["output_tokens"])
            let total = intValue(usage["total_tokens"])
            if prompt != nil || completion != nil || total != nil {
                return TokenUsage(promptTokens: prompt, completionTokens: completion, totalTokens: total)
            }
        }
        // Native Ollama fields sometimes appear on the root object.
        let prompt = intValue(obj["prompt_eval_count"])
        let completion = intValue(obj["eval_count"])
        if prompt != nil || completion != nil {
            let total: Int? = {
                if let p = prompt, let c = completion { return p + c }
                return nil
            }()
            return TokenUsage(promptTokens: prompt, completionTokens: completion, totalTokens: total)
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let d = any as? Double { return Int(d) }
        return nil
    }
}
