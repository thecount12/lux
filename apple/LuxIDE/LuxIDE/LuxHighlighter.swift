import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Regex syntax coloring for Lux source + optional error-line backgrounds.
enum LuxHighlighter {
    static let keywords: Set<String> = [
        "and", "break", "class", "continue", "else", "false", "for", "fun",
        "if", "import", "nil", "or", "print", "return", "super", "this",
        "true", "var", "while",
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

        apply(pattern: #"//[^\n]*"#, to: out, color: commentColor)
        apply(pattern: #""(?:\\.|[^"\\])*""#, to: out, color: stringColor)
        apply(pattern: #"\b\d+(\.\d+)?\b"#, to: out, color: numberColor)
        applyKeywords(to: out, color: keywordColor)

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

    private static func applyKeywords(to text: NSMutableAttributedString, color: PlatformColor) {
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
