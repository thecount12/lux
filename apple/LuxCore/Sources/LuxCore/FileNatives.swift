import Foundation

/// Install posix-style `File` class: `File(path)`, `.ok`, `.readLine()`, `.close()`.
enum FileBootstrap {
    private static let chunkSize = 8192
    private static let lineMax = 32 * 1024 * 1024

    private final class Reader {
        var handle: FileHandle?
        var buffer = Data()
        var pos = 0
        var eof = false
        var bad = false
        var closed = false
    }

    private final class Store: @unchecked Sendable {
        let fileClass = LuxClass(name: "File")
        var installed = false
        var readers: [ObjectIdentifier: Reader] = [:]
        let lock = NSLock()
    }

    private static let store = Store()

    static func install(into globals: inout [String: Value]) {
        if !store.installed {
            store.fileClass.methods["init"] = .native(LuxNative(name: "init", arity: nil, body: fileInit))
            store.fileClass.methods["readLine"] = .native(LuxNative(name: "readLine", arity: 1, body: fileReadLine))
            store.fileClass.methods["close"] = .native(LuxNative(name: "close", arity: 1, body: fileClose))
            store.installed = true
        }
        globals["File"] = .class(store.fileClass)
    }

    private static func fileInit(args: [Value]) throws -> Value {
        guard let inst = args.first, case .instance(let instance) = inst else {
            return .nil
        }
        instance.fields["ok"] = .bool(false)
        dropReader(instance)

        guard args.count >= 2, case .string(let path) = args[1] else {
            return inst
        }

        let url: URL
        do {
            url = try SandboxFS.resolve(path)
        } catch {
            return inst
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return inst
        }

        let reader = Reader()
        reader.handle = handle
        putReader(instance, reader)
        instance.fields["ok"] = .bool(true)
        return inst
    }

    private static func fileReadLine(args: [Value]) throws -> Value {
        guard args.count == 1, case .instance(let instance) = args[0] else {
            return .nil
        }
        guard let reader = getReader(instance), !reader.closed, !reader.bad else {
            return .nil
        }

        while true {
            if let nl = findNewline(reader) {
                return takeRange(reader, start: reader.pos, end: nl, nextPos: nl + 1)
            }
            if reader.eof {
                if reader.pos < reader.buffer.count {
                    return takeRange(reader, start: reader.pos, end: reader.buffer.count, nextPos: reader.buffer.count)
                }
                return .nil
            }
            if fill(reader) < 0 {
                return .nil
            }
        }
    }

    private static func fileClose(args: [Value]) throws -> Value {
        guard args.count == 1, case .instance(let instance) = args[0] else {
            return .bool(false)
        }
        guard let reader = getReader(instance) else {
            return .bool(false)
        }
        instance.fields["ok"] = .bool(false)
        freeReader(reader)
        dropReader(instance)
        return .bool(true)
    }

    // MARK: - Reader helpers

    private static func compact(_ reader: Reader) {
        guard reader.pos > 0 else { return }
        if reader.buffer.count > reader.pos {
            reader.buffer.removeSubrange(0..<reader.pos)
        } else {
            reader.buffer.removeAll(keepingCapacity: true)
        }
        reader.pos = 0
    }

    private static func fill(_ reader: Reader) -> Int {
        compact(reader)
        if reader.buffer.count >= lineMax {
            reader.bad = true
            return -1
        }
        guard let handle = reader.handle else {
            reader.eof = true
            return 0
        }
        let want = min(chunkSize, lineMax - reader.buffer.count)
        do {
            let chunk = try handle.read(upToCount: want) ?? Data()
            if chunk.isEmpty {
                reader.eof = true
                return 0
            }
            reader.buffer.append(chunk)
            return chunk.count
        } catch {
            reader.bad = true
            return -1
        }
    }

    private static func findNewline(_ reader: Reader) -> Int? {
        let bytes = reader.buffer
        var i = reader.pos
        while i < bytes.count {
            if bytes[i] == 0x0A { return i }
            i += 1
        }
        return nil
    }

    private static func takeRange(_ reader: Reader, start: Int, end: Int, nextPos: Int) -> Value {
        var stop = end
        if stop > start, reader.buffer[stop - 1] == 0x0D {
            stop -= 1
        }
        reader.pos = nextPos
        let slice = reader.buffer.subdata(in: start..<stop)
        let text = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        return .string(text)
    }

    private static func freeReader(_ reader: Reader) {
        try? reader.handle?.close()
        reader.handle = nil
        reader.closed = true
        reader.buffer.removeAll()
        reader.pos = 0
    }

    private static func putReader(_ instance: LuxInstance, _ reader: Reader) {
        store.lock.lock()
        store.readers[ObjectIdentifier(instance)] = reader
        store.lock.unlock()
    }

    private static func getReader(_ instance: LuxInstance) -> Reader? {
        store.lock.lock()
        let reader = store.readers[ObjectIdentifier(instance)]
        store.lock.unlock()
        return reader
    }

    private static func dropReader(_ instance: LuxInstance) {
        store.lock.lock()
        if let reader = store.readers.removeValue(forKey: ObjectIdentifier(instance)) {
            freeReader(reader)
        }
        store.lock.unlock()
    }
}
