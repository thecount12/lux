/// Token kinds produced by the Lux scanner.
/// Mirrors `posix/scanner.h` `TokenType`.
public enum TokenType: Equatable, Sendable {
    // Single-character tokens
    case leftParen, rightParen
    case leftBrace, rightBrace
    case leftBracket, rightBracket
    case comma, dot, minus, plus
    case semicolon, slash, star, percent
    case pipe, ampersand, question, colon

    // One- or two-character tokens
    case bang, bangEqual
    case equal, equalEqual
    case greater, greaterEqual
    case less, lessEqual

    // Literals
    case identifier, string, number

    // Keywords
    case and, `break`, `class`, `continue`, `else`, `false`
    case `for`, fun, `if`, `import`, `nil`, or
    case print, `return`, `super`, this
    case `true`, `var`, `while`

    case error, eof
}

/// A single lexed token.
public struct Token: Equatable, Sendable {
    public let type: TokenType
    /// Source text for this token, or an error message when `type == .error`.
    public let lexeme: String
    public let line: Int

    public init(type: TokenType, lexeme: String, line: Int) {
        self.type = type
        self.lexeme = lexeme
        self.line = line
    }
}
