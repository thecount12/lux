import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct ContentView: View {
    @State private var model = IDEViewModel()
    @State private var chat = ChatViewModel()
    @State private var consoleRatio: CGFloat = 0.32
    @State private var showingNewFile = false
    @State private var newFileName = "script.lux"
    @State private var showFind = false
    @State private var revealLine: Int? = nil
    @State private var showingFolderPicker = false
    @State private var showingChat = false
    @State private var editorScrollY: CGFloat = 0

    var body: some View {
        NavigationSplitView {
            fileSidebar
                .navigationTitle(model.projectLabel)
                #if os(iOS) || os(visionOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
        } detail: {
            editorAndConsole
                .navigationTitle(model.selectedFile.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Lux")
                #if os(iOS) || os(visionOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            openChat()
                        } label: {
                            Image(systemName: "bubble.left.and.bubble.right")
                        }
                        .keyboardShortcut("k", modifiers: [.command, .shift])
                        .help("Chat (OpenAI-compatible)")
                        if model.isLuxFile {
                            Button("Format") { model.formatSource() }
                                .keyboardShortcut("i", modifiers: [.command, .shift])
                            Button("Lint") { model.lintSource() }
                                .keyboardShortcut("l", modifiers: [.command, .shift])
                        }
                        Button {
                            showFind.toggle()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .keyboardShortcut("f", modifiers: .command)
                        Button("Save") { model.saveCurrent() }
                            .disabled(model.selectedFile == nil || !model.isDirty)
                        Button("Export") { model.exportCurrent() }
                            .disabled(model.selectedFile == nil)
                        #if os(iOS) || os(visionOS)
                        if !model.source.isEmpty {
                            ShareLink(item: model.source) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        #endif
                        if model.isLuxFile {
                            Button("Copy") { model.copyConsole() }
                                .disabled(model.console.isEmpty)
                            Button("Clear") { model.clearConsole() }
                                .disabled(model.console.isEmpty)
                            Button(model.isRunning ? "Running…" : "Run") {
                                model.run()
                            }
                            .keyboardShortcut("r", modifiers: .command)
                            .disabled(model.isRunning)
                        }
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: .luxRun)) { _ in
            model.run()
        }
        .onReceive(NotificationCenter.default.publisher(for: .luxOpenProject)) { _ in
            model.requestFolderPicker()
        }
        .onReceive(NotificationCenter.default.publisher(for: .luxFind)) { _ in
            showFind = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .luxChat)) { _ in
            openChat()
        }
        .sheet(isPresented: $showingChat) {
            ChatView(chat: chat)
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 480)
                #endif
        }
        .onChange(of: model.wantsFolderPicker) { _, wants in
            if wants {
                showingFolderPicker = true
                model.wantsFolderPicker = false
            }
        }
        .fileImporter(
            isPresented: $showingFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    model.openImportedFolder(url)
                }
            case .failure(let error):
                model.status = "Open Folder failed: \(error.localizedDescription)"
            }
        }
        .alert("New file", isPresented: $showingNewFile) {
            TextField("name.lux / .py / .js …", text: $newFileName)
            Button("Create") {
                model.createFile(named: newFileName)
                newFileName = "script.lux"
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func openChat() {
        chat.bufferName = model.selectedFile ?? ""
        chat.bufferSource = model.source
        showingChat = true
    }

    private var fileSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Open Folder…") { model.requestFolderPicker() }
                Button("Documents") { model.useDocuments() }
            }
            #if os(macOS)
            .buttonStyle(.borderless)
            #endif
            .padding(8)
            Divider()

            List(selection: Binding(
                get: { model.selectedFile },
                set: { name in
                    if let name { model.openFile(name) }
                }
            )) {
                ForEach(model.files, id: \.self) { name in
                    Text(name)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .tag(name)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingNewFile = true
                } label: {
                    Image(systemName: "plus")
                }
                Button(role: .destructive) {
                    model.deleteSelected()
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(model.selectedFile == nil)
            }
        }
    }

    private var editorAndConsole: some View {
        GeometryReader { geo in
            let showConsole = model.isLuxFile
            let consoleHeight = showConsole ? max(140, geo.size.height * consoleRatio) : 0
            let editorHeight = showConsole
                ? max(180, geo.size.height - consoleHeight - 16)
                : max(180, geo.size.height - 16)

            VStack(spacing: 8) {
                editorPane
                    .frame(height: editorHeight)
                    .clipped()
                if showConsole {
                    consolePane
                        .frame(height: consoleHeight)
                        .clipped()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
        }
        .background(backgroundColor)
    }

    private var backgroundColor: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.selectedFile.map { model.isDirty ? "\($0) •" : $0 } ?? "untitled")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if showFind {
                HStack {
                    TextField("Find", text: $model.findQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if let line = model.findNext() {
                                revealLine = line
                            }
                        }
                    Button("Next") {
                        let start = (revealLine ?? 0) + 1
                        if let line = model.findNext(fromLine: start) {
                            revealLine = line
                        }
                    }
                    .keyboardShortcut("g", modifiers: .command)
                    Text(model.findStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button {
                        showFind = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                }
            }

            GeometryReader { pane in
                HStack(alignment: .top, spacing: 0) {
                    LineNumberGutter(
                        source: model.source,
                        errorLines: model.errorLines,
                        scrollOffset: editorScrollY
                    )
                    .frame(width: 44, height: pane.size.height, alignment: .top)
                    .clipped()
                    CodeEditor(
                        text: Binding(
                            get: { model.source },
                            set: { model.source = $0 }
                        ),
                        errorLines: model.errorLines,
                        language: model.editorLanguage,
                        revealLine: $revealLine,
                        onChange: { model.markDirty() },
                        onScroll: { y in editorScrollY = y }
                    )
                    .frame(width: max(0, pane.size.width - 44), height: pane.size.height)
                    .clipped()
                }
                .frame(width: pane.size.width, height: pane.size.height, alignment: .top)
                .clipped()
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        model.errorLines.isEmpty
                            ? Color.primary.opacity(0.12)
                            : Color.red.opacity(0.45),
                        lineWidth: 1
                    )
            )
        }
    }

    private var consolePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Console")
                    .font(.headline)
                if model.serverLive {
                    Text("LIVE")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.2))
                        .foregroundStyle(.green)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
                Button("Copy") { model.copyConsole() }
                    .disabled(model.console.isEmpty)
            }

            TextEditor(text: Binding(
                get: {
                    model.console.isEmpty
                        ? "(output appears here after Run)"
                        : model.console
                },
                set: { _ in }
            ))
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
    }
}

/// Line numbers locked to the editor scroll — they do not scroll independently.
struct LineNumberGutter: View {
    let source: String
    var errorLines: Set<Int> = []
    var scrollOffset: CGFloat = 0

    private var lineCount: Int {
        max(1, source.split(separator: "\n", omittingEmptySubsequences: false).count)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(1...lineCount, id: \.self) { n in
                Text("\(n)")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(errorLines.contains(n) ? Color.red : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 6)
                    .frame(height: 18)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .offset(y: -scrollOffset)
        .frame(width: 44, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
        .background(Color.primary.opacity(0.04))
    }
}

#Preview {
    ContentView()
}
