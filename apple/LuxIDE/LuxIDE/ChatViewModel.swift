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

@MainActor
@Observable
final class ChatViewModel {
    var turns: [ChatTurn] = []
    var draft: String = ""
    var attachBuffer = false
    var isStreaming = false
    var status: String = ""
    var showSettings = false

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
    private static let defaultBaseURL = "https://api.openai.com/v1"
    private static let defaultModel = "gpt-4o-mini"

    init() {
        baseURL = UserDefaults.standard.string(forKey: Self.baseURLKey) ?? Self.defaultBaseURL
        model = UserDefaults.standard.string(forKey: Self.modelKey) ?? Self.defaultModel
        apiKey = ChatKeychain.loadAPIKey()
    }

    var hasAPIKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func clear() {
        cancel()
        turns = []
        status = ""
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
        status = "Thinking…"

        let outbound: [ChatClient.Message] = turns.compactMap { turn in
            if turn.id == assistantID { return nil }
            if turn.role == "error" { return nil }
            return ChatClient.Message(role: turn.role, content: turn.content)
        }

        let base = baseURL
        let key = apiKey
        let modelName = model

        streamTask = Task { [weak self] in
            let events = AsyncStream<ChatClient.StreamEvent> { continuation in
                Task {
                    await ChatClient.streamChat(
                        baseURL: base,
                        apiKey: key,
                        model: modelName,
                        messages: outbound
                    ) { event in
                        continuation.yield(event)
                        switch event {
                        case .finished, .failed:
                            continuation.finish()
                        case .delta:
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
