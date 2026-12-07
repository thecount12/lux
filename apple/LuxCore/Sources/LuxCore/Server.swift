import Foundation
import Darwin

/// Install posix-style `Server` / `Res` classes into VM globals.
enum ServerBootstrap {
    private final class Store: @unchecked Sendable {
        let resClass = LuxClass(name: "Res")
        let serverClass = LuxClass(name: "Server")
        var installed = false
    }

    private static let store = Store()

    static var resClass: LuxClass { store.resClass }
    static var serverClass: LuxClass { store.serverClass }

    static func install(into globals: inout [String: Value]) {
        if !store.installed {
            store.resClass.methods["status"] = .native(LuxNative(name: "status", arity: 2, body: resStatus))
            store.resClass.methods["send"] = .native(LuxNative(name: "send", arity: 2, body: resSend))
            store.resClass.methods["html"] = .native(LuxNative(name: "html", arity: 2, body: resHtml))
            store.resClass.methods["json"] = .native(LuxNative(name: "json", arity: 2, body: resJson))
            store.resClass.methods["header"] = .native(LuxNative(name: "header", arity: 3, body: resHeader))

            store.serverClass.methods["init"] = .native(LuxNative(name: "init", arity: 2, body: serverInit))
            store.serverClass.methods["get"] = .native(LuxNative(name: "get", arity: nil, body: serverGet))
            store.serverClass.methods["post"] = .native(LuxNative(name: "post", arity: nil, body: serverPost))
            store.serverClass.methods["getHost"] = .native(LuxNative(name: "getHost", arity: nil, body: serverGetHost))
            store.serverClass.methods["postHost"] = .native(LuxNative(name: "postHost", arity: nil, body: serverPostHost))
            store.serverClass.methods["static"] = .native(LuxNative(name: "static", arity: 2, body: serverStatic))
            store.serverClass.methods["vhost"] = .native(LuxNative(name: "vhost", arity: 3, body: serverVhost))
            store.serverClass.methods["use"] = .native(LuxNative(name: "use", arity: 2, body: serverUse))
            store.serverClass.methods["start"] = .native(LuxNative(name: "start", arity: 1, body: serverStart))
            store.serverClass.methods["stop"] = .native(LuxNative(name: "stop", arity: 1, body: serverStop))
            store.serverClass.methods["handle"] = .native(LuxNative(name: "handle", arity: nil, body: serverHandle))
            // no-op workers() — Apple cannot fork; samples that call it still chain
            store.serverClass.methods["workers"] = .native(LuxNative(name: "workers", arity: 2) { args in
                args[0]
            })
            store.installed = true
        }
        globals["Server"] = .class(store.serverClass)
        globals["Res"] = .class(store.resClass)
    }

    // MARK: - Res

    private static func resStatus(args: [Value]) throws -> Value {
        guard args.count >= 2, case .instance(let res) = args[0], case .number(let code) = args[1] else {
            return .nil
        }
        res.fields["_statusCode"] = .number(code)
        return args[0]
    }

    private static func resSend(args: [Value]) throws -> Value {
        try resEmit(args: args, contentType: "text/plain", body: stringify(args.count > 1 ? args[1] : .nil))
    }

    private static func resHtml(args: [Value]) throws -> Value {
        try resEmit(args: args, contentType: "text/html; charset=utf-8", body: stringify(args.count > 1 ? args[1] : .nil))
    }

    private static func resJson(args: [Value]) throws -> Value {
        guard args.count >= 2, case .instance = args[0] else { return .nil }
        // Reuse toJSON native path for consistent encoding.
        let encoded: String
        do {
            let obj = try JSONBridge.toJSON(args[1])
            if JSONSerialization.isValidJSONObject(obj) {
                let data = try JSONSerialization.data(withJSONObject: obj, options: [])
                encoded = String(data: data, encoding: .utf8) ?? "null"
            } else {
                let data = try JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed])
                encoded = String(data: data, encoding: .utf8) ?? "null"
            }
        } catch {
            throw NativeError.message("res.json: value is not JSON-serializable.")
        }
        return try resEmit(args: args, contentType: "application/json", body: encoded)
    }

    private static func resHeader(args: [Value]) throws -> Value {
        guard args.count >= 3, case .instance(let res) = args[0] else { return .nil }
        let name = stringify(args[1])
        let value = stringify(args[2])
        if name.lowercased() == "content-type" {
            res.fields["_contentType"] = .string(value)
            return args[0]
        }
        let prev: String
        if case .string(let s) = res.fields["_extraHeaders"] {
            prev = s
        } else {
            prev = ""
        }
        res.fields["_extraHeaders"] = .string(prev + "\(name): \(value)\r\n")
        return args[0]
    }

    @discardableResult
    private static func resEmit(args: [Value], contentType: String, body: String) throws -> Value {
        guard case .instance(let res) = args[0] else { return .nil }
        var status = 200
        if case .number(let n) = res.fields["_statusCode"] {
            status = Int(n)
        }
        res.fields["_statusCode"] = .number(Double(status))
        res.fields["_contentType"] = .string(contentType)
        res.fields["_body"] = .string(body)
        res.fields["_headerSent"] = .number(1)

        if case .number(let fdNum) = res.fields["_fd"] {
            let fd = Int32(fdNum)
            if fd >= 0 {
                var extra = ""
                if case .string(let h) = res.fields["_extraHeaders"] { extra = h }
                let data = httpResponseData(
                    status: status,
                    contentType: contentType,
                    extraHeaders: extra,
                    body: Data(body.utf8)
                )
                writeAll(fd, data)
            }
        }
        return .nil
    }

    private static func stringify(_ value: Value) -> String {
        value.description
    }

    // MARK: - Server methods

    private static func serverInit(args: [Value]) throws -> Value {
        // args: [instance, port] after native-method insert, or [instance, port] from init invoke
        guard args.count >= 2, case .instance(let server) = args[0], case .number(let port) = args[1] else {
            return .nil
        }
        server.fields["port"] = .number(port)
        server.fields["_routes"] = .array(LuxArray())
        server.fields["_middleware"] = .array(LuxArray())
        server.fields["_vhosts"] = .array(LuxArray())
        return args[0]
    }

    private static func serverGet(args: [Value]) throws -> Value {
        try addRoute(args: args, method: "GET", host: nil)
    }

    private static func serverPost(args: [Value]) throws -> Value {
        try addRoute(args: args, method: "POST", host: nil)
    }

    private static func serverGetHost(args: [Value]) throws -> Value {
        guard args.count >= 4, case .string(let host) = args[1] else {
            throw NativeError.message("Server.getHost(host, path, handler) expects a host string.")
        }
        // Rewrite to [server, path, handler] + host
        var rewritten = [args[0], args[2]]
        if args.count > 3 { rewritten.append(args[3]) }
        return try addRoute(args: rewritten, method: "GET", host: host)
    }

    private static func serverPostHost(args: [Value]) throws -> Value {
        guard args.count >= 4, case .string(let host) = args[1] else {
            throw NativeError.message("Server.postHost(host, path, handler) expects a host string.")
        }
        var rewritten = [args[0], args[2]]
        if args.count > 3 { rewritten.append(args[3]) }
        return try addRoute(args: rewritten, method: "POST", host: host)
    }

    private static func addRoute(args: [Value], method: String, host: String?) throws -> Value {
        guard args.count >= 3,
              case .instance(let server) = args[0],
              case .string(let path) = args[1] else {
            return .nil
        }
        let handler = args[2]
        switch handler {
        case .closure, .function, .native, .boundMethod:
            break
        default:
            throw NativeError.message("Server.\(method.lowercased())(path, handler) expects a function.")
        }
        let entry = LuxInstance(klass: LuxClass(name: "Route"))
        entry.fields["method"] = .string(method)
        entry.fields["path"] = .string(path)
        entry.fields["handler"] = handler
        if let host {
            entry.fields["host"] = .string(host.lowercased())
        }
        guard case .array(let routes) = server.fields["_routes"] else {
            let arr = LuxArray([.instance(entry)])
            server.fields["_routes"] = .array(arr)
            return .nil
        }
        routes.elements.append(.instance(entry))
        return .nil
    }

    private static func serverStatic(args: [Value]) throws -> Value {
        guard args.count >= 2, case .instance(let server) = args[0], case .string(let dir) = args[1] else {
            return .nil
        }
        server.fields["_static_dir"] = .string(dir)
        return .nil
    }

    /// server.vhost(host, root) — per-Host static document root.
    private static func serverVhost(args: [Value]) throws -> Value {
        guard args.count >= 3,
              case .instance(let server) = args[0],
              case .string(let host) = args[1],
              case .string(let root) = args[2] else {
            return .nil
        }
        let entry = LuxInstance(klass: LuxClass(name: "VHost"))
        entry.fields["host"] = .string(host.lowercased())
        entry.fields["root"] = .string(root)
        if case .array(let arr) = server.fields["_vhosts"] {
            arr.elements.append(.instance(entry))
        } else {
            server.fields["_vhosts"] = .array(LuxArray([.instance(entry)]))
        }
        return args[0]
    }

    /// server.use(middleware) — middleware is `fun(req, res, next)`.
    private static func serverUse(args: [Value]) throws -> Value {
        guard args.count >= 2, case .instance(let server) = args[0] else { return .nil }
        let mw = args[1]
        switch mw {
        case .closure, .function, .boundMethod:
            break
        default:
            throw NativeError.message("server.use(middleware) expects a function.")
        }
        if case .array(let arr) = server.fields["_middleware"] {
            arr.elements.append(mw)
        } else {
            server.fields["_middleware"] = .array(LuxArray([mw]))
        }
        return .nil
    }

    private static func serverStart(args: [Value]) throws -> Value {
        guard case .instance(let server) = args[0] else { return .bool(false) }
        guard case .number(let portNum) = server.fields["port"] else { return .bool(false) }
        guard let vm = NativeHost.current else {
            throw NativeError.message("Server.start() requires an active VM.")
        }
        let port = UInt16(clamping: Int(portNum))
        try LuxRoutedServer.start(port: port, server: server, vm: vm)
        vm.emit("Server listening on http://127.0.0.1:\(port)/\n")
        vm.emit("  routes + static; keeps running after this script ends\n")
        vm.emit("  stop with: server.stop();  or  httpStop();\n")
        return .bool(true)
    }

    private static func serverStop(args: [Value]) throws -> Value {
        LuxRoutedServer.stop()
        if let vm = NativeHost.current {
            vm.emit("Server stopped.\n")
        }
        return .bool(true)
    }

    /// server.handle(method, path, [body], [host], [authorization]) — in-process dispatch.
    private static func serverHandle(args: [Value]) throws -> Value {
        guard args.count >= 3,
              case .instance(let server) = args[0],
              case .string(let method) = args[1],
              case .string(let path) = args[2] else {
            return .nil
        }
        let body: String
        if args.count >= 4, case .string(let b) = args[3] {
            body = b
        } else {
            body = ""
        }
        let host: String
        if args.count >= 5, case .string(let h) = args[4] {
            host = stripHostPort(h)
        } else {
            host = ""
        }
        let authorization: String
        if args.count >= 6, case .string(let a) = args[5] {
            authorization = a
        } else {
            authorization = ""
        }
        guard let vm = NativeHost.current else {
            throw NativeError.message("Server.handle() requires an active VM.")
        }
        let res = LuxInstance(klass: resClass)
        res.fields["_statusCode"] = .number(200)
        res.fields["_body"] = .string("")
        res.fields["_contentType"] = .string("text/plain")
        LuxRoutedServer.dispatch(
            server: server,
            vm: vm,
            method: method.uppercased(),
            path: stripQuery(path),
            body: body,
            host: host,
            authorization: authorization,
            res: res
        )
        let out = LuxInstance(klass: LuxClass(name: "HandleResult"))
        out.fields["statusCode"] = res.fields["_statusCode"] ?? .number(200)
        out.fields["body"] = res.fields["_body"] ?? .string("")
        out.fields["contentType"] = res.fields["_contentType"] ?? .string("text/plain")
        return .instance(out)
    }
}

// MARK: - Routed TCP server

public enum LuxRoutedServer {
    private final class State: @unchecked Sendable {
        var serverFD: Int32 = -1
        var running = false
        var thread: Thread?
        var server: LuxInstance?
        /// Strong — must outlive the IDE's local `VM` after Run returns.
        var vm: VM?
        /// Captured at start() — accept threads don't inherit SandboxFS thread-local root.
        var projectRoot: URL = SandboxFS.documentsURL
        let lock = NSLock()
    }

    private static let state = State()

    public static var isRunning: Bool {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.running
    }

    static func start(port: UInt16, server: LuxInstance, vm: VM) throws {
        stop()
        LuxHTTPServer.stop()

        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw NativeError.message("Server.start: socket failed (\(errnoMessage())).")
        }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout.size(ofValue: reuse)))

        var addr = sockaddr_in()
        memset(&addr, 0, MemoryLayout<sockaddr_in>.size)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port.bigEndian)
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindRC = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindRC != 0 {
            let err = errnoMessage()
            close(fd)
            throw NativeError.message("Server.start: bind \(port) failed (\(err)).")
        }
        if listen(fd, 32) != 0 {
            let err = errnoMessage()
            close(fd)
            throw NativeError.message("Server.start: listen failed (\(err)).")
        }

        state.lock.lock()
        state.serverFD = fd
        state.server = server
        state.vm = vm
        state.projectRoot = SandboxFS.rootURL
        state.running = true
        state.lock.unlock()

        let thread = Thread { acceptLoop() }
        thread.name = "lux.Server"
        thread.qualityOfService = .userInitiated
        state.lock.lock()
        state.thread = thread
        state.lock.unlock()
        thread.start()
        Thread.sleep(forTimeInterval: 0.02)
    }

    static func stop() {
        state.lock.lock()
        state.running = false
        let fd = state.serverFD
        state.serverFD = -1
        state.server = nil
        state.vm = nil
        state.lock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private static func acceptLoop() {
        while true {
            state.lock.lock()
            let running = state.running
            let serverFD = state.serverFD
            state.lock.unlock()
            if !running || serverFD < 0 { break }

            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &clientAddr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(serverFD, $0, &len)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global(qos: .userInitiated).async {
                handle(clientFD: client)
            }
        }
    }

    private static func handle(clientFD: Int32) {
        defer {
            Darwin.shutdown(clientFD, SHUT_RDWR)
            close(clientFD)
        }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let n = read(clientFD, &buffer, buffer.count)
        guard n > 0 else { return }
        let request = String(bytes: buffer[0..<n], encoding: .utf8) ?? ""

        let firstLine = request.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first ?? Substring()
        let parts = firstLine.split(separator: " ")
        let method = parts.isEmpty ? "GET" : String(parts[0]).uppercased()
        var path = parts.count > 1 ? String(parts[1]) : "/"
        path = stripQuery(path.removingPercentEncoding ?? path)
        if path.isEmpty { path = "/" }

        let body: String
        if let range = request.range(of: "\r\n\r\n") {
            body = String(request[range.upperBound...])
        } else if let range = request.range(of: "\n\n") {
            body = String(request[range.upperBound...])
        } else {
            body = ""
        }

        let host = stripHostPort(httpHeader(request, name: "Host") ?? "")
        let authorization = httpHeader(request, name: "Authorization") ?? ""

        state.lock.lock()
        let server = state.server
        let vm = state.vm
        state.lock.unlock()
        guard let server, let vm else { return }

        let res = LuxInstance(klass: ServerBootstrap.resClass)
        res.fields["_fd"] = .number(Double(clientFD))
        res.fields["_statusCode"] = .number(200)
        res.fields["_body"] = .string("")
        res.fields["_contentType"] = .string("text/plain")

        dispatch(
            server: server,
            vm: vm,
            method: method,
            path: path,
            body: body,
            host: host,
            authorization: authorization,
            res: res
        )

        // If handler never called send/json, emit a default from buffered fields.
        if res.fields["_headerSent"] == nil {
            var status = 200
            if case .number(let n) = res.fields["_statusCode"] { status = Int(n) }
            let contentType: String
            if case .string(let t) = res.fields["_contentType"] { contentType = t } else { contentType = "text/plain" }
            let bodyStr: String
            if case .string(let b) = res.fields["_body"] { bodyStr = b } else { bodyStr = "" }
            var extra = ""
            if case .string(let h) = res.fields["_extraHeaders"] { extra = h }
            writeAll(clientFD, httpResponseData(
                status: status,
                contentType: contentType,
                extraHeaders: extra,
                body: Data(bodyStr.utf8)
            ))
        }
    }

    static func dispatch(
        server: LuxInstance,
        vm: VM,
        method: String,
        path: String,
        body: String,
        host: String = "",
        authorization: String = "",
        res: LuxInstance
    ) {
        let hostKey = host.lowercased()

        // GET static before routes: vhost root if Host matches, else global static (posix order).
        if method == "GET" {
            let staticDir = vhostRoot(server: server, host: hostKey) ?? {
                if case .string(let dir) = server.fields["_static_dir"] { return dir }
                return nil
            }()
            if let dir = staticDir, serveStatic(dir: dir, path: path, res: res) {
                return
            }
        }

        if let handler = findHandler(server: server, method: method, path: path, host: hostKey) {
            let req = LuxInstance(klass: LuxClass(name: "Req"))
            req.fields["method"] = .string(method)
            req.fields["path"] = .string(path)
            req.fields["body"] = .string(body)
            req.fields["host"] = .string(hostKey)
            req.fields["authorization"] = .string(authorization)

            let middlewares: [Value]
            if case .array(let arr) = server.fields["_middleware"] {
                middlewares = arr.elements
            } else {
                middlewares = []
            }

            let result: InterpretResult
            if middlewares.isEmpty {
                result = vm.callFunction(handler, arguments: [.instance(req), .instance(res)])
            } else {
                result = MiddlewareChain.run(
                    vm: vm,
                    middlewares: middlewares,
                    handler: handler,
                    req: .instance(req),
                    res: .instance(res)
                )
            }

            if case .runtimeError(let msg) = result {
                vm.emit("Server handler error: \(msg)\n")
                if res.fields["_headerSent"] == nil {
                    res.fields["_statusCode"] = .number(500)
                    res.fields["_body"] = .string("{\"error\":\"handler failed\"}")
                    res.fields["_contentType"] = .string("application/json")
                }
            }
            return
        }

        res.fields["_statusCode"] = .number(404)
        res.fields["_contentType"] = .string("application/json")
        res.fields["_body"] = .string("{\"error\":\"Not Found\"}")
        if case .number(let fdNum) = res.fields["_fd"], Int32(fdNum) >= 0 {
            writeAll(Int32(fdNum), httpResponseData(
                status: 404,
                contentType: "application/json",
                extraHeaders: "",
                body: Data("{\"error\":\"Not Found\"}".utf8)
            ))
            res.fields["_headerSent"] = .number(1)
        }
    }

    /// Prefer host-scoped routes when Host is set; otherwise match global routes (no host field).
    private static func findHandler(server: LuxInstance, method: String, path: String, host: String) -> Value? {
        guard case .array(let routes) = server.fields["_routes"] else { return nil }
        var global: Value?
        for element in routes.elements {
            guard case .instance(let entry) = element else { continue }
            guard case .string(let m) = entry.fields["method"], m == method else { continue }
            guard case .string(let p) = entry.fields["path"], p == path else { continue }
            if case .string(let routeHost) = entry.fields["host"] {
                if !host.isEmpty, routeHost == host {
                    return entry.fields["handler"]
                }
                continue
            }
            if global == nil {
                global = entry.fields["handler"]
            }
        }
        return global
    }

    private static func vhostRoot(server: LuxInstance, host: String) -> String? {
        guard !host.isEmpty, case .array(let arr) = server.fields["_vhosts"] else { return nil }
        for element in arr.elements {
            guard case .instance(let entry) = element else { continue }
            guard case .string(let h) = entry.fields["host"], h == host else { continue }
            if case .string(let root) = entry.fields["root"] { return root }
        }
        return nil
    }

    private static func serveStatic(dir: String, path: String, res: LuxInstance) -> Bool {
        var relative = path
        if relative.hasPrefix("/") { relative.removeFirst() }
        if relative.isEmpty || relative.hasSuffix("/") { relative += "index.html" }
        state.lock.lock()
        let root = state.projectRoot
        state.lock.unlock()
        let url = root
            .appendingPathComponent(dir)
            .appendingPathComponent(relative)
            .standardizedFileURL
        let rootPath = root.path
        guard url.path == rootPath || url.path.hasPrefix(rootPath + "/") else {
            return false
        }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            // binary: still serve via Data
            guard let data = try? Data(contentsOf: url) else { return false }
            let type = mimeType(URL(fileURLWithPath: relative).pathExtension)
            res.fields["_statusCode"] = .number(200)
            res.fields["_contentType"] = .string(type)
            res.fields["_body"] = .string("") // binary via direct write
            if case .number(let fdNum) = res.fields["_fd"], Int32(fdNum) >= 0 {
                writeAll(Int32(fdNum), httpResponseData(
                    status: 200,
                    contentType: type,
                    extraHeaders: "",
                    body: data
                ))
                res.fields["_headerSent"] = .number(1)
            }
            return true
        }
        let type = mimeType(URL(fileURLWithPath: relative).pathExtension)
        res.fields["_statusCode"] = .number(200)
        res.fields["_contentType"] = .string(type)
        res.fields["_body"] = .string(text)
        if case .number(let fdNum) = res.fields["_fd"], Int32(fdNum) >= 0 {
            writeAll(Int32(fdNum), httpResponseData(
                status: 200,
                contentType: type,
                extraHeaders: "",
                body: Data(text.utf8)
            ))
            res.fields["_headerSent"] = .number(1)
        }
        return true
    }
}

// MARK: - Middleware chain (posix server.use / next())

/// Runs `fun(req, res, next)` middleware then the route handler.
enum MiddlewareChain {
    private final class State: @unchecked Sendable {
        var middlewares: [Value] = []
        var index = 0
        var handler: Value = .nil
        var req: Value = .nil
        var res: Value = .nil
        weak var vm: VM?
    }

    private static let key = "lux.MiddlewareChain.state"

    private static var state: State? {
        get { Thread.current.threadDictionary[key] as? State }
        set {
            if let newValue {
                Thread.current.threadDictionary[key] = newValue
            } else {
                Thread.current.threadDictionary.removeObject(forKey: key)
            }
        }
    }

    private static let nextNative = LuxNative(name: "next", arity: 0) { _ in
        try advance()
        return .nil
    }

    static func run(
        vm: VM,
        middlewares: [Value],
        handler: Value,
        req: Value,
        res: Value
    ) -> InterpretResult {
        let st = State()
        st.middlewares = middlewares
        st.index = 0
        st.handler = handler
        st.req = req
        st.res = res
        st.vm = vm
        state = st
        defer { state = nil }

        guard let first = middlewares.first else {
            return vm.callFunction(handler, arguments: [req, res])
        }
        return vm.callFunction(first, arguments: [req, res, .native(nextNative)])
    }

    private static func advance() throws {
        guard let st = state, let vm = st.vm else {
            throw NativeError.message("next() called outside middleware.")
        }
        st.index += 1
        if st.index < st.middlewares.count {
            let mw = st.middlewares[st.index]
            let result = vm.callFunction(mw, arguments: [st.req, st.res, .native(nextNative)])
            if case .runtimeError(let msg) = result {
                throw NativeError.message(msg)
            }
        } else {
            let result = vm.callFunction(st.handler, arguments: [st.req, st.res])
            if case .runtimeError(let msg) = result {
                throw NativeError.message(msg)
            }
        }
    }
}

// MARK: - Shared HTTP helpers

private func stripQuery(_ path: String) -> String {
    if let q = path.firstIndex(of: "?") {
        return String(path[..<q])
    }
    return path
}

private func stripHostPort(_ host: String) -> String {
    let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if trimmed.hasPrefix("["), let end = trimmed.firstIndex(of: "]") {
        return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
    }
    if let colon = trimmed.firstIndex(of: ":"), !trimmed.contains("]") {
        return String(trimmed[..<colon])
    }
    return trimmed
}

private func httpHeader(_ request: String, name: String) -> String? {
    let target = name.lowercased() + ":"
    for rawLine in request.split(whereSeparator: { $0 == "\r" || $0 == "\n" }) {
        let line = String(rawLine)
        guard line.lowercased().hasPrefix(target) else { continue }
        let value = line.dropFirst(target.count).trimmingCharacters(in: .whitespaces)
        return String(value)
    }
    return nil
}

private func httpResponseData(status: Int, contentType: String, extraHeaders: String, body: Data) -> Data {
    let reason: String
    switch status {
    case 200: reason = "OK"
    case 201: reason = "Created"
    case 400: reason = "Bad Request"
    case 404: reason = "Not Found"
    case 500: reason = "Internal Server Error"
    default: reason = "OK"
    }
    var header = "HTTP/1.1 \(status) \(reason)\r\n"
    header += "Content-Type: \(contentType)\r\n"
    header += "Content-Length: \(body.count)\r\n"
    header += "Connection: close\r\n"
    header += "Server: lux-apple/1.0\r\n"
    header += extraHeaders
    header += "\r\n"
    var out = Data(header.utf8)
    out.append(body)
    return out
}

private func writeAll(_ fd: Int32, _ data: Data) {
    data.withUnsafeBytes { raw in
        guard var ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
        var left = data.count
        while left > 0 {
            let sent = write(fd, ptr, left)
            if sent < 0 {
                if errno == EINTR { continue }
                return
            }
            if sent == 0 { return }
            left -= sent
            ptr = ptr.advanced(by: sent)
        }
    }
}

private func mimeType(_ ext: String) -> String {
    switch ext.lowercased() {
    case "html", "htm": return "text/html; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "js": return "application/javascript; charset=utf-8"
    case "json": return "application/json; charset=utf-8"
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "svg": return "image/svg+xml"
    case "txt", "lux", "md": return "text/plain; charset=utf-8"
    default: return "application/octet-stream"
    }
}

private func errnoMessage() -> String {
    String(cString: strerror(errno))
}
