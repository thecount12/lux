/// Mutable array object (reference semantics, like posix `ObjArray`).
public final class LuxArray: @unchecked Sendable {
    public var elements: [Value]

    public init(_ elements: [Value] = []) {
        self.elements = elements
    }
}

extension LuxArray: CustomStringConvertible {
    public var description: String {
        "[" + elements.map(\.description).joined(separator: ", ") + "]"
    }
}

/// Runtime value representation.
public enum Value: Sendable {
    case `nil`
    case bool(Bool)
    case number(Double)
    case string(String)
    case array(LuxArray)
    case dict([String: Value])
    case function(LuxFunction)
    case closure(LuxClosure)
    case native(LuxNative)
    case `class`(LuxClass)
    case instance(LuxInstance)
    case boundMethod(LuxBoundMethod)
}

extension Value: Equatable {
    public static func == (lhs: Value, rhs: Value) -> Bool {
        switch (lhs, rhs) {
        case (.nil, .nil): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.array(let a), .array(let b)): return a === b
        case (.dict(let a), .dict(let b)): return a == b
        case (.function(let a), .function(let b)): return a === b
        case (.closure(let a), .closure(let b)): return a === b
        case (.native(let a), .native(let b)): return a === b
        case (.class(let a), .class(let b)): return a === b
        case (.instance(let a), .instance(let b)): return a === b
        case (.boundMethod(let a), .boundMethod(let b)): return a === b
        default: return false
        }
    }
}

extension Value: CustomStringConvertible {
    public var description: String {
        switch self {
        case .nil: return "nil"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            if n.rounded() == n, n >= Double(Int64.min), n <= Double(Int64.max) {
                return String(Int64(n))
            }
            return String(n)
        case .string(let s): return s
        case .array(let a): return a.description
        case .dict(let map):
            let body = map.keys.sorted().map { "\($0): \(map[$0]!.description)" }.joined(separator: ", ")
            return "{" + body + "}"
        case .function(let fn): return fn.description
        case .closure(let c): return c.function.description
        case .native(let n): return n.description
        case .class(let c): return c.description
        case .instance(let i): return i.description
        case .boundMethod(let b): return b.description
        }
    }
}

extension Value {
    public var isTruthy: Bool {
        switch self {
        case .nil: return false
        case .bool(let b): return b
        default: return true
        }
    }
}
