// Thin SQLite3 wrapper: one connection per call, busy timeout, bound parameters, BEGIN IMMEDIATE transactions, and the WAL read fallback core.connect_read uses.
import Foundation
import SQLite3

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
    private var handle: OpaquePointer?

    /// The whole time a transaction may keep trying, retries included: the same budget as the busy timeout.
    let busyTimeoutMilliseconds: Int32

    init(url: URL, readOnly: Bool, busyTimeoutMilliseconds: Int32 = 3000) throws {
        self.busyTimeoutMilliseconds = busyTimeoutMilliseconds
        guard FileManager.default.fileExists(atPath: url.path) else { throw TodoError.unavailable }
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_FULLMUTEX
        do {
            try open(url.path, flags: flags, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        } catch {
            // SQLite can't open a WAL database read-only once its last connection has removed -wal and -shm, and nothing else
            // would ever make the read work again. With no WAL the main file is complete, so immutable is accurate.
            guard readOnly, lastOpenCode & 0xff == SQLITE_CANTOPEN, Self.walIsMissingOrEmpty(url) else { throw error }
            let uri = "\(url.absoluteString)?mode=ro&immutable=1"
            try open(uri, flags: flags | SQLITE_OPEN_URI, busyTimeoutMilliseconds: busyTimeoutMilliseconds)
        }
    }

    /// The code the last open failed on, once the connection it came from has gone.
    private var lastOpenCode: Int32 = SQLITE_OK

    private func open(_ path: String, flags: Int32, busyTimeoutMilliseconds: Int32) throws {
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
            try validateSchema()
        } catch {
            lastOpenCode = sqlite3_errcode(handle)
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
    }

    private static func walIsMissingOrEmpty(_ url: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path + "-wal"))?[.size] as? NSNumber
        return (size?.int64Value ?? 0) == 0
    }

    deinit { sqlite3_close_v2(handle) }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }
    var changes: Int { Int(sqlite3_changes(handle)) }

    func execute(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw Self.map(code) }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw Self.map(code) }
    }

    func rows<T>(_ sql: String, _ values: [SQLValue] = [], _ map: (SQLRow) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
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
        var raw: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &raw, nil)
        guard code == SQLITE_OK, let statement = raw else {
            sqlite3_finalize(raw)
            throw Self.map(code)
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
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

    private static let requiredColumns: [String: Set<String>] = [
        "tasks": ["id", "title", "status", "priority", "due_date", "section", "sort_order", "blocked_reason",
                  "completed_at", "completed_by", "context", "updated_at", "project_id", "description"],
        "task_logs": ["task_id", "action", "from_status", "to_status", "note"],
        "automation_intake": ["id", "source", "external_id", "title", "sender", "occurred_at", "labels_json",
                              "priority", "classification", "reason", "state", "is_current", "linked_task_id"],
        "projects": ["id", "name", "status"],
    ]

    private func validateSchema() throws {
        for (table, required) in Self.requiredColumns {
            let names = try rows("SELECT name FROM pragma_table_info(?)", [.text(table)]) { $0.text(0) ?? "" }
            guard Set(names).isSuperset(of: required) else { throw TodoError.schemaDrift }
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
