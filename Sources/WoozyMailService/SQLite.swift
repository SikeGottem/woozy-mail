// Thin SQLite3 wrapper for the mail cache: creates the file, WAL journal, busy timeout, bound parameters and BEGIN IMMEDIATE transactions.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import WoozyMailCore

/// Converts file URLs and path strings into native OS paths safe for SQLite and `FileManager` on Windows and macOS.
enum PortablePath {
    /// Native filesystem path for `url`. On Windows uses `withUnsafeFileSystemRepresentation` to avoid `URL.path`'s leading `/` before drive letters.
    static func fileSystemPath(for url: URL) -> String {
        #if os(Windows)
        let raw = url.withUnsafeFileSystemRepresentation { ptr -> String in
            if let ptr { return String(cString: ptr) }
            return url.path
        }
        return normalizeWindowsDrivePath(raw)
        #else
        return url.path
        #endif
    }

    /// Strips a leading `/` before a Windows drive letter (e.g. `"/C:/Users/..."` -> `"C:/Users/..."`), leaving UNC and POSIX paths untouched.
    static func normalizeWindowsDrivePath(_ path: String) -> String {
        let bytes = Array(path.utf8)
        guard bytes.count >= 3,
              bytes[0] == UInt8(ascii: "/"),
              (bytes[1] >= UInt8(ascii: "A") && bytes[1] <= UInt8(ascii: "Z")) ||
              (bytes[1] >= UInt8(ascii: "a") && bytes[1] <= UInt8(ascii: "z")),
              bytes[2] == UInt8(ascii: ":"),
              bytes.count == 3 || bytes[3] == UInt8(ascii: "/") || bytes[3] == UInt8(ascii: "\\")
        else {
            return path
        }
        return String(path.dropFirst())
    }
}

enum SQLValue {
    case null
    case int(Int64)
    case double(Double)
    case text(String)

    init(_ value: String?) { self = value.map(SQLValue.text) ?? .null }
}

struct SQLRow {
    let statement: OpaquePointer

    func int(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
    func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
    func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }

    func text(_ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let raw = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: raw)
    }
}

final class SQLiteConnection {
    private static let maxCachedStatements = 64
    private static let sqliteTransient = unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)
    static var supportsFTS5: Bool { sqlite3_compileoption_used("ENABLE_FTS5") != 0 }

    private var handle: OpaquePointer?
    private var statementCache: [String: OpaquePointer] = [:]
    private var cacheOrder: [String] = []
    private var inTransaction = false
    /// Called after a transaction was rolled back, so whoever keeps decoded copies of rows can drop them.
    var onRollback: (() -> Void)?

    /// Opens (creating when missing) the database at `url`, using the platform's native filesystem path.
    convenience init(url: URL, busyTimeoutMilliseconds: Int32 = 3000) throws {
        try self.init(path: PortablePath.fileSystemPath(for: url), busyTimeoutMilliseconds: busyTimeoutMilliseconds)
    }

    /// Opens (creating when missing) the database at `path`. Pass ":memory:" for a throwaway store.
    init(path: String, busyTimeoutMilliseconds: Int32 = 3000) throws {
        let openPath: String
        #if os(Windows)
        openPath = path == ":memory:" || path.isEmpty ? path : PortablePath.normalizeWindowsDrivePath(path)
        #else
        openPath = path
        #endif
        if openPath != ":memory:", !openPath.isEmpty {
            let folder = URL(fileURLWithPath: openPath).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(openPath, &handle, flags, nil)
        guard code == SQLITE_OK, handle != nil else {
            let message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "code \(code)"
            sqlite3_close_v2(handle)
            handle = nil
            throw MailError("Could not open the mail cache: \(message)")
        }
        sqlite3_extended_result_codes(handle, 1)
        do {
            try execute("PRAGMA busy_timeout=\(busyTimeoutMilliseconds)")
            if openPath != ":memory:", !openPath.isEmpty { try execute("PRAGMA journal_mode=WAL") }
            try execute("PRAGMA synchronous=NORMAL")
            try execute("PRAGMA temp_store=MEMORY")
            try execute("PRAGMA cache_size=-8000")
        } catch {
            finalizeCachedStatements()
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
    }

    deinit {
        finalizeCachedStatements()
        if let handle {
            _ = sqlite3_exec(handle, "PRAGMA optimize", nil, nil, nil)
            sqlite3_close_v2(handle)
        }
    }

    var changes: Int { Int(sqlite3_changes(handle)) }

    /// A number that changes only when another connection has written to the file since this one last looked.
    func dataVersion() throws -> Int64 { try rows("PRAGMA data_version") { $0.int(0) }.first ?? 0 }

    func execute(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure(code) }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { release(statement, for: sql) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw failure(code) }
    }

    func rows<T>(_ sql: String, _ values: [SQLValue] = [], _ map: (SQLRow) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { release(statement, for: sql) }
        var result: [T] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                result.append(map(SQLRow(statement: statement)))
            } else if code == SQLITE_DONE {
                return result
            } else {
                throw failure(code)
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        inTransaction = true
        defer { inTransaction = false }
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            onRollback?()
            throw error
        }
    }

    func withinTransaction<T>(_ body: () throws -> T) throws -> T {
        if inTransaction { return try body() }
        return try transaction(body)
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statementCache.removeValue(forKey: sql) {
            if let idx = cacheOrder.firstIndex(of: sql) { cacheOrder.remove(at: idx) }
            sqlite3_reset(cached)
            sqlite3_clear_bindings(cached)
            statement = cached
        } else {
            var raw: OpaquePointer?
            let code = sqlite3_prepare_v2(handle, sql, -1, &raw, nil)
            guard code == SQLITE_OK, let compiled = raw else {
                sqlite3_finalize(raw)
                throw failure(code)
            }
            statement = compiled
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .null: bound = sqlite3_bind_null(statement, index)
            case .int(let number): bound = sqlite3_bind_int64(statement, index, number)
            case .double(let number): bound = sqlite3_bind_double(statement, index, number)
            case .text(let string): bound = sqlite3_bind_text(statement, index, string, -1, Self.sqliteTransient)
            }
            guard bound == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw failure(bound)
            }
        }
        return statement
    }

    private func release(_ statement: OpaquePointer, for sql: String) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        guard statementCache[sql] == nil else {
            sqlite3_finalize(statement)
            return
        }
        while statementCache.count >= Self.maxCachedStatements, !cacheOrder.isEmpty {
            let evictedKey = cacheOrder.removeFirst()
            if let evicted = statementCache.removeValue(forKey: evictedKey) {
                sqlite3_finalize(evicted)
            }
        }
        statementCache[sql] = statement
        cacheOrder.append(sql)
    }

    private func finalizeCachedStatements() {
        for statement in statementCache.values { sqlite3_finalize(statement) }
        statementCache.removeAll()
        cacheOrder.removeAll()
    }

    private func failure(_ code: Int32) -> MailError {
        let primary = code & 0xff
        if primary == SQLITE_BUSY || primary == SQLITE_LOCKED { return MailError("The mail cache is busy.") }
        let message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "code \(code)"
        return MailError("Mail cache error: \(message)")
    }
}
