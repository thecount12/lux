/// Compile error with source location for IDE highlighting.
public struct CompileError: Equatable, Sendable {
    public let line: Int
    public let message: String
    public let lexeme: String?

    public init(line: Int, message: String, lexeme: String? = nil) {
        self.line = line
        self.message = message
        self.lexeme = lexeme
    }
}

/// Result of compiling Lux source.
public struct CompileResult: Sendable {
    public let function: LuxFunction?
    public let errors: [CompileError]

    public var succeeded: Bool { function != nil }
}

/// Single-pass Pratt bytecode compiler.
/// Port of `posix/compiler.c` (exprs, print, var, control flow, fun/call;
/// class/import/array still deferred).
public final class Compiler {
    private static let maxLocals = 256
    private static let maxBreakJumps = 256

    private enum FunctionType {
        case script
        case function
        case method
        case initializer
    }

    private final class ClassCompiler {
        var enclosing: ClassCompiler?
        var hasSuperclass = false
    }

    private enum Precedence: Int, Comparable {
        case none
        case assignment
        case or
        case and
        case equality
        case comparison
        case term
        case factor
        case unary
        case call
        case primary

        static func < (lhs: Precedence, rhs: Precedence) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        var next: Precedence {
            Precedence(rawValue: rawValue + 1) ?? .primary
        }
    }

    private struct Local {
        var name: String
        var depth: Int
        var isCaptured: Bool
    }

    private struct Upvalue {
        var index: UInt8
        var isLocal: Bool
    }

    private final class FuncState {
        var enclosing: FuncState?
        var function: LuxFunction
        var type: FunctionType
        var locals: [Local] = []
        var upvalues: [Upvalue] = []
        var scopeDepth = 0
        var loopDepth = 0
        var loopStart = 0
        var loopScopeDepth = 0
        var breakJumps: [Int] = []

        init(enclosing: FuncState?, type: FunctionType, name: String?) {
            self.enclosing = enclosing
            self.type = type
            self.function = LuxFunction(name: name)
            if let enclosing, let sourceName = enclosing.function.sourceName {
                self.function.sourceName = sourceName
            }

            // Slot 0: callee / `this`.
            if type == .method || type == .initializer {
                locals.append(Local(name: "this", depth: 0, isCaptured: false))
            } else {
                locals.append(Local(name: "", depth: 0, isCaptured: false))
            }
        }
    }

    private struct ParseRule {
        var prefix: ((Compiler, Bool) -> Void)?
        var infix: ((Compiler, Bool) -> Void)?
        var precedence: Precedence
    }

    private var scanner: Scanner
    private var current: Token
    private var previous: Token
    private var hadError = false
    private var panicMode = false
    private var errors: [CompileError] = []
    private var currentFunc: FuncState!
    private var currentClass: ClassCompiler?

    private init(source: String) {
        self.scanner = Scanner(source: source)
        self.current = Token(type: .eof, lexeme: "", line: 1)
        self.previous = self.current
        self.currentFunc = FuncState(enclosing: nil, type: .script, name: nil)
        self.currentClass = nil
    }

    /// Compile `source` into a script function, collecting errors.
    public static func compile(_ source: String, sourceName: String? = nil) -> CompileResult {
        let compiler = Compiler(source: source)
        compiler.currentFunc.function.sourceName = sourceName
        return compiler.run()
    }

    private func run() -> CompileResult {
        advance()
        while !match(.eof) {
            declaration()
        }
        let fn = endCompiler()
        if hadError {
            return CompileResult(function: nil, errors: errors)
        }
        return CompileResult(function: fn, errors: errors)
    }

    // MARK: - Chunk helpers

    private var currentChunk: Chunk { currentFunc.function.chunk }

    private func emitByte(_ byte: UInt8) {
        currentChunk.write(byte, line: previous.line)
    }

    private func emitOp(_ op: OpCode) {
        emitByte(op.rawValue)
    }

    private func emitBytes(_ op: OpCode, _ byte: UInt8) {
        emitOp(op)
        emitByte(byte)
    }

    private func emitBytes(_ a: OpCode, _ b: OpCode) {
        emitOp(a)
        emitOp(b)
    }

    private func emitLoop(_ loopStart: Int) {
        emitOp(.loop)
        let offset = currentChunk.count - loopStart + 2
        if offset > Int(UInt16.max) {
            error("Loop body too large.")
        }
        emitByte(UInt8((offset >> 8) & 0xff))
        emitByte(UInt8(offset & 0xff))
    }

    private func emitJump(_ op: OpCode) -> Int {
        emitOp(op)
        emitByte(0xff)
        emitByte(0xff)
        return currentChunk.count - 2
    }

    private func patchJump(_ offset: Int) {
        let jump = currentChunk.count - offset - 2
        if jump > Int(UInt16.max) {
            error("Too much code to jump over.")
        }
        currentChunk.setByte(UInt8((jump >> 8) & 0xff), at: offset)
        currentChunk.setByte(UInt8(jump & 0xff), at: offset + 1)
    }

    private func emitReturn() {
        if currentFunc.type == .initializer {
            emitBytes(.getLocal, 0)
        } else {
            emitOp(.nil)
        }
        emitOp(.return)
    }

    private func makeConstant(_ value: Value) -> Int {
        let constant = currentChunk.addConstant(value)
        if constant > 0xFFFFFF {
            error("Too many constants in one chunk.")
            return 0
        }
        return constant
    }

    private func emitConstant(_ value: Value) {
        let constant = makeConstant(value)
        if constant < 256 {
            emitBytes(.constant, UInt8(constant))
        } else {
            emitOp(.constantLong)
            emitByte(UInt8((constant >> 16) & 0xff))
            emitByte(UInt8((constant >> 8) & 0xff))
            emitByte(UInt8(constant & 0xff))
        }
    }

    private func endCompiler() -> LuxFunction {
        emitReturn()
        let fn = currentFunc.function
        currentFunc = currentFunc.enclosing
        return fn
    }

    // MARK: - Parser plumbing

    private func errorAt(_ token: Token, _ message: String) {
        if panicMode { return }
        panicMode = true
        hadError = true
        let lexeme: String? = {
            switch token.type {
            case .eof, .error: return nil
            default: return token.lexeme
            }
        }()
        errors.append(CompileError(line: token.line, message: message, lexeme: lexeme))
    }

    private func error(_ message: String) {
        errorAt(previous, message)
    }

    private func errorAtCurrent(_ message: String) {
        errorAt(current, message)
    }

    private func advance() {
        previous = current
        while true {
            current = scanner.scanToken()
            if current.type != .error { break }
            errorAtCurrent(current.lexeme)
        }
    }

    private func consume(_ type: TokenType, _ message: String) {
        if current.type == type {
            advance()
            return
        }
        errorAtCurrent(message)
    }

    private func check(_ type: TokenType) -> Bool {
        current.type == type
    }

    @discardableResult
    private func match(_ type: TokenType) -> Bool {
        guard check(type) else { return false }
        advance()
        return true
    }

    private func synchronize() {
        panicMode = false
        while current.type != .eof {
            if previous.type == .semicolon { return }
            switch current.type {
            case .class, .fun, .var, .for, .if, .while, .break, .continue, .print, .return:
                return
            default:
                advance()
            }
        }
    }

    // MARK: - Scopes / locals / upvalues

    private func beginScope() {
        currentFunc.scopeDepth += 1
    }

    private func endScope() {
        currentFunc.scopeDepth -= 1
        while !currentFunc.locals.isEmpty,
              currentFunc.locals[currentFunc.locals.count - 1].depth > currentFunc.scopeDepth {
            if currentFunc.locals[currentFunc.locals.count - 1].isCaptured {
                emitOp(.closeUpvalue)
            } else {
                emitOp(.pop)
            }
            currentFunc.locals.removeLast()
        }
    }

    private func identifierConstant(_ name: String) -> UInt8 {
        let constant = makeConstant(.string(name))
        if constant > Int(UInt8.max) {
            error("Too many unique identifiers in one chunk.")
            return 0
        }
        return UInt8(constant)
    }

    private func resolveLocal(_ state: FuncState, _ name: String) -> Int {
        for i in stride(from: state.locals.count - 1, through: 0, by: -1) {
            let local = state.locals[i]
            if local.name == name {
                if local.depth == -1 {
                    error("Can't read local variable in its own initializer.")
                }
                return i
            }
        }
        return -1
    }

    private func addUpvalue(_ state: FuncState, index: UInt8, isLocal: Bool) -> Int {
        for (i, upvalue) in state.upvalues.enumerated() {
            if upvalue.index == index && upvalue.isLocal == isLocal {
                return i
            }
        }
        if state.upvalues.count == Self.maxLocals {
            error("Too many closure variables in function.")
            return 0
        }
        state.upvalues.append(Upvalue(index: index, isLocal: isLocal))
        state.function.upvalueCount = state.upvalues.count
        return state.upvalues.count - 1
    }

    private func resolveUpvalue(_ state: FuncState, _ name: String) -> Int {
        guard let enclosing = state.enclosing else { return -1 }

        let local = resolveLocal(enclosing, name)
        if local != -1 {
            enclosing.locals[local].isCaptured = true
            return addUpvalue(state, index: UInt8(local), isLocal: true)
        }

        let upvalue = resolveUpvalue(enclosing, name)
        if upvalue != -1 {
            return addUpvalue(state, index: UInt8(upvalue), isLocal: false)
        }
        return -1
    }

    private func addLocal(_ name: String) {
        if currentFunc.locals.count >= Self.maxLocals {
            error("Too many local variables in function.")
            return
        }
        currentFunc.locals.append(Local(name: name, depth: -1, isCaptured: false))
    }

    private func declareVariable() {
        if currentFunc.scopeDepth == 0 { return }
        let name = previous.lexeme
        for i in stride(from: currentFunc.locals.count - 1, through: 0, by: -1) {
            let local = currentFunc.locals[i]
            if local.depth != -1, local.depth < currentFunc.scopeDepth { break }
            if local.name == name {
                error("Already a variable with this name in this scope.")
            }
        }
        addLocal(name)
    }

    private func parseVariable(_ errorMessage: String) -> UInt8 {
        consume(.identifier, errorMessage)
        declareVariable()
        if currentFunc.scopeDepth > 0 { return 0 }
        return identifierConstant(previous.lexeme)
    }

    private func markInitialized() {
        if currentFunc.scopeDepth == 0 { return }
        currentFunc.locals[currentFunc.locals.count - 1].depth = currentFunc.scopeDepth
    }

    private func defineVariable(_ global: UInt8) {
        if currentFunc.scopeDepth > 0 {
            markInitialized()
            return
        }
        emitBytes(.defineGlobal, global)
    }

    // MARK: - Expressions

    private func parsePrecedence(_ precedence: Precedence) {
        advance()
        guard let prefixRule = rule(for: previous.type).prefix else {
            error("Expect expression.")
            return
        }
        let canAssign = precedence <= .assignment
        prefixRule(self, canAssign)

        while precedence <= rule(for: current.type).precedence {
            advance()
            if let infixRule = rule(for: previous.type).infix {
                infixRule(self, canAssign)
            }
        }
        if canAssign, match(.equal) {
            error("Invalid assignment target.")
        }
    }

    private func expression() {
        parsePrecedence(.assignment)
    }

    private func binary(_ canAssign: Bool) {
        _ = canAssign
        let operatorType = previous.type
        let rule = rule(for: operatorType)
        parsePrecedence(rule.precedence.next)
        switch operatorType {
        case .bangEqual: emitBytes(.equal, .not)
        case .equalEqual: emitOp(.equal)
        case .greater: emitOp(.greater)
        case .greaterEqual: emitBytes(.less, .not)
        case .less: emitOp(.less)
        case .lessEqual: emitBytes(.greater, .not)
        case .plus: emitOp(.add)
        case .minus: emitOp(.subtract)
        case .star: emitOp(.multiply)
        case .slash: emitOp(.divide)
        case .percent: emitOp(.modulo)
        default: break
        }
    }

    private func unary(_ canAssign: Bool) {
        _ = canAssign
        let operatorType = previous.type
        parsePrecedence(.unary)
        switch operatorType {
        case .bang: emitOp(.not)
        case .minus: emitOp(.negate)
        default: break
        }
    }

    private func literal(_ canAssign: Bool) {
        _ = canAssign
        switch previous.type {
        case .false: emitOp(.false)
        case .nil: emitOp(.nil)
        case .true: emitOp(.true)
        default: break
        }
    }

    private func number(_ canAssign: Bool) {
        _ = canAssign
        emitConstant(.number(Double(previous.lexeme) ?? 0))
    }

    private func string(_ canAssign: Bool) {
        _ = canAssign
        let lexeme = previous.lexeme
        guard lexeme.count >= 2 else {
            emitConstant(.string(""))
            return
        }
        let inner = String(lexeme.dropFirst().dropLast())
        emitConstant(.string(unescape(inner)))
    }

    private func unescape(_ raw: String) -> String {
        var out = ""
        var chars = raw.makeIterator()
        while let c = chars.next() {
            if c == "\\" {
                guard let next = chars.next() else {
                    out.append("\\")
                    break
                }
                switch next {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                default:
                    out.append("\\")
                    out.append(next)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }

    private func grouping(_ canAssign: Bool) {
        _ = canAssign
        expression()
        consume(.rightParen, "Expect ')' after expression.")
    }

    private func array(_ canAssign: Bool) {
        _ = canAssign
        var itemCount = 0
        if !check(.rightBracket) {
            repeat {
                if check(.rightBracket) { break }
                expression()
                if itemCount == 255 {
                    error("Cannot have more than 255 items in array literal.")
                }
                itemCount += 1
            } while match(.comma)
        }
        consume(.rightBracket, "Expect ']' after array elements.")
        emitBytes(.array, UInt8(itemCount))
    }

    private func subscript_(_ canAssign: Bool) {
        expression()
        consume(.rightBracket, "Expect ']' after index.")
        if canAssign, match(.equal) {
            expression()
            emitOp(.storeSubscr)
        } else {
            emitOp(.indexSubscr)
        }
    }

    private func call(_ canAssign: Bool) {
        _ = canAssign
        let argCount = argumentList()
        emitBytes(.call, argCount)
    }

    private func dot(_ canAssign: Bool) {
        consume(.identifier, "Expect property name after '.'.")
        let name = identifierConstant(previous.lexeme)
        if canAssign, match(.equal) {
            expression()
            emitBytes(.setProperty, name)
        } else if match(.leftParen) {
            let argCount = argumentList()
            emitBytes(.invoke, name)
            emitByte(argCount)
        } else {
            emitBytes(.getProperty, name)
        }
    }

    private func this_(_ canAssign: Bool) {
        _ = canAssign
        if currentClass == nil {
            error("Can't use 'this' outside of a class.")
            return
        }
        variable(false)
    }

    private func super_(_ canAssign: Bool) {
        _ = canAssign
        if currentClass == nil {
            error("Can't use 'super' outside of a class.")
        } else if currentClass?.hasSuperclass != true {
            error("Can't use 'super' in a class with no superclass.")
        }
        consume(.dot, "Expect '.' after 'super'.")
        consume(.identifier, "Expect superclass method name.")
        let name = identifierConstant(previous.lexeme)
        namedVariable("this", canAssign: false)
        if match(.leftParen) {
            let argCount = argumentList()
            namedVariable("super", canAssign: false)
            emitBytes(.superInvoke, name)
            emitByte(argCount)
        } else {
            namedVariable("super", canAssign: false)
            emitBytes(.getSuper, name)
        }
    }

    private func argumentList() -> UInt8 {
        var argCount: UInt8 = 0
        if !check(.rightParen) {
            repeat {
                expression()
                if argCount == 255 {
                    error("Can't have more than 255 arguments.")
                }
                argCount &+= 1
            } while match(.comma)
        }
        consume(.rightParen, "Expect ')' after arguments.")
        return argCount
    }

    private func and_(_ canAssign: Bool) {
        _ = canAssign
        let endJump = emitJump(.jumpIfFalse)
        emitOp(.pop)
        parsePrecedence(.and)
        patchJump(endJump)
    }

    private func or_(_ canAssign: Bool) {
        _ = canAssign
        let elseJump = emitJump(.jumpIfFalse)
        let endJump = emitJump(.jump)
        patchJump(elseJump)
        emitOp(.pop)
        parsePrecedence(.or)
        patchJump(endJump)
    }

    private func ternary(_ canAssign: Bool) {
        _ = canAssign
        let elseJump = emitJump(.jumpIfFalse)
        emitOp(.pop)
        parsePrecedence(.assignment)
        let endJump = emitJump(.jump)
        patchJump(elseJump)
        emitOp(.pop)
        consume(.colon, "Expect ':' after expression.")
        parsePrecedence(.assignment)
        patchJump(endJump)
    }

    private func namedVariable(_ name: String, canAssign: Bool) {
        let getOp: OpCode
        let setOp: OpCode
        let arg: UInt8

        let local = resolveLocal(currentFunc, name)
        if local != -1 {
            getOp = .getLocal
            setOp = .setLocal
            arg = UInt8(local)
        } else {
            let upvalue = resolveUpvalue(currentFunc, name)
            if upvalue != -1 {
                getOp = .getUpvalue
                setOp = .setUpvalue
                arg = UInt8(upvalue)
            } else {
                getOp = .getGlobal
                setOp = .setGlobal
                arg = identifierConstant(name)
            }
        }

        if canAssign, match(.equal) {
            expression()
            emitBytes(setOp, arg)
        } else {
            emitBytes(getOp, arg)
        }
    }

    private func variable(_ canAssign: Bool) {
        namedVariable(previous.lexeme, canAssign: canAssign)
    }

    // MARK: - Functions

    private func function(_ type: FunctionType) {
        let name = type == .script ? nil : previous.lexeme
        let state = FuncState(enclosing: currentFunc, type: type, name: name)
        currentFunc = state
        beginScope()

        consume(.leftParen, "Expect '(' after function name.")
        if !check(.rightParen) {
            repeat {
                currentFunc.function.arity += 1
                if currentFunc.function.arity > 255 {
                    errorAtCurrent("Can't have more than 255 parameters.")
                }
                let constant = parseVariable("Expect parameter name.")
                defineVariable(constant)
            } while match(.comma)
        }
        consume(.rightParen, "Expect ')' after parameters.")
        consume(.leftBrace, "Expect '{' before function body.")
        block()

        let fn = endCompiler()
        // Emit into enclosing function.
        let constant = makeConstant(.function(fn))
        if constant < 256 {
            emitBytes(.closure, UInt8(constant))
        } else {
            error("Too many constants for closure.")
            return
        }

        for upvalue in state.upvalues {
            emitByte(upvalue.isLocal ? 1 : 0)
            emitByte(upvalue.index)
        }
    }

    private func funDeclaration() {
        let global = parseVariable("Expect function name.")
        markInitialized()
        function(.function)
        defineVariable(global)
    }

    private func method() {
        consume(.identifier, "Expect method name.")
        let constant = identifierConstant(previous.lexeme)
        var type: FunctionType = .method
        if previous.lexeme == "init" {
            type = .initializer
        }
        function(type)
        emitBytes(.method, constant)
    }

    private func classDeclaration() {
        consume(.identifier, "Expect class name.")
        let className = previous.lexeme
        let nameConstant = identifierConstant(className)
        declareVariable()
        emitBytes(.class, nameConstant)
        defineVariable(nameConstant)

        let classCompiler = ClassCompiler()
        classCompiler.enclosing = currentClass
        currentClass = classCompiler

        if match(.less) {
            consume(.identifier, "Expect superclass name.")
            variable(false)
            if previous.lexeme == className {
                error("A class can't inherit from itself.")
            }
            beginScope()
            addLocal("super")
            currentFunc.locals[currentFunc.locals.count - 1].depth = currentFunc.scopeDepth
            namedVariable(className, canAssign: false)
            emitOp(.inherit)
            classCompiler.hasSuperclass = true
        }

        namedVariable(className, canAssign: false)
        consume(.leftBrace, "Expect '{' before class body.")
        while !check(.rightBrace), !check(.eof) {
            method()
        }
        consume(.rightBrace, "Expect '}' after class body.")
        emitOp(.pop)

        if classCompiler.hasSuperclass {
            endScope()
        }
        currentClass = currentClass?.enclosing
    }

    private func importStatement() {
        consume(.string, "Expect filename string after 'import'.")
        let lexeme = previous.lexeme
        let path: String
        if lexeme.count >= 2 {
            path = unescape(String(lexeme.dropFirst().dropLast()))
        } else {
            path = ""
        }
        let constant = makeConstant(.string(path))
        if constant > 255 {
            error("Too many constants for import statement.")
            return
        }
        emitBytes(.import, UInt8(constant))
        emitOp(.pop)
        consume(.semicolon, "Expect ';' after import statement.")
    }

    // MARK: - Statements / declarations

    private func printStatement() {
        expression()
        consume(.semicolon, "Expect ';' after value.")
        emitOp(.print)
    }

    private func expressionStatement() {
        expression()
        consume(.semicolon, "Expect ';' after expression.")
        emitOp(.pop)
    }

    private func varDeclaration() {
        let global = parseVariable("Expect variable name.")
        if match(.equal) {
            expression()
        } else {
            emitOp(.nil)
        }
        consume(.semicolon, "Expect ';' after variable declaration.")
        defineVariable(global)
    }

    private func block() {
        while !check(.rightBrace), !check(.eof) {
            declaration()
        }
        consume(.rightBrace, "Expect '}' after block.")
    }

    private func ifStatement() {
        consume(.leftParen, "Expect '(' after 'if'.")
        expression()
        consume(.rightParen, "Expect ')' after condition.")

        let thenJump = emitJump(.jumpIfFalse)
        emitOp(.pop)
        statement()
        let elseJump = emitJump(.jump)

        patchJump(thenJump)
        emitOp(.pop)

        if match(.else) {
            statement()
        }
        patchJump(elseJump)
    }

    private func whileStatement() {
        let savedBreakCount = currentFunc.breakJumps.count
        let savedLoopStart = currentFunc.loopStart
        let savedLoopScope = currentFunc.loopScopeDepth
        currentFunc.loopDepth += 1

        let start = currentChunk.count
        currentFunc.loopStart = start
        currentFunc.loopScopeDepth = currentFunc.scopeDepth
        consume(.leftParen, "Expect '(' after 'while'.")
        expression()
        consume(.rightParen, "Expect ')' after condition.")

        let exitJump = emitJump(.jumpIfFalse)
        emitOp(.pop)
        statement()
        emitLoop(start)

        patchJump(exitJump)
        emitOp(.pop)

        while currentFunc.breakJumps.count > savedBreakCount {
            patchJump(currentFunc.breakJumps.removeLast())
        }

        currentFunc.loopStart = savedLoopStart
        currentFunc.loopScopeDepth = savedLoopScope
        currentFunc.loopDepth -= 1
    }

    private func forStatement() {
        let savedBreakCount = currentFunc.breakJumps.count
        let savedLoopStart = currentFunc.loopStart
        let savedLoopScope = currentFunc.loopScopeDepth
        currentFunc.loopDepth += 1

        beginScope()
        consume(.leftParen, "Expect '(' after 'for'.")
        if match(.semicolon) {
            // no initializer
        } else if match(.var) {
            varDeclaration()
        } else {
            expressionStatement()
        }

        var start = currentChunk.count
        var exitJump = -1
        if !match(.semicolon) {
            expression()
            consume(.semicolon, "Expect ';' after loop condition.")
            exitJump = emitJump(.jumpIfFalse)
            emitOp(.pop)
        }

        if !match(.rightParen) {
            let bodyJump = emitJump(.jump)
            let incrementStart = currentChunk.count
            expression()
            emitOp(.pop)
            consume(.rightParen, "Expect ')' after for clauses.")
            emitLoop(start)
            start = incrementStart
            patchJump(bodyJump)
        }

        currentFunc.loopStart = start
        currentFunc.loopScopeDepth = currentFunc.scopeDepth
        statement()
        emitLoop(start)

        if exitJump != -1 {
            patchJump(exitJump)
            emitOp(.pop)
        }

        while currentFunc.breakJumps.count > savedBreakCount {
            patchJump(currentFunc.breakJumps.removeLast())
        }

        endScope()
        currentFunc.loopStart = savedLoopStart
        currentFunc.loopScopeDepth = savedLoopScope
        currentFunc.loopDepth -= 1
    }

    private func discardLoopLocals() {
        for i in stride(from: currentFunc.locals.count - 1, through: 0, by: -1) {
            if currentFunc.locals[i].depth <= currentFunc.loopScopeDepth { break }
            if currentFunc.locals[i].isCaptured {
                emitOp(.closeUpvalue)
            } else {
                emitOp(.pop)
            }
        }
    }

    private func breakStatement() {
        if currentFunc.loopDepth == 0 {
            error("Cannot use 'break' outside of a loop.")
            return
        }
        consume(.semicolon, "Expect ';' after 'break'.")
        discardLoopLocals()
        if currentFunc.breakJumps.count >= Self.maxBreakJumps {
            error("Too many break statements in one loop.")
            return
        }
        currentFunc.breakJumps.append(emitJump(.jump))
    }

    private func continueStatement() {
        if currentFunc.loopDepth == 0 {
            error("Cannot use 'continue' outside of a loop.")
            return
        }
        consume(.semicolon, "Expect ';' after 'continue'.")
        discardLoopLocals()
        emitLoop(currentFunc.loopStart)
    }

    private func returnStatement() {
        if currentFunc.type == .script {
            error("Can't return from top-level code.")
        }
        if match(.semicolon) {
            emitReturn()
        } else {
            if currentFunc.type == .initializer {
                error("Can't return a value from an initializer.")
            }
            expression()
            consume(.semicolon, "Expect ';' after return value.")
            emitOp(.return)
        }
    }

    private func statement() {
        if match(.print) {
            printStatement()
        } else if match(.import) {
            importStatement()
        } else if match(.for) {
            forStatement()
        } else if match(.if) {
            ifStatement()
        } else if match(.return) {
            returnStatement()
        } else if match(.break) {
            breakStatement()
        } else if match(.continue) {
            continueStatement()
        } else if match(.while) {
            whileStatement()
        } else if match(.leftBrace) {
            beginScope()
            block()
            endScope()
        } else {
            expressionStatement()
        }
    }

    private func declaration() {
        if match(.class) {
            classDeclaration()
        } else if match(.fun) {
            funDeclaration()
        } else if match(.var) {
            varDeclaration()
        } else {
            statement()
        }
        if panicMode { synchronize() }
    }

    // MARK: - Parse rules

    private func rule(for type: TokenType) -> ParseRule {
        switch type {
        case .leftParen:
            return ParseRule(prefix: { $0.grouping($1) }, infix: { $0.call($1) }, precedence: .call)
        case .leftBracket:
            return ParseRule(prefix: { $0.array($1) }, infix: { $0.subscript_($1) }, precedence: .call)
        case .dot:
            return ParseRule(prefix: nil, infix: { $0.dot($1) }, precedence: .call)
        case .minus: return ParseRule(prefix: { $0.unary($1) }, infix: { $0.binary($1) }, precedence: .term)
        case .plus: return ParseRule(prefix: nil, infix: { $0.binary($1) }, precedence: .term)
        case .slash, .star, .percent:
            return ParseRule(prefix: nil, infix: { $0.binary($1) }, precedence: .factor)
        case .pipe: return ParseRule(prefix: nil, infix: { $0.or_($1) }, precedence: .or)
        case .ampersand: return ParseRule(prefix: nil, infix: { $0.and_($1) }, precedence: .and)
        case .question: return ParseRule(prefix: nil, infix: { $0.ternary($1) }, precedence: .assignment)
        case .bang: return ParseRule(prefix: { $0.unary($1) }, infix: nil, precedence: .none)
        case .bangEqual: return ParseRule(prefix: nil, infix: { $0.binary($1) }, precedence: .equality)
        case .equalEqual: return ParseRule(prefix: nil, infix: { $0.binary($1) }, precedence: .comparison)
        case .greater, .greaterEqual, .less, .lessEqual:
            return ParseRule(prefix: nil, infix: { $0.binary($1) }, precedence: .comparison)
        case .identifier: return ParseRule(prefix: { $0.variable($1) }, infix: nil, precedence: .none)
        case .string: return ParseRule(prefix: { $0.string($1) }, infix: nil, precedence: .none)
        case .number: return ParseRule(prefix: { $0.number($1) }, infix: nil, precedence: .none)
        case .and: return ParseRule(prefix: nil, infix: { $0.and_($1) }, precedence: .and)
        case .false, .nil, .true:
            return ParseRule(prefix: { $0.literal($1) }, infix: nil, precedence: .none)
        case .or: return ParseRule(prefix: nil, infix: { $0.or_($1) }, precedence: .or)
        case .super: return ParseRule(prefix: { $0.super_($1) }, infix: nil, precedence: .none)
        case .this: return ParseRule(prefix: { $0.this_($1) }, infix: nil, precedence: .none)
        default:
            return ParseRule(prefix: nil, infix: nil, precedence: .none)
        }
    }
}
