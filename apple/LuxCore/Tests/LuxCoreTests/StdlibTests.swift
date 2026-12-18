import Foundation
import Testing
@testable import LuxCore

@Suite("Stdlib")
struct StdlibTests {
    private func run(_ source: String) -> (InterpretResult, String) {
        SandboxFS.resetToDocuments()
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        return (vm.interpret(source), output)
    }

    @Test("help lists natives and documents httpServe")
    func helpNative() {
        let (listResult, listOut) = run("help();")
        #expect(listResult == .ok)
        #expect(listOut.contains("httpServe"))
        #expect(listOut.contains("LuxCore"))

        let (oneResult, oneOut) = run(#"help("httpServe");"#)
        #expect(oneResult == .ok)
        #expect(oneOut.contains("httpServe(port"))
        #expect(oneOut.contains("static-file"))

        let (serverHelp, serverOut) = run(#"help("Server");"#)
        #expect(serverHelp == .ok)
        #expect(serverOut.contains("Server") && (serverOut.contains("class") || serverOut.contains("get")))
    }

    @Test("sha256 and hmacSha256")
    func crypto() {
        let (result, output) = run(#"""
        print sha256("abc");
        print hmacSha256("key", "abc");
        """#)
        #expect(result == .ok)
        // Known SHA-256("abc")
        #expect(output.contains("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        #expect(output.split(separator: "\n").count >= 2)
    }

    @Test("markdownToHtml basics")
    func markdown() {
        let (result, output) = run(#"""
        print markdownToHtml("# Hi\n\nHello **world**");
        """#)
        #expect(result == .ok)
        #expect(output.contains("<h1>Hi</h1>"))
        #expect(output.contains("<strong>world</strong>"))
    }

    @Test("renderTemplate with for and vars")
    func templates() throws {
        let tplURL = try SandboxFS.resolve("t_apple.tpl")
        try """
        Hello {{ name }}
        {% for x in items %}[{{ x }}]{% endfor %}
        """.write(to: tplURL, atomically: true, encoding: .utf8)

        // Build ctx via JSON → Object instance
        let (result, output) = run(#"""
        var ctx = parseJSON("{\"name\":\"Lux\",\"items\":[\"a\",\"b\"]}");
        print renderTemplate("t_apple.tpl", ctx);
        """#)
        #expect(result == .ok)
        #expect(output.contains("Hello Lux"))
        #expect(output.contains("[a][b]"))
        try? FileManager.default.removeItem(at: tplURL)
    }

    @Test("relativePath matches /var and /private/var")
    func relativePathAliases() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lux-rel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = nested.appendingPathComponent("Split.lux")
        try "print 1;\n".write(to: file, atomically: true, encoding: .utf8)

        let unresolvedRoot = URL(fileURLWithPath: root.path)
        let resolvedFile = URL(fileURLWithPath: file.resolvingSymlinksInPath().path)
        #expect(SandboxFS.relativePath(of: resolvedFile, under: unresolvedRoot) == "nested/Split.lux")

        let privateFile: URL
        if file.path.hasPrefix("/var/") {
            privateFile = URL(fileURLWithPath: "/private" + file.path)
        } else if file.resolvingSymlinksInPath().path.hasPrefix("/private/var/") {
            privateFile = file.resolvingSymlinksInPath()
        } else {
            privateFile = file
        }
        #expect(SandboxFS.relativePath(of: privateFile, under: unresolvedRoot) == "nested/Split.lux")
        #expect(SandboxFS.relativePath(of: file, under: root) != "ocuments/Split.lux")
    }

    @Test("strFind / strSplit / strSlice / strTrim / strStartsWithAt")
    func stringHelpers() {
        let (result, output) = run(#"""
        var text = "alpha,beta,gamma";
        print strFind(text, "beta");
        print strFind(text, "beta", 7);
        print strStartsWithAt(text, "beta", 6);
        print strSlice(text, 6, 10);
        print strTrim("  hi  ");
        var parts = strSplit(text, ",");
        print parts.length;
        print parts[1];
        var chars = strSplit("ab", "");
        print chars.length;
        """#)
        #expect(result == .ok)
        #expect(output.contains("6"))
        #expect(output.contains("-1"))
        #expect(output.contains("true"))
        #expect(output.contains("beta"))
        #expect(output.contains("hi"))
        #expect(output.contains("3"))
        #expect(output.contains("2"))
    }

    @Test("sleep math array helpers createDir parseJSON instances")
    func parityStdlib() throws {
        let dirName = "parity_dir_\(UUID().uuidString)"
        defer {
            if let url = try? SandboxFS.resolve(dirName) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let (result, output) = run("""
        print floor(3.9);
        print ceil(3.1);
        print abs(-4);
        print sqrt(9);
        print pow(2, 3);
        var nums = [3, 1, 2];
        arraySort(nums);
        print nums[0];
        print arrayIndexOf(nums, 2);
        print arrayContains(nums, 9);
        print arrayBinarySearch(nums, 2);
        print createDir("\(dirName)");
        print createDir("\(dirName)");
        var o = parseJSON("{\\"name\\":\\"Lux\\"}");
        print o.name;
        print parseJSON("not-json") == nil;
        var missing = File("no_such_parity_file.txt");
        print missing.ok;
        """)
        #expect(result == .ok)
        #expect(output.contains("3"))
        #expect(output.contains("4"))
        #expect(output.contains("8"))
        #expect(output.contains("1"))
        #expect(output.contains("true"))
        #expect(output.contains("false"))
        #expect(output.contains("Lux"))
    }

    @Test("parseCSV getField and httpPut docs")
    func csvAndFields() {
        let (result, output) = run(#"""
        var rows = parseCSV("a, b\n\"c,d\",e");
        print rows.length;
        print rows[0][1];
        print rows[1][0];
        var tsv = parseCSV("x\ty", "\t");
        print tsv[0][1];
        var o = parseJSON("{\"name\":\"Lux\"}");
        print getField(o, "name");
        print getField(o, "missing") == nil;
        print parseCSV(nil) == nil;
        """#)
        #expect(result == .ok)
        #expect(output.contains("2"))
        #expect(output.contains("b"))
        #expect(output.contains("c,d"))
        #expect(output.contains("y"))
        #expect(output.contains("Lux"))
        #expect(output.contains("true"))
    }

    @Test("args and getenv")
    func argsAndGetenv() {
        setenv("LUX_APPLE_TEST_ENV", "hello-lux", 1)
        defer { unsetenv("LUX_APPLE_TEST_ENV") }

        SandboxFS.resetToDocuments()
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        vm.scriptArgs = ["alpha", "beta"]
        let result = vm.interpret(#"""
        print args().length;
        print args()[0];
        print args()[1];
        print getenv("LUX_APPLE_TEST_ENV");
        print getenv("LUX_APPLE_TEST_ENV_MISSING") == nil;
        """#)
        #expect(result == .ok)
        #expect(output.contains("2"))
        #expect(output.contains("alpha"))
        #expect(output.contains("beta"))
        #expect(output.contains("hello-lux"))
        #expect(output.contains("true"))
    }

    @Test("httpStat and httpStream against local httpServe")
    func httpStatAndStream() throws {
        SandboxFS.resetToDocuments()
        defer {
            LuxHTTPServer.stop()
            SandboxFS.resetToDocuments()
        }
        let root = SandboxFS.rootURL
        let ndjson = root.appendingPathComponent("stream_ndjson.txt")
        try "{\"n\":1}\n{\"n\":2}\r\n\n{\"n\":3}".write(to: ndjson, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: ndjson) }

        let port = 18771
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        let start = vm.interpret("print httpServe(\(port));")
        #expect(start == .ok)
        #expect(LuxHTTPServer.isRunning)

        let result = vm.interpret(#"""
        var r = httpStat("GET", "http://127.0.0.1:\#(port)/stream_ndjson.txt", nil, nil);
        print r.status;
        print r.error == nil;
        print r.bytes > 0;
        print r.reused == false;

        var lines = [];
        fun onLine(line) {
            lines[lines.length] = line;
        }
        var ok = httpStream("GET", "http://127.0.0.1:\#(port)/stream_ndjson.txt", nil, nil, onLine);
        print ok;
        print lines.length;
        print lines[0];
        print lines[1];
        print lines[2];

        var n = 0;
        fun stopEarly(line) {
            n = n + 1;
            return false;
        }
        ok = httpStream("GET", "http://127.0.0.1:\#(port)/stream_ndjson.txt", nil, nil, stopEarly);
        print ok;
        print n;

        print httpStream("GET", "http://127.0.0.1:1/no_such_stream.txt", nil, nil, onLine) == nil;
        print httpStream("GET", "http://127.0.0.1:\#(port)/stream_ndjson.txt", nil, nil) == nil;
        """#)
        #expect(result == .ok)
        #expect(output.contains("200"))
        #expect(output.contains("{\"n\":1}"))
        #expect(output.contains("{\"n\":2}"))
        #expect(output.contains("{\"n\":3}"))
        #expect(output.contains("true"))

        let stop = vm.interpret("print httpStop();")
        #expect(stop == .ok)
        #expect(!LuxHTTPServer.isRunning)
    }

    @Test("missing semicolon surfaces compile error")
    func missingSemicolon() {
        let (result, _) = run("print 1\nprint 2;")
        guard case .compileError(let errors) = result else {
            Issue.record("expected compile error")
            return
        }
        #expect(errors.contains { $0.message.contains("';'") })
    }
}
