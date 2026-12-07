import Testing
@testable import LuxCore

@Suite("Compiler")
struct CompilerTests {
    @Test("compiles print 1;")
    func printOne() throws {
        let result = Compiler.compile("print 1;")
        #expect(result.succeeded)
        #expect(result.errors.isEmpty)
        let chunk = try #require(result.function).chunk
        #expect(chunk.constants == [.number(1)])
        #expect(chunk.code == [
            OpCode.constant.rawValue, 0,
            OpCode.print.rawValue,
            OpCode.nil.rawValue,
            OpCode.return.rawValue,
        ])
    }

    @Test("compiles arithmetic expression")
    func arithmetic() throws {
        let result = Compiler.compile("print 1 + 2 * 3;")
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        // 1 + (2 * 3)
        #expect(chunk.code == [
            OpCode.constant.rawValue, 0, // 1
            OpCode.constant.rawValue, 1, // 2
            OpCode.constant.rawValue, 2, // 3
            OpCode.multiply.rawValue,
            OpCode.add.rawValue,
            OpCode.print.rawValue,
            OpCode.nil.rawValue,
            OpCode.return.rawValue,
        ])
        #expect(chunk.constants == [.number(1), .number(2), .number(3)])
    }

    @Test("compiles string print with escapes")
    func stringPrint() throws {
        let result = Compiler.compile(#"print "hi\n";"#)
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.constants == [.string("hi\n")])
        #expect(chunk.code[0] == OpCode.constant.rawValue)
        #expect(chunk.code[2] == OpCode.print.rawValue)
    }

    @Test("compiles global var and read")
    func globalVar() throws {
        let result = Compiler.compile("var x = 10; print x;")
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.constants.contains(.number(10)))
        #expect(chunk.constants.contains(.string("x")))
        #expect(chunk.code.contains(OpCode.defineGlobal.rawValue))
        #expect(chunk.code.contains(OpCode.getGlobal.rawValue))
        #expect(chunk.code.contains(OpCode.print.rawValue))
    }

    @Test("compiles local var in block")
    func localVar() throws {
        let result = Compiler.compile("{ var x = 1; print x; }")
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.code.contains(OpCode.getLocal.rawValue))
        #expect(!chunk.code.contains(OpCode.defineGlobal.rawValue))
    }

    @Test("compiles if/else")
    func ifElse() throws {
        let result = Compiler.compile("if (true) print 1; else print 2;")
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.code.contains(OpCode.jumpIfFalse.rawValue))
        #expect(chunk.code.contains(OpCode.jump.rawValue))
    }

    @Test("reports syntax errors with line numbers")
    func syntaxError() {
        let result = Compiler.compile("print ;")
        #expect(!result.succeeded)
        #expect(result.function == nil)
        #expect(!result.errors.isEmpty)
        #expect(result.errors[0].line >= 1)
    }

    @Test("rejects top-level return")
    func topLevelReturn() {
        let result = Compiler.compile("return 1;")
        #expect(!result.succeeded)
        #expect(result.errors.contains { $0.message.contains("Can't return from top-level") })
    }

    @Test("compiles a function declaration")
    func funDecl() throws {
        let result = Compiler.compile("fun add(a, b) { return a + b; }")
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.code.contains(OpCode.closure.rawValue))
        #expect(chunk.constants.contains { if case .function = $0 { return true }; return false })
    }

    @Test("compiles a class with method")
    func classDecl() throws {
        let result = Compiler.compile("""
            class Point {
              init(x) { this.x = x; }
              get() { return this.x; }
            }
            """)
        #expect(result.succeeded)
        let chunk = try #require(result.function).chunk
        #expect(chunk.code.contains(OpCode.class.rawValue))
        #expect(chunk.code.contains(OpCode.method.rawValue))
    }
}
