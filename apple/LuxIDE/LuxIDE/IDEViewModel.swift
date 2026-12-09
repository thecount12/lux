import Foundation
import LuxCore
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
#else
import UIKit
#endif

@Observable
final class IDEViewModel {
    var files: [String] = []
    var selectedFile: String?
    var source: String = ""
    var console: String = ""
    var status: String = "Ready"
    var isRunning = false
    var isDirty = false
    /// 1-based line numbers with compile errors (for red gutter highlights).
    var errorLines: Set<Int> = []
    /// Display name for the active project root.
    var projectLabel: String = "Documents"
    var findQuery: String = ""
    var findStatus: String = ""
    /// True while a background `Server` / `httpServe` from the last Run is still up.
    var serverLive = false

    private var projectRoot: URL
    private var securityScoped = false
    /// Kept alive so `print` from HTTP handlers still reaches the console after Run ends.
    private var activeVM: VM?

    private let defaultSource = """
        // Lux on Apple — Cmd+R to run
        // macOS: Open Folder… to edit posix examples/tests

        // --- language demo ---
        class Greeter {
          init(name) {
            this.name = name;
          }
          hello() {
            return "hello, " + this.name;
          }
        }
        var g = Greeter("iPad");
        print g.hello();

        // --- static HTTP server (optional) ---
        // 1) write an index.html into the project folder
        // 2) Run this script
        // 3) open Safari → http://127.0.0.1:8080/
        // 4) later: Run a one-liner  httpStop();
        writeFile("index.html", "<h1>Hello from Lux</h1><p>served by httpServe</p>");
        httpServe(8080);
        """

    init() {
        projectRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        SandboxFS.rootURL = projectRoot
        if let bookmark = UserDefaults.standard.data(forKey: "lux.projectBookmark") {
            restoreBookmark(bookmark)
        }
        refreshFiles()
        if let first = files.first {
            openFile(first)
        } else {
            createFile(named: "hello.lux", contents: defaultSource)
        }
    }

    deinit {
        if securityScoped {
            projectRoot.stopAccessingSecurityScopedResource()
        }
    }

    private func applyRoot(_ url: URL, securityScoped: Bool) {
        if self.securityScoped {
            projectRoot.stopAccessingSecurityScopedResource()
        }
        projectRoot = url.standardizedFileURL
        self.securityScoped = securityScoped
        SandboxFS.rootURL = projectRoot
        projectLabel = projectRoot.lastPathComponent
        UserDefaults.standard.set(projectRoot.path, forKey: "lux.projectPath")
    }

    private func restoreBookmark(_ data: Data) {
        var stale = false
        #if os(macOS)
        let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let resolveOptions: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: resolveOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        guard url.startAccessingSecurityScopedResource() else { return }
        applyRoot(url, securityScoped: true)
        if stale {
            persistBookmark(for: url)
        }
    }

    private func persistBookmark(for url: URL) {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        if let bookmark = try? url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(bookmark, forKey: "lux.projectBookmark")
        }
    }

    /// Apply a folder chosen via NSOpenPanel (macOS) or fileImporter (iPad/visionOS).
    func openImportedFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        applyRoot(url, securityScoped: scoped)
        persistBookmark(for: url)

        selectedFile = nil
        source = ""
        isDirty = false
        errorLines = []
        refreshFiles()
        if let first = files.first {
            openFile(first)
        }
        status = "Opened project \(projectLabel) (\(files.count) files)"
    }

    func openProjectFolder() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Lux project folder (e.g. your lux repo, examples/, or tests/)"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openImportedFolder(url)
        #endif
        // iOS / visionOS: ContentView presents fileImporter via `wantsFolderPicker`.
    }

    /// Set by ContentView; iPad/visionOS Open Folder… flips this so the importer can show.
    var wantsFolderPicker = false

    func requestFolderPicker() {
        #if os(macOS)
        openProjectFolder()
        #else
        wantsFolderPicker = true
        #endif
    }

    func useDocuments() {
        if securityScoped {
            projectRoot.stopAccessingSecurityScopedResource()
            securityScoped = false
        }
        projectRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        SandboxFS.resetToDocuments()
        SandboxFS.rootURL = projectRoot
        projectLabel = "Documents"
        UserDefaults.standard.removeObject(forKey: "lux.projectBookmark")
        UserDefaults.standard.removeObject(forKey: "lux.projectPath")
        selectedFile = nil
        source = ""
        isDirty = false
        refreshFiles()
        if let first = files.first {
            openFile(first)
        } else {
            createFile(named: "hello.lux", contents: defaultSource)
        }
        status = "Using Documents"
    }

    /// Text/code extensions shown in the sidebar (edit anywhere; Run only for `.lux`).
    static let editableExtensions: Set<String> = [
        "lux", "py", "pyw", "js", "mjs", "cjs", "ts", "tsx", "jsx",
        "json", "md", "txt", "html", "htm", "css", "swift", "sh",
        "yml", "yaml", "toml", "c", "h", "hpp", "cpp", "rs", "go",
    ]

    private static let skipPathParts: Set<String> = [
        "node_modules", "__pycache__", ".git", ".build", "dist", "build",
        "vendor", "DerivedData", ".venv", "venv", ".tox", ".mypy_cache",
        "Pods", "Carthage",
    ]

    var isLuxFile: Bool {
        guard let name = selectedFile else { return true }
        return URL(fileURLWithPath: name).pathExtension.lowercased() == "lux"
    }

    var editorLanguage: LuxHighlighter.Language {
        LuxHighlighter.Language.forFile(selectedFile ?? "editor.lux")
    }

    func refreshFiles() {
        files = collectEditableFiles(under: projectRoot)
    }

    private func collectEditableFiles(under root: URL) -> [String] {
        var results: [String] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let rootPath = root.path
        for case let url as URL in enumerator {
            let rel = String(url.path.dropFirst(rootPath.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true

            if Self.skipPathParts.contains(name) {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            // Lux monorepo: skip C/Swift trees when browsing the repo root.
            if name == "posix" || name == "apple" || name == ".build" {
                if isDir { enumerator.skipDescendants() }
                continue
            }
            if isDir { continue }
            let ext = url.pathExtension.lowercased()
            guard Self.editableExtensions.contains(ext) else { continue }
            results.append(rel)
        }
        return results.sorted()
    }

    private func fileURL(_ relative: String) -> URL {
        projectRoot.appendingPathComponent(relative)
    }

    func openFile(_ name: String) {
        if isDirty { saveCurrent() }
        let url = fileURL(name)
        source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        selectedFile = name
        isDirty = false
        errorLines = []
        findStatus = ""
        status = "Opened \(name)"
    }

    func createFile(named name: String? = nil, contents: String? = nil) {
        if isDirty { saveCurrent() }
        var base = (name ?? "script.lux").trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "script.lux" }
        let ext = URL(fileURLWithPath: base).pathExtension.lowercased()
        if ext.isEmpty || !Self.editableExtensions.contains(ext) {
            base += ".lux"
        }
        let pathExt = URL(fileURLWithPath: base).pathExtension
        let stem = URL(fileURLWithPath: base).deletingPathExtension().lastPathComponent
        var candidate = base
        var n = 2
        while files.contains(candidate) {
            candidate = "\(stem)\(n).\(pathExt)"
            n += 1
        }
        let text = contents ?? defaultContents(for: candidate)
        let url = fileURL(candidate)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? text.write(to: url, atomically: true, encoding: .utf8)
        refreshFiles()
        selectedFile = candidate
        source = text
        isDirty = false
        errorLines = []
        status = "Created \(candidate)"
    }

    private func defaultContents(for name: String) -> String {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "py":
            return "# \(name)\nprint(\"hi\")\n"
        case "js", "mjs", "cjs":
            return "// \(name)\nconsole.log(\"hi\");\n"
        case "ts", "tsx", "jsx":
            return "// \(name)\nexport {};\n"
        case "md":
            return "# \(name)\n\n"
        case "json":
            return "{\n}\n"
        case "lux":
            return "// \(name)\nprint \"hi\";\n"
        default:
            return "// \(name)\n"
        }
    }

    func deleteSelected() {
        guard let name = selectedFile else { return }
        let url = fileURL(name)
        try? FileManager.default.removeItem(at: url)
        selectedFile = nil
        source = ""
        isDirty = false
        errorLines = []
        refreshFiles()
        if let next = files.first {
            openFile(next)
        } else {
            createFile(named: "hello.lux", contents: defaultSource)
        }
        status = "Deleted \(name)"
    }

    func saveCurrent() {
        guard let name = selectedFile else { return }
        let url = fileURL(name)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? source.write(to: url, atomically: true, encoding: .utf8)
        isDirty = false
        status = "Saved \(name)"
    }

    func exportCurrent() {
        guard let name = selectedFile else { return }
        saveCurrent()
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: name).lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: "lux") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? source.write(to: url, atomically: true, encoding: .utf8)
        status = "Exported \(url.lastPathComponent)"
        #else
        // iOS: copy path into pasteboard as a stand-in; Share sheet via ContentView.
        UIPasteboard.general.string = source
        status = "Source copied — use Share from the toolbar"
        #endif
    }

    func markDirty() {
        isDirty = true
        if !errorLines.isEmpty {
            errorLines = []
        }
    }

    func clearConsole() {
        console = ""
        status = "Ready"
    }

    func formatSource() {
        guard isLuxFile else {
            status = "Format is Lux-only"
            return
        }
        let formatted = LuxFormatter.format(source)
        if formatted != source {
            source = formatted
            isDirty = true
            status = "Formatted"
        } else {
            status = "Already formatted"
        }
    }

    func lintSource() {
        guard isLuxFile else {
            status = "Lint is Lux-only"
            return
        }
        errorLines = []
        let errors = LuxLint.diagnose(source, sourceName: selectedFile ?? "editor.lux")
        if errors.isEmpty {
            console = "Lint OK — no issues.\n"
            status = "Lint OK"
            return
        }
        errorLines = Set(errors.map(\.line))
        console = errors.map { formatCompileError($0) }.joined(separator: "\n") + "\n"
        if errors.contains(where: { $0.message.contains("';'") || $0.message.contains("semicolon") }) {
            console += "\nTip: Lux statements need a trailing ';'\n"
        }
        status = "Lint: \(errors.count) issue(s)"
    }

    /// Returns 1-based line of the next find match, or nil.
    @discardableResult
    func findNext(fromLine: Int = 1) -> Int? {
        let q = findQuery
        guard !q.isEmpty else {
            findStatus = ""
            return nil
        }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let start = max(0, fromLine - 1)
        for offset in 0..<lines.count {
            let idx = (start + offset) % lines.count
            if lines[idx].localizedCaseInsensitiveContains(q) {
                let line = idx + 1
                findStatus = "Line \(line)"
                return line
            }
        }
        findStatus = "No matches"
        return nil
    }

    func copyConsole() {
        guard !console.isEmpty else { return }
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(console, forType: .string)
        #else
        UIPasteboard.general.string = console
        #endif
        status = "Console copied"
    }

    private func appendConsole(_ text: String) {
        let apply = {
            self.console += text
            self.refreshServerLive()
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    private func refreshServerLive() {
        serverLive = LuxRoutedServer.isRunning || LuxHTTPServer.isRunning
    }

    func run() {
        guard !isRunning else { return }
        guard isLuxFile else {
            status = "Run is Lux-only — use Cursor/terminal for Python & JS"
            return
        }
        saveCurrent()
        isRunning = true
        console = ""
        errorLines = []
        serverLive = false
        status = "Running…"
        SandboxFS.rootURL = projectRoot

        let source = self.source
        let name = selectedFile ?? "editor.lux"
        let vm = VM(onOutput: { [weak self] text in
            self?.appendConsole(text)
        })
        activeVM = vm
        let result = vm.interpret(source, sourceName: name)

        switch result {
        case .ok:
            if console.isEmpty {
                console = "(no output)\n"
            }
            refreshServerLive()
            status = serverLive ? "Finished — server live (console keeps updating)" : "Finished"
        case .compileError(let errors):
            errorLines = Set(errors.map(\.line))
            console = errors.map { formatCompileError($0) }.joined(separator: "\n") + "\n"
            if errors.contains(where: { $0.message.contains("';'") || $0.message.contains("semicolon") }) {
                console += "\nTip: Lux statements need a trailing ';'\n"
            }
            status = "Compile error — see highlighted line(s)"
            activeVM = nil
        case .runtimeError(let message):
            appendConsole("Runtime error: \(message)\n")
            status = "Runtime error"
            refreshServerLive()
            if !serverLive {
                activeVM = nil
            }
        }

        isRunning = false
        refreshFiles()
    }

    private func formatCompileError(_ err: CompileError) -> String {
        let where_ = err.lexeme.map { " at '\($0)'" } ?? ""
        var line = "line \(err.line)\(where_): \(err.message)"
        if err.message.contains("';'") {
            line += "  ← missing semicolon?"
        }
        return line
    }
}
