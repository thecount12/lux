import Foundation
import Observation

struct ChatTurn: Identifiable, Equatable {
    let id: UUID
    var role: String // "user" | "assistant" | "error"
    var content: String

    init(id: UUID = UUID(), role: String, content: String) {
        self.id = id
        self.role = role
        self.content = content
    }
}

/// Compact stats for the last outbound request (collapsed in the UI by default).
struct ChatUsageReport: Equatable {
    var charsSent: Int
    var messageCount: Int
    var trimmed: Bool
    var tokens: ChatClient.TokenUsage?

    var headline: String {
        var s = "\(charsSent) chars · \(messageCount) msg"
        if trimmed { s += " · trimmed" }
        if let t = tokens?.summary, !t.isEmpty {
            s += " · \(t)"
        }
        return s
    }
}

@MainActor
@Observable
final class ChatViewModel {
    var turns: [ChatTurn] = []
    var draft: String = ""
    var attachBuffer = false
    var isStreaming = false
    var status: String = ""
    var showSettings = false
    var availableModels: [String] = []
    var isLoadingModels = false
    var modelsError: String = ""
    /// Last request size / tokens — DisclosureGroup in ChatView stays collapsed.
    var lastUsage: ChatUsageReport?
    var showUsageDetails = false

    /// Approximate history budget (characters) sent to the model. Older turns drop first.
    var contextBudgetChars: Int {
        didSet { UserDefaults.standard.set(contextBudgetChars, forKey: Self.budgetKey) }
    }
    /// Completion cap (`max_tokens`). 0 = omit (provider default).
    var maxTokens: Int {
        didSet { UserDefaults.standard.set(maxTokens, forKey: Self.maxTokensKey) }
    }
    /// Ollama `options.num_ctx`. 0 = omit.
    var numCtx: Int {
        didSet { UserDefaults.standard.set(numCtx, forKey: Self.numCtxKey) }
    }

    var baseURL: String {
        didSet { UserDefaults.standard.set(baseURL, forKey: Self.baseURLKey) }
    }
    var model: String {
        didSet { UserDefaults.standard.set(model, forKey: Self.modelKey) }
    }
    var apiKey: String {
        didSet { ChatKeychain.saveAPIKey(apiKey) }
    }

    /// Latest editor buffer (set by ContentView when opening chat / sending).
    var bufferName: String = ""
    var bufferSource: String = ""

    private var streamTask: Task<Void, Never>?
    private static let baseURLKey = "lux.chat.baseURL"
    private static let modelKey = "lux.chat.model"
    private static let budgetKey = "lux.chat.contextBudgetChars"
    private static let maxTokensKey = "lux.chat.maxTokens"
    private static let numCtxKey = "lux.chat.numCtx"
    private static let defaultBaseURL = "https://api.openai.com/v1"
    private static let defaultModel = "gpt-4o-mini"
    #if os(iOS) || os(visionOS)
    private static let defaultBudget = 24_000
    #else
    private static let defaultBudget = 48_000
    #endif

    init() {
        baseURL = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? Self.defaultBaseURL
        model = UserDefaults.standard.string(forKey: Self.modelKey) ?? Self.defaultModel
        apiKey = ChatKeychain.loadAPIKey()
        let storedBudget = UserDefaults.standard.object(forKey: Self.budgetKey) as? Int
        contextBudgetChars = storedBudget ?? Self.defaultBudget
        maxTokens = UserDefaults.standard.object(forKey: Self.maxTokensKey) as? Int ?? 0
        numCtx = UserDefaults.standard.object(forKey: Self.numCtxKey) as? Int ?? 0
    }

    var contextBudgetLabel: String {
        if contextBudgetChars >= 1000 {
            return String(format: "%.0fk chars", Double(contextBudgetChars) / 1000.0)
        }
        return "\(contextBudgetChars) chars"
    }

    /// Cloud providers need a key; LAN Ollama does not.
    var needsAPIKeyHint: Bool {
        let host = (URL(string: baseURL)?.host ?? "").lowercased()
        if host == "localhost" || host == "127.0.0.1" || host.hasPrefix("10.")
            || host.hasPrefix("192.168.") || host.hasPrefix("172.") {
            return false
        }
        return apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func refreshModels() {
        guard !isLoadingModels else { return }
        isLoadingModels = true
        modelsError = ""
        let base = baseURL
        let key = apiKey
        Task {
            do {
                let names = try await ChatClient.listModels(baseURL: base, apiKey: key)
                availableModels = names
                if model.isEmpty, let first = names.first {
                    model = first
                } else if !names.isEmpty, !names.contains(model) {
                    // keep typed model, but surface that it's not in the list
                }
                if names.isEmpty {
                    modelsError = "No models returned — check base URL ends with /v1"
                }
            } catch {
                modelsError = error.localizedDescription
                availableModels = []
            }
            isLoadingModels = false
        }
    }

    func clear() {
        cancel()
        turns = []
        status = ""
        lastUsage = nil
    }

    /// Remove one turn. If it's the in-flight assistant reply, cancel streaming first.
    func deleteTurn(id: UUID) {
        if isStreaming, let last = turns.last, last.id == id, last.role == "assistant" {
            cancel()
        }
        turns.removeAll { $0.id == id }
        if turns.isEmpty {
            status = ""
        }
    }

    func cancel() {
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }

        var userText = text
        if attachBuffer, !bufferSource.isEmpty {
            let name = bufferName.isEmpty ? "buffer.lux" : bufferName
            userText += "\n\n---\nAttached \(name):\n```lux\n\(bufferSource)\n```\n"
        }

        draft = ""
        turns.append(ChatTurn(role: "user", content: userText))
        let assistantID = UUID()
        turns.append(ChatTurn(id: assistantID, role: "assistant", content: ""))
        isStreaming = true

        let fullOutbound: [ChatClient.Message] = turns.compactMap { turn in
            if turn.id == assistantID { return nil }
            if turn.role == "error" { return nil }
            return ChatClient.Message(role: turn.role, content: turn.content)
        }
        let trimmed = ChatClient.trimMessages(fullOutbound, budgetChars: contextBudgetChars)
        let outbound = trimmed.messages
        let charsSent = outbound.reduce(0) { $0 + $1.content.count }
        lastUsage = ChatUsageReport(
            charsSent: charsSent,
            messageCount: outbound.count,
            trimmed: trimmed.trimmed,
            tokens: nil
        )
        status = trimmed.trimmed
            ? "Thinking… (trimmed older messages)"
            : "Thinking…"

        let base = baseURL
        let key = apiKey
        let modelName = model
        let generation = ChatClient.GenerationOptions(
            maxTokens: maxTokens > 0 ? maxTokens : nil,
            numCtx: numCtx > 0 ? numCtx : nil
        )

        streamTask = Task { [weak self] in
            let events = AsyncStream<ChatClient.StreamEvent> { continuation in
                Task {
                    await ChatClient.streamChat(
                        baseURL: base,
                        apiKey: key,
                        model: modelName,
                        messages: outbound,
                        generation: generation
                    ) { event in
                        continuation.yield(event)
                        switch event {
                        case .finished, .failed:
                            continuation.finish()
                        case .delta, .usage:
                            break
                        }
                    }
                }
            }
            for await event in events {
                guard let self else { return }
                self.handle(event, assistantID: assistantID)
            }
        }
    }

    private func handle(_ event: ChatClient.StreamEvent, assistantID: UUID) {
        switch event {
        case .delta(let text):
            if let idx = turns.firstIndex(where: { $0.id == assistantID }) {
                turns[idx].content += text
            }
            status = "Streaming…"
        case .usage(let tokens):
            if lastUsage != nil {
                lastUsage?.tokens = tokens
            } else {
                lastUsage = ChatUsageReport(charsSent: 0, messageCount: 0, trimmed: false, tokens: tokens)
            }
        case .finished:
            isStreaming = false
            streamTask = nil
            if let idx = turns.firstIndex(where: { $0.id == assistantID }),
               turns[idx].content.isEmpty {
                turns[idx].content = "(no content)"
            }
            status = ""
        case .failed(let message):
            isStreaming = false
            streamTask = nil
            if let idx = turns.firstIndex(where: { $0.id == assistantID }) {
                if turns[idx].content.isEmpty {
                    turns.remove(at: idx)
                }
            }
            turns.append(ChatTurn(role: "error", content: message))
            status = "Error"
        }
    }
}
