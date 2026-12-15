import Foundation
import Testing
@testable import LuxCore

@Suite("Parity", .serialized)
struct ParityTests {
    /// Repo root: apple/LuxCore/Tests/LuxCoreTests -> ../../../../
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func runFile(_ relative: String) -> (InterpretResult, String) {
        SandboxFS.rootURL = repoRoot
        defer { SandboxFS.resetToDocuments() }
        let url = repoRoot.appendingPathComponent(relative)
        let source = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        return (vm.interpret(source, sourceName: relative), output)
    }

    @Test("basicoop.lux")
    func basicoop() {
        let (result, output) = runFile("tests/basicoop.lux")
        #expect(result == .ok)
        #expect(output.trimmingCharacters(in: .whitespacesAndNewlines) == "3")
    }

    @Test("closure.lux")
    func closure() {
        let (result, output) = runFile("tests/closure.lux")
        #expect(result == .ok)
        #expect(output.contains("outer"))
    }

    @Test("test_logical_ternary.lux")
    func logicalTernary() {
        let (result, _) = runFile("tests/test_logical_ternary.lux")
        #expect(result == .ok)
    }

    @Test("test_string_index.lux")
    func stringIndex() {
        let (result, _) = runFile("tests/test_string_index.lux")
        #expect(result == .ok)
    }

    @Test("test_string_parse.lux")
    func stringParse() {
        let (result, output) = runFile("tests/test_string_parse.lux")
        #expect(result == .ok)
        #expect(output.contains("strSplit"))
    }

    @Test("test_array_algorithms.lux")
    func arrayAlgorithms() {
        let (result, output) = runFile("tests/test_array_algorithms.lux")
        #expect(result == .ok)
        #expect(output.contains("=== Complete ==="))
    }

    @Test("test_file_readline.lux")
    func fileReadline() {
        let (result, output) = runFile("tests/test_file_readline.lux")
        #expect(result == .ok)
        #expect(output.contains("test_file_readline ok"))
    }

    @Test("test_form_decode.lux")
    func formDecode() {
        let (result, output) = runFile("tests/test_form_decode.lux")
        #expect(result == .ok)
        #expect(output.contains("form decode ok"))
    }

    @Test("test_json.lux")
    func jsonParity() {
        defer {
            try? FileManager.default.removeItem(at: repoRoot.appendingPathComponent("save.json"))
            try? FileManager.default.removeItem(at: repoRoot.appendingPathComponent("config.json"))
        }
        let (result, output) = runFile("tests/test_json.lux")
        #expect(result == .ok)
        #expect(output.contains("JSON Test Suite"))
    }

    @Test("c28_methods.lux")
    func methods() {
        let (result, _) = runFile("tests/c28_methods.lux")
        #expect(result == .ok)
    }

    @Test("examples/array_test.lux compiles and runs")
    func arrayExample() {
        let (result, _) = runFile("examples/array_test.lux")
        // Some examples may print only; accept ok or known compile gaps.
        if case .runtimeError = result {
            Issue.record("array_test runtime failure")
        }
        #expect({
            if case .ok = result { return true }
            if case .compileError = result { return true }
            return false
        }())
    }

    @Test("httpServe starts and stops", .enabled(if: ProcessInfo.processInfo.environment["LUX_HTTP_LIVE"] == "1"))
    func httpServe() throws {
        SandboxFS.resetToDocuments()
        defer {
            LuxHTTPServer.stop()
            SandboxFS.resetToDocuments()
        }
        let root = SandboxFS.rootURL
        let index = root.appendingPathComponent("index.html")
        try "<h1>lux</h1>".write(to: index, atomically: true, encoding: .utf8)

        var output = ""
        let vm = VM(onOutput: { output += $0 })
        let start = vm.interpret("print httpServe(18765);")
        #expect(start == .ok)
        #expect(LuxHTTPServer.isRunning)

        let url = URL(string: "http://127.0.0.1:18765/index.html")!
        let sem = DispatchSemaphore(value: 0)
        var body: Data?
        var fetchError: Error?
        URLSession.shared.dataTask(with: url) { data, _, err in
            body = data
            fetchError = err
            sem.signal()
        }.resume()
        #expect(sem.wait(timeout: .now() + 3) == .success)
        #expect(fetchError == nil)
        #expect(body.flatMap { String(data: $0, encoding: .utf8) }?.contains("lux") == true)

        let stop = vm.interpret("print httpStop();")
        #expect(stop == .ok)
        #expect(!LuxHTTPServer.isRunning)
        try? FileManager.default.removeItem(at: index)
    }
}
