import Foundation
import Testing
@testable import LuxCore

@Suite("Tools")
struct ToolsTests {
    private func run(_ source: String) -> (InterpretResult, String) {
        SandboxFS.resetToDocuments()
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        return (vm.interpret(source), output)
    }

    @Test("parseXml extracts tag bodies")
    func parseXml() {
        let (result, output) = run(#"""
        var items = parseXml("<root><item>a</item><item>b</item></root>", "item");
        print len(items);
        print items[0];
        print items[1];
        """#)
        #expect(result == .ok)
        #expect(output.contains("2"))
        #expect(output.contains("a"))
        #expect(output.contains("b"))
    }

    @Test("formatLux indents braces and newlines after semicolons")
    func formatLux() {
        let messy = "class A{init(){this.x=1;}hi(){return this.x;}}"
        let pretty = LuxFormatter.format(messy)
        #expect(pretty.contains("class A {"))
        #expect(pretty.contains("\n    init() {"))
        #expect(pretty.contains("this.x = 1;"))
        #expect(pretty.hasSuffix("\n"))

        let (result, output) = run("print formatLux(\"var x=1;\");")
        #expect(result == .ok)
        #expect(output.contains("var x = 1;"))
    }

    @Test("LuxLint reports missing semicolon")
    func lint() {
        let errors = LuxLint.diagnose("print 1\nprint 2;")
        #expect(!errors.isEmpty)
        #expect(errors.contains { $0.message.contains("';'") })
    }

    @Test("sqlite connect query close in Documents")
    func sqlite() throws {
        let dbPath = "test_apple_\(UUID().uuidString).sqlite"
        let url = try SandboxFS.resolve(dbPath)
        defer { try? FileManager.default.removeItem(at: url) }

        let (result, output) = run("""
        var db = dbConnect("sqlite", "\(dbPath)");
        dbQuery(db, "CREATE TABLE t(id INTEGER, name TEXT);");
        dbQuery(db, "INSERT INTO t VALUES (1, 'lux');");
        var rows = dbQuery(db, "SELECT id, name FROM t;");
        print len(rows);
        print rows[0].name;
        print dbClose(db);
        """)
        #expect(result == .ok)
        #expect(output.contains("1"))
        #expect(output.contains("lux"))
        #expect(output.contains("true"))
    }
}
