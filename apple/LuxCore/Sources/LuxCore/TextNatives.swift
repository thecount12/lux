import Foundation

/// Small Markdown → HTML subset (headings, paragraphs, bold/italic, code, lists, links).
enum Markdown {
    static func toHTML(_ md: String) -> String {
        var html = ""
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        var i = 0
        var inUl = false
        var inOl = false
        var inCode = false
        var codeBuf = ""

        func closeLists() {
            if inUl { html += "</ul>\n"; inUl = false }
            if inOl { html += "</ol>\n"; inOl = false }
        }

        while i < lines.count {
            let raw = String(lines[i])
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("```") {
                if inCode {
                    html += "<pre><code>\(escape(codeBuf))</code></pre>\n"
                    codeBuf = ""
                    inCode = false
                } else {
                    closeLists()
                    inCode = true
                }
                i += 1
                continue
            }
            if inCode {
                if !codeBuf.isEmpty { codeBuf += "\n" }
                codeBuf += raw
                i += 1
                continue
            }

            if line.isEmpty {
                closeLists()
                i += 1
                continue
            }

            if let heading = heading(line) {
                closeLists()
                html += heading
                i += 1
                continue
            }

            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                if inOl { html += "</ol>\n"; inOl = false }
                if !inUl { html += "<ul>\n"; inUl = true }
                html += "<li>\(inline(String(line.dropFirst(2))))</li>\n"
                i += 1
                continue
            }

            if let olMatch = line.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                if inUl { html += "</ul>\n"; inUl = false }
                if !inOl { html += "<ol>\n"; inOl = true }
                html += "<li>\(inline(String(line[olMatch.upperBound...])))</li>\n"
                i += 1
                continue
            }

            closeLists()
            html += "<p>\(inline(line))</p>\n"
            i += 1
        }
        closeLists()
        if inCode {
            html += "<pre><code>\(escape(codeBuf))</code></pre>\n"
        }
        return html
    }

    private static func heading(_ line: String) -> String? {
        for level in (1...6).reversed() {
            let prefix = String(repeating: "#", count: level) + " "
            if line.hasPrefix(prefix) {
                let body = inline(String(line.dropFirst(prefix.count)))
                return "<h\(level)>\(body)</h\(level)>\n"
            }
        }
        return nil
    }

    private static func inline(_ text: String) -> String {
        var s = escape(text)
        s = replace(s, pattern: #"\*\*(.+?)\*\*"#, template: "<strong>$1</strong>")
        s = replace(s, pattern: #"\*(.+?)\*"#, template: "<em>$1</em>")
        s = replace(s, pattern: #"`([^`]+)`"#, template: "<code>$1</code>")
        s = replace(s, pattern: #"\[([^\]]+)\]\(([^)]+)\)"#, template: #"<a href="$2">$1</a>"#)
        return s
    }

    private static func replace(_ s: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        let range = NSRange(s.startIndex..., in: s)
        return regex.stringByReplacingMatches(in: s, range: range, withTemplate: template)
    }

    static func escape(_ s: String) -> String {
        s
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Minimal template engine: `{{ key }}`, `{% for x in items %}...{% endfor %}`.
enum TemplateEngine {
    static func render(_ source: String, ctx: [String: Value]) throws -> String {
        var out = ""
        var i = source.startIndex

        while i < source.endIndex {
            if source[i...].hasPrefix("{{") {
                guard let end = source.range(of: "}}", range: i..<source.endIndex) else {
                    throw NativeError.message("Unclosed {{ in template.")
                }
                let key = source[source.index(i, offsetBy: 2)..<end.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                out += Markdown.escape(stringify(lookup(key, in: ctx)))
                i = end.upperBound
                continue
            }
            if source[i...].hasPrefix("{%"),
               let end = source.range(of: "%}", range: i..<source.endIndex) {
                let tag = source[source.index(i, offsetBy: 2)..<end.lowerBound]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if tag.hasPrefix("for ") {
                    let bodyStart = end.upperBound
                    guard let endFor = source.range(of: "{% endfor %}", range: bodyStart..<source.endIndex)
                            ?? source.range(of: "{%endfor%}", range: bodyStart..<source.endIndex) else {
                        throw NativeError.message("Unclosed for loop in template.")
                    }
                    let body = String(source[bodyStart..<endFor.lowerBound])
                    let parts = tag.split(separator: " ")
                    // for x in items
                    guard parts.count >= 4, parts[0] == "for", parts[2] == "in" else {
                        throw NativeError.message("Bad for tag: \(tag)")
                    }
                    let varName = String(parts[1])
                    let listName = String(parts[3])
                    guard case .array(let arr) = lookup(listName, in: ctx) else {
                        throw NativeError.message("Template for: '\(listName)' is not an array.")
                    }
                    for item in arr.elements {
                        var loopCtx = ctx
                        loopCtx[varName] = item
                        out += try render(body, ctx: loopCtx)
                    }
                    i = endFor.upperBound
                    continue
                }
                if tag.hasPrefix("include ") {
                    let path = tag
                        .dropFirst("include ".count)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    let url = try SandboxFS.resolve(path)
                    let included = try String(contentsOf: url, encoding: .utf8)
                    out += try render(included, ctx: ctx)
                    i = end.upperBound
                    continue
                }
                if tag.hasPrefix("include_md ") {
                    let path = tag
                        .dropFirst("include_md ".count)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    let url = try SandboxFS.resolve(path)
                    let md = try String(contentsOf: url, encoding: .utf8)
                    out += Markdown.toHTML(md)
                    i = end.upperBound
                    continue
                }
                // Unknown tag — skip
                i = end.upperBound
                continue
            }
            out.append(source[i])
            i = source.index(after: i)
        }
        return out
    }

    private static func lookup(_ key: String, in ctx: [String: Value]) -> Value {
        if let v = ctx[key] { return v }
        // support this.x style via instance fields if present under "this"
        if key.contains("."), case .instance(let inst) = ctx["this"] {
            let field = String(key.split(separator: ".").last!)
            return inst.fields[field] ?? .nil
        }
        return .nil
    }

    private static func stringify(_ value: Value) -> String {
        value.description
    }

    static func context(from value: Value) -> [String: Value] {
        switch value {
        case .dict(let d): return d
        case .instance(let i): return i.fields
        default: return [:]
        }
    }
}
