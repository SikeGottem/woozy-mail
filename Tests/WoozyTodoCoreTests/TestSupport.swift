// Test helpers: temp copies of .data/woozy-copy.db, raw SQL seeding and querying outside the code under test.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import WoozyTodoCore

enum TestDB {
    static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let master = packageRoot.appendingPathComponent(".data/woozy-copy.db")

    /// Consistent temp copy of the master copy (VACUUM INTO). The master is only ever opened read-only.
    static func makeCopy(file: StaticString = #filePath, line: UInt = #line) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-todo-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let target = dir.appendingPathComponent("woozy.db")
        var source: OpaquePointer?
        let masterPath = TodoPlatformPaths.nativePath(for: master)
        let targetPath = TodoPlatformPaths.nativePath(for: target)
        guard sqlite3_open_v2(masterPath, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            // No copy of anyone's data on this Mac: an empty database from the app's own layout stands in, and each test seeds what it needs.
            sqlite3_close(source)
            try TodoDatabase(url: target).createIfMissing()
            return target
        }
        defer { sqlite3_close(source) }
        guard sqlite3_exec(source, "VACUUM INTO '\(targetPath.replacingOccurrences(of: "'", with: "''"))'", nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestDB", code: 1)
        }
        return target
    }

    static func exec(_ url: URL, _ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    /// Runs a query and returns every row as an array of optional strings.
    static func query(_ url: URL, _ sql: String) -> [[String?]] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { index in
                sqlite3_column_text(statement, index).map { String(cString: $0) }
            })
        }
        return rows
    }

    static func scalar(_ url: URL, _ sql: String) -> String? { query(url, sql).first?.first ?? nil }
    static func count(_ url: URL, _ sql: String) -> Int { Int(scalar(url, sql) ?? "") ?? -1 }

    /// Seeds the lanes: 2 open Today tasks, 1 in-progress Today task, plus waiting and later tasks. Returns their ids.
    @discardableResult
    static func seedTasks(_ url: URL) -> [String: Int64] {
        exec(url, """
        INSERT INTO tasks (title, status, priority, section, context) VALUES
          ('T-today-1', 'todo', 'high', 'today', 't'),
          ('T-today-2', 'todo', 'medium', 'today', 't'),
          ('T-later-1', 'todo', 'medium', 'this_week', 't'),
          ('T-later-2', 'in_progress', 'low', 'someday', 't'),
          ('T-later-blank-block', 'todo', 'low', 'upcoming', 't'),
          ('T-done-today', 'done', 'medium', 'today', 't');
        INSERT INTO tasks (title, status, priority, section, blocked_reason, context) VALUES
          ('T-waiting-1', 'todo', 'medium', 'upcoming', 'Waiting on Jordan', 't'),
          ('T-today-blocked', 'todo', 'medium', 'today', 'Blocked but in Today', 't');
        UPDATE tasks SET blocked_reason = '  ' WHERE title = 'T-later-blank-block';
        """)
        var ids: [String: Int64] = [:]
        for row in query(url, "SELECT title, id FROM tasks WHERE title LIKE 'T-%'") {
            ids[row[0] ?? ""] = Int64(row[1] ?? "")
        }
        return ids
    }

    static func insertSuggestion(_ url: URL, title: String, classification: String = "new", priority: Int = 50,
                                 sender: String = "Claude chat", labels: String = "{}", state: String = "new",
                                 isCurrent: Int = 1, source: String = "triage") {
        let escaped = { (value: String) in value.replacingOccurrences(of: "'", with: "''") }
        exec(url, """
        INSERT INTO automation_intake (source, external_id, thread_id, kind, title, sender, occurred_at, labels_json,
                                       priority, classification, reason, state, first_seen_at, last_seen_at, is_current)
        VALUES ('\(source)', 'ext-\(UUID().uuidString)', 'thr', 'task_suggestion', '\(escaped(title))', '\(escaped(sender))',
                '2026-11-02T09:00:00Z', '\(escaped(labels))', \(priority), '\(classification)', 'quoted evidence',
                '\(state)', '2026-11-02T09:00:00Z', '2026-11-02T09:00:00Z', \(isCurrent))
        """)
    }
}

class CopyTestCase: XCTestCase {
    var url: URL!
    var db: TodoDatabase!
    var masterBefore = 0

    override func setUpWithError() throws {
        masterBefore = TestDB.count(TestDB.master, "SELECT COUNT(*) FROM tasks")
        url = try TestDB.makeCopy()
        db = TodoDatabase(url: url, busyTimeoutMilliseconds: 150)
    }

    override func tearDownWithError() throws {
        XCTAssertEqual(TestDB.count(TestDB.master, "SELECT COUNT(*) FROM tasks"), masterBefore, "master copy must stay untouched")
        if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }

    func logs(for taskID: Int64) -> [[String?]] {
        TestDB.query(url, "SELECT action, from_status, to_status, note FROM task_logs WHERE task_id = \(taskID) ORDER BY id")
    }
}
