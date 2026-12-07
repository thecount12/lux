import Foundation

/// Lightweight tag extractor matching posix `parseXml(xml, tagName)`.
enum XmlExtract {
    static func parse(_ xml: String, tagName: String) throws -> LuxArray {
        guard !tagName.isEmpty else {
            throw NativeError.message("parseXml() tagName cannot be empty.")
        }
        let openTag = "<\(tagName)>"
        let closeTag = "</\(tagName)>"
        var result: [Value] = []
        var search = xml[...]

        while true {
            guard let openRange = search.range(of: openTag) else { break }
            let afterOpen = search[openRange.upperBound...]
            guard let closeRange = afterOpen.range(of: closeTag) else { break }
            let content = String(afterOpen[..<closeRange.lowerBound])
            result.append(.string(content))
            search = afterOpen[closeRange.upperBound...]
        }

        return LuxArray(result)
    }
}
