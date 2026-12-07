/// Bytecode disassembler helpers.
/// Port of `posix/debug.c` (string-returning instead of printf).
public enum Disassembler {
    public static func disassemble(_ chunk: Chunk, name: String) -> String {
        var out = "== \(name) ==\n"
        var offset = 0
        while offset < chunk.count {
            let (line, next) = disassembleInstruction(chunk, offset: offset)
            out += line
            offset = next
        }
        return out
    }

    public static func disassembleInstruction(_ chunk: Chunk, offset: Int) -> (String, Int) {
        var prefix = pad(offset, width: 4) + " "
        if offset > 0, chunk.lines[offset] == chunk.lines[offset - 1] {
            prefix += "   | "
        } else {
            prefix += pad(chunk.lines[offset], width: 4) + " "
        }

        guard let op = OpCode(rawValue: chunk.code[offset]) else {
            return (prefix + "Unknown opcode \(chunk.code[offset])\n", offset + 1)
        }

        switch op {
        case .constant, .getGlobal, .defineGlobal, .setGlobal,
             .getProperty, .setProperty, .getSuper, .class, .method, .import:
            return constantInstruction(op.description, chunk, offset, prefix)

        case .constantLong:
            return constantLongInstruction(op.description, chunk, offset, prefix)

        case .nil, .true, .false, .pop, .equal, .greater, .less,
             .add, .subtract, .multiply, .divide, .modulo, .not, .negate,
             .print, .closeUpvalue, .return, .inherit, .indexSubscr, .storeSubscr:
            return (prefix + "\(op.description)\n", offset + 1)

        case .getLocal, .setLocal, .getUpvalue, .setUpvalue, .call, .array:
            return byteInstruction(op.description, chunk, offset, prefix)

        case .jump, .jumpIfFalse:
            return jumpInstruction(op.description, sign: 1, chunk, offset, prefix)

        case .loop:
            return jumpInstruction(op.description, sign: -1, chunk, offset, prefix)

        case .invoke, .superInvoke:
            return invokeInstruction(op.description, chunk, offset, prefix)

        case .closure:
            // Operand is constant index; upvalue descriptors follow at runtime decode.
            return constantInstruction(op.description, chunk, offset, prefix)
        }
    }

    private static func padLeft(_ text: String, width: Int) -> String {
        if text.count >= width { return text }
        return String(repeating: " ", count: width - text.count) + text
    }

    private static func padRight(_ text: String, width: Int) -> String {
        if text.count >= width { return text }
        return text + String(repeating: " ", count: width - text.count)
    }

    private static func pad(_ value: Int, width: Int) -> String {
        padLeft(String(value), width: width)
    }

    private static func constantInstruction(
        _ name: String, _ chunk: Chunk, _ offset: Int, _ prefix: String
    ) -> (String, Int) {
        let constant = Int(chunk.code[offset + 1])
        let value = chunk.constants[constant]
        let line = prefix + padRight(name, width: 16) + " \(pad(constant, width: 4)) '\(value)'\n"
        return (line, offset + 2)
    }

    private static func constantLongInstruction(
        _ name: String, _ chunk: Chunk, _ offset: Int, _ prefix: String
    ) -> (String, Int) {
        let b1 = Int(chunk.code[offset + 1])
        let b2 = Int(chunk.code[offset + 2])
        let b3 = Int(chunk.code[offset + 3])
        let constant = (b1 << 16) | (b2 << 8) | b3
        let value = chunk.constants[constant]
        let line = prefix + padRight(name, width: 16) + " \(pad(constant, width: 4)) '\(value)'\n"
        return (line, offset + 4)
    }

    private static func byteInstruction(
        _ name: String, _ chunk: Chunk, _ offset: Int, _ prefix: String
    ) -> (String, Int) {
        let slot = Int(chunk.code[offset + 1])
        let line = prefix + padRight(name, width: 16) + " \(pad(slot, width: 4))\n"
        return (line, offset + 2)
    }

    private static func jumpInstruction(
        _ name: String, sign: Int, _ chunk: Chunk, _ offset: Int, _ prefix: String
    ) -> (String, Int) {
        let jump = (Int(chunk.code[offset + 1]) << 8) | Int(chunk.code[offset + 2])
        let target = offset + 3 + sign * jump
        let line = prefix + padRight(name, width: 16) + " \(pad(offset, width: 4)) -> \(target)\n"
        return (line, offset + 3)
    }

    private static func invokeInstruction(
        _ name: String, _ chunk: Chunk, _ offset: Int, _ prefix: String
    ) -> (String, Int) {
        let constant = Int(chunk.code[offset + 1])
        let argCount = Int(chunk.code[offset + 2])
        let value = chunk.constants[constant]
        let line = prefix
            + padRight(name, width: 16)
            + " (\(argCount) args) \(pad(constant, width: 4)) '\(value)'\n"
        return (line, offset + 3)
    }
}
