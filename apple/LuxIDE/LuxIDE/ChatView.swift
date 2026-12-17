import SwiftUI

/// OpenAI-compatible chat sheet — separate from the Run / LIVE console.
struct ChatView: View {
    @Bindable var chat: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if chat.needsAPIKeyHint {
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
            Text("Cloud endpoints need an API key in Settings. LAN Ollama can leave the key blank.")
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
            List {
                if chat.turns.isEmpty {
                    Text("Ask about Lux, your script, or an OpenAI-compatible model. Console stays for Run / LIVE logs.\nSwipe or right‑click a message to delete it; Clear wipes all.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(chat.turns) { turn in
                    turnBubble(turn)
                        .id(turn.id)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                withAnimation {
                                    chat.deleteTurn(id: turn.id)
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                chat.deleteTurn(id: turn.id)
                            } label: {
                                Label("Delete message", systemImage: "trash")
                            }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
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
            HStack {
                Text(label(for: turn.role))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(roleColor(turn.role))
                Spacer()
                Button {
                    chat.deleteTurn(id: turn.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Delete message")
            }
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

            if let usage = chat.lastUsage {
                DisclosureGroup(isExpanded: $chat.showUsageDetails) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sent \(usage.charsSent) characters across \(usage.messageCount) message(s).")
                        if usage.trimmed {
                            Text("Older history trimmed to fit the context budget.")
                        }
                        if let tokens = usage.tokens, !tokens.summary.isEmpty {
                            Text("Provider tokens: \(tokens.summary)")
                        } else {
                            Text("Provider did not return token counts (common on some Ollama builds).")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text(usage.headline)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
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
            settingsForm
                .navigationTitle("Chat settings")
                #if os(iOS) || os(visionOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .onAppear {
                    if chat.availableModels.isEmpty {
                        chat.refreshModels()
                    }
                }
        }
        #if os(macOS)
        .frame(width: 520, height: 560)
        #endif
    }

    private var settingsForm: some View {
        Form {
            Section("Endpoint") {
                wideField("Base URL", text: $chat.baseURL, prompt: "http://host:11434/v1")
                Text("Use `http://10.0.0.22:11434/v1` for Ollama (must include `/v1`).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Model") {
                wideField("Model name", text: $chat.model, prompt: "model name")
                if !chat.availableModels.isEmpty {
                    Picker("From server", selection: $chat.model) {
                        ForEach(chat.availableModels, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    chat.refreshModels()
                } label: {
                    if chat.isLoadingModels {
                        Text("Loading models…")
                    } else {
                        Text("Refresh models")
                    }
                }
                .disabled(chat.isLoadingModels)
                if !chat.modelsError.isEmpty {
                    Text(chat.modelsError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Section("API key") {
                wideSecureField("API key", text: $chat.apiKey, prompt: "optional for Ollama")
                Text("Stored in Keychain. Leave blank for LAN Ollama.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section("Context") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("History budget")
                        Spacer()
                        Text(chat.contextBudgetLabel)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Slider(
                        value: Binding(
                            get: { Double(chat.contextBudgetChars) },
                            set: { chat.contextBudgetChars = Int($0) }
                        ),
                        in: 4_000...128_000,
                        step: 2_000
                    )
                    Text("Older messages drop first when the thread exceeds this size. Defaults are lower on iPad.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                numberRow("Max tokens", prompt: "0 = default", value: $chat.maxTokens)
                numberRow("num_ctx (Ollama)", prompt: "0 = omit", value: $chat.numCtx)
                Text("For big local models, set num_ctx (e.g. 8192 / 32768) to match how you run Ollama.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        #if os(macOS)
        // Default macOS Form is a label | value split. Long prompts were eating the
        // row and leaving a few characters of field on the right (or off-screen).
        .formStyle(.grouped)
        #endif
    }

    private func wideField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(prompt, text: text)
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                #endif
                #if os(iOS) || os(visionOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideSecureField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            SecureField(prompt, text: text)
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func numberRow(_ title: String, prompt: String, value: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(prompt, value: value, format: .number)
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                #endif
                #if os(iOS) || os(visionOS)
                .keyboardType(.numberPad)
                #endif
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
