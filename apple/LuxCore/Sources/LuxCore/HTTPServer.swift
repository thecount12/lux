import Foundation
import Darwin

/// Lightweight static-file HTTP server for LuxIDE / LuxCore.
/// Dedicated accept thread + BSD sockets (reliable localhost preview).
public enum LuxHTTPServer {
    private final class State: @unchecked Sendable {
        var serverFD: Int32 = -1
        var root: URL = SandboxFS.documentsURL
        var thread: Thread?
        var running = false
        let lock = NSLock()
    }

    private static let state = State()

    public static var isRunning: Bool {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.running && state.serverFD >= 0
    }

    public static func start(port: UInt16, root: URL) throws {
        stop()

        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw NativeError.message("httpServe: could not create socket (\(errnoMessage())).")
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
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindRC != 0 {
            let err = errnoMessage()
            close(fd)
            throw NativeError.message("httpServe: could not bind port \(port) (\(err)). Try another port (e.g. 8765).")
        }

        if listen(fd, 32) != 0 {
            let err = errnoMessage()
            close(fd)
            throw NativeError.message("httpServe: listen failed (\(err)).")
        }

        state.lock.lock()
        state.serverFD = fd
        state.root = root
        state.running = true
        state.lock.unlock()

        let thread = Thread {
            Self.acceptLoop()
        }
        thread.name = "lux.httpServe"
        thread.qualityOfService = .userInitiated
        state.lock.lock()
        state.thread = thread
        state.lock.unlock()
        thread.start()

        // Tiny pause so the thread is parked in accept before we return.
        Thread.sleep(forTimeInterval: 0.02)
    }

    public static func stop() {
        state.lock.lock()
        state.running = false
        let fd = state.serverFD
        state.serverFD = -1
        state.lock.unlock()
        if fd >= 0 {
            // Wake accept()
            Darwin.shutdown(fd, SHUT_RDWR)
            close(fd)
        }
        state.lock.lock()
        state.thread = nil
        state.lock.unlock()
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
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    accept(serverFD, sockPtr, &len)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            // Handle on a detached queue so accept stays snappy.
            DispatchQueue.global(qos: .userInitiated).async {
                Self.handle(clientFD: client)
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
        let method = parts.isEmpty ? "GET" : String(parts[0])
        var path = parts.count > 1 ? String(parts[1]) : "/"
        if let q = path.firstIndex(of: "?") {
            path = String(path[..<q])
        }
        path = path.removingPercentEncoding ?? path
        if path.isEmpty { path = "/" }

        let response: Data
        if method == "GET" || method == "HEAD" {
            response = fileResponse(path: path, includeBody: method == "GET")
        } else {
            response = httpResponse(status: 405, contentType: "text/plain", body: "Method Not Allowed\n")
        }
        writeAll(clientFD, response)
    }

    private static func writeAll(_ fd: Int32, _ data: Data) {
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

    private static func fileResponse(path: String, includeBody: Bool) -> Data {
        state.lock.lock()
        let root = state.root
        state.lock.unlock()

        var relative = path
        if relative.hasPrefix("/") { relative.removeFirst() }
        if relative.isEmpty || relative.hasSuffix("/") {
            relative += "index.html"
        }

        let url = root.appendingPathComponent(relative).standardizedFileURL
        let rootPath = root.path
        guard url.path == rootPath || url.path.hasPrefix(rootPath + "/") else {
            return httpResponse(status: 403, contentType: "text/plain", body: "Forbidden\n")
        }

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            let index = url.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: index.path) {
                return serveFile(index, includeBody: includeBody)
            }
            return directoryListing(url, requestPath: path)
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            return httpResponse(status: 404, contentType: "text/plain", body: "Not Found\n")
        }
        return serveFile(url, includeBody: includeBody)
    }

    private static func serveFile(_ url: URL, includeBody: Bool) -> Data {
        guard let body = try? Data(contentsOf: url) else {
            return httpResponse(status: 500, contentType: "text/plain", body: "Read error\n")
        }
        return httpResponse(
            status: 200,
            contentType: mimeType(for: url.pathExtension),
            bodyData: includeBody ? body : Data(),
            contentLength: body.count
        )
    }

    private static func directoryListing(_ url: URL, requestPath: String) -> Data {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.sorted() ?? []
        var html = "<!doctype html><title>Index of \(requestPath)</title><h1>Index of \(requestPath)</h1><ul>"
        for name in names {
            let href = (requestPath.hasSuffix("/") ? requestPath : requestPath + "/") + name
            html += "<li><a href=\"\(href)\">\(name)</a></li>"
        }
        html += "</ul>"
        return httpResponse(status: 200, contentType: "text/html; charset=utf-8", body: html)
    }

    private static func httpResponse(status: Int, contentType: String, body: String) -> Data {
        let data = Data(body.utf8)
        return httpResponse(status: status, contentType: contentType, bodyData: data, contentLength: data.count)
    }

    private static func httpResponse(
        status: Int,
        contentType: String,
        bodyData: Data,
        contentLength: Int
    ) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        default: reason = "Error"
        }
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(contentLength)\r\n"
        header += "Connection: close\r\n"
        header += "Server: lux-apple/1.0\r\n\r\n"
        var out = Data(header.utf8)
        out.append(bodyData)
        return out
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "js": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "txt", "lux", "md": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private static func errnoMessage() -> String {
        String(cString: strerror(errno))
    }
}
