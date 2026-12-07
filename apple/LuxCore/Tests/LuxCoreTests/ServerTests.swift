import Foundation
import Testing
@testable import LuxCore

@Suite("Server", .serialized)
struct ServerTests {
    private func run(_ source: String) -> (InterpretResult, String) {
        SandboxFS.resetToDocuments()
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        return (vm.interpret(source), output)
    }

    @Test("Server.handle dispatches get and json")
    func handleGet() {
        let (result, output) = run(#"""
        fun hello(req, res) {
          res.json(parseJSON("{\"ok\":true}"));
        }
        var server = Server(9999);
        server.get("/hi", hello);
        var out = server.handle("GET", "/hi");
        print out.statusCode;
        print out.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("200"))
        #expect(output.contains("ok"))
    }

    @Test("Server.handle 404 when no route")
    func handle404() {
        let (result, output) = run("""
        var server = Server(9998);
        var out = server.handle("GET", "/missing");
        print out.statusCode;
        """)
        #expect(result == .ok)
        #expect(output.contains("404"))
    }

    @Test("Server.handle echoes POST body")
    func handlePost() {
        let (result, output) = run(#"""
        fun echo(req, res) {
          res.status(201);
          res.send(req.body);
        }
        var server = Server(9997);
        server.post("/echo", echo);
        var out = server.handle("POST", "/echo", "payload");
        print out.statusCode;
        print out.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("201"))
        #expect(output.contains("payload"))
    }

    @Test("server.use middleware calls next then handler")
    func middleware() {
        let (result, output) = run(#"""
        fun hello(req, res) {
          res.send("done");
        }
        fun logger(req, res, next) {
          print "mw:" + req.method + ":" + req.path;
          next();
        }
        var server = Server(9996);
        server.use(logger);
        server.get("/x", hello);
        var out = server.handle("GET", "/x");
        print out.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("mw:GET:/x"))
        #expect(output.contains("done"))
    }

    @Test("middleware can skip next and respond early")
    func middlewareShortCircuit() {
        let (result, output) = run(#"""
        fun hello(req, res) {
          res.send("never");
        }
        fun block(req, res, next) {
          res.status(403);
          res.send("blocked");
        }
        var server = Server(9995);
        server.use(block);
        server.get("/secret", hello);
        var out = server.handle("GET", "/secret");
        print out.statusCode;
        print out.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("403"))
        #expect(output.contains("blocked"))
        #expect(!output.contains("never"))
    }

    @Test("getHost matches Host; global get is fallback")
    func getHostRoute() {
        let (result, output) = run(#"""
        fun site(req, res) {
          res.send("site:" + req.host);
        }
        fun any(req, res) {
          res.send("any");
        }
        var server = Server(9994);
        server.getHost("a.example", "/x", site);
        server.get("/x", any);
        var a = server.handle("GET", "/x", "", "a.example");
        var b = server.handle("GET", "/x", "", "other");
        print a.body;
        print b.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("site:a.example"))
        #expect(output.contains("any"))
    }

    @Test("vhost serves per-host static root before routes")
    func vhostStatic() {
        SandboxFS.resetToDocuments()
        let root = SandboxFS.rootURL
        let siteA = root.appendingPathComponent("site-a", isDirectory: true)
        try? FileManager.default.createDirectory(at: siteA, withIntermediateDirectories: true)
        try? "<h1>A</h1>".write(
            to: siteA.appendingPathComponent("index.html"),
            atomically: true,
            encoding: .utf8
        )
        defer {
            try? FileManager.default.removeItem(at: siteA)
            SandboxFS.resetToDocuments()
        }

        let (result, output) = run(#"""
        fun miss(req, res) {
          res.send("route");
        }
        var server = Server(9993);
        server.vhost("a.example", "site-a");
        server.get("/", miss);
        var out = server.handle("GET", "/", "", "a.example");
        print out.body;
        """#)
        #expect(result == .ok)
        #expect(output.contains("<h1>A</h1>"))
        #expect(!output.contains("route"))
    }

    @Test("workers is a no-op and chains")
    func workersNoop() {
        let (result, output) = run("""
        var server = Server(9992);
        server.workers(4);
        print "ok";
        """)
        #expect(result == .ok)
        #expect(output.contains("ok"))
    }

    /// Live socket I/O under parallel Swift Testing can abort the process; run alone to verify.
    @Test("Server.start and stop with live GET", .enabled(if: ProcessInfo.processInfo.environment["LUX_HTTP_LIVE"] == "1"))
    func startStop() throws {
        SandboxFS.resetToDocuments()
        defer {
            LuxRoutedServer.stop()
            LuxHTTPServer.stop()
            SandboxFS.resetToDocuments()
        }

        var output = ""
        let vm = VM(onOutput: { output += $0 })
        let start = vm.interpret(#"""
        fun root(req, res) {
          res.send("routed-ok");
        }
        var server = Server(18766);
        server.get("/", root);
        server.start();
        """#)
        #expect(start == .ok)
        #expect(LuxRoutedServer.isRunning)

        let url = URL(string: "http://127.0.0.1:18766/")!
        let sem = DispatchSemaphore(value: 0)
        var body: Data?
        var fetchError: Error?
        let box = HandlerBox()
        URLSession.shared.dataTask(with: url) { data, _, err in
            box.data = data
            box.error = err
            sem.signal()
        }.resume()
        #expect(sem.wait(timeout: .now() + 3) == .success)
        body = box.data
        fetchError = box.error
        #expect(fetchError == nil)
        #expect(body.flatMap { String(data: $0, encoding: .utf8) } == "routed-ok")

        let stop = vm.interpret("httpStop();")
        #expect(stop == .ok)
        #expect(!LuxRoutedServer.isRunning)
    }
}

/// Avoids Sendable capture warnings in URLSession callback.
private final class HandlerBox: @unchecked Sendable {
    var data: Data?
    var error: Error?
}
