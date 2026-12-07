/// Bytecode opcodes.
/// Raw values match `posix/chunk.h` `OpCode` order exactly.
public enum OpCode: UInt8, CaseIterable, Sendable {
    case constant
    case constantLong
    case `nil`
    case `true`
    case `false`
    case pop
    case getLocal
    case setLocal
    case getGlobal
    case defineGlobal
    case setGlobal
    case getUpvalue
    case setUpvalue
    case getProperty
    case setProperty
    case getSuper
    case equal
    case greater
    case less
    case add
    case subtract
    case multiply
    case divide
    case modulo
    case not
    case negate
    case print
    case `import`
    case jump
    case jumpIfFalse
    case loop
    case call
    case invoke
    case superInvoke
    case closure
    case closeUpvalue
    case `return`
    case `class`
    case inherit
    case method
    case array
    case indexSubscr
    case storeSubscr
}

/// A chunk of bytecode with parallel line info and a constant pool.
/// Port of `posix/chunk.c`.
public final class Chunk: @unchecked Sendable {
    public private(set) var code: [UInt8] = []
    public private(set) var lines: [Int] = []
    public private(set) var constants: [Value] = []

    public init() {}

    public var count: Int { code.count }

    public func write(_ byte: UInt8, line: Int) {
        code.append(byte)
        lines.append(line)
    }

    public func write(_ op: OpCode, line: Int) {
        write(op.rawValue, line: line)
    }

    public func write(_ op: OpCode, _ operand: UInt8, line: Int) {
        write(op, line: line)
        write(operand, line: line)
    }

    /// Patch a previously emitted byte (used for jump offsets).
    public func setByte(_ byte: UInt8, at index: Int) {
        code[index] = byte
    }

    /// Append a constant and return its pool index.
    @discardableResult
    public func addConstant(_ value: Value) -> Int {
        constants.append(value)
        return constants.count - 1
    }

    /// Emit `OP_CONSTANT` or `OP_CONSTANT_LONG` for `value`.
    /// Returns the constant index, or `nil` if the pool overflows 24-bit.
    @discardableResult
    public func writeConstant(_ value: Value, line: Int) -> Int? {
        let index = addConstant(value)
        if index > 0xFFFFFF {
            return nil
        }
        if index < 256 {
            write(.constant, UInt8(index), line: line)
        } else {
            write(.constantLong, line: line)
            write(UInt8((index >> 16) & 0xff), line: line)
            write(UInt8((index >> 8) & 0xff), line: line)
            write(UInt8(index & 0xff), line: line)
        }
        return index
    }
}

extension OpCode: CustomStringConvertible {
    public var description: String {
        switch self {
        case .constant: return "OP_CONSTANT"
        case .constantLong: return "OP_CONSTANT_LONG"
        case .nil: return "OP_NIL"
        case .true: return "OP_TRUE"
        case .false: return "OP_FALSE"
        case .pop: return "OP_POP"
        case .getLocal: return "OP_GET_LOCAL"
        case .setLocal: return "OP_SET_LOCAL"
        case .getGlobal: return "OP_GET_GLOBAL"
        case .defineGlobal: return "OP_DEFINE_GLOBAL"
        case .setGlobal: return "OP_SET_GLOBAL"
        case .getUpvalue: return "OP_GET_UPVALUE"
        case .setUpvalue: return "OP_SET_UPVALUE"
        case .getProperty: return "OP_GET_PROPERTY"
        case .setProperty: return "OP_SET_PROPERTY"
        case .getSuper: return "OP_GET_SUPER"
        case .equal: return "OP_EQUAL"
        case .greater: return "OP_GREATER"
        case .less: return "OP_LESS"
        case .add: return "OP_ADD"
        case .subtract: return "OP_SUBTRACT"
        case .multiply: return "OP_MULTIPLY"
        case .divide: return "OP_DIVIDE"
        case .modulo: return "OP_MODULO"
        case .not: return "OP_NOT"
        case .negate: return "OP_NEGATE"
        case .print: return "OP_PRINT"
        case .import: return "OP_IMPORT"
        case .jump: return "OP_JUMP"
        case .jumpIfFalse: return "OP_JUMP_IF_FALSE"
        case .loop: return "OP_LOOP"
        case .call: return "OP_CALL"
        case .invoke: return "OP_INVOKE"
        case .superInvoke: return "OP_SUPER_INVOKE"
        case .closure: return "OP_CLOSURE"
        case .closeUpvalue: return "OP_CLOSE_UPVALUE"
        case .return: return "OP_RETURN"
        case .class: return "OP_CLASS"
        case .inherit: return "OP_INHERIT"
        case .method: return "OP_METHOD"
        case .array: return "OP_ARRAY"
        case .indexSubscr: return "OP_INDEX_SUBSCR"
        case .storeSubscr: return "OP_STORE_SUBSCR"
        }
    }
}
