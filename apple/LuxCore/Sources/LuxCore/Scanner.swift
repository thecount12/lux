/// Lexical scanner for Lux source.
/// Port of `posix/scanner.c`.
public struct Scanner: Sendable {
    private let source: [UInt8]
    private var start: Int = 0
    private var current: Int = 0
    private var line: Int = 1

    public init(source: String) {
        self.source = Array(source.utf8)
    }

    /// Scan and return the next token.
    public mutating func scanToken() -> Token {
        skipWhitespace()
        start = current

        if isAtEnd {
            return makeToken(.eof)
        }

        let c = advance()

        if isAlpha(c) { return identifier() }
        if isDigit(c) { return number() }

        switch c {
        case UInt8(ascii: "("): return makeToken(.leftParen)
        case UInt8(ascii: ")"): return makeToken(.rightParen)
        case UInt8(ascii: "{"): return makeToken(.leftBrace)
        case UInt8(ascii: "}"): return makeToken(.rightBrace)
        case UInt8(ascii: "["): return makeToken(.leftBracket)
        case UInt8(ascii: "]"): return makeToken(.rightBracket)
        case UInt8(ascii: ";"): return makeToken(.semicolon)
        case UInt8(ascii: ","): return makeToken(.comma)
        case UInt8(ascii: "."): return makeToken(.dot)
        case UInt8(ascii: "-"): return makeToken(.minus)
        case UInt8(ascii: "+"): return makeToken(.plus)
        case UInt8(ascii: "/"): return makeToken(.slash)
        case UInt8(ascii: "*"): return makeToken(.star)
        case UInt8(ascii: "%"): return makeToken(.percent)
        case UInt8(ascii: "!"):
            return makeToken(match(UInt8(ascii: "=")) ? .bangEqual : .bang)
        case UInt8(ascii: "="):
            return makeToken(match(UInt8(ascii: "=")) ? .equalEqual : .equal)
        case UInt8(ascii: "<"):
            return makeToken(match(UInt8(ascii: "=")) ? .lessEqual : .less)
        case UInt8(ascii: ">"):
            return makeToken(match(UInt8(ascii: "=")) ? .greaterEqual : .greater)
        case UInt8(ascii: "|"): return makeToken(.pipe)
        case UInt8(ascii: "&"): return makeToken(.ampersand)
        case UInt8(ascii: "?"): return makeToken(.question)
        case UInt8(ascii: ":"): return makeToken(.colon)
        case UInt8(ascii: "\""): return string()
        default:
            return errorToken("Unexpected character.")
        }
    }

    /// Convenience: scan the entire source into an array of tokens (including `.eof`).
    public static func tokenize(_ source: String) -> [Token] {
        var scanner = Scanner(source: source)
        var tokens: [Token] = []
        while true {
            let token = scanner.scanToken()
            tokens.append(token)
            if token.type == .eof || token.type == .error {
                break
            }
        }
        return tokens
    }
}

// MARK: - Helpers

extension Scanner {
    private var isAtEnd: Bool {
        current >= source.count
    }

    private func peek() -> UInt8 {
        guard !isAtEnd else { return 0 }
        return source[current]
    }

    private func peekNext() -> UInt8 {
        let next = current + 1
        guard next < source.count else { return 0 }
        return source[next]
    }

    @discardableResult
    private mutating func advance() -> UInt8 {
        let c = source[current]
        current += 1
        return c
    }

    private mutating func match(_ expected: UInt8) -> Bool {
        guard !isAtEnd, source[current] == expected else { return false }
        current += 1
        return true
    }

    private func makeToken(_ type: TokenType) -> Token {
        Token(type: type, lexeme: lexemeText(), line: line)
    }

    private func errorToken(_ message: String) -> Token {
        Token(type: .error, lexeme: message, line: line)
    }

    private func lexemeText() -> String {
        String(decoding: source[start..<current], as: UTF8.self)
    }

    private func isAlpha(_ c: UInt8) -> Bool {
        (c >= UInt8(ascii: "a") && c <= UInt8(ascii: "z"))
            || (c >= UInt8(ascii: "A") && c <= UInt8(ascii: "Z"))
            || c == UInt8(ascii: "_")
    }

    private func isDigit(_ c: UInt8) -> Bool {
        c >= UInt8(ascii: "0") && c <= UInt8(ascii: "9")
    }

    private mutating func skipWhitespace() {
        while true {
            switch peek() {
            case UInt8(ascii: " "), UInt8(ascii: "\r"), UInt8(ascii: "\t"):
                advance()
            case UInt8(ascii: "\n"):
                line += 1
                advance()
            case UInt8(ascii: "/"):
                if peekNext() == UInt8(ascii: "/") {
                    while peek() != UInt8(ascii: "\n"), !isAtEnd {
                        advance()
                    }
                } else if peekNext() == UInt8(ascii: "*") {
                    advance() // '/'
                    advance() // '*'
                    while !isAtEnd {
                        if peek() == UInt8(ascii: "*"), peekNext() == UInt8(ascii: "/") {
                            advance()
                            advance()
                            break
                        }
                        if peek() == UInt8(ascii: "\n") {
                            line += 1
                        }
                        advance()
                    }
                } else {
                    return
                }
            default:
                return
            }
        }
    }

    private mutating func identifier() -> Token {
        while isAlpha(peek()) || isDigit(peek()) {
            advance()
        }
        return makeToken(identifierType())
    }

    private mutating func number() -> Token {
        while isDigit(peek()) {
            advance()
        }
        if peek() == UInt8(ascii: "."), isDigit(peekNext()) {
            advance()
            while isDigit(peek()) {
                advance()
            }
        }
        return makeToken(.number)
    }

    private mutating func string() -> Token {
        while peek() != UInt8(ascii: "\""), !isAtEnd {
            if peek() == UInt8(ascii: "\n") {
                line += 1
            }
            if peek() == UInt8(ascii: "\\") {
                advance()
                if !isAtEnd { advance() }
            } else {
                advance()
            }
        }

        if isAtEnd {
            return errorToken("Unterminated string.")
        }

        advance() // closing quote
        return makeToken(.string)
    }

    private func checkKeyword(start offset: Int, length: Int, rest: String, type: TokenType) -> TokenType {
        let total = offset + length
        guard current - start == total else { return .identifier }
        let bytes = Array(rest.utf8)
        guard bytes.count == length else { return .identifier }
        for i in 0..<length {
            if source[start + offset + i] != bytes[i] {
                return .identifier
            }
        }
        return type
    }

    private func identifierType() -> TokenType {
        guard start < current else { return .identifier }
        switch source[start] {
        case UInt8(ascii: "a"):
            return checkKeyword(start: 1, length: 2, rest: "nd", type: .and)
        case UInt8(ascii: "b"):
            return checkKeyword(start: 1, length: 4, rest: "reak", type: .break)
        case UInt8(ascii: "c"):
            if current - start > 1 {
                switch source[start + 1] {
                case UInt8(ascii: "l"):
                    return checkKeyword(start: 1, length: 4, rest: "lass", type: .class)
                case UInt8(ascii: "o"):
                    return checkKeyword(start: 1, length: 7, rest: "ontinue", type: .continue)
                default:
                    break
                }
            }
        case UInt8(ascii: "e"):
            return checkKeyword(start: 1, length: 3, rest: "lse", type: .else)
        case UInt8(ascii: "f"):
            if current - start > 1 {
                switch source[start + 1] {
                case UInt8(ascii: "a"):
                    return checkKeyword(start: 1, length: 4, rest: "alse", type: .false)
                case UInt8(ascii: "o"):
                    return checkKeyword(start: 1, length: 2, rest: "or", type: .for)
                case UInt8(ascii: "u"):
                    return checkKeyword(start: 1, length: 2, rest: "un", type: .fun)
                default:
                    break
                }
            }
        case UInt8(ascii: "i"):
            if current - start > 1 {
                switch source[start + 1] {
                case UInt8(ascii: "f"):
                    return checkKeyword(start: 1, length: 1, rest: "f", type: .if)
                case UInt8(ascii: "m"):
                    return checkKeyword(start: 1, length: 5, rest: "mport", type: .import)
                default:
                    break
                }
            }
        case UInt8(ascii: "n"):
            return checkKeyword(start: 1, length: 2, rest: "il", type: .nil)
        case UInt8(ascii: "o"):
            return checkKeyword(start: 1, length: 1, rest: "r", type: .or)
        case UInt8(ascii: "p"):
            return checkKeyword(start: 1, length: 4, rest: "rint", type: .print)
        case UInt8(ascii: "r"):
            return checkKeyword(start: 1, length: 5, rest: "eturn", type: .return)
        case UInt8(ascii: "s"):
            return checkKeyword(start: 1, length: 4, rest: "uper", type: .super)
        case UInt8(ascii: "t"):
            if current - start > 1 {
                switch source[start + 1] {
                case UInt8(ascii: "h"):
                    return checkKeyword(start: 2, length: 2, rest: "is", type: .this)
                case UInt8(ascii: "r"):
                    return checkKeyword(start: 2, length: 2, rest: "ue", type: .true)
                default:
                    break
                }
            }
        case UInt8(ascii: "v"):
            return checkKeyword(start: 1, length: 2, rest: "ar", type: .var)
        case UInt8(ascii: "w"):
            return checkKeyword(start: 1, length: 4, rest: "hile", type: .while)
        default:
            break
        }
        return .identifier
    }
}
