// Thin SQLite3 wrapper: one connection per call, busy timeout, bound parameters, BEGIN IMMEDIATE transactions, and the WAL read fallback core.connect_read uses.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
#if os(Windows)
import WinSDK
#endif

public enum TodoError: LocalizedError, Equatable {
    case unavailable
    case busy
    case schemaDrift
    case invalidTitle
    case duplicateOpenTask(Int64)
    case taskNotFound
    case taskNotOpen
    case suggestionGone
    case undoNotAllowed
    case writeFailed
    /// A subtask change the one-level rules don't allow. Nothing was written.
    case nestRefused(NestRefusal)

    public var errorDescription: String? {
        switch self {
        case .unavailable: "Task database not found."
        case .busy: "Database is busy. Retrying shortly."
        case .schemaDrift: "Task database layout is not supported."
        case .invalidTitle: "Give the task a short title."
        case .duplicateOpenTask: "That task is already open."
        case .taskNotFound: "That task no longer exists."
        case .taskNotOpen: "That task is no longer open."
        case .suggestionGone: "That suggestion was already handled."
        case .undoNotAllowed: "Can’t undo that change."
        case .writeFailed: "Couldn’t save that change."
        case .nestRefused(let reason): reason.message
        }
    }
}

enum SQLValue {
    case null
    case int(Int64)
    case real(Double)
    case text(String)

    init(_ value: String?) { self = value.map(SQLValue.text) ?? .null }
}

struct SQLRow {
    let statement: OpaquePointer

    func int(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }

    func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }

    func text(_ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let raw = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: raw)
    }
}

final class SQLiteConnection {
    #if os(Windows)
    private struct FileIdentity: Hashable {
        let path: String
        let volumeSerial: UInt32
        let fileIndex: UInt64
    }
    #else
    private struct FileIdentity: Hashable {
        let path: String
        let dev: dev_t
        let ino: ino_t
    }
    #endif

    private struct SchemaCacheKey: Hashable {
        let file: FileIdentity
        let schemaVersion: Int64
    }

    /// Process-wide cache of validated schemas (keyed by path/dev/ino/schema_version) and upgraded index files (keyed by path/dev/ino).
    private final class MetaCache: @unchecked Sendable {
        static let shared = MetaCache()
        private let lock = NSLock()
        private var validatedSchemas: Set<SchemaCacheKey> = []
        private var indexedFiles: Set<FileIdentity> = []
        private static let maxEntries = 256

        func isSchemaValidated(_ key: SchemaCacheKey) -> Bool {
            lock.withLock { validatedSchemas.contains(key) }
        }

        func markSchemaValidated(_ key: SchemaCacheKey) {
            lock.withLock {
                if validatedSchemas.count >= Self.maxEntries { validatedSchemas.removeAll(keepingCapacity: true) }
                validatedSchemas.insert(key)
            }
        }

        func isIndexed(_ file: FileIdentity) -> Bool {
            lock.withLock { indexedFiles.contains(file) }
        }

        func markIndexed(_ file: FileIdentity) {
            lock.withLock {
                if indexedFiles.count >= Self.maxEntries { indexedFiles.removeAll(keepingCapacity: true) }
                indexedFiles.insert(file)
            }
        }

        func clear() {
            lock.withLock {
                validatedSchemas.removeAll()
                indexedFiles.removeAll()
            }
        }
    }

    private static let statementCacheLimit = 64

    private var handle: OpaquePointer?
    private var statementCache: [String: OpaquePointer] = [:]
    private var statementOrder: [String] = []

    /// The whole time a transaction may keep trying, retries included: the same budget as the busy timeout.
    let busyTimeoutMilliseconds: Int32

    init(url: URL, readOnly: Bool, busyTimeoutMilliseconds: Int32 = 3000) throws {
        self.busyTimeoutMilliseconds = busyTimeoutMilliseconds
        let nativePath = TodoPlatformPaths.nativePath(for: url)
        guard FileManager.default.fileExists(atPath: nativePath) else { throw TodoError.unavailable }
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_FULLMUTEX
        let identity = Self.fileIdentity(for: nativePath)
        // A WAL database whose last connection has already removed -wal and -shm has all committed data in the main file.
        // Opening with immutable=1 avoids both SQLITE_CANTOPEN (older SQLite) and creating a stray -shm file beside the
        // database during a read-only open (SQLite 3.49+ on Windows), while rollback-journal databases and live WAL writers
        // still take the normal locking path.
        if readOnly,
           Self.walIsMissingOrEmpty(url),
           !FileManager.default.fileExists(atPath: nativePath + "-shm"),
           Self.isWALHeader(nativePath) {
            let uri = "\(url.absoluteString)?mode=ro&immutable=1"
            try open(uri, flags: flags | SQLITE_OPEN_URI, readOnly: readOnly, identity: identity, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
            return
        }
        do {
            try open(nativePath, flags: flags, readOnly: readOnly, identity: identity, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        } catch {
            // SQLite can't open a WAL database read-only once its last connection has removed -wal and -shm, and nothing else
            // would ever make the read work again. With no WAL the main file is complete, so immutable is accurate.
            guard readOnly, lastOpenCode & 0xff == SQLITE_CANTOPEN, Self.walIsMissingOrEmpty(url) else { throw error }
            let uri = "\(url.absoluteString)?mode=ro&immutable=1"
            try open(uri, flags: flags | SQLITE_OPEN_URI, readOnly: readOnly, identity: identity, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        }
    }

    /// The code the last open failed on, once the connection it came from has gone.
    private var lastOpenCode: Int32 = SQLITE_OK

    private func open(_ path: String, flags: Int32, readOnly: Bool, identity: FileIdentity?, busyTimeoutMilliseconds: Int32) throws {
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK, handle != nil else {
            lastOpenCode = code
            let mapped = Self.map(code)
            sqlite3_close_v2(handle)
            handle = nil
            throw mapped == .writeFailed ? TodoError.unavailable : mapped
        }
        sqlite3_extended_result_codes(handle, 1)
        do {
            try execute("PRAGMA busy_timeout=\(busyTimeoutMilliseconds)")
            try execute("PRAGMA temp_store=MEMORY")
            try execute("PRAGMA cache_size=-4000")
            if !readOnly {
                try execute("PRAGMA foreign_keys=ON")
                let journalMode = try rows("PRAGMA journal_mode") { $0.text(0) ?? "" }.first?.lowercased()
                if journalMode == "wal" {
                    try execute("PRAGMA synchronous=NORMAL")
                }
            }
            try validateSchema(identity: identity)
            if !readOnly {
                try ensurePerformanceIndexes(identity: identity)
            }
        } catch {
            lastOpenCode = sqlite3_errcode(handle)
            clearStatementCache()
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
    }

    private static func fileIdentity(for path: String) -> FileIdentity? {
        #if os(Windows)
        let created: HANDLE? = path.withCString(encodedAs: UTF16.self) { wide in
            CreateFileW(
                wide,
                DWORD(FILE_READ_ATTRIBUTES),
                DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                nil,
                DWORD(OPEN_EXISTING),
                DWORD(FILE_FLAG_BACKUP_SEMANTICS),
                nil
            )
        }
        guard let handle = created, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { _ = CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else { return nil }
        let index = (UInt64(info.nFileIndexHigh) << 32) | UInt64(info.nFileIndexLow)
        return FileIdentity(path: path.lowercased(), volumeSerial: info.dwVolumeSerialNumber, fileIndex: index)
        #else
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return FileIdentity(path: path, dev: info.st_dev, ino: info.st_ino)
        #endif
    }

    private static func walIsMissingOrEmpty(_ url: URL) -> Bool {
        let walPath = TodoPlatformPaths.nativePath(for: url) + "-wal"
        let size = TodoPlatformPaths.fileSize(atPath: walPath) ?? 0
        return size == 0
    }

    /// Reads the 20-byte SQLite header prefix to detect WAL format (bytes 18 and 19 both equal to 2 per SQLite file format spec).
    private static func isWALHeader(_ path: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 20), header.count >= 20 else { return false }
        let magic = Data("SQLite format 3\0".utf8)
        return header.prefix(16) == magic && header[18] == 2 && header[19] == 2
    }

    deinit {
        clearStatementCache()
        sqlite3_close_v2(handle)
    }

    static func clearCachesForTesting() {
        MetaCache.shared.clear()
    }

    var cachedStatementCount: Int { statementCache.count }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }
    var changes: Int { Int(sqlite3_changes(handle)) }

    func execute(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw Self.map(code) }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { releaseStatement(statement, for: sql) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw Self.map(code) }
    }

    func rows<T>(_ sql: String, _ values: [SQLValue] = [], _ map: (SQLRow) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { releaseStatement(statement, for: sql) }
        var result: [T] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                result.append(map(SQLRow(statement: statement)))
            } else if code == SQLITE_DONE {
                return result
            } else {
                throw Self.map(code)
            }
        }
    }

    /// One write transaction. When the lock can't be had (busy, locked, or the lock call itself failing, which a database in
    /// rollback-journal mode does under contention without waiting), the whole transaction is rolled back and run again from the
    /// start after a short pause, until the busy-timeout budget is spent; then `.busy` is thrown. Nothing it did is kept from a
    /// failed try, so a retried write is applied once.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try Self.retryingBusy(budgetMilliseconds: busyTimeoutMilliseconds) {
            try execute("BEGIN IMMEDIATE")
            do {
                let value = try body()
                try execute("COMMIT")
                return value
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }

    /// Runs `attempt` again on `.busy`, with a growing pause (5 ms to 100 ms), while the budget lasts.
    static func retryingBusy<T>(budgetMilliseconds: Int32, _ attempt: () throws -> T) throws -> T {
        let deadline = Date().addingTimeInterval(Double(max(budgetMilliseconds, 0)) / 1000)
        var pause = 0.005
        while true {
            do {
                return try attempt()
            } catch TodoError.busy where Date().addingTimeInterval(pause) < deadline {
                Thread.sleep(forTimeInterval: pause)
                pause = min(pause * 2, 0.1)
            }
        }
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statementCache.removeValue(forKey: sql) {
            if let idx = statementOrder.firstIndex(of: sql) { statementOrder.remove(at: idx) }
            statement = cached
        } else {
            var raw: OpaquePointer?
            let code = sqlite3_prepare_v2(handle, sql, -1, &raw, nil)
            guard code == SQLITE_OK, let compiled = raw else {
                sqlite3_finalize(raw)
                throw Self.map(code)
            }
            statement = compiled
        }
        let transient = unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let bound: Int32
            switch value {
            case .null: bound = sqlite3_bind_null(statement, index)
            case .int(let number): bound = sqlite3_bind_int64(statement, index, number)
            case .real(let number): bound = sqlite3_bind_double(statement, index, number)
            case .text(let string): bound = sqlite3_bind_text(statement, index, string, -1, transient)
            }
            guard bound == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw Self.map(bound)
            }
        }
        return statement
    }

    private func releaseStatement(_ statement: OpaquePointer, for sql: String) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
        guard statementCache[sql] == nil else {
            sqlite3_finalize(statement)
            return
        }
        if statementCache.count >= Self.statementCacheLimit, let oldest = statementOrder.first {
            statementOrder.removeFirst()
            if let evicted = statementCache.removeValue(forKey: oldest) {
                sqlite3_finalize(evicted)
            }
        }
        statementCache[sql] = statement
        statementOrder.append(sql)
    }

    private func clearStatementCache() {
        for statement in statementCache.values {
            sqlite3_finalize(statement)
        }
        statementCache.removeAll(keepingCapacity: false)
        statementOrder.removeAll(keepingCapacity: false)
    }

    private static let requiredColumns: [String: Set<String>] = [
        "tasks": ["id", "title", "status", "priority", "due_date", "section", "sort_order", "blocked_reason",
                  "completed_at", "completed_by", "context", "updated_at", "project_id", "description"],
        "task_logs": ["task_id", "action", "from_status", "to_status", "note"],
        "automation_intake": ["id", "source", "external_id", "title", "sender", "occurred_at", "labels_json",
                              "priority", "classification", "reason", "state", "is_current", "linked_task_id"],
        "projects": ["id", "name", "status"],
    ]

    private func schemaVersion() throws -> Int64 {
        try rows("PRAGMA schema_version") { $0.int(0) }.first ?? 0
    }

    private func validateSchema(identity: FileIdentity?) throws {
        let version = try schemaVersion()
        if let identity, MetaCache.shared.isSchemaValidated(SchemaCacheKey(file: identity, schemaVersion: version)) {
            return
        }
        for (table, required) in Self.requiredColumns {
            let names = try rows("SELECT name FROM pragma_table_info(?)", [.text(table)]) { $0.text(0) ?? "" }
            guard Set(names).isSuperset(of: required) else { throw TodoError.schemaDrift }
        }
        if let identity {
            MetaCache.shared.markSchemaValidated(SchemaCacheKey(file: identity, schemaVersion: version))
        }
    }

    private func ensurePerformanceIndexes(identity: FileIdentity?) throws {
        if let identity, MetaCache.shared.isIndexed(identity) {
            return
        }
        let existing = Set(try rows(
            """
            SELECT name FROM sqlite_master
            WHERE type = 'index' AND name IN (
                'idx_automation_intake_linked',
                'idx_task_logs_action_task',
                'idx_tasks_status_completed',
                'idx_tasks_parent'
            )
            """
        ) { $0.text(0) ?? "" })
        let missing = DatabaseSchema.performanceIndexes.filter { !existing.contains($0.name) }
        if !missing.isEmpty {
            try transaction {
                for item in missing {
                    try execute(item.sql)
                }
            }
            clearStatementCache()
            if let identity {
                let updatedVersion = try schemaVersion()
                MetaCache.shared.markSchemaValidated(SchemaCacheKey(file: identity, schemaVersion: updatedVersion))
            }
        }
        if let identity {
            MetaCache.shared.markIndexed(identity)
        }
    }

    /// SQLITE_IOERR_LOCK (SQLITE_IOERR | 15 << 8), which the C macro gives but Swift does not import.
    static let ioErrorLock: Int32 = SQLITE_IOERR | (15 << 8)

    static func map(_ code: Int32) -> TodoError {
        let primary = code & 0xff
        // SQLITE_IOERR_LOCK: the lock call failed while another connection held or wanted the lock. Nothing was written.
        if primary == SQLITE_BUSY || primary == SQLITE_LOCKED || code == ioErrorLock { return .busy }
        if primary == SQLITE_CANTOPEN || primary == SQLITE_NOTADB { return .unavailable }
        return .writeFailed
    }
}
