import Foundation

/// Result of compiling and/or running Lux source.
public enum InterpretResult: Equatable, Sendable {
    case ok
    case compileError([CompileError])
    case runtimeError(String)
}

/// Bytecode virtual machine.
/// Port of `posix/vm.c` (fun/closures/classes/import + natives).
public final class VM: @unchecked Sendable {
    private static let framesMax = 64
    private static let stackMax = framesMax * 256
    private static let initName = "init"

    private struct CallFrame {
        var closure: LuxClosure
        var ip: Int
        var slotsBase: Int
    }

    public var onOutput: (String) -> Void

    /// Script argv after the script path (posix `args()`). Empty in the IDE / default runs.
    public var scriptArgs: [String] = []

    /// Serializes interpret + HTTP handler re-entry (Server routes).
    /// Recursive so a handler can run while `start()` is still under `run()`'s lock.
    let lock = NSRecursiveLock()

    private var stack: [Value] = []
    private var frames: [CallFrame] = []
    private var globals: [String: Value] = [:]
    private var openUpvalues: [LuxUpvalue] = []
    private var imports: Set<String> = []
    private var runtimeErrorMessage: String?

    public init(onOutput: @escaping (String) -> Void = { print($0, terminator: "") }) {
        self.onOutput = onOutput
    }

    /// Used by natives such as `help` that need to print and inspect globals.
    func emit(_ text: String) { onOutput(text) }

    func global(named name: String) -> Value? { globals[name] }

    var allGlobals: [String: Value] { globals }

    /// Reset stack / frames / globals for a fresh run.
    public func reset() {
        stack.removeAll(keepingCapacity: true)
        frames.removeAll(keepingCapacity: true)
        globals.removeAll(keepingCapacity: true)
        openUpvalues.removeAll(keepingCapacity: true)
        imports.removeAll(keepingCapacity: true)
        runtimeErrorMessage = nil
        NativeBootstrap.install(into: &globals)
    }

    /// Compile and execute `source`.
    @discardableResult
    public func interpret(_ source: String, sourceName: String? = nil) -> InterpretResult {
        let compiled = Compiler.compile(source, sourceName: sourceName)
        guard let function = compiled.function else {
            return .compileError(compiled.errors)
        }
        return run(function)
    }

    /// Execute an already-compiled script function.
    @discardableResult
    public func run(_ function: LuxFunction) -> InterpretResult {
        lock.lock()
        defer { lock.unlock() }

        runtimeErrorMessage = nil
        stack.removeAll(keepingCapacity: true)
        frames.removeAll(keepingCapacity: true)
        openUpvalues.removeAll(keepingCapacity: true)
        imports.removeAll(keepingCapacity: true)
        globals.removeAll(keepingCapacity: true)
        NativeBootstrap.install(into: &globals)
        NativeHost.current = self
        defer { NativeHost.current = nil }

        let closure = LuxClosure(function: function)
        push(.closure(closure))
        guard call(closure, argCount: 0) else {
            return .runtimeError(runtimeErrorMessage ?? "Call failed.")
        }
        return execute()
    }

    /// Call a Lux function/closure/native from outside (HTTP route handlers).
    @discardableResult
    public func callFunction(_ callee: Value, arguments: [Value]) -> InterpretResult {
        lock.lock()
        defer { lock.unlock() }

        let savedHost = NativeHost.current
        NativeHost.current = self
        defer { NativeHost.current = savedHost }

        runtimeErrorMessage = nil
        push(callee)
        for arg in arguments {
            push(arg)
        }
        guard callValue(peek(arguments.count), argCount: arguments.count) else {
            while stack.count > 0 && frames.isEmpty {
                // leave stack as-is on failure after partial pops inside callValue
                break
            }
            return .runtimeError(runtimeErrorMessage ?? "Handler call failed.")
        }
        return execute()
    }

    /// Like `callFunction`, then pops the Lux return value on success.
    func callFunctionValue(_ callee: Value, arguments: [Value]) -> (InterpretResult, Value) {
        let result = callFunction(callee, arguments: arguments)
        if case .ok = result {
            return (result, stack.isEmpty ? .nil : pop())
        }
        return (result, .nil)
    }

    // MARK: - Stack

    private func push(_ value: Value) {
        if stack.count >= Self.stackMax {
            runtimeError("Stack overflow.")
            return
        }
        stack.append(value)
    }

    @discardableResult
    private func pop() -> Value {
        precondition(!stack.isEmpty, "VM stack underflow")
        return stack.removeLast()
    }

    private func peek(_ distance: Int) -> Value {
        stack[stack.count - 1 - distance]
    }

    // MARK: - Calls / frames

    @discardableResult
    private func call(_ closure: LuxClosure, argCount: Int) -> Bool {
        if argCount != closure.function.arity {
            runtimeError(
                "Expected \(closure.function.arity) arguments but got \(argCount)."
            )
            return false
        }
        if frames.count == Self.framesMax {
            runtimeError("Stack overflow.")
            return false
        }
        let slotsBase = stack.count - argCount - 1
        frames.append(CallFrame(closure: closure, ip: 0, slotsBase: slotsBase))
        return true
    }

    private func callValue(_ callee: Value, argCount: Int) -> Bool {
        switch callee {
        case .boundMethod(let bound):
            stack[stack.count - argCount - 1] = bound.receiver
            return call(bound.method, argCount: argCount)

        case .class(let klass):
            let instance = LuxInstance(klass: klass)
            stack[stack.count - argCount - 1] = .instance(instance)
            if let initializer = klass.methods[Self.initName] {
                if case .closure(let closure) = initializer {
                    return call(closure, argCount: argCount)
                }
                if case .native(let native) = initializer {
                    return callNativeMethod(native, argCountIncludingReceiver: argCount + 1)
                }
            } else if argCount != 0 {
                runtimeError("Expected 0 arguments but got \(argCount).")
                return false
            }
            return true

        case .closure(let closure):
            return call(closure, argCount: argCount)

        case .function(let fn):
            return call(LuxClosure(function: fn), argCount: argCount)

        case .native(let native):
            return callNative(native, argCount: argCount)

        default:
            runtimeError("Can only call functions and classes.")
            return false
        }
    }

    private func callNative(_ native: LuxNative, argCount: Int) -> Bool {
        if let arity = native.arity, arity != argCount {
            runtimeError("Expected \(arity) arguments but got \(argCount).")
            return false
        }
        let start = stack.count - argCount
        let args = Array(stack[start..<stack.count])
        for _ in 0..<argCount { pop() }
        pop() // callee
        return finishNative(native, args: args)
    }

    /// Native class method / initializer: stack is `[receiver, args…]` with no callee slot.
    private func callNativeMethod(_ native: LuxNative, argCountIncludingReceiver: Int) -> Bool {
        if let arity = native.arity, arity != argCountIncludingReceiver {
            runtimeError("Expected \(arity) arguments but got \(argCountIncludingReceiver).")
            return false
        }
        let start = stack.count - argCountIncludingReceiver
        let args = Array(stack[start..<stack.count])
        for _ in 0..<argCountIncludingReceiver { pop() }
        return finishNative(native, args: args)
    }

    private func finishNative(_ native: LuxNative, args: [Value]) -> Bool {
        do {
            push(try native.body(args))
            return true
        } catch let err as NativeError {
            runtimeError(err.description)
            return false
        } catch {
            runtimeError(error.localizedDescription)
            return false
        }
    }

    private func invokeFromClass(_ klass: LuxClass, name: String, argCount: Int) -> Bool {
        guard let method = klass.methods[name] else {
            runtimeError("Undefined property '\(name)'.")
            return false
        }
        if case .closure(let closure) = method {
            return call(closure, argCount: argCount)
        }
        if case .native(let native) = method {
            // Stack is [receiver, args...] — no separate callee slot.
            return callNativeMethod(native, argCountIncludingReceiver: argCount + 1)
        }
        runtimeError("Undefined property '\(name)'.")
        return false
    }

    private func invoke(name: String, argCount: Int) -> Bool {
        let receiver = peek(argCount)
        if case .class(let klass) = receiver {
            return invokeFromClass(klass, name: name, argCount: argCount)
        }
        guard case .instance(let instance) = receiver else {
            runtimeError("Only instances have methods.")
            return false
        }
        if let field = instance.fields[name] {
            stack[stack.count - argCount - 1] = field
            return callValue(field, argCount: argCount)
        }
        return invokeFromClass(instance.klass, name: name, argCount: argCount)
    }

    private func bindMethod(_ klass: LuxClass, name: String) -> Bool {
        guard let method = klass.methods[name], case .closure(let closure) = method else {
            runtimeError("Undefined property '\(name)'.")
            return false
        }
        let bound = LuxBoundMethod(receiver: peek(0), method: closure)
        pop()
        push(.boundMethod(bound))
        return true
    }

    private func defineMethod(name: String) {
        let method = peek(0)
        guard case .class(let klass) = peek(1) else { return }
        klass.methods[name] = method
        pop()
    }

    private func importModule(path: String) -> Bool {
        if imports.contains(path) { return true }
        let url: URL
        do {
            url = try SandboxFS.resolve(path)
        } catch {
            runtimeError("Could not open import file '\(path)'.")
            return false
        }
        guard let source = try? String(contentsOf: url, encoding: .utf8) else {
            runtimeError("Could not read import file '\(path)'.")
            return false
        }
        let compiled = Compiler.compile(source, sourceName: path)
        guard let function = compiled.function else {
            runtimeError("Could not compile import file '\(path)'.")
            return false
        }
        imports.insert(path)
        // Push module closure as a new call frame; the shared execute() loop runs it.
        let closure = LuxClosure(function: function)
        push(.closure(closure))
        return call(closure, argCount: 0)
    }

    // MARK: - Upvalues

    private func captureUpvalue(at stackIndex: Int) -> LuxUpvalue {
        for upvalue in openUpvalues {
            if upvalue.location == stackIndex {
                return upvalue
            }
        }
        let created = LuxUpvalue(location: stackIndex)
        openUpvalues.insert(created, at: 0)
        return created
    }

    private func closeUpvalues(from stackIndex: Int) {
        openUpvalues.removeAll { upvalue in
            guard let location = upvalue.location, location >= stackIndex else {
                return false
            }
            upvalue.closed = stack[location]
            upvalue.location = nil
            return true
        }
    }

    // MARK: - Execution

    private func execute() -> InterpretResult {
        let baseFrameCount = frames.count - 1

        while true {
            if runtimeErrorMessage != nil {
                return .runtimeError(runtimeErrorMessage!)
            }
            guard var frame = frames.last else {
                return .runtimeError("No active call frame.")
            }
            let chunk = frame.closure.function.chunk

            let instruction = readByte(&frame)
            frames[frames.count - 1] = frame

            guard let op = OpCode(rawValue: instruction) else {
                return .runtimeError("Unknown opcode \(instruction).")
            }

            switch op {
            case .constant:
                let index = Int(readByte(&frame))
                syncFrame(frame)
                push(chunk.constants[index])

            case .constantLong:
                let b1 = Int(readByte(&frame))
                let b2 = Int(readByte(&frame))
                let b3 = Int(readByte(&frame))
                syncFrame(frame)
                push(chunk.constants[(b1 << 16) | (b2 << 8) | b3])

            case .nil:
                syncFrame(frame)
                push(.nil)

            case .true:
                syncFrame(frame)
                push(.bool(true))

            case .false:
                syncFrame(frame)
                push(.bool(false))

            case .pop:
                syncFrame(frame)
                pop()

            case .getLocal:
                let slot = Int(readByte(&frame))
                syncFrame(frame)
                push(stack[frame.slotsBase + slot])

            case .setLocal:
                let slot = Int(readByte(&frame))
                syncFrame(frame)
                stack[frame.slotsBase + slot] = peek(0)

            case .getGlobal:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                guard let value = globals[name] else {
                    return .runtimeError("Undefined variable '\(name)'.")
                }
                push(value)

            case .defineGlobal:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                globals[name] = peek(0)
                pop()

            case .setGlobal:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                guard globals[name] != nil else {
                    return .runtimeError("Undefined variable '\(name)'.")
                }
                globals[name] = peek(0)

            case .getUpvalue:
                let slot = Int(readByte(&frame))
                syncFrame(frame)
                guard let upvalue = frame.closure.upvalues[slot] else {
                    return .runtimeError("Invalid upvalue.")
                }
                push(upvalue.get(from: stack))

            case .setUpvalue:
                let slot = Int(readByte(&frame))
                syncFrame(frame)
                guard let upvalue = frame.closure.upvalues[slot] else {
                    return .runtimeError("Invalid upvalue.")
                }
                upvalue.set(peek(0), on: &stack)

            case .equal:
                syncFrame(frame)
                let b = pop()
                let a = pop()
                push(.bool(a == b))

            case .greater:
                syncFrame(frame)
                if let err = binaryNumber({ .bool($0 > $1) }) { return err }

            case .less:
                syncFrame(frame)
                if let err = binaryNumber({ .bool($0 < $1) }) { return err }

            case .add:
                syncFrame(frame)
                if case .number(let b) = peek(0), case .number(let a) = peek(1) {
                    pop(); pop()
                    push(.number(a + b))
                } else if case .array(let bArr) = peek(0), case .array(let aArr) = peek(1) {
                    let result = LuxArray(aArr.elements + bArr.elements)
                    pop(); pop()
                    push(.array(result))
                } else {
                    let b = stringify(peek(0))
                    let a = stringify(peek(1))
                    pop(); pop()
                    push(.string(a + b))
                }

            case .subtract:
                syncFrame(frame)
                if let err = binaryNumber({ .number($0 - $1) }) { return err }

            case .multiply:
                syncFrame(frame)
                if let err = binaryNumber({ .number($0 * $1) }) { return err }

            case .divide:
                syncFrame(frame)
                if let err = binaryNumber({ .number($0 / $1) }) { return err }

            case .modulo:
                syncFrame(frame)
                guard case .number(let b) = peek(0), case .number(let a) = peek(1) else {
                    return .runtimeError("Operands must be numbers.")
                }
                pop(); pop()
                push(.number(a - Double(Int(a / b)) * b))

            case .not:
                syncFrame(frame)
                push(.bool(isFalsey(pop())))

            case .negate:
                syncFrame(frame)
                guard case .number(let n) = peek(0) else {
                    return .runtimeError("Operand must be a number.")
                }
                pop()
                push(.number(-n))

            case .print:
                syncFrame(frame)
                onOutput(stringify(pop()) + "\n")

            case .jump:
                let offset = Int(readShort(&frame))
                frame.ip += offset
                syncFrame(frame)

            case .jumpIfFalse:
                let offset = Int(readShort(&frame))
                if isFalsey(peek(0)) {
                    frame.ip += offset
                }
                syncFrame(frame)

            case .loop:
                let offset = Int(readShort(&frame))
                frame.ip -= offset
                syncFrame(frame)

            case .call:
                let argCount = Int(readByte(&frame))
                syncFrame(frame)
                if !callValue(peek(argCount), argCount: argCount) {
                    return .runtimeError(runtimeErrorMessage ?? "Call failed.")
                }

            case .closure:
                let index = Int(readByte(&frame))
                syncFrame(frame)
                guard case .function(let fn) = chunk.constants[index] else {
                    return .runtimeError("OP_CLOSURE constant is not a function.")
                }
                let closure = LuxClosure(function: fn)
                for i in 0..<fn.upvalueCount {
                    let isLocal = readByte(&frame) == 1
                    let upIndex = Int(readByte(&frame))
                    syncFrame(frame)
                    if isLocal {
                        closure.upvalues[i] = captureUpvalue(at: frame.slotsBase + upIndex)
                    } else {
                        closure.upvalues[i] = frame.closure.upvalues[upIndex]
                    }
                }
                push(.closure(closure))

            case .closeUpvalue:
                syncFrame(frame)
                closeUpvalues(from: stack.count - 1)
                pop()

            case .array:
                let count = Int(readByte(&frame))
                syncFrame(frame)
                var elements: [Value] = []
                elements.reserveCapacity(count)
                // Stack top has last element; collect then reverse.
                for i in 0..<count {
                    elements.append(peek(count - 1 - i))
                }
                for _ in 0..<count { pop() }
                push(.array(LuxArray(elements)))

            case .indexSubscr:
                syncFrame(frame)
                let index = pop()
                let target = pop()
                if case .dict(let dict) = target {
                    guard case .string(let key) = index else {
                        return .runtimeError("Dict key must be a string.")
                    }
                    push(dict[key] ?? .nil)
                } else {
                    guard case .number(let n) = index else {
                        return .runtimeError("Index must be a number.")
                    }
                    let idx = Int(n)
                    if case .array(let arr) = target {
                        guard idx >= 0, idx < arr.elements.count else {
                            return .runtimeError("Array index out of bounds.")
                        }
                        push(arr.elements[idx])
                    } else if case .string(let s) = target {
                        guard idx >= 0, idx < s.count else {
                            return .runtimeError("String index out of bounds.")
                        }
                        let i = s.index(s.startIndex, offsetBy: idx)
                        push(.string(String(s[i])))
                    } else {
                        return .runtimeError("Can only index arrays, strings, or dicts.")
                    }
                }

            case .storeSubscr:
                syncFrame(frame)
                let value = pop()
                let index = pop()
                let target = pop()
                guard case .array(let arr) = target else {
                    return .runtimeError("Can only index arrays.")
                }
                guard case .number(let n) = index else {
                    return .runtimeError("Array index must be a number.")
                }
                let idx = Int(n)
                guard idx >= 0 else {
                    return .runtimeError("Array index out of bounds.")
                }
                if idx >= arr.elements.count {
                    arr.elements.append(contentsOf: Array(repeating: .nil, count: idx - arr.elements.count + 1))
                }
                arr.elements[idx] = value
                push(value)

            case .getProperty:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                if case .class(let klass) = peek(0), let method = klass.methods[name] {
                    pop()
                    push(method)
                } else if case .array(let arr) = peek(0), name == "length" {
                    pop()
                    push(.number(Double(arr.elements.count)))
                } else if case .dict(let dict) = peek(0) {
                    pop()
                    push(dict[name] ?? .nil)
                } else if case .instance(let instance) = peek(0) {
                    if let value = instance.fields[name] {
                        pop()
                        push(value)
                    } else if !bindMethod(instance.klass, name: name) {
                        return .runtimeError(runtimeErrorMessage ?? "Undefined property.")
                    }
                } else {
                    return .runtimeError("Only instances have properties.")
                }

            case .setProperty:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                guard case .instance(let instance) = peek(1) else {
                    return .runtimeError("Only instances have fields.")
                }
                instance.fields[name] = peek(0)
                let value = pop()
                pop() // instance
                push(value)

            case .getSuper:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                guard case .class(let superclass) = pop() else {
                    return .runtimeError("Superclass must be a class.")
                }
                if !bindMethod(superclass, name: name) {
                    return .runtimeError(runtimeErrorMessage ?? "Undefined property.")
                }

            case .class:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                push(.class(LuxClass(name: name)))

            case .inherit:
                syncFrame(frame)
                let superclass = peek(1)
                guard case .class(let superKlass) = superclass else {
                    return .runtimeError("Superclass must be a class.")
                }
                guard case .class(let subclass) = peek(0) else {
                    return .runtimeError("Subclass must be a class.")
                }
                for (key, value) in superKlass.methods {
                    if subclass.methods[key] == nil {
                        subclass.methods[key] = value
                    }
                }
                pop() // subclass

            case .method:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                defineMethod(name: name)

            case .invoke:
                let name = readString(&frame, chunk)
                let argCount = Int(readByte(&frame))
                syncFrame(frame)
                if !invoke(name: name, argCount: argCount) {
                    return .runtimeError(runtimeErrorMessage ?? "Invoke failed.")
                }

            case .superInvoke:
                let name = readString(&frame, chunk)
                let argCount = Int(readByte(&frame))
                syncFrame(frame)
                guard case .class(let superclass) = pop() else {
                    return .runtimeError("Superclass must be a class.")
                }
                if !invokeFromClass(superclass, name: name, argCount: argCount) {
                    return .runtimeError(runtimeErrorMessage ?? "Super invoke failed.")
                }

            case .import:
                let name = readString(&frame, chunk)
                syncFrame(frame)
                if !importModule(path: name) {
                    return .runtimeError(runtimeErrorMessage ?? "Import failed.")
                }
                // Module frame is now active; loop continues with refreshed frame.

            case .return:
                syncFrame(frame)
                let result = pop()
                closeUpvalues(from: frame.slotsBase)
                frames.removeLast()
                if frames.count == baseFrameCount {
                    if baseFrameCount == 0 {
                        pop() // script callee
                        return .ok
                    }
                    stack.removeSubrange(frame.slotsBase..<stack.count)
                    push(result)
                    return .ok
                }
                stack.removeSubrange(frame.slotsBase..<stack.count)
                push(result)
            }
        }
    }

    // MARK: - Helpers

    private func syncFrame(_ frame: CallFrame) {
        frames[frames.count - 1] = frame
    }

    private func readByte(_ frame: inout CallFrame) -> UInt8 {
        let chunk = frame.closure.function.chunk
        let byte = chunk.code[frame.ip]
        frame.ip += 1
        return byte
    }

    private func readShort(_ frame: inout CallFrame) -> UInt16 {
        let hi = UInt16(readByte(&frame))
        let lo = UInt16(readByte(&frame))
        return (hi << 8) | lo
    }

    private func readString(_ frame: inout CallFrame, _ chunk: Chunk) -> String {
        let index = Int(readByte(&frame))
        if case .string(let s) = chunk.constants[index] {
            return s
        }
        return chunk.constants[index].description
    }

    private func binaryNumber(_ combine: (Double, Double) -> Value) -> InterpretResult? {
        guard case .number(let b) = peek(0), case .number(let a) = peek(1) else {
            return .runtimeError("Operands must be numbers.")
        }
        pop(); pop()
        push(combine(a, b))
        return nil
    }

    private func isFalsey(_ value: Value) -> Bool {
        switch value {
        case .nil: return true
        case .bool(let b): return !b
        default: return false
        }
    }

    private func stringify(_ value: Value) -> String {
        value.description
    }

    private func runtimeError(_ message: String) {
        runtimeErrorMessage = message
    }
}
