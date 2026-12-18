import CryptoKit
import Darwin
import Foundation

/// Built-in native function (C `NativeFn` counterpart).
public final class LuxNative: @unchecked Sendable {
    public let name: String
    public let arity: Int? // nil = variadic / checked inside
    public let body: ([Value]) throws -> Value

    public init(name: String, arity: Int? = nil, body: @escaping ([Value]) throws -> Value) {
        self.name = name
        self.arity = arity
        self.body = body
    }
}

extension LuxNative: CustomStringConvertible {
    public var description: String { "<native \(name)>" }
}

enum NativeError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self {
        case .message(let m): return m
        }
    }
}

/// Project-rooted path helpers for file natives.
/// Default root is the app Documents folder; macOS IDE can point this at a
/// posix lux checkout so the same `.lux` files run in both worlds.
/// Root is thread-local so parallel tests don't clobber each other.
public enum SandboxFS {
    private static let rootKey = "lux.SandboxFS.root"

    public static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Active project / sandbox root (Documents unless overridden on this thread).
    public static var rootURL: URL {
        get {
            if let path = Thread.current.threadDictionary[rootKey] as? String {
                return URL(fileURLWithPath: path).standardizedFileURL
            }
            return documentsURL.standardizedFileURL
        }
        set {
            Thread.current.threadDictionary[rootKey] = newValue.standardizedFileURL.path
        }
    }

    public static func resetToDocuments() {
        Thread.current.threadDictionary.removeObject(forKey: rootKey)
    }

    /// Canonical POSIX path (`realpath`), so `/var` and `/private/var` match.
    public static func canonicalPath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { ptr in
            guard let ptr else { return normalizePrivateVar(url.standardizedFileURL.path) }
            var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
            if realpath(ptr, &resolved) != nil {
                return normalizePrivateVar(String(cString: resolved))
            }
            return normalizePrivateVar(url.standardizedFileURL.path)
        }
    }

    private static func normalizePrivateVar(_ path: String) -> String {
        if path == "/private/var" { return "/var" }
        if path.hasPrefix("/private/var/") {
            return String(path.dropFirst("/private".count))
        }
        if path == "/private/tmp" { return "/tmp" }
        if path.hasPrefix("/private/tmp/") {
            return String(path.dropFirst("/private".count))
        }
        return path
    }

    /// Relative path of `url` under `root`. Uses `realpath` so iPad Documents
    /// listings keep the leading `D` (`Split.lux`, not `ocuments/Split.lux`).
    public static func relativePath(of url: URL, under root: URL) -> String? {
        let rootPath = canonicalPath(root)
        let filePath = canonicalPath(url)
        if filePath == rootPath { return "" }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return nil }
        let rel = String(filePath.dropFirst(prefix.count))
        return rel.isEmpty ? nil : rel
    }

    /// Resolve a relative path under the project root. Rejects `..` escapes.
    public static func resolve(_ relative: String) throws -> URL {
        let root = rootURL
        // Absolute paths are allowed only when they still stay under root.
        let url: URL
        if relative.hasPrefix("/") {
            url = URL(fileURLWithPath: relative).standardizedFileURL
        } else {
            url = root.appendingPathComponent(relative).standardizedFileURL
        }
        let rootPath = root.path
        let targetPath = url.path
        guard targetPath == rootPath || targetPath.hasPrefix(rootPath + "/") else {
            throw NativeError.message("Path escapes project sandbox.")
        }
        return url
    }
}

enum NativeBootstrap {
    static func install(into globals: inout [String: Value]) {
        for native in allNatives {
            globals[native.name] = .native(native)
        }
        ServerBootstrap.install(into: &globals)
        FileBootstrap.install(into: &globals)
    }

    static var allNatives: [LuxNative] {
        [
            LuxNative(name: "clock", arity: 0) { _ in
                .number(ProcessInfo.processInfo.systemUptime)
            },
            LuxNative(name: "epoch", arity: 0) { _ in
                .number(Date().timeIntervalSince1970)
            },
            LuxNative(name: "args", arity: 0) { _ in
                guard let vm = NativeHost.current else {
                    return .array(LuxArray())
                }
                return .array(LuxArray(vm.scriptArgs.map { Value.string($0) }))
            },
            LuxNative(name: "getenv", arity: 1) { args in
                guard case .string(let name) = args[0] else { return .nil }
                guard let value = getenv(name) else { return .nil }
                return .string(String(cString: value))
            },
            LuxNative(name: "typeof", arity: 1) { args in
                .string(typeName(args[0]))
            },
            LuxNative(name: "help", arity: nil) { args in
                guard let vm = NativeHost.current else {
                    throw NativeError.message("help() requires an active VM.")
                }
                if args.count > 1 {
                    vm.emit("Usage: help() or help(name)\n")
                    return .nil
                }
                if args.count == 1 {
                    guard case .string(let name) = args[0] else {
                        vm.emit("help(name) expects a string name.\n")
                        return .nil
                    }
                    LuxHelp.render(name: name, globals: vm.allGlobals, print: vm.emit)
                } else {
                    LuxHelp.render(name: nil, globals: vm.allGlobals, print: vm.emit)
                }
                return .nil
            },
            LuxNative(name: "sleep", arity: 1) { args in
                guard case .number(let seconds) = args[0] else { return .nil }
                var s = seconds
                if s < 0 { s = 0 }
                if s > 86400 { s = 86400 }
                Thread.sleep(forTimeInterval: s)
                return .nil
            },
            LuxNative(name: "floor", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.floor(value))
            },
            LuxNative(name: "abs", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.fabs(value))
            },
            LuxNative(name: "ceil", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.ceil(value))
            },
            LuxNative(name: "sqrt", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.sqrt(value))
            },
            LuxNative(name: "log", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.log(value))
            },
            LuxNative(name: "sin", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.sin(value))
            },
            LuxNative(name: "cos", arity: 1) { args in
                guard case .number(let value) = args[0] else { return .nil }
                return .number(Darwin.cos(value))
            },
            LuxNative(name: "pow", arity: 2) { args in
                guard case .number(let base) = args[0],
                      case .number(let exp) = args[1] else { return .nil }
                return .number(Darwin.pow(base, exp))
            },
            LuxNative(name: "len", arity: 1) { args in
                switch args[0] {
                case .string(let s):
                    return .number(Double(s.count))
                case .array(let a):
                    return .number(Double(a.elements.count))
                default:
                    throw NativeError.message("len() expects a string or array.")
                }
            },
            LuxNative(name: "arrayIndexOf", arity: 2) { args in
                guard case .array(let array) = args[0] else { return .nil }
                let needle = args[1]
                for i in 0..<array.elements.count where array.elements[i] == needle {
                    return .number(Double(i))
                }
                return .number(-1)
            },
            LuxNative(name: "arrayContains", arity: 2) { args in
                guard case .array(let array) = args[0] else { return .nil }
                let needle = args[1]
                return .bool(array.elements.contains(needle))
            },
            LuxNative(name: "arraySort", arity: 1) { args in
                guard case .array(let array) = args[0] else { return .nil }
                if array.elements.count < 2 { return args[0] }
                for i in 0..<(array.elements.count - 1) {
                    for j in 0..<(array.elements.count - 1 - i) {
                        guard let cmp = compareValuesForSort(array.elements[j], array.elements[j + 1]) else {
                            return .nil
                        }
                        if cmp > 0 {
                            array.elements.swapAt(j, j + 1)
                        }
                    }
                }
                return args[0]
            },
            LuxNative(name: "arrayBinarySearch", arity: 2) { args in
                guard case .array(let array) = args[0] else { return .nil }
                let needle = args[1]
                var left = 0
                var right = array.elements.count - 1
                while left <= right {
                    let mid = left + (right - left) / 2
                    guard let cmp = compareValuesForSort(array.elements[mid], needle) else {
                        return .number(-1)
                    }
                    if cmp == 0 { return .number(Double(mid)) }
                    if cmp < 0 {
                        left = mid + 1
                    } else {
                        right = mid - 1
                    }
                }
                return .number(-1)
            },
            // String helpers — Character indices, matching Apple len() / str[i].
            LuxNative(name: "strFind", arity: nil) { args in
                try stringFind(args)
            },
            LuxNative(name: "strStartsWithAt", arity: 3) { args in
                try stringStartsWithAt(args)
            },
            LuxNative(name: "strSlice", arity: 3) { args in
                try stringSlice(args)
            },
            LuxNative(name: "strTrim", arity: 1) { args in
                try stringTrim(args)
            },
            LuxNative(name: "strSplit", arity: 2) { args in
                try stringSplit(args)
            },
            LuxNative(name: "urlDecode", arity: 1) { args in
                guard case .string(let text) = args[0] else { return .nil }
                return .string(urlDecodeString(text))
            },
            LuxNative(name: "parseForm", arity: 1) { args in
                guard case .string(let body) = args[0] else { return .nil }
                return parseFormBody(body)
            },
            LuxNative(name: "getField", arity: 2) { args in
                guard case .string(let name) = args[1] else { return .nil }
                switch args[0] {
                case .instance(let inst):
                    return inst.fields[name] ?? .nil
                case .dict(let dict):
                    return dict[name] ?? .nil
                default:
                    return .nil
                }
            },
            LuxNative(name: "parseCSV", arity: nil) { args in
                guard !args.isEmpty, args.count <= 2, case .string(let text) = args[0] else {
                    return .nil
                }
                var sep: Character = ","
                if args.count == 2, case .nil = args[1] {
                    // default comma
                } else if args.count == 2 {
                    guard case .string(let s) = args[1], let first = s.first else { return .nil }
                    sep = first
                }
                return parseCSVText(text, sep: sep)
            },
            LuxNative(name: "readFile", arity: 1) { args in
                guard case .string(let path) = args[0] else {
                    throw NativeError.message("readFile() expects a string path.")
                }
                let url = try SandboxFS.resolve(path)
                guard let data = try? Data(contentsOf: url),
                      let text = String(data: data, encoding: .utf8) else {
                    throw NativeError.message("Could not read file '\(path)'.")
                }
                return .string(text)
            },
            LuxNative(name: "writeFile", arity: 2) { args in
                guard case .string(let path) = args[0],
                      case .string(let content) = args[1] else {
                    throw NativeError.message("writeFile(path, content) expects strings.")
                }
                let url = try SandboxFS.resolve(path)
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                do {
                    try content.write(to: url, atomically: true, encoding: .utf8)
                } catch {
                    throw NativeError.message("Could not write file '\(path)'.")
                }
                return .bool(true)
            },
            LuxNative(name: "appendFile", arity: 2) { args in
                guard case .string(let path) = args[0],
                      case .string(let content) = args[1] else {
                    throw NativeError.message("appendFile(path, content) expects strings.")
                }
                let url = try SandboxFS.resolve(path)
                let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                do {
                    try (existing + content).write(to: url, atomically: true, encoding: .utf8)
                } catch {
                    throw NativeError.message("Could not append file '\(path)'.")
                }
                return .bool(true)
            },
            LuxNative(name: "deleteFile", arity: 1) { args in
                guard case .string(let path) = args[0] else {
                    throw NativeError.message("deleteFile() expects a string path.")
                }
                let url = try SandboxFS.resolve(path)
                try? FileManager.default.removeItem(at: url)
                return .bool(true)
            },
            LuxNative(name: "fileExists", arity: 1) { args in
                guard case .string(let path) = args[0] else {
                    throw NativeError.message("fileExists() expects a string path.")
                }
                let url = try SandboxFS.resolve(path)
                return .bool(FileManager.default.fileExists(atPath: url.path))
            },
            LuxNative(name: "createDir", arity: 1) { args in
                guard case .string(let path) = args[0] else { return .bool(false) }
                let url: URL
                do {
                    url = try SandboxFS.resolve(path)
                } catch {
                    return .bool(false)
                }
                do {
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                    return .bool(true)
                } catch {
                    return .bool(false)
                }
            },
            LuxNative(name: "listDir", arity: nil) { args in
                let dir: URL
                if args.isEmpty {
                    dir = SandboxFS.rootURL
                } else if case .string(let path) = args[0] {
                    dir = try SandboxFS.resolve(path)
                } else {
                    throw NativeError.message("listDir([path]) expects an optional string.")
                }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                return .array(LuxArray(names.sorted().map { Value.string($0) }))
            },
            LuxNative(name: "assert", arity: nil) { args in
                guard !args.isEmpty else {
                    throw NativeError.message("assert(condition, [message])")
                }
                if !args[0].isTruthy {
                    let msg: String
                    if args.count >= 2, case .string(let m) = args[1] {
                        msg = m
                    } else {
                        msg = "Assertion failed."
                    }
                    throw NativeError.message(msg)
                }
                return .nil
            },
            // Background static-file HTTP server rooted at the project folder.
            LuxNative(name: "httpServe", arity: nil) { args in
                guard !args.isEmpty, case .number(let portNum) = args[0] else {
                    throw NativeError.message("httpServe(port, [subdir])")
                }
                let port = UInt16(clamping: Int(portNum))
                var root = SandboxFS.rootURL
                var label = root.path
                if args.count >= 2, case .string(let sub) = args[1] {
                    root = try SandboxFS.resolve(sub)
                    label = sub
                }
                try LuxHTTPServer.start(port: port, root: root)
                if let vm = NativeHost.current {
                    vm.emit("HTTP server listening on http://127.0.0.1:\(port)/\n")
                    vm.emit("  serving: \(label)\n")
                    vm.emit("  open that URL in Safari (same device / simulator)\n")
                    vm.emit("  server keeps running after this script ends\n")
                    vm.emit("  stop with: httpStop();\n")
                }
                return .bool(true)
            },
            LuxNative(name: "httpStop", arity: 0) { _ in
                LuxHTTPServer.stop()
                LuxRoutedServer.stop()
                if let vm = NativeHost.current {
                    vm.emit("HTTP server stopped.\n")
                }
                return .bool(true)
            },
            LuxNative(name: "parseJSON", arity: 1) { args in
                guard case .string(let text) = args[0],
                      let data = text.data(using: .utf8) else {
                    return .nil
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                    return .nil
                }
                return JSONBridge.fromJSON(obj)
            },
            LuxNative(name: "toJSON", arity: 1) { args in
                let obj = try JSONBridge.toJSON(args[0])
                let data = try JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed])
                guard let text = String(data: data, encoding: .utf8) else {
                    throw NativeError.message("toJSON() failed to encode.")
                }
                return .string(text)
            },
            LuxNative(name: "httpGet", arity: 1) { args in
                guard case .string(let urlString) = args[0] else {
                    throw NativeError.message("httpGet() expects a URL string.")
                }
                return try HTTPBridge.request(method: "GET", urlString: urlString, body: nil, headers: nil)
            },
            LuxNative(name: "httpPost", arity: 2) { args in
                guard case .string(let urlString) = args[0],
                      case .string(let body) = args[1] else {
                    throw NativeError.message("httpPost(url, body) expects strings.")
                }
                return try HTTPBridge.request(method: "POST", urlString: urlString, body: body, headers: nil)
            },
            LuxNative(name: "httpPut", arity: 2) { args in
                guard case .string(let urlString) = args[0],
                      case .string(let body) = args[1] else {
                    return .nil
                }
                return try HTTPBridge.request(method: "PUT", urlString: urlString, body: body, headers: nil)
            },
            // httpRequest(method, url, [body], [headersDict])
            LuxNative(name: "httpRequest", arity: nil) { args in
                guard args.count >= 2,
                      case .string(let method) = args[0],
                      case .string(let urlString) = args[1] else {
                    throw NativeError.message("httpRequest(method, url, [body], [headers])")
                }
                var body: String?
                if args.count >= 3 {
                    switch args[2] {
                    case .nil: body = nil
                    case .string(let s): body = s
                    default:
                        throw NativeError.message("httpRequest body must be a string or nil.")
                    }
                }
                var headers: [String: String]?
                if args.count >= 4 {
                    headers = HTTPBridge.headerMap(args[3])
                }
                return try HTTPBridge.request(
                    method: method,
                    urlString: urlString,
                    body: body,
                    headers: headers
                )
            },
            // httpStat(method, url, [body], [headers]) -> HttpStat instance
            LuxNative(name: "httpStat", arity: nil) { args in
                guard args.count >= 2, args.count <= 4,
                      case .string(let method) = args[0],
                      case .string(let urlString) = args[1] else {
                    return HTTPBridge.makeHttpStat(status: 0, ms: 0, bytes: 0, error: "arity", reused: false)
                }
                var body: String?
                if args.count >= 3, case .nil = args[2] {
                    body = nil
                } else if args.count >= 3 {
                    guard case .string(let s) = args[2] else {
                        return HTTPBridge.makeHttpStat(status: 0, ms: 0, bytes: 0, error: "bad body", reused: false)
                    }
                    body = s
                }
                var headers: [String: String]?
                if args.count >= 4, case .nil = args[3] {
                    headers = nil
                } else if args.count >= 4 {
                    guard let map = HTTPBridge.headerMap(args[3]) else {
                        return HTTPBridge.makeHttpStat(status: 0, ms: 0, bytes: 0, error: "bad headers", reused: false)
                    }
                    headers = map
                }
                return HTTPBridge.stat(method: method, urlString: urlString, body: body, headers: headers)
            },
            // httpStream(method, url, body, headers, onLine) -> true or nil
            LuxNative(name: "httpStream", arity: nil) { args in
                guard args.count == 5,
                      case .string(let method) = args[0],
                      case .string(let urlString) = args[1] else {
                    return .nil
                }
                let onLine = args[4]
                switch onLine {
                case .closure, .function, .native, .boundMethod:
                    break
                default:
                    return .nil
                }
                var body: String?
                switch args[2] {
                case .nil: body = nil
                case .string(let s): body = s
                default: return .nil
                }
                var headers: [String: String]?
                switch args[3] {
                case .nil: headers = nil
                default:
                    guard let map = HTTPBridge.headerMap(args[3]) else { return .nil }
                    headers = map
                }
                guard let vm = NativeHost.current else { return .nil }
                return HTTPBridge.stream(
                    method: method,
                    urlString: urlString,
                    body: body,
                    headers: headers,
                    onLine: onLine,
                    vm: vm
                )
            },
            LuxNative(name: "sha256", arity: 1) { args in
                guard case .string(let text) = args[0],
                      let data = text.data(using: .utf8) else {
                    throw NativeError.message("sha256() expects a string.")
                }
                let digest = SHA256.hash(data: data)
                return .string(digest.map { String(format: "%02x", $0) }.joined())
            },
            LuxNative(name: "hmacSha256", arity: 2) { args in
                guard case .string(let key) = args[0],
                      case .string(let text) = args[1],
                      let keyData = key.data(using: .utf8),
                      let msg = text.data(using: .utf8) else {
                    throw NativeError.message("hmacSha256(key, text) expects strings.")
                }
                let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: keyData))
                return .string(mac.map { String(format: "%02x", $0) }.joined())
            },
            LuxNative(name: "markdownToHtml", arity: 1) { args in
                guard case .string(let md) = args[0] else {
                    throw NativeError.message("markdownToHtml() expects a string.")
                }
                return .string(Markdown.toHTML(md))
            },
            LuxNative(name: "renderMarkdown", arity: 1) { args in
                guard case .string(let path) = args[0] else {
                    throw NativeError.message("renderMarkdown(path) expects a string path.")
                }
                let url = try SandboxFS.resolve(path)
                let md = try String(contentsOf: url, encoding: .utf8)
                return .string(Markdown.toHTML(md))
            },
            LuxNative(name: "renderTemplate", arity: 2) { args in
                guard case .string(let path) = args[0] else {
                    throw NativeError.message("renderTemplate(path, ctx) expects a path string.")
                }
                let url = try SandboxFS.resolve(path)
                let tpl = try String(contentsOf: url, encoding: .utf8)
                let ctx = TemplateEngine.context(from: args[1])
                return .string(try TemplateEngine.render(tpl, ctx: ctx))
            },
            LuxNative(name: "parseXml", arity: 2) { args in
                guard case .string(let xml) = args[0],
                      case .string(let tag) = args[1] else {
                    throw NativeError.message("parseXml(xmlString, tagName) expects strings.")
                }
                return .array(try XmlExtract.parse(xml, tagName: tag))
            },
            LuxNative(name: "formatLux", arity: 1) { args in
                guard case .string(let source) = args[0] else {
                    throw NativeError.message("formatLux() expects a string.")
                }
                return .string(LuxFormatter.format(source))
            },
            // dbConnect("sqlite", "relative/path.sqlite") -> numeric handle
            LuxNative(name: "dbConnect", arity: 2) { args in
                guard case .string(let driver) = args[0],
                      case .string(let path) = args[1] else {
                    throw NativeError.message("dbConnect(driver, path) expects strings.")
                }
                guard driver == "sqlite" else {
                    throw NativeError.message("dbConnect: only 'sqlite' is supported on Apple.")
                }
                let id = try SQLiteBridge.connect(path: path)
                return .number(Double(id))
            },
            LuxNative(name: "dbQuery", arity: 2) { args in
                guard case .number(let handle) = args[0],
                      case .string(let sql) = args[1] else {
                    throw NativeError.message("dbQuery(conn, sql) expects a handle and SQL string.")
                }
                return .array(try SQLiteBridge.query(handle: Int(handle), sql: sql))
            },
            LuxNative(name: "dbClose", arity: 1) { args in
                guard case .number(let handle) = args[0] else {
                    throw NativeError.message("dbClose(conn) expects a connection handle.")
                }
                return .bool(SQLiteBridge.close(handle: Int(handle)))
            },
        ]
    }

    private static func typeName(_ value: Value) -> String {
        switch value {
        case .nil: return "nil"
        case .bool: return "bool"
        case .number: return "number"
        case .string: return "string"
        case .array: return "array"
        case .dict: return "dict"
        case .function, .closure, .native, .boundMethod: return "function"
        case .class: return "class"
        case .instance: return "instance"
        }
    }

    // MARK: - String natives (posix strFind / strSplit / …)

    private static func stringFind(_ args: [Value]) throws -> Value {
        guard args.count >= 2, args.count <= 3,
              case .string(let hay) = args[0],
              case .string(let needle) = args[1] else {
            return .nil
        }
        var start = 0
        if args.count == 3 {
            guard case .number(let n) = args[2] else { return .nil }
            start = Int(n)
        }
        if start < 0 { start = 0 }
        let chars = Array(hay)
        if start > chars.count { return .number(-1) }
        if needle.isEmpty { return .number(Double(start)) }
        let nchars = Array(needle)
        if nchars.count > chars.count - start { return .number(-1) }
        let last = chars.count - nchars.count
        if start > last { return .number(-1) }
        for i in start...last {
            if chars[i..<(i + nchars.count)].elementsEqual(nchars) {
                return .number(Double(i))
            }
        }
        return .number(-1)
    }

    private static func stringStartsWithAt(_ args: [Value]) throws -> Value {
        guard case .string(let text) = args[0],
              case .string(let pattern) = args[1],
              case .number(let n) = args[2] else {
            return .nil
        }
        let chars = Array(text)
        let pchars = Array(pattern)
        let index = Int(n)
        if index < 0 || index > chars.count { return .bool(false) }
        if pchars.isEmpty { return .bool(true) }
        if index + pchars.count > chars.count { return .bool(false) }
        return .bool(chars[index..<(index + pchars.count)].elementsEqual(pchars))
    }

    private static func stringSlice(_ args: [Value]) throws -> Value {
        guard case .string(let text) = args[0],
              case .number(let a) = args[1],
              case .number(let b) = args[2] else {
            return .nil
        }
        let chars = Array(text)
        var start = Int(a)
        var end = Int(b)
        if start < 0 { start = 0 }
        if end < 0 { end = 0 }
        if start > chars.count { start = chars.count }
        if end > chars.count { end = chars.count }
        if end < start { end = start }
        return .string(String(chars[start..<end]))
    }

    private static func stringTrim(_ args: [Value]) throws -> Value {
        guard case .string(let text) = args[0] else { return .nil }
        let ws: Set<Character> = [" ", "\t", "\n", "\r"]
        var chars = Array(text)
        while let first = chars.first, ws.contains(first) { chars.removeFirst() }
        while let last = chars.last, ws.contains(last) { chars.removeLast() }
        return .string(String(chars))
    }

    private static func stringSplit(_ args: [Value]) throws -> Value {
        guard case .string(let text) = args[0],
              case .string(let sep) = args[1] else {
            return .nil
        }
        let chars = Array(text)
        if sep.isEmpty {
            return .array(LuxArray(chars.map { .string(String($0)) }))
        }
        let schars = Array(sep)
        var parts: [Value] = []
        var tokenStart = 0
        var i = 0
        while i <= chars.count - schars.count {
            if chars[i..<(i + schars.count)].elementsEqual(schars) {
                parts.append(.string(String(chars[tokenStart..<i])))
                i += schars.count
                tokenStart = i
            } else {
                i += 1
            }
        }
        parts.append(.string(String(chars[tokenStart..<chars.count])))
        return .array(LuxArray(parts))
    }

    // MARK: - Form / CSV (posix urlDecode / parseForm / parseCSV)

    private static func hexNibble(_ c: UInt8) -> Int? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return Int(c - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return Int(c - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return Int(c - UInt8(ascii: "A") + 10)
        default:
            return nil
        }
    }

    private static func urlDecodeBytes(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            if c == UInt8(ascii: "+") {
                out.append(UInt8(ascii: " "))
                i += 1
            } else if c == UInt8(ascii: "%"), i + 2 < bytes.count,
                      let hi = hexNibble(bytes[i + 1]),
                      let lo = hexNibble(bytes[i + 2]) {
                out.append(UInt8((hi << 4) | lo))
                i += 3
            } else {
                out.append(c)
                i += 1
            }
        }
        return out
    }

    private static func urlDecodeString(_ text: String) -> String {
        String(decoding: urlDecodeBytes(Array(text.utf8)), as: UTF8.self)
    }

    private static func parseFormBody(_ body: String) -> Value {
        let inst = LuxInstance(klass: JSONBridge.objectClass)
        let bytes = Array(body.utf8)
        var i = 0
        while i < bytes.count {
            let start = i
            while i < bytes.count, bytes[i] != UInt8(ascii: "&") { i += 1 }
            let partEnd = i
            if i < bytes.count, bytes[i] == UInt8(ascii: "&") { i += 1 }
            if partEnd == start { continue }

            var eq = start
            while eq < partEnd, bytes[eq] != UInt8(ascii: "=") { eq += 1 }
            let keyBytes = Array(bytes[start..<eq])
            var valBytes: [UInt8] = []
            if eq < partEnd {
                valBytes = Array(bytes[(eq + 1)..<partEnd])
            }
            let key = String(decoding: urlDecodeBytes(keyBytes), as: UTF8.self)
            let value = String(decoding: urlDecodeBytes(valBytes), as: UTF8.self)
            if !key.isEmpty {
                inst.fields[key] = .string(value)
            }
        }
        return .instance(inst)
    }

    private static func isAsciiWhitespace(_ c: Character) -> Bool {
        c == " " || c == "\t" || c == "\n" || c == "\r"
    }

    private static func csvTrim(_ field: String) -> String {
        let chars = Array(field)
        var start = 0
        var end = chars.count
        while start < end, isAsciiWhitespace(chars[start]) { start += 1 }
        while end > start, isAsciiWhitespace(chars[end - 1]) { end -= 1 }
        return String(chars[start..<end])
    }

    private static func parseCSVText(_ text: String, sep: Character) -> Value {
        let chars = Array(text)
        var rows: [Value] = []
        var row: [Value] = []
        var field = ""
        var inQuotes = false
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\r" {
                i += 1
                continue
            }
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 2
                        continue
                    }
                    inQuotes = false
                    i += 1
                    continue
                }
                field.append(ch)
                i += 1
                continue
            }
            if ch == "\"" {
                inQuotes = true
                i += 1
                continue
            }
            if ch == sep {
                row.append(.string(csvTrim(field)))
                field = ""
                i += 1
                continue
            }
            if ch == "\n" {
                row.append(.string(csvTrim(field)))
                field = ""
                rows.append(.array(LuxArray(row)))
                row = []
                i += 1
                continue
            }
            field.append(ch)
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(.string(csvTrim(field)))
            rows.append(.array(LuxArray(row)))
        }
        return .array(LuxArray(rows))
    }

    private static func compareValuesForSort(_ a: Value, _ b: Value) -> Int? {
        if case .number(let da) = a, case .number(let db) = b {
            if da < db { return -1 }
            if da > db { return 1 }
            return 0
        }
        if case .string(let sa) = a, case .string(let sb) = b {
            if sa < sb { return -1 }
            if sa > sb { return 1 }
            return 0
        }
        return nil
    }
}

enum JSONBridge {
    /// Shared class for `parseJSON` objects (posix names these `Object`).
    static let objectClass = LuxClass(name: "Object")

    static func fromJSON(_ any: Any) -> Value {
        switch any {
        case let n as NSNumber:
            // Distinguish booleans boxed as NSNumber.
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .bool(n.boolValue)
            }
            return .number(n.doubleValue)
        case let s as String:
            return .string(s)
        case let arr as [Any]:
            return .array(LuxArray(arr.map(fromJSON)))
        case let dict as [String: Any]:
            let inst = LuxInstance(klass: objectClass)
            for (key, value) in dict {
                inst.fields[key] = fromJSON(value)
            }
            return .instance(inst)
        case is NSNull:
            return .nil
        default:
            return .nil
        }
    }

    static func toJSON(_ value: Value) throws -> Any {
        switch value {
        case .nil:
            return NSNull()
        case .bool(let b):
            return b
        case .number(let n):
            return n
        case .string(let s):
            return s
        case .array(let a):
            return try a.elements.map { try toJSON($0) }
        case .dict(let d):
            return try d.mapValues { try toJSON($0) }
        case .instance(let inst):
            return try inst.fields.mapValues { try toJSON($0) }
        default:
            throw NativeError.message("toJSON() cannot serialize this value.")
        }
    }
}

enum HTTPBridge {
    static let httpStatClass = LuxClass(name: "HttpStat")

    static func headerMap(_ value: Value) -> [String: String]? {
        switch value {
        case .nil:
            return nil
        case .dict(let d):
            var out: [String: String] = [:]
            for (k, v) in d {
                out[k] = v.description
            }
            return out
        case .instance(let inst):
            var out: [String: String] = [:]
            for (k, v) in inst.fields {
                out[k] = v.description
            }
            return out
        default:
            return nil
        }
    }

    static func makeHttpStat(
        status: Int,
        ms: Double,
        bytes: Double,
        error: String?,
        reused: Bool
    ) -> Value {
        let inst = LuxInstance(klass: httpStatClass)
        inst.fields["status"] = .number(Double(status))
        inst.fields["ms"] = .number(ms)
        inst.fields["bytes"] = .number(bytes)
        inst.fields["error"] = error.map { Value.string($0) } ?? .nil
        inst.fields["reused"] = .bool(reused)
        return .instance(inst)
    }

    private static func buildRequest(
        method: String,
        url: URL,
        body: String?,
        headers: [String: String]?,
        timeout: TimeInterval
    ) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("lux/apple", forHTTPHeaderField: "User-Agent")
        if let body {
            req.httpBody = body.data(using: .utf8)
            if headers?["Content-Type"] == nil && headers?["content-type"] == nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        if let headers {
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
        }
        return req
    }

    private static func perform(_ req: URLRequest) -> (Data?, URLResponse?, Error?) {
        final class Box: @unchecked Sendable {
            var data: Data?
            var response: URLResponse?
            var error: Error?
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, response, error in
            box.data = data
            box.response = response
            box.error = error
            sem.signal()
        }.resume()
        sem.wait()
        return (box.data, box.response, box.error)
    }

    static func request(
        method: String,
        urlString: String,
        body: String?,
        headers: [String: String]?
    ) throws -> Value {
        guard let url = URL(string: urlString) else {
            return .nil
        }
        let req = buildRequest(method: method, url: url, body: body, headers: headers, timeout: 30)
        let (data, _, error) = perform(req)
        if error != nil { return .nil }
        guard let data, let text = String(data: data, encoding: .utf8) else {
            return .nil
        }
        return .string(text)
    }

    /// Discards body contents after counting bytes (posix httpStat).
    static func stat(
        method: String,
        urlString: String,
        body: String?,
        headers: [String: String]?
    ) -> Value {
        guard let url = URL(string: urlString) else {
            return makeHttpStat(status: 0, ms: 0, bytes: 0, error: "bad url", reused: false)
        }
        let req = buildRequest(method: method, url: url, body: body, headers: headers, timeout: 30)
        let start = Date()
        let (data, response, error) = perform(req)
        let ms = Date().timeIntervalSince(start) * 1000.0
        let bytes = Double(data?.count ?? 0)
        if let error {
            return makeHttpStat(status: 0, ms: ms, bytes: bytes, error: error.localizedDescription, reused: false)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
            ?? (url.isFileURL && data != nil ? 200 : 0)
        // URLSession does not expose CURL-style connection reuse; always false on Apple.
        return makeHttpStat(status: status, ms: ms, bytes: bytes, error: nil, reused: false)
    }

    /// Fetch body, then call `onLine(line)` for each non-empty line (NDJSON / SSE).
    static func stream(
        method: String,
        urlString: String,
        body: String?,
        headers: [String: String]?,
        onLine: Value,
        vm: VM
    ) -> Value {
        guard let url = URL(string: urlString) else { return .nil }
        let req = buildRequest(method: method, url: url, body: body, headers: headers, timeout: 600)
        let (data, _, error) = perform(req)
        if error != nil { return .nil }
        guard let data else { return .nil }
        let text = String(decoding: data, as: UTF8.self)

        var lineStart = text.startIndex
        var i = text.startIndex
        var aborted = false
        var failed = false

        func emit(_ raw: Substring) {
            guard !aborted, !failed else { return }
            var line = String(raw)
            while line.hasSuffix("\r") { line.removeLast() }
            if line.isEmpty { return }
            let (ir, ret) = vm.callFunctionValue(onLine, arguments: [.string(line)])
            if case .runtimeError = ir {
                failed = true
                aborted = true
                return
            }
            if case .bool(false) = ret {
                aborted = true
            }
        }

        while i < text.endIndex {
            if text[i] == "\n" {
                emit(text[lineStart..<i])
                i = text.index(after: i)
                lineStart = i
                if aborted { break }
                continue
            }
            i = text.index(after: i)
        }
        if !aborted, lineStart < text.endIndex {
            emit(text[lineStart..<text.endIndex])
        }
        if failed { return .nil }
        return .bool(true)
    }
}
