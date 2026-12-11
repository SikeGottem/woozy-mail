// Makes the task database the first time the app runs on a Mac that has none, so nobody has to set one up by hand. An existing database is never touched.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

extension TodoDatabase {
    /// The engine's rule, mirrored: the app makes a database without being asked only when no WOOZY_TODO_DB is set (so it is the default
    /// path) and the woozy home has never held a state.json (so the engine has never run on this Mac). Anywhere else a missing database is
    /// a moment of another tool putting it back, and making an empty one would hide his data.
    public static func mayCreateImplicitly(environment: [String: String] = ProcessInfo.processInfo.environment,
                                           homeDirectory: String = TodoPlatformPaths.homeDirectory(),
                                           fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        guard (TodoPlatformPaths.environmentValue("WOOZY_TODO_DB", in: environment) ?? "").isEmpty else { return false }
        return !fileExists(TodoPlatformPaths.nativePath(for: FilePlanSource.defaultURL(environment: environment, homeDirectory: homeDirectory)))
    }

    /// True when this call made the database. The engine can be making it at the same moment, so losing that race is fine.
    @discardableResult
    public func createIfMissing() throws -> Bool {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &handle, flags, nil) == SQLITE_OK, handle != nil else {
            sqlite3_close_v2(handle)
            throw TodoError.unavailable
        }
        defer { sqlite3_close_v2(handle) }
        sqlite3_busy_timeout(handle, busyTimeoutMilliseconds)
        guard try !Self.hasTasksTable(handle) else { return false }
        // The same mode his own database uses, so the panel can read while the engine writes.
        sqlite3_exec(handle, "PRAGMA journal_mode=WAL", nil, nil, nil)
        guard sqlite3_exec(handle, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw TodoError.busy }
        // Checked again inside the lock: the engine may have made it between the look and the lock.
        if try Self.hasTasksTable(handle) {
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            return false
        }
        guard sqlite3_exec(handle, DatabaseSchema.sql, nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(handle, "COMMIT", nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            throw TodoError.writeFailed
        }
        return true
    }

    private static func hasTasksTable(_ handle: OpaquePointer?) throws -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'tasks'", -1, &statement, nil) == SQLITE_OK else {
            throw TodoError.unavailable
        }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }
}
