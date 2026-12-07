import Foundation
import SQLite3

/// Opaque SQLite connection registry (posix returns numeric handles).
enum SQLiteBridge {
    private final class Store: @unchecked Sendable {
        var nextID: Int = 1
        var connections: [Int: OpaquePointer] = [:]
        let lock = NSLock()
    }

    private static let store = Store()

    static func connect(path: String) throws -> Int {
        let url = try SandboxFS.resolve(path)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var db: OpaquePointer?
        let rc = sqlite3_open(url.path, &db)
        guard rc == SQLITE_OK, let handle = db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let db { sqlite3_close(db) }
            throw NativeError.message("dbConnect: \(msg)")
        }

        store.lock.lock()
        defer { store.lock.unlock() }
        let id = store.nextID
        store.nextID += 1
        store.connections[id] = handle
        return id
    }

    static func query(handle: Int, sql: String) throws -> LuxArray {
        store.lock.lock()
        let db = store.connections[handle]
        store.lock.unlock()
        guard let db else {
            throw NativeError.message("dbQuery: invalid connection handle.")
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw NativeError.message("dbQuery: \(msg)")
        }
        defer { sqlite3_finalize(stmt) }

        let colCount = Int(sqlite3_column_count(stmt))
        var rows: [Value] = []

        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else {
                let msg = String(cString: sqlite3_errmsg(db))
                throw NativeError.message("dbQuery: \(msg)")
            }
            var row: [String: Value] = [:]
            for i in 0..<colCount {
                let name = String(cString: sqlite3_column_name(stmt, Int32(i)))
                switch sqlite3_column_type(stmt, Int32(i)) {
                case SQLITE_INTEGER:
                    row[name] = .number(Double(sqlite3_column_int64(stmt, Int32(i))))
                case SQLITE_FLOAT:
                    row[name] = .number(sqlite3_column_double(stmt, Int32(i)))
                case SQLITE_TEXT:
                    if let cstr = sqlite3_column_text(stmt, Int32(i)) {
                        row[name] = .string(String(cString: cstr))
                    } else {
                        row[name] = .string("")
                    }
                case SQLITE_NULL:
                    row[name] = .nil
                default:
                    if let cstr = sqlite3_column_text(stmt, Int32(i)) {
                        row[name] = .string(String(cString: cstr))
                    } else {
                        row[name] = .nil
                    }
                }
            }
            rows.append(.dict(row))
        }

        return LuxArray(rows)
    }

    @discardableResult
    static func close(handle: Int) -> Bool {
        store.lock.lock()
        defer { store.lock.unlock() }
        guard let db = store.connections.removeValue(forKey: handle) else { return false }
        return sqlite3_close(db) == SQLITE_OK
    }
}
