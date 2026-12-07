/// Compiled Lux function (script or user function).
public final class LuxFunction: @unchecked Sendable {
    public var name: String?
    public var sourceName: String?
    public var arity: Int = 0
    public var upvalueCount: Int = 0
    public let chunk: Chunk

    public init(name: String? = nil) {
        self.name = name
        self.chunk = Chunk()
    }
}

extension LuxFunction: CustomStringConvertible {
    public var description: String {
        if let name, !name.isEmpty {
            return "<fn \(name)>"
        }
        return "<script>"
    }
}

/// Closure wrapping a compiled function.
public final class LuxClosure: @unchecked Sendable {
    public let function: LuxFunction
    public var upvalues: [LuxUpvalue?]

    public init(function: LuxFunction) {
        self.function = function
        self.upvalues = Array(repeating: nil, count: function.upvalueCount)
    }
}

/// Captured variable (open on the stack or closed in `closed`).
public final class LuxUpvalue: @unchecked Sendable {
    public var location: Int?
    public var closed: Value = .nil

    public init(location: Int) {
        self.location = location
    }

    public func get(from stack: [Value]) -> Value {
        if let location {
            return stack[location]
        }
        return closed
    }

    public func set(_ value: Value, on stack: inout [Value]) {
        if let location {
            stack[location] = value
        } else {
            closed = value
        }
    }
}

/// Lux class with a method table.
public final class LuxClass: @unchecked Sendable {
    public let name: String
    public var methods: [String: Value] = [:]

    public init(name: String) {
        self.name = name
    }
}

extension LuxClass: CustomStringConvertible {
    public var description: String { name }
}

/// Instance of a Lux class.
public final class LuxInstance: @unchecked Sendable {
    public let klass: LuxClass
    public var fields: [String: Value] = [:]

    public init(klass: LuxClass) {
        self.klass = klass
    }
}

extension LuxInstance: CustomStringConvertible {
    public var description: String { "\(klass.name) instance" }
}

/// Method bound to a receiver (`this`).
public final class LuxBoundMethod: @unchecked Sendable {
    public var receiver: Value
    public let method: LuxClosure

    public init(receiver: Value, method: LuxClosure) {
        self.receiver = receiver
        self.method = method
    }
}

extension LuxBoundMethod: CustomStringConvertible {
    public var description: String { method.function.description }
}
