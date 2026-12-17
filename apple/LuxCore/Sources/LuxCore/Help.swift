import Foundation

/// Documentation catalog for Apple LuxCore natives (posix `help()` subset).
enum LuxHelp {
    struct Doc {
        let name: String
        let signature: String
        let description: String
        let category: String
    }

    static let docs: [Doc] = [
        Doc(name: "help", signature: "help() or help(name)", description: "List available callables or show details for one name.", category: "Core"),
        Doc(name: "clock", signature: "clock()", description: "Return process uptime in seconds.", category: "Core"),
        Doc(name: "epoch", signature: "epoch()", description: "Return Unix epoch time in seconds (UTC).", category: "Core"),
        Doc(name: "sleep", signature: "sleep(seconds)", description: "Sleep for the given number of seconds (fractional OK).", category: "Core"),
        Doc(name: "args", signature: "args()", description: "Return script arguments after the script path (empty in the IDE).", category: "Core"),
        Doc(name: "getenv", signature: "getenv(name)", description: "Return an environment variable, or nil if unset.", category: "Core"),
        Doc(name: "typeof", signature: "typeof(value)", description: "Return the runtime type name.", category: "Core"),
        Doc(name: "assert", signature: "assert(condition, [message])", description: "Abort with a runtime error if condition is falsey.", category: "Core"),
        Doc(name: "floor", signature: "floor(number)", description: "Largest integer less than or equal to number.", category: "Core"),
        Doc(name: "abs", signature: "abs(number)", description: "Absolute value of a number.", category: "Core"),
        Doc(name: "ceil", signature: "ceil(number)", description: "Smallest integer greater than or equal to number.", category: "Core"),
        Doc(name: "sqrt", signature: "sqrt(number)", description: "Square root of a number.", category: "Core"),
        Doc(name: "pow", signature: "pow(base, exp)", description: "base raised to exp.", category: "Core"),
        Doc(name: "log", signature: "log(number)", description: "Natural logarithm of a number.", category: "Core"),
        Doc(name: "sin", signature: "sin(number)", description: "Sine of a number (radians).", category: "Core"),
        Doc(name: "cos", signature: "cos(number)", description: "Cosine of a number (radians).", category: "Core"),
        Doc(name: "len", signature: "len(value)", description: "Return length for strings and arrays.", category: "String and Array"),
        Doc(name: "strFind", signature: "strFind(haystack, needle, [start])", description: "Index of needle or -1.", category: "String and Array"),
        Doc(name: "strStartsWithAt", signature: "strStartsWithAt(text, pattern, index)", description: "True if pattern starts at index.", category: "String and Array"),
        Doc(name: "strSlice", signature: "strSlice(text, start, end)", description: "Substring from start (inclusive) to end (exclusive).", category: "String and Array"),
        Doc(name: "strTrim", signature: "strTrim(text)", description: "Strip leading/trailing ASCII whitespace.", category: "String and Array"),
        Doc(name: "strSplit", signature: "strSplit(text, sep)", description: "Split on sep; empty sep → characters.", category: "String and Array"),
        Doc(name: "arrayIndexOf", signature: "arrayIndexOf(array, value)", description: "Index of value or -1.", category: "String and Array"),
        Doc(name: "arrayContains", signature: "arrayContains(array, value)", description: "True if array contains value.", category: "String and Array"),
        Doc(name: "arraySort", signature: "arraySort(array)", description: "Sort numbers or strings in place; mixed types return nil.", category: "String and Array"),
        Doc(name: "arrayBinarySearch", signature: "arrayBinarySearch(array, value)", description: "Binary search a sorted array; index or -1.", category: "String and Array"),
        Doc(name: "urlDecode", signature: "urlDecode(text)", description: "Decode application/x-www-form-urlencoded text: '+' to space, %HH to a byte.", category: "String and Array"),
        Doc(name: "parseForm", signature: "parseForm(body)", description: "Parse a form body into fields. Splits on '&' and '=', then urlDecode.", category: "String and Array"),
        Doc(name: "getField", signature: "getField(obj, name)", description: "Get an instance or dict field by string name, or nil.", category: "String and Array"),
        Doc(name: "parseCSV", signature: "parseCSV(text, [sep])", description: "Parse quoted CSV text into an array of row arrays.", category: "Data Formats"),
        Doc(name: "readFile", signature: "readFile(path)", description: "Read a file under the project root.", category: "File and Directory"),
        Doc(name: "File", signature: "File(path)", description: "Open a file for line-at-a-time reading. f.ok is false if open failed. f.readLine() returns the next line or nil at EOF. f.close() closes the handle.", category: "File and Directory"),
        Doc(name: "writeFile", signature: "writeFile(path, content)", description: "Write a file under the project root.", category: "File and Directory"),
        Doc(name: "appendFile", signature: "appendFile(path, content)", description: "Append to a file under the project root.", category: "File and Directory"),
        Doc(name: "deleteFile", signature: "deleteFile(path)", description: "Delete a file under the project root.", category: "File and Directory"),
        Doc(name: "fileExists", signature: "fileExists(path)", description: "Return whether a project-root path exists.", category: "File and Directory"),
        Doc(name: "createDir", signature: "createDir(path)", description: "Create a directory under the project root.", category: "File and Directory"),
        Doc(name: "listDir", signature: "listDir([path])", description: "List directory entries (default: project root).", category: "File and Directory"),
        Doc(name: "renderTemplate", signature: "renderTemplate(path, ctx)", description: "Render a .tpl file with {{ }} / {% for %}.", category: "File and Directory"),
        Doc(name: "markdownToHtml", signature: "markdownToHtml(md)", description: "Convert Markdown text to an HTML fragment.", category: "File and Directory"),
        Doc(name: "renderMarkdown", signature: "renderMarkdown(path)", description: "Read a Markdown file and convert it to HTML.", category: "File and Directory"),
        Doc(name: "formatLux", signature: "formatLux(source)", description: "Pretty-print Lux source (brace/semicolon aware).", category: "File and Directory"),
        Doc(name: "parseJSON", signature: "parseJSON(json)", description: "Parse JSON text. Objects become instances; arrays stay arrays. Failure returns nil.", category: "Data Formats"),
        Doc(name: "toJSON", signature: "toJSON(value)", description: "Serialize a Lux value to JSON text.", category: "Data Formats"),
        Doc(name: "parseXml", signature: "parseXml(xml, tagName)", description: "Extract all <tagName>…</tagName> bodies as an array.", category: "Data Formats"),
        Doc(name: "httpGet", signature: "httpGet(url)", description: "HTTP GET; returns response body string.", category: "HTTP"),
        Doc(name: "httpPost", signature: "httpPost(url, body)", description: "HTTP POST with a string body.", category: "HTTP"),
        Doc(name: "httpPut", signature: "httpPut(url, body)", description: "HTTP PUT with a string body.", category: "HTTP"),
        Doc(name: "httpRequest", signature: "httpRequest(method, url, [body], [headers])", description: "Generic HTTP request. headers may be a dict.", category: "HTTP"),
        Doc(name: "httpStat", signature: "httpStat(method, url, [body], [headers])", description: "HTTP request that discards the body; returns HttpStat with status/ms/bytes/error/reused.", category: "HTTP"),
        Doc(name: "httpStream", signature: "httpStream(method, url, body, headers, onLine)", description: "HTTP request that calls onLine(line) for each response line. Returns true or nil.", category: "HTTP"),
        Doc(name: "httpServe", signature: "httpServe(port, [subdir])", description: "Start a background static-file HTTP server from the project root.", category: "HTTP"),
        Doc(name: "httpStop", signature: "httpStop()", description: "Stop httpServe / Server listeners.", category: "HTTP"),
        Doc(name: "Server", signature: "Server(port)", description: "HTTP server with .get/.post/.getHost/.postHost/.use/.static/.vhost/.start/.handle/.stop. workers(n) is a no-op on Apple (no fork).", category: "HTTP"),
        Doc(name: "sha256", signature: "sha256(text)", description: "Compute SHA-256 hex digest.", category: "Crypto"),
        Doc(name: "hmacSha256", signature: "hmacSha256(key, text)", description: "Compute HMAC-SHA256 hex digest.", category: "Crypto"),
        Doc(name: "dbConnect", signature: "dbConnect(\"sqlite\", path)", description: "Open a SQLite DB under the project root; returns a handle.", category: "Database"),
        Doc(name: "dbQuery", signature: "dbQuery(conn, sql)", description: "Execute SQL; SELECT returns an array of row dicts.", category: "Database"),
        Doc(name: "dbClose", signature: "dbClose(conn)", description: "Close a SQLite connection handle.", category: "Database"),
    ]

    static func doc(named name: String) -> Doc? {
        docs.first { $0.name == name }
    }

    /// Render help for one name or the full catalog. Uses `print` callback.
    static func render(name: String?, globals: [String: Value], print: (String) -> Void) {
        if let name {
            renderOne(name: name, globals: globals, print: print)
        } else {
            renderAll(globals: globals, print: print)
        }
    }

    private static func renderAll(globals: [String: Value], print: (String) -> Void) {
        print("Available global callables (LuxCore / Apple):\n")
        print("  help()\n")
        print("  help(\"name\")\n\n")

        var byCategory: [String: [String]] = [:]
        for (key, value) in globals where isCallable(value) {
            let cat = doc(named: key)?.category ?? "User or Other"
            byCategory[cat, default: []].append(key)
        }
        for cat in byCategory.keys.sorted() {
            print("\(cat):\n")
            for name in byCategory[cat]!.sorted() {
                if let d = doc(named: name) {
                    print("  \(d.signature)\n")
                } else {
                    print("  \(name)\n")
                }
            }
            print("\n")
        }
        print("Note: posix-only APIs (Server routes, NineP, AWS, …) are not available here.\n")
    }

    private static func renderOne(name: String, globals: [String: Value], print: (String) -> Void) {
        if let value = globals[name] {
            print("\(name)\n")
            if let d = doc(named: name) {
                print("  \(d.signature)\n")
                print("  \(d.description)\n")
            }
            print("  Type: \(callableTypeName(value))\n")
            switch value {
            case .function(let fn):
                print("  Arity: \(fn.arity)\n")
            case .closure(let cl):
                print("  Arity: \(cl.function.arity)\n")
            case .native(let n):
                if let arity = n.arity {
                    print("  Arity: \(arity)\n")
                } else {
                    print("  Arity: variadic\n")
                }
            case .class(let klass):
                let methods = klass.methods.keys.sorted()
                if methods.isEmpty {
                    print("  Methods: (none)\n")
                } else {
                    print("  Methods:\n")
                    for m in methods.prefix(20) {
                        print("    \(m)\n")
                    }
                }
            default:
                break
            }
            return
        }

        print("No global named '\(name)'.\n")
        if name == "class" {
            print("'class' is a language keyword, not a global value.\n")
            print("Define a class first, then call help(\"ClassName\").\n")
            return
        }
        if name.first?.isUppercase == true {
            print("Tip: classes only appear in help() after they are defined or imported in the current run.\n")
        }

        // Suggest close matches from docs + globals
        let needle = name.lowercased()
        var suggestions: [String] = []
        for key in globals.keys.sorted() where isCallable(globals[key]!) {
            if key.lowercased().contains(needle) { suggestions.append(key) }
        }
        for d in docs where d.name.lowercased().contains(needle) {
            if !suggestions.contains(d.name) { suggestions.append(d.name) }
        }
        if !suggestions.isEmpty {
            print("Did you mean:\n")
            for s in suggestions.prefix(8) {
                print("  \(s)\n")
            }
        } else if name == "httpServer" {
            print("Did you mean:\n  httpServe\n  Server\n  httpStop\n")
        }
    }

    private static func isCallable(_ value: Value) -> Bool {
        switch value {
        case .native, .function, .closure, .class, .boundMethod: return true
        default: return false
        }
    }

    private static func callableTypeName(_ value: Value) -> String {
        switch value {
        case .native: return "native function"
        case .function: return "function"
        case .closure: return "closure"
        case .class: return "class"
        case .boundMethod: return "bound method"
        default: return "value"
        }
    }
}

/// Per-thread VM pointer so parallel tests / HTTP threads don't clobber each other.
enum NativeHost {
    private static let key = "lux.NativeHost.vm"

    static var current: VM? {
        get { Thread.current.threadDictionary[key] as? VM }
        set {
            if let newValue {
                Thread.current.threadDictionary[key] = newValue
            } else {
                Thread.current.threadDictionary.removeObject(forKey: key)
            }
        }
    }
}
