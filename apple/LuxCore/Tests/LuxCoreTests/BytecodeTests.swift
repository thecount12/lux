import Testing
@testable import LuxCore

@Suite("Bytecode")
struct BytecodeTests {
    @Test("opcode raw values match posix chunk.h order")
    func opcodeOrder() {
        #expect(OpCode.constant.rawValue == 0)
        #expect(OpCode.constantLong.rawValue == 1)
        #expect(OpCode.nil.rawValue == 2)
        #expect(OpCode.print.rawValue == 26)
        #expect(OpCode.import.rawValue == 27)
        #expect(OpCode.return.rawValue == 36)
        #expect(OpCode.storeSubscr.rawValue == 42)
        #expect(OpCode.allCases.count == 43)
    }

    @Test("chunk stores code bytes with line info")
    func writeBytes() {
        let chunk = Chunk()
        chunk.write(.nil, line: 1)
        chunk.write(.print, line: 1)
        chunk.write(.return, line: 2)
        #expect(chunk.code == [
            OpCode.nil.rawValue,
            OpCode.print.rawValue,
            OpCode.return.rawValue,
        ])
        #expect(chunk.lines == [1, 1, 2])
    }

    @Test("writeConstant uses OP_CONSTANT for small indices")
    func shortConstant() {
        let chunk = Chunk()
        let index = chunk.writeConstant(.number(42), line: 3)
        #expect(index == 0)
        #expect(chunk.constants == [.number(42)])
        #expect(chunk.code == [OpCode.constant.rawValue, 0])
        #expect(chunk.lines == [3, 3])
    }

    @Test("writeConstant uses OP_CONSTANT_LONG past 255")
    func longConstant() {
        let chunk = Chunk()
        for i in 0..<256 {
            chunk.addConstant(.number(Double(i)))
        }
        let index = chunk.writeConstant(.string("past"), line: 1)
        #expect(index == 256)
        #expect(chunk.code[0] == OpCode.constantLong.rawValue)
        #expect(chunk.code[1] == 0)   // high
        #expect(chunk.code[2] == 1)   // mid (256 >> 8)
        #expect(chunk.code[3] == 0)   // low
    }

    @Test("disassembler renders a small chunk")
    func disassemble() {
        let chunk = Chunk()
        chunk.writeConstant(.number(1), line: 1)
        chunk.write(.print, line: 1)
        chunk.write(.nil, line: 1)
        chunk.write(.return, line: 1)
        let text = Disassembler.disassemble(chunk, name: "test")
        #expect(text.contains("== test =="))
        #expect(text.contains("OP_CONSTANT"))
        #expect(text.contains("OP_PRINT"))
        #expect(text.contains("OP_RETURN"))
    }
}

@Suite("Value")
struct ValueTests {
    @Test("equality and truthiness")
    func basics() {
        #expect(Value.nil == .nil)
        #expect(Value.number(1) == .number(1))
        #expect(Value.string("a") == .string("a"))
        #expect(Value.bool(false).isTruthy == false)
        #expect(Value.nil.isTruthy == false)
        #expect(Value.number(0).isTruthy == true)
    }

    @Test("description formatting")
    func descriptions() {
        #expect(Value.nil.description == "nil")
        #expect(Value.bool(true).description == "true")
        #expect(Value.number(42).description == "42")
        #expect(Value.string("hi").description == "hi")
        #expect(Value.array(LuxArray([.number(1), .number(2)])).description == "[1, 2]")
    }
}
