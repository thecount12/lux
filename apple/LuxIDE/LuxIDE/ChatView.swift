import SwiftUI

/// OpenAI-compatible chat sheet — separate from the Run / LIVE console.
struct ChatView: View {
    @Bindable var chat: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !chat.hasAPIKey {
                    setupBanner
                }
                transcript
                Divider()
                composer
            }
            .navigationTitle("Chat")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if chat.isStreaming {
                        Button("Stop") { chat.cancel() }
                    }
                    Button {
                        chat.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    Button("Clear") { chat.clear() }
                        .disabled(chat.turns.isEmpty && chat.draft.isEmpty)
                }
            }
            .sheet(isPresented: $chat.showSettings) {
                ChatSettingsView(chat: chat)
            }
        }
    }

    private var setupBanner: some View {
        HStack {
            Text("Add an API key in settings to talk to an OpenAI-compatible endpoint.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Settings") { chat.showSettings = true }
                .font(.caption)
        }
        .padding(10)
        .background(Color.primary.opacity(0.06))
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.turns.isEmpty {
                        Text("Ask about Lux, your script, or an OpenAI-compatible model. Console stays for Run / LIVE logs.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                    ForEach(chat.turns) { turn in
                        turnBubble(turn)
                            .id(turn.id)
                    }
                }
                .padding(12)
            }
            .onChange(of: chat.turns.last?.content) { _, _ in
                if let id = chat.turns.last?.id {
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func turnBubble(_ turn: ChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label(for: turn.role))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(roleColor(turn.role))
            Text(turn.content.isEmpty && chat.isStreaming && turn.role == "assistant"
                 ? "…"
                 : turn.content)
                .font(.system(.body, design: turn.role == "assistant" ? .default : .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(roleBackground(turn.role))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Attach current buffer", isOn: $chat.attachBuffer)
                    .font(.caption)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                if chat.attachBuffer, !chat.bufferName.isEmpty {
                    Text(chat.bufferName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !chat.status.isEmpty {
                    Text(chat.status)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message…", text: $chat.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { chat.send() }
                    .disabled(chat.isStreaming)

                Button {
                    chat.send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.isStreaming)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(12)
    }

    private func label(for role: String) -> String {
        switch role {
        case "user": return "You"
        case "assistant": return "Assistant"
        case "error": return "Error"
        default: return role
        }
    }

    private func roleColor(_ role: String) -> Color {
        switch role {
        case "user": return .secondary
        case "assistant": return .accentColor
        case "error": return .red
        default: return .secondary
        }
    }

    private func roleBackground(_ role: String) -> Color {
        switch role {
        case "error": return Color.red.opacity(0.08)
        case "user": return Color.primary.opacity(0.05)
        default: return Color.accentColor.opacity(0.08)
        }
    }
}

struct ChatSettingsView: View {
    @Bindable var chat: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Endpoint") {
                    TextField("Base URL", text: $chat.baseURL)
                        #if os(iOS) || os(visionOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                    TextField("Model", text: $chat.model)
                        #if os(iOS) || os(visionOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                }
                Section("API key") {
                    SecureField("sk-… or provider token", text: $chat.apiKey)
                    Text("Stored in Keychain on this device. Works with OpenAI, Azure OpenAI-compatible gateways, Ollama (`http://127.0.0.1:11434/v1`), etc.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Chat settings")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 280)
        #endif
    }
}
