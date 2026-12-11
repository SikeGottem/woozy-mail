// Tests the project store under two writers (Woozy Mail and the to-do bar on one SQLite file) in WAL and rollback-journal modes, a held write lock, and Undo of a new project. Every database is new in a temp folder.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import WoozyTodoCore

final class ProjectStoreTests: XCTestCase {
    var url: URL!

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("project-store-\(UUID().uuidString)")
        url = folder.appendingPathComponent("woozy.db")
        try TodoDatabase(url: url).createIfMissing()
    }

    override func tearDownWithError() throws {
        if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }

    private func journalMode(_ mode: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=\(mode)", nil, nil, nil), SQLITE_OK)
    }

    private func count(_ sql: String) throws -> Int64 {
        try TodoDatabase(url: url).connect(readOnly: true).rows(sql) { $0.int(0) }.first ?? -1
    }

    /// Mail's store and the bar's own writes, each on its own connections, as two processes have them, all at once.
    private func interleave() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        let bar = TodoDatabase(url: url)
        let project = try mail.createProject(name: "Robot arm", icon: nil, color: nil, fromTask: nil).value.id
        let errors = ErrorBox()
        let rounds = 40
        DispatchQueue.concurrentPerform(iterations: 3) { lane in
            for round in 0..<rounds {
                do {
                    switch lane {
                    case 0: _ = try mail.addStep(projectID: project, title: "Mail step \(round)", after: [], idea: false)
                    case 1: _ = try bar.addTask(title: "Bar errand number \(round * 7919)")
                    default:
                        _ = try mail.projects(includeArchived: true)
                        _ = try bar.loadSnapshot()
                    }
                } catch { errors.add("\(lane)/\(round): \(error)") }
            }
        }
        XCTAssertEqual(errors.all, [], "no write or read failed, \"database is locked\" included")
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks WHERE project_id IS NOT NULL"), Int64(rounds))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks WHERE project_id IS NULL"), Int64(rounds))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM task_logs WHERE action = 'created'"), Int64(rounds * 2))
    }

    func testTwoWritersInterleaveInWAL() throws {
        // Querying PRAGMA journal_mode on a writable connection checks the database's actual journal mode even when
        // SQLite removed -wal/-shm on close (so a read-only connection uses immutable=1 and reports "delete").
        XCTAssertEqual(try TodoDatabase(url: url).connect(readOnly: false).rows("PRAGMA journal_mode") { $0.text(0) }.first, "wal")
        try interleave()
    }

    func testTwoWritersInterleaveInRollbackJournalMode() throws {
        journalMode("DELETE")
        try interleave()
    }

    /// The other process holds the write lock for a moment: the write waits for it (busy_timeout) instead of failing.
    func testAWriteWaitsOutTheOtherWritersLock() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &other, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE; INSERT INTO tasks (title, status) VALUES ('Held by the bar', 'todo');", nil, nil, nil), SQLITE_OK)
        let released = expectation(description: "released")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
            sqlite3_exec(other, "COMMIT", nil, nil, nil)
            released.fulfill()
        }
        let started = Date()
        let made = try mail.addStep(projectID: nil, title: "Water the plants", after: [], idea: false)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.3, "it waited")
        XCTAssertNotNil(made.changeID)
        wait(for: [released], timeout: 2)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks"), 2)
    }

    /// Held past the busy timeout, the write is refused whole with `.busy`, which the app shows as a plain sentence.
    func testALockHeldTooLongRefusesTheWholeWrite() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url, busyTimeoutMilliseconds: 100))
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &other, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try mail.addStep(projectID: nil, title: "Water the plants", after: [], idea: false)) {
            XCTAssertEqual($0 as? TodoError, .busy)
        }
        sqlite3_exec(other, "ROLLBACK", nil, nil, nil)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks"), 0)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM task_logs"), 0)
    }

    /// A try that hits a busy lock half-way is rolled back whole and run again: what it wrote before failing is never kept twice.
    func testABusyTransactionIsRolledBackAndRunOnceMore() throws {
        let connection = try TodoDatabase(url: url).connect(readOnly: false)
        var tries = 0
        try connection.transaction {
            tries += 1
            try connection.run("INSERT INTO tasks (title, status) VALUES ('Water the plants', 'todo')")
            if tries < 3 { throw TodoError.busy }
        }
        XCTAssertEqual(tries, 3)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks"), 1)
    }

    func testBusyIsGivenUpOnlyOnceTheBudgetIsSpent() {
        let started = Date()
        var tries = 0
        XCTAssertThrowsError(try SQLiteConnection.retryingBusy(budgetMilliseconds: 200) { () throws -> Void in
            tries += 1
            throw TodoError.busy
        }) { XCTAssertEqual($0 as? TodoError, .busy) }
        XCTAssertGreaterThan(tries, 2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.6)
        var other = 0
        XCTAssertThrowsError(try SQLiteConnection.retryingBusy(budgetMilliseconds: 200) { () throws -> Void in
            other += 1
            throw TodoError.writeFailed
        })
        XCTAssertEqual(other, 1, "only a busy lock is tried again")
    }

    func testALockCallFailingCountsAsBusy() {
        XCTAssertEqual(SQLiteConnection.ioErrorLock, 3850)
        XCTAssertEqual(SQLiteConnection.map(SQLiteConnection.ioErrorLock), .busy)
        XCTAssertEqual(SQLiteConnection.map(SQLITE_IOERR), .writeFailed)
    }

    func testUndoOfANewProjectTakesItOutUnlessSomethingWasPutInIt() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        let task = try mail.addStep(projectID: nil, title: "Build a bird box", after: [], idea: false)
        let made = try mail.createProject(name: "", icon: nil, color: nil, fromTask: task.value)
        XCTAssertEqual(made.value.name, "Build a bird box")
        try mail.undo(changeID: try XCTUnwrap(made.changeID))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM projects"), 0)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM tasks WHERE project_id IS NULL"), 1, "the task is back on the plain list")

        let again = try mail.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        _ = try mail.addStep(projectID: again.value.id, title: "Sketch the tide map", after: [], idea: false)
        XCTAssertThrowsError(try mail.undo(changeID: try XCTUnwrap(again.changeID))) {
            XCTAssertEqual(($0 as? ProjectStoreError)?.message, "That has changed since, so it can't be undone.")
        }
        XCTAssertEqual(try count("SELECT COUNT(*) FROM projects"), 1)
    }

    private func exec(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func due(_ id: Int64) throws -> String {
        try TodoDatabase(url: url).connect(readOnly: true).rows("SELECT COALESCE(due_date, '-') || ' ' || COALESCE(due_time, '-') FROM tasks WHERE id = \(id)") { $0.text(0) ?? "" }.first ?? ""
    }

    func testSetDueSetsClearsAndUndoesInOneChangeEach() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        let step = try mail.addStep(projectID: nil, title: "Draw the cover", after: [], idea: false).value
        exec("UPDATE tasks SET due_time = '17:30' WHERE id = \(step)")
        let logs = try count("SELECT COUNT(*) FROM task_logs")

        let set = try XCTUnwrap(mail.setDue(task: step, day: "2026-12-11"))
        XCTAssertEqual(try due(step), "2026-12-11 17:30", "setting a day leaves the time alone")
        XCTAssertEqual(try count("SELECT COUNT(*) FROM task_logs"), logs + 1)
        XCTAssertNil(try mail.setDue(task: step, day: "2026-12-11"), "the same day is no change")

        let cleared = try XCTUnwrap(mail.setDue(task: step, day: nil))
        XCTAssertEqual(try due(step), "- -", "clearing takes the time too")
        XCTAssertNil(try mail.setDue(task: step, day: nil))

        try mail.undo(changeID: cleared)
        XCTAssertEqual(try due(step), "2026-12-11 17:30")
        try mail.undo(changeID: set)
        XCTAssertEqual(try due(step), "- 17:30")
    }

    func testSetDueRefusesANonDayAndARepeatingTaskLosingItsDate() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        let step = try mail.addStep(projectID: nil, title: "Water the plants", after: [], idea: false).value
        XCTAssertThrowsError(try mail.setDue(task: step, day: "2026-02-31"))
        XCTAssertThrowsError(try mail.setDue(task: step, day: "tomorrow"))
        XCTAssertThrowsError(try mail.setDue(task: 9999, day: "2026-12-11"))
        _ = try mail.setDue(task: step, day: "2026-12-11")
        exec("UPDATE tasks SET recurring = 'weekly_mon' WHERE id = \(step)")
        XCTAssertThrowsError(try mail.setDue(task: step, day: nil)) {
            XCTAssertEqual(($0 as? ProjectStoreError)?.message, "A repeating task needs a due date. Pick another day, or stop the repeat first.")
        }
        XCTAssertEqual(try due(step), "2026-12-11 -")
        XCTAssertNotNil(try mail.setDue(task: step, day: "2026-12-18"), "another day is fine")
    }

    func testAWriteThatChangesNothingHasNoChangeAndWritesNoLog() throws {
        let mail = ProjectStore(database: TodoDatabase(url: url))
        let step = try mail.addStep(projectID: nil, title: "Water the plants", after: [], idea: false)
        let logs = try count("SELECT COUNT(*) FROM task_logs")
        XCTAssertNil(try mail.rename(task: step.value, title: "Water the plants"))
        XCTAssertNil(try mail.setStatus(task: step.value, status: "todo"))
        XCTAssertNil(try mail.reorder(ids: [step.value]))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM task_logs"), logs)
    }
}

private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var errors: [String] = []
    func add(_ error: String) { lock.withLock { errors.append(error) } }
    var all: [String] { lock.withLock { errors } }
}
