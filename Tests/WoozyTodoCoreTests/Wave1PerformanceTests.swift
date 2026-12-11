// Tests for Wave 1 WoozyTodoCore performance & stability fixes (TP-01, TP-05, TP-06, TP-07, TP-08, TP-11).
#if canImport(Darwin)
import Darwin
#elseif os(Windows)
import WinSDK
#endif
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import WoozyTodoCore

final class Wave1PerformanceTests: XCTestCase {
    private var folder: URL!
    private var dbURL: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-wave1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        dbURL = folder.appendingPathComponent("woozy.db")
        try TodoDatabase(url: dbURL).createIfMissing()
    }

    override func tearDownWithError() throws {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func rawExec(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: dbURL), &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    private func indexNames() throws -> Set<String> {
        let conn = try TodoDatabase(url: dbURL).connect(readOnly: true)
        return Set(try conn.rows("SELECT name FROM sqlite_master WHERE type = 'index'") { $0.text(0) ?? "" })
    }

    private func explain(_ sql: String, _ values: [SQLValue] = []) throws -> [String] {
        let conn = try TodoDatabase(url: dbURL).connect(readOnly: true)
        return try conn.rows("EXPLAIN QUERY PLAN \(sql)", values) { $0.text(3) ?? "" }
    }

    // MARK: - TP-06: Indexes & taskStickies query plan

    func testPerformanceIndexesExistAndUpgradeExistingDatabaseIdempotently() throws {
        let expected: Set<String> = [
            "idx_automation_intake_linked",
            "idx_task_logs_action_task",
            "idx_tasks_status_completed",
            "idx_tasks_parent",
        ]
        XCTAssertTrue(try indexNames().isSuperset(of: expected), "Fresh database must include all 4 performance indexes")

        // Simulate a legacy database that lacks all 4 indexes.
        for name in expected {
            rawExec("DROP INDEX \(name)")
        }
        SQLiteConnection.clearCachesForTesting()
        XCTAssertTrue(try indexNames().isDisjoint(with: expected), "Read-only open must not write indexes")

        // First write open automatically upgrades the database idempotently.
        _ = try TodoDatabase(url: dbURL).connect(readOnly: false)
        XCTAssertTrue(try indexNames().isSuperset(of: expected), "First write open must create missing performance indexes")

        // Subsequent write opens hit the per-path/inode guard without error.
        _ = try TodoDatabase(url: dbURL).connect(readOnly: false)
        XCTAssertTrue(try indexNames().isSuperset(of: expected))
    }

    func testQueryPlansUseNewPerformanceIndexes() throws {
        // Seed a few rows so SQLite's planner sees realistic table presence.
        let db = TodoDatabase(url: dbURL)
        let t1 = try db.addTask(title: "Parent task", toToday: true)
        let t2 = try db.addTask(title: "Child task")
        try db.nest(taskID: t2, under: t1)
        try db.setTaskSticky(taskID: t1, note: "Slide 4")

        // 1. taskStickies query must use idx_task_logs_action_task and never full-scan task_logs.
        let stickyPlan = try explain(
            """
            SELECT l.id, l.task_id, l.note FROM task_logs l
            WHERE l.id IN (
                SELECT MAX(l2.id) FROM task_logs l2
                WHERE l2.task_id IN (SELECT id FROM tasks WHERE status IN ('todo', 'in_progress'))
                  AND l2.action = ?
                GROUP BY l2.task_id
            )
            """,
            [.text(TaskSticky.action)]
        )
        XCTAssertTrue(stickyPlan.contains { $0.contains("idx_task_logs_action_task") }, "Expected idx_task_logs_action_task in \(stickyPlan)")
        XCTAssertFalse(stickyPlan.contains { $0.contains("SCAN task_logs") }, "Must not full-scan task_logs: \(stickyPlan)")

        // 2. doneToday query uses idx_tasks_status_completed.
        let donePlan = try explain(
            """
            SELECT t.completed_at, t.id FROM tasks t
            WHERE t.status = 'done' AND t.completed_at >= ?
            """,
            [.text("2026-12-09 00:00:00")]
        )
        XCTAssertTrue(donePlan.contains { $0.contains("idx_tasks_status_completed") }, "Expected idx_tasks_status_completed in \(donePlan)")

        // 3. automation_intake linked task lookup uses idx_automation_intake_linked.
        let intakePlan = try explain(
            "SELECT MAX(ai.id) FROM automation_intake ai WHERE ai.linked_task_id = ? AND ai.source = 'triage'",
            [.int(t1)]
        )
        XCTAssertTrue(intakePlan.contains { $0.contains("idx_automation_intake_linked") }, "Expected idx_automation_intake_linked in \(intakePlan)")

        // 4. parent_id lookup uses idx_tasks_parent.
        let parentPlan = try explain("SELECT id, status FROM tasks WHERE parent_id = ?", [.int(t1)])
        XCTAssertTrue(parentPlan.contains { $0.contains("idx_tasks_parent") }, "Expected idx_tasks_parent in \(parentPlan)")

        // Verify taskStickies still returns the exact sticky value for open tasks only.
        let snap = try db.loadSnapshot()
        XCTAssertEqual(snap.taskStickies[t1], "Slide 4")
    }

    // MARK: - TP-05: SQLite Pragmas, Schema Cache & Statement Cache

    func testSQLitePragmasSchemaCacheAndStatementCache() throws {
        let db = TodoDatabase(url: dbURL)
        let writeConn = try db.connect(readOnly: false)

        XCTAssertEqual(try writeConn.rows("PRAGMA foreign_keys") { $0.int(0) }.first, 1)
        XCTAssertEqual(try writeConn.rows("PRAGMA journal_mode") { $0.text(0)?.lowercased() }.first, "wal")
        XCTAssertEqual(try writeConn.rows("PRAGMA synchronous") { $0.int(0) }.first, 1, "WAL mode should use synchronous=NORMAL (1)")
        XCTAssertEqual(try writeConn.rows("PRAGMA temp_store") { $0.int(0) }.first, 2, "temp_store should be MEMORY (2)")
        XCTAssertEqual(try writeConn.rows("PRAGMA cache_size") { $0.int(0) }.first, -4000)

        // Statement cache reuses repeated SQL and stays bounded at <= 64.
        for i in 0..<80 {
            _ = try writeConn.rows("SELECT \(i) AS col_\(i)") { $0.int(0) }
        }
        XCTAssertLessThanOrEqual(writeConn.cachedStatementCount, 64)
        let countBeforeRepeat = writeConn.cachedStatementCount
        for _ in 0..<10 {
            _ = try writeConn.rows("SELECT 79 AS col_79") { $0.int(0) }
        }
        XCTAssertEqual(writeConn.cachedStatementCount, countBeforeRepeat)

        // Schema validation cache must invalidate immediately when schema_version changes.
        _ = try db.connect(readOnly: true) // warms cache
        rawExec("DROP TABLE automation_intake")
        XCTAssertThrowsError(try db.connect(readOnly: true)) { error in
            XCTAssertEqual(error as? TodoError, .schemaDrift)
        }
    }

    // MARK: - TP-01 / TP-07 / TP-08 / TP-11: ProjectStore snapshot, summaries(only:), applyPlan & loadTodayTasks

    func testProjectStoreSnapshotMatchesIndividualReads() throws {
        let db = TodoDatabase(url: dbURL)
        let store = ProjectStore(database: db)

        let pAlpha = try store.createProject(name: "Alpha", icon: "star", color: "#111111", fromTask: nil).value.id
        let pBeta = try store.createProject(name: "Beta", icon: "bolt", color: "#222222", fromTask: nil).value.id
        let pArchived = try store.createProject(name: "Old Work", icon: nil, color: nil, fromTask: nil).value.id
        _ = try store.updateProject(id: pArchived, name: nil, icon: nil, color: nil, status: "archived")

        let loose1 = try store.addStep(projectID: nil, title: "Loose errand", after: [], idea: false).value
        let looseChild = try db.addTask(title: "Loose subtask")
        try db.nest(taskID: looseChild, under: loose1)

        let a1 = try store.addStep(projectID: pAlpha, title: "Alpha step 1", after: [], idea: false).value
        let a2 = try store.addStep(projectID: pAlpha, title: "Alpha step 2", after: [a1, loose1], idea: false).value
        let aIdea = try store.addStep(projectID: pAlpha, title: "Alpha someday idea", after: [], idea: true).value
        _ = try store.setStatus(task: a1, status: "in_progress")

        let b1 = try store.addStep(projectID: pBeta, title: "Beta step 1", after: [a2], idea: false).value
        let b2 = try store.addStep(projectID: pBeta, title: "Beta done step", after: [], idea: false).value
        _ = try store.setStatus(task: b2, status: "done")

        _ = try store.addStep(projectID: pArchived, title: "Archived step", after: [a1], idea: false)
        _ = (aIdea, b1)

        for includeArchived in [false, true] {
            let snap = try store.snapshot(includeArchived: includeArchived)
            let expectedProjects = try store.projects(includeArchived: includeArchived)
            var expectedDetails: [Int64: StoreProjectDetail] = [:]
            for project in expectedProjects {
                expectedDetails[project.id] = try store.project(id: project.id)
            }
            let expectedLoose = try store.looseTasks()

            XCTAssertEqual(snap.projects, expectedProjects, "includeArchived=\(includeArchived)")
            XCTAssertEqual(snap.details, expectedDetails, "includeArchived=\(includeArchived)")
            XCTAssertEqual(snap.loose, expectedLoose, "includeArchived=\(includeArchived)")
            XCTAssertFalse(snap.fingerprint.isEmpty)
        }
    }

    func testSummariesOnlyAndBatchedExternalSteps() throws {
        let db = TodoDatabase(url: dbURL)
        let store = ProjectStore(database: db)

        let p1 = try store.createProject(name: "Launch", icon: nil, color: nil, fromTask: nil).value.id
        let p2 = try store.createProject(name: "Docs", icon: nil, color: nil, fromTask: nil).value.id

        let ext1 = try store.addStep(projectID: p2, title: "Write FAQ", after: [], idea: false).value
        let ext2 = try store.addStep(projectID: nil, title: "Buy domain", after: [], idea: false).value
        let ext3 = try store.addStep(projectID: p2, title: "Publish guide", after: [], idea: false).value
        _ = try store.setStatus(task: ext3, status: "done")

        let s1 = try store.addStep(projectID: p1, title: "Build release", after: [ext3], idea: false).value // canStart (ext3 is done)
        let s2 = try store.addStep(projectID: p1, title: "Announce", after: [ext2, ext1, s1], idea: false).value // waiting
        let s3 = try store.addStep(projectID: p1, title: "Monitor", after: [], idea: false).value
        _ = try store.setStatus(task: s3, status: "in_progress")

        let conn = try db.connect(readOnly: true)
        let allSummaries = try ProjectStore.summaries(conn)
        let onlyP1 = try ProjectStore.summaries(conn, only: p1)
        XCTAssertEqual(onlyP1.count, 1)
        XCTAssertEqual(onlyP1.first, allSummaries.first { $0.id == p1 })
        XCTAssertEqual(onlyP1.first?.openCount, 3)
        XCTAssertEqual(onlyP1.first?.canStartCount, 1)
        XCTAssertEqual(onlyP1.first?.nowTitle, "Monitor")

        let detail = try store.project(id: p1)
        XCTAssertEqual(detail.external.map(\.id), [ext1, ext2, ext3].sorted())
        XCTAssertEqual(detail.steps.first { $0.id == s2 }?.after, [ext1, ext2, s1].sorted())
    }

    func testApplyPlanUpdatesGraphReordersRejectsCyclesAndUndoes() throws {
        let db = TodoDatabase(url: dbURL)
        let store = ProjectStore(database: db)

        let p = try store.createProject(name: "Plan Test", icon: nil, color: nil, fromTask: nil).value.id
        let a = try store.addStep(projectID: p, title: "Step A", after: [], idea: false).value
        let b = try store.addStep(projectID: p, title: "Step B", after: [a], idea: false).value
        let c = try store.addStep(projectID: p, title: "Step C", after: [], idea: false).value

        // Apply plan: remove B->A, add A->C and B->C (with duplicate), reorder [c, a, b].
        let changeID = try XCTUnwrap(store.applyPlan(
            add: [(task: a, after: c), (task: b, after: c), (task: a, after: c)],
            remove: [(task: b, after: a)],
            order: [c, a, b]
        ))

        let afterDetail = try store.project(id: p)
        XCTAssertEqual(afterDetail.steps.map(\.id), [c, a, b])
        XCTAssertEqual(afterDetail.steps.first { $0.id == a }?.after, [c])
        XCTAssertEqual(afterDetail.steps.first { $0.id == b }?.after, [c])

        // Cycle check must reject C->A (since A->C) and roll back completely.
        XCTAssertThrowsError(try store.applyPlan(
            add: [(task: c, after: a)],
            remove: [(task: b, after: c)],
            order: [b, a, c]
        )) { error in
            XCTAssertTrue((error as? ProjectStoreError)?.message.contains("loop") == true)
        }
        // State is unchanged after rolled-back cycle attempt.
        let unchanged = try store.project(id: p)
        XCTAssertEqual(unchanged.steps.map(\.id), [c, a, b])
        XCTAssertEqual(unchanged.steps.first { $0.id == b }?.after, [c])

        // Undo restores the original links and order.
        try store.undo(changeID: changeID)
        let restored = try store.project(id: p)
        XCTAssertEqual(restored.steps.map(\.id), [a, b, c])
        XCTAssertEqual(restored.steps.first { $0.id == a }?.after, [])
        XCTAssertEqual(restored.steps.first { $0.id == b }?.after, [a])
    }

    func testLoadTodayTasksMatchesLoadSnapshotToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10))!

        let db = TodoDatabase(url: dbURL)
        let store = ProjectStore(database: db)

        let manual = try db.addTask(title: "Manual today pick", toToday: true)
        let dueToday = try db.addTask(title: "Due today", dueDate: "2026-12-11")
        let overdue = try db.addTask(title: "Overdue item", dueDate: "2026-12-09")
        let future = try db.addTask(title: "Future item", dueDate: "2026-12-20")
        let keptOut = try db.addTask(title: "Kept out overdue", dueDate: "2026-12-10")
        try db.moveOutOfToday(taskID: keptOut, now: now)

        let depOpen = try db.addTask(title: "Prerequisite open")
        let waitingDue = try db.addTask(title: "Blocked by dep", dueDate: "2026-12-11")
        _ = try store.addDependency(task: waitingDue, after: depOpen)

        rawExec("INSERT INTO tasks (title, status, section, due_date, blocked_reason) VALUES ('Blocked overdue', 'todo', 'this_week', '2026-12-10', 'Waiting on Alex')")
        rawExec("INSERT INTO tasks (title, status, section, completed_at) VALUES ('Done today', 'done', 'today', '2026-12-11 00:00:00')")
        TestDB.insertSuggestion(dbURL, title: "Triage noise")
        try db.setTaskSticky(taskID: manual, note: "Remember this")
        _ = (dueToday, overdue, future)

        let fromSnapshot = try db.loadSnapshot(now: now).today
        let fromFastToday = try db.loadTodayTasks(now: now)
        let fromStoreToday = try store.today(now: now)

        XCTAssertEqual(fromFastToday, fromSnapshot)
        XCTAssertEqual(fromStoreToday, fromSnapshot)
        XCTAssertEqual(fromFastToday.map(\.title), ["Overdue item", "Due today", "Manual today pick"])
    }

    // MARK: - TP-11: EngineCommands timeout kills stubborn child + grandchild cleanly

    #if !os(Windows)
    func testEngineCommandsTimeoutTerminatesStubbornChildAndGrandchild() async throws {
        let pidsFile = folder.appendingPathComponent("pids.json")
        let script = folder.appendingPathComponent("stubborn-woozyctl")
        let body = """
        import json, os, signal, subprocess, sys, time
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        child = subprocess.Popen(["/bin/sleep", "30"])
        with open(\(String(reflecting: pidsFile.path)), "w") as f:
            json.dump({"parent": os.getpid(), "child": child.pid}, f)
            f.flush()
        time.sleep(30)
        """
        try body.write(to: script, atomically: true, encoding: .utf8)

        let timeout: TimeInterval = 0.35
        let engine = EngineCommands(woozyctl: script.path, timeoutSeconds: timeout)
        let started = ProcessInfo.processInfo.systemUptime
        let outcome = await engine.resolveConfirmation(id: "cfm_stubborn", approve: true)
        let elapsed = ProcessInfo.processInfo.systemUptime - started

        guard case .failure(let message) = outcome else {
            return XCTFail("Expected timeout failure, got \(outcome)")
        }
        XCTAssertTrue(message.contains("too long"), message)
        XCTAssertLessThan(elapsed, timeout + EngineCommands.killGraceSeconds(for: timeout) + 1.5,
                          "Timed-out stubborn command must return promptly after SIGKILL escalation")

        // Verify both the stubborn child and its sleeping grandchild are dead.
        if let raw = try? Data(contentsOf: pidsFile),
           let info = try? JSONSerialization.jsonObject(with: raw) as? [String: Int] {
            // Brief settle window for kernel process teardown after SIGKILL.
            usleep(100_000)
            if let parentPID = info["parent"] {
                XCTAssertNotEqual(kill(pid_t(parentPID), 0), 0, "Stubborn parent process must be terminated")
            }
            if let childPID = info["child"] {
                XCTAssertNotEqual(kill(pid_t(childPID), 0), 0, "Grandchild process must be terminated via process group SIGKILL")
            }
        } else {
            XCTFail("Expected stubborn script to record its PIDs before timing out")
        }
    }
    #endif
}
