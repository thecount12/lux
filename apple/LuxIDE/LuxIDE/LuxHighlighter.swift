import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Light regex coloring for Lux / Python / JS(TS) / plain text.
enum LuxHighlighter {
    enum Language: Equatable {
        case lux
        case python
        case javascript
        case plain

        static func forFile(_ name: String) -> Language {
            switch URL(fileURLWithPath: name).pathExtension.lowercased() {
            case "lux": return .lux
            case "py", "pyw": return .python
            case "js", "mjs", "cjs", "ts", "tsx", "jsx": return .javascript
            default: return .plain
            }
        }
    }

    private static let luxKeywords: Set<String> = [
        "and", "break", "class", "continue", "else", "false", "for", "fun",
        "if", "import", "nil", "or", "print", "return", "super", "this",
        "true", "var", "while",
    ]

    private static let pythonKeywords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await",
        "break", "class", "continue", "def", "del", "elif", "else", "except",
        "finally", "for", "from", "global", "if", "import", "in", "is",
        "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try",
        "while", "with", "yield",
    ]

    private static let jsKeywords: Set<String> = [
        "await", "break", "case", "catch", "class", "const", "continue",
        "debugger", "default", "delete", "do", "else", "export", "extends",
        "false", "finally", "for", "function", "if", "import", "in",
        "instanceof", "let", "new", "null", "return", "static", "super",
        "switch", "this", "throw", "true", "try", "typeof", "undefined",
        "var", "void", "while", "with", "yield", "async", "of", "from",
    ]

    #if os(macOS)
    typealias PlatformColor = NSColor
    typealias PlatformFont = NSFont
    private static var textColor: PlatformColor { .labelColor }
    private static var commentColor: PlatformColor { .systemGray }
    private static var stringColor: PlatformColor { .systemOrange }
    private static var numberColor: PlatformColor { .systemPurple }
    private static var keywordColor: PlatformColor { .systemBlue }
    private static var errorBackground: PlatformColor { .systemRed.withAlphaComponent(0.18) }
    #else
    typealias PlatformColor = UIColor
    typealias PlatformFont = UIFont
    private static var textColor: PlatformColor { .label }
    private static var commentColor: PlatformColor { .systemGray }
    private static var stringColor: PlatformColor { .systemOrange }
    private static var numberColor: PlatformColor { .systemPurple }
    private static var keywordColor: PlatformColor { .systemBlue }
    private static var errorBackground: PlatformColor { .systemRed.withAlphaComponent(0.18) }
    #endif

    static func attributed(
        _ source: String,
        language: Language = .lux,
        errorLines: Set<Int> = [],
        fontSize: CGFloat = 14
    ) -> NSAttributedString {
        let font = PlatformFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let full = NSRange(location: 0, length: (source as NSString).length)
        let out = NSMutableAttributedString(string: source)

        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 18
        paragraph.maximumLineHeight = 18
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph,
        ]
        out.addAttributes(baseAttrs, range: full)

        switch language {
        case .lux:
            apply(pattern: #"//[^\n]*"#, to: out, color: commentColor)
            apply(pattern: #""(?:\\.|[^"\\])*""#, to: out, color: stringColor)
            apply(pattern: #"\b\d+(\.\d+)?\b"#, to: out, color: numberColor)
            applyKeywords(luxKeywords, to: out, color: keywordColor)
        case .python:
            apply(pattern: #"#[^\n]*"#, to: out, color: commentColor)
            apply(pattern: #""""[\s\S]*?""""#, to: out, color: stringColor)
            apply(pattern: #"'''[\s\S]*?'''"#, to: out, color: stringColor)
            apply(pattern: #""(?:\\.|[^"\\])*""#, to: out, color: stringColor)
            apply(pattern: #"'(?:\\.|[^'\\])*'"#, to: out, color: stringColor)
            apply(pattern: #"\b\d+(\.\d+)?\b"#, to: out, color: numberColor)
            applyKeywords(pythonKeywords, to: out, color: keywordColor)
        case .javascript:
            apply(pattern: #"//[^\n]*"#, to: out, color: commentColor)
            apply(pattern: #"/\*[\s\S]*?\*/"#, to: out, color: commentColor)
            apply(pattern: #"`(?:\\.|[^`\\])*`"#, to: out, color: stringColor)
            apply(pattern: #""(?:\\.|[^"\\])*""#, to: out, color: stringColor)
            apply(pattern: #"'(?:\\.|[^'\\])*'"#, to: out, color: stringColor)
            apply(pattern: #"\b\d+(\.\d+)?\b"#, to: out, color: numberColor)
            applyKeywords(jsKeywords, to: out, color: keywordColor)
        case .plain:
            break
        }

        if !errorLines.isEmpty {
            highlightErrorLines(in: out, source: source, lines: errorLines)
        }

        return out
    }

    private static func apply(pattern: String, to text: NSMutableAttributedString, color: PlatformColor) {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let full = NSRange(location: 0, length: text.length)
        for match in regex.matches(in: text.string, range: full) {
            text.addAttribute(.foregroundColor, value: color, range: match.range)
        }
    }

    private static func applyKeywords(_ keywords: Set<String>, to text: NSMutableAttributedString, color: PlatformColor) {
        guard let regex = try? NSRegularExpression(pattern: #"\b[A-Za-z_][A-Za-z0-9_]*\b"#) else { return }
        let full = NSRange(location: 0, length: text.length)
        for match in regex.matches(in: text.string, range: full) {
            let word = (text.string as NSString).substring(with: match.range)
            if keywords.contains(word) {
                text.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }
    }

    private static func highlightErrorLines(
        in text: NSMutableAttributedString,
        source: String,
        lines: Set<Int>
    ) {
        let ns = source as NSString
        var line = 1
        var start = 0
        for i in 0...ns.length {
            let atEnd = i == ns.length
            let isNL = !atEnd && ns.character(at: i) == 10 // \n
            if isNL || atEnd {
                if lines.contains(line) {
                    let length = max(0, i - start)
                    if length > 0 {
                        let range = NSRange(location: start, length: length)
                        text.addAttribute(
                            .backgroundColor,
                            value: errorBackground,
                            range: range
                        )
                    }
                }
                line += 1
                start = i + 1
            }
        }
    }
}
