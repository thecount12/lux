import Foundation

/// Port of posix `luxfmt` — brace/semicolon-aware pretty printer.
public enum LuxFormatter {
    public static func format(_ source: String) -> String {
        let src = Array(source.utf8)
        var out = [UInt8]()
        out.reserveCapacity(src.count + src.count / 8)

        var inString = false
        var inLineComment = false
        var inBlockComment = false
        var escaped = false
        var atLineStart = true
        var pendingSpace = false
        var indent = 0
        var i = 0

        func lastChar() -> UInt8? { out.last }

        func trimTrailingSpaces() {
            while let c = out.last, c == UInt8(ascii: " ") || c == UInt8(ascii: "\t") {
                out.removeLast()
            }
        }

        func ensureNewline() {
            trimTrailingSpaces()
            if lastChar() != UInt8(ascii: "\n") {
                out.append(UInt8(ascii: "\n"))
            }
        }

        func emitIndent() {
            for _ in 0..<indent {
                out.append(contentsOf: [UInt8](repeating: UInt8(ascii: " "), count: 4))
            }
        }

        func appendByte(_ c: UInt8) { out.append(c) }

        func appendASCII(_ s: String) {
            out.append(contentsOf: s.utf8)
        }

        func skipSpaces(from index: Int) -> Int {
            var j = index
            while j < src.count {
                let c = src[j]
                if c == UInt8(ascii: " ") || c == UInt8(ascii: "\t")
                    || c == UInt8(ascii: "\n") || c == UInt8(ascii: "\r") {
                    j += 1
                } else {
                    break
                }
            }
            return j
        }

        func nextIsChar(_ needle: UInt8, after index: Int) -> Bool {
            let j = skipSpaces(from: index)
            return j < src.count && src[j] == needle
        }

        func emitWordBoundarySpace() {
            if pendingSpace && !atLineStart {
                if let last = lastChar(),
                   last != UInt8(ascii: " "),
                   last != UInt8(ascii: "\n"),
                   last != UInt8(ascii: "("),
                   last != UInt8(ascii: "["),
                   last != UInt8(ascii: "{") {
                    appendByte(UInt8(ascii: " "))
                }
            }
            pendingSpace = false
        }

        while i < src.count {
            let c = src[i]

            if inString {
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                if escaped {
                    escaped = false
                } else if c == UInt8(ascii: "\\") {
                    escaped = true
                } else if c == UInt8(ascii: "\"") {
                    inString = false
                }
                i += 1
                continue
            }

            if inLineComment {
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                if c == UInt8(ascii: "\n") {
                    inLineComment = false
                    atLineStart = true
                    pendingSpace = false
                }
                i += 1
                continue
            }

            if inBlockComment {
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                if c == UInt8(ascii: "*"), i + 1 < src.count, src[i + 1] == UInt8(ascii: "/") {
                    appendByte(UInt8(ascii: "/"))
                    i += 1
                    inBlockComment = false
                }
                if c == UInt8(ascii: "\n") { atLineStart = true }
                i += 1
                continue
            }

            if c == UInt8(ascii: " ") || c == UInt8(ascii: "\t")
                || c == UInt8(ascii: "\n") || c == UInt8(ascii: "\r") {
                if c == UInt8(ascii: "\n") {
                    ensureNewline()
                    atLineStart = true
                    pendingSpace = false
                } else {
                    pendingSpace = true
                }
                i += 1
                continue
            }

            if c == UInt8(ascii: "/"), i + 1 < src.count, src[i + 1] == UInt8(ascii: "/") {
                emitWordBoundarySpace()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendASCII("//")
                i += 2
                inLineComment = true
                continue
            }

            if c == UInt8(ascii: "/"), i + 1 < src.count, src[i + 1] == UInt8(ascii: "*") {
                emitWordBoundarySpace()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendASCII("/*")
                i += 2
                inBlockComment = true
                continue
            }

            switch c {
            case UInt8(ascii: "{"):
                trimTrailingSpaces()
                if !atLineStart,
                   let last = lastChar(),
                   last != UInt8(ascii: " "),
                   last != UInt8(ascii: "\n"),
                   last != UInt8(ascii: "(") {
                    appendByte(UInt8(ascii: " "))
                }
                if atLineStart { emitIndent() }
                appendByte(UInt8(ascii: "{"))
                ensureNewline()
                indent += 1
                atLineStart = true
                pendingSpace = false

            case UInt8(ascii: "}"):
                if indent > 0 { indent -= 1 }
                ensureNewline()
                emitIndent()
                appendByte(UInt8(ascii: "}"))
                if !nextIsChar(UInt8(ascii: ";"), after: i + 1) {
                    ensureNewline()
                    atLineStart = true
                } else {
                    atLineStart = false
                }
                pendingSpace = false

            case UInt8(ascii: ";"):
                trimTrailingSpaces()
                if atLineStart { emitIndent() }
                appendByte(UInt8(ascii: ";"))
                ensureNewline()
                atLineStart = true
                pendingSpace = false

            case UInt8(ascii: ","):
                trimTrailingSpaces()
                if atLineStart { emitIndent() }
                appendByte(UInt8(ascii: ","))
                appendByte(UInt8(ascii: " "))
                atLineStart = false
                pendingSpace = false

            case UInt8(ascii: "("), UInt8(ascii: "["):
                emitWordBoundarySpace()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)

            case UInt8(ascii: ")"), UInt8(ascii: "]"):
                trimTrailingSpaces()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                pendingSpace = false

            case UInt8(ascii: "."):
                trimTrailingSpaces()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                pendingSpace = false

            case UInt8(ascii: "\""):
                emitWordBoundarySpace()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
                inString = true
                escaped = false

            case UInt8(ascii: "+"), UInt8(ascii: "-"), UInt8(ascii: "*"),
                 UInt8(ascii: "/"), UInt8(ascii: "%"), UInt8(ascii: "="),
                 UInt8(ascii: "!"), UInt8(ascii: "<"), UInt8(ascii: ">"):
                let hasEq = i + 1 < src.count && src[i + 1] == UInt8(ascii: "=")
                trimTrailingSpaces()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(UInt8(ascii: " "))
                appendByte(c)
                if hasEq {
                    appendByte(UInt8(ascii: "="))
                    i += 1
                }
                appendByte(UInt8(ascii: " "))
                pendingSpace = false

            default:
                emitWordBoundarySpace()
                if atLineStart {
                    emitIndent()
                    atLineStart = false
                }
                appendByte(c)
            }

            i += 1
        }

        ensureNewline()
        return String(bytes: out, encoding: .utf8) ?? source
    }
}

/// Compile-only diagnostics (posix `luxlint` counterpart).
public enum LuxLint {
    public static func diagnose(_ source: String, sourceName: String = "<script>") -> [CompileError] {
        Compiler.compile(source, sourceName: sourceName).errors
    }
}
