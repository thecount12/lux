import Foundation
import Testing
@testable import LuxCore

@Suite("VM")
struct VMTests {
    private func run(_ source: String) -> (InterpretResult, String) {
        SandboxFS.resetToDocuments()
        var output = ""
        let vm = VM(onOutput: { output += $0 })
        let result = vm.interpret(source)
        return (result, output)
    }

    @Test("runs print 1;")
    func printOne() {
        let (result, output) = run("print 1;")
        #expect(result == .ok)
        #expect(output == "1\n")
    }

    @Test("evaluates arithmetic")
    func arithmetic() {
        let (result, output) = run("print 1 + 2 * 3;")
        #expect(result == .ok)
        #expect(output == "7\n")
    }

    @Test("concatenates strings with +")
    func stringAdd() {
        let (result, output) = run(#"print "a" + "b";"#)
        #expect(result == .ok)
        #expect(output == "ab\n")
    }

    @Test("globals work")
    func globals() {
        let (result, output) = run("var x = 10; print x;")
        #expect(result == .ok)
        #expect(output == "10\n")
    }

    @Test("locals and assignment")
    func locals() {
        let source = """
        {
          var x = 1;
          x = x + 1;
          print x;
        }
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "2\n")
    }

    @Test("if / else")
    func ifElse() {
        let (result, output) = run("if (false) print 1; else print 2;")
        #expect(result == .ok)
        #expect(output == "2\n")
    }

    @Test("while loop")
    func whileLoop() {
        let source = """
        var i = 0;
        while (i < 3) {
          print i;
          i = i + 1;
        }
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "0\n1\n2\n")
    }

    @Test("compile errors surface")
    func compileError() {
        let (result, _) = run("print ;")
        guard case .compileError(let errors) = result else {
            Issue.record("expected compileError, got \(result)")
            return
        }
        #expect(!errors.isEmpty)
    }

    @Test("runtime undefined variable")
    func undefinedVar() {
        let (result, _) = run("print missing;")
        #expect(result == .runtimeError("Undefined variable 'missing'."))
    }

    @Test("truthiness: nil and false are falsey")
    func truthiness() {
        let (result, output) = run("print !nil; print !false; print !true; print !0;")
        #expect(result == .ok)
        #expect(output == "true\ntrue\nfalse\nfalse\n")
    }

    @Test("calls a top-level function")
    func callFun() {
        let source = """
        fun add(a, b) {
          return a + b;
        }
        print add(2, 3);
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "5\n")
    }

    @Test("nested closure captures local")
    func closureCapture() {
        let source = """
        fun make() {
          var x = 7;
          fun inner() {
            return x;
          }
          return inner;
        }
        var f = make();
        print f();
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "7\n")
    }

    @Test("recursion")
    func recursion() {
        let source = """
        fun fib(n) {
          if (n < 2) return n;
          return fib(n - 1) + fib(n - 2);
        }
        print fib(6);
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "8\n")
    }

    @Test("arrays and subscript")
    func arrays() {
        let source = """
        var a = [1, 2, 3];
        print a[0];
        a[1] = 9;
        print a[1];
        print len(a);
        print [1, 2] + [3];
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "1\n9\n3\n[1, 2, 3]\n")
    }

    @Test("clock and typeof natives")
    func natives() {
        let (result, output) = run("print typeof(1); print typeof(\"x\"); print clock() >= 0;")
        #expect(result == .ok)
        #expect(output.contains("number\n"))
        #expect(output.contains("string\n"))
        #expect(output.contains("true\n"))
    }

    @Test("sandboxed writeFile / readFile")
    func fileIO() {
        let name = "t_apple_\(UUID().uuidString).txt"
        let source = """
        writeFile("\(name)", "hi");
        print readFile("\(name)");
        print fileExists("\(name)");
        deleteFile("\(name)");
        print fileExists("\(name)");
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "hi\ntrue\nfalse\n")
    }

    @Test("classes, fields, and methods")
    func classes() {
        let source = """
        class Point {
          init(x, y) {
            this.x = x;
            this.y = y;
          }
          sum() {
            return this.x + this.y;
          }
        }
        var p = Point(3, 4);
        print p.x;
        print p.sum();
        """
        let (result, output) = run(source)
        #expect(result == .ok)
        #expect(output == "3\n7\n")
    }

    @Test("import another Documents script")
    func importScript() {
        let url = try! SandboxFS.resolve("mod_apple.lux")
        try! "var answer = 42;\n".write(to: url, atomically: true, encoding: .utf8)
        let (result, output) = run("""
            import "mod_apple.lux";
            print answer;
            """)
        #expect(result == .ok)
        #expect(output == "42\n")
        try? FileManager.default.removeItem(at: url)
    }

    @Test("parseJSON and toJSON")
    func json() {
        let (result, output) = run(#"""
        print toJSON([1, 2]);
        var n = parseJSON("7");
        print n;
        var a = parseJSON("[10,20]");
        print a[1];
        var o = parseJSON("{\"a\":1}");
        print o["a"];
        """#)
        #expect(result == .ok)
        #expect(output == "[1,2]\n7\n20\n1\n")
    }
}
