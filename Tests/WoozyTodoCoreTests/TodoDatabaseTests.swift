// Tests lane queries, no limit on Today, accept, dismiss, complete, undo, add, audit logs and locking on temp DB copies.
import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import WoozyTodoCore

final class LaneTests: CopyTestCase {
    func testLanesFollowTheContract() throws {
        let ids = TestDB.seedTasks(url)
        TestDB.exec(url, "UPDATE tasks SET is_focus = 1 WHERE id = \(ids["T-later-1"]!)")
        let snapshot = try db.loadSnapshot()

        // Today: section today, open only, hard-capped to 3 on display; blocked tasks stay in Today.
        XCTAssertEqual(snapshot.openTodayCount, 3)
        XCTAssertEqual(Set(snapshot.today.map(\.title)), ["T-today-1", "T-today-2", "T-today-blocked"])
        XCTAssertEqual(snapshot.today.first?.title, "T-today-1", "high priority sorts first")
        XCTAssertFalse(snapshot.today.map(\.title).contains("T-done-today"))

        // Waiting: blocked_reason non-empty and not in Today.
        let waiting = Set(snapshot.waiting.map(\.title))
        XCTAssertTrue(waiting.contains("T-waiting-1"))
        XCTAssertFalse(waiting.contains("T-today-blocked"))
        XCTAssertFalse(waiting.contains("T-later-blank-block"), "whitespace-only blocked_reason is not waiting")

        // Later: everything else open; is_focus is irrelevant.
        let later = Set(snapshot.later.map(\.title))
        XCTAssertTrue(later.isSuperset(of: ["T-later-1", "T-later-2", "T-later-blank-block"]))
        XCTAssertTrue(later.isDisjoint(with: waiting))
        XCTAssertTrue(later.isDisjoint(with: Set(snapshot.today.map(\.title))))
        XCTAssertTrue(snapshot.later.allSatisfy { $0.status == "todo" || $0.status == "in_progress" })

        // Every open task lands in exactly one lane.
        let open = TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE status IN ('todo','in_progress')")
        XCTAssertEqual(snapshot.openTodayCount + snapshot.waiting.count + snapshot.later.count, open)
    }

    func testATaskWaitingOnAnotherStaysOffTheListUntilThatOneIsDone() throws {
        let ids = TestDB.seedTasks(url)
        let first = ids["T-later-1"]!, second = ids["T-later-2"]!
        TestDB.exec(url, "INSERT INTO task_dependencies (task_id, dependency_task_id) VALUES (\(second), \(first))")
        TestDB.exec(url, "UPDATE tasks SET status = 'todo' WHERE id = \(second)")
        var snapshot = try db.loadSnapshot()
        XCTAssertTrue(snapshot.later.map(\.title).contains("T-later-1"))
        XCTAssertFalse(snapshot.later.map(\.title).contains("T-later-2"), "it can't start yet")
        XCTAssertTrue(snapshot.openTaskIDs.contains(second), "still an open task, only not listed")

        // Started, or put in Today by hand, is his call: it shows.
        TestDB.exec(url, "UPDATE tasks SET status = 'in_progress' WHERE id = \(second)")
        XCTAssertTrue(try db.loadSnapshot().later.map(\.title).contains("T-later-2"))
        TestDB.exec(url, "UPDATE tasks SET status = 'todo', section = 'today' WHERE id = \(second)")
        XCTAssertTrue(try db.loadSnapshot().today.map(\.title).contains("T-later-2"))

        // Once what it waits on is done, it is back on the list.
        TestDB.exec(url, "UPDATE tasks SET section = 'this_week' WHERE id = \(second)")
        TestDB.exec(url, "UPDATE tasks SET status = 'done' WHERE id = \(first)")
        snapshot = try db.loadSnapshot()
        XCTAssertTrue(snapshot.later.map(\.title).contains("T-later-2"))
    }

    func testEveryTodayTaskShowsWhenDataHasMoreThanThree() throws {
        TestDB.seedTasks(url)
        TestDB.exec(url, "INSERT INTO tasks (title, status, section) VALUES ('T-extra', 'todo', 'today')")
        let snapshot = try db.loadSnapshot()
        XCTAssertEqual(snapshot.today.count, 4)
        XCTAssertEqual(snapshot.openTodayCount, 4)
    }

    func testDoneTodayUsesSydneyDay() throws {
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = sydney
        // 2026-11-03 12:00 Sydney (AEDT, UTC+11) is 2026-11-03 01:00 UTC.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 12))!
        // The copy is real data, so it can hold real tasks done on this very day.
        TestDB.exec(url, "UPDATE tasks SET section = 'this_week' WHERE status = 'done' AND section = 'today'")
        TestDB.exec(url, """
        INSERT INTO tasks (title, status, section, completed_at) VALUES
          ('D-after-midnight-sydney', 'done', 'today', '2026-11-02 14:30:00'),
          ('D-before-midnight-sydney', 'done', 'today', '2026-11-02 12:30:00'),
          ('D-not-today-section', 'done', 'this_week', '2026-11-03 00:30:00');
        """)
        XCTAssertEqual(try db.loadSnapshot(now: now).doneToday, 1)
    }

    func testSuggestionsQueueOrderingAndLimit() throws {
        TestDB.insertSuggestion(url, title: "maybe-high", classification: "maybe", priority: 99)
        TestDB.insertSuggestion(url, title: "new-low", classification: "new", priority: 10)
        TestDB.insertSuggestion(url, title: "new-high", classification: "new", priority: 90)
        TestDB.insertSuggestion(url, title: "stale", classification: "maybe", priority: 80, isCurrent: 0)
        TestDB.insertSuggestion(url, title: "dismissed", state: "dismissed")
        TestDB.insertSuggestion(url, title: "other-source", source: "gmail")
        for index in 0..<4 { TestDB.insertSuggestion(url, title: "filler-\(index)", classification: "maybe", priority: index) }
        let snapshot = try db.loadSnapshot()
        XCTAssertEqual(snapshot.suggestions.prefix(3).map(\.title), ["new-high", "new-low", "maybe-high"])
        XCTAssertEqual(snapshot.suggestions.count, 5)
        XCTAssertEqual(snapshot.suggestionsMore, 2)
        XCTAssertEqual(snapshot.newSuggestionCount, 7)
        let titles = snapshot.suggestions.map(\.title)
        XCTAssertFalse(titles.contains("stale") || titles.contains("dismissed") || titles.contains("other-source"))
    }

    func testSuggestionLabelsOnlyExposeWebLinks() throws {
        TestDB.insertSuggestion(url, title: "good", labels: #"{"origin":"gmail","url":"https://mail.google.com/x","due_date":"2026-11-10","project":"General"}"#)
        TestDB.insertSuggestion(url, title: "js", labels: #"{"url":"javascript:alert(1)","due_date":"not-a-date"}"#)
        TestDB.insertSuggestion(url, title: "file", labels: #"{"url":"file:///etc/passwd"}"#)
        TestDB.insertSuggestion(url, title: "array", labels: "[]")
        let byTitle = Dictionary(uniqueKeysWithValues: try db.loadSnapshot().suggestions.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["good"]?.url?.absoluteString, "https://mail.google.com/x")
        XCTAssertEqual(byTitle["good"]?.dueDate, "2026-11-10")
        XCTAssertNil(byTitle["js"]?.url)
        XCTAssertNil(byTitle["js"]?.dueDate)
        XCTAssertNil(byTitle["file"]?.url)
        XCTAssertNil(byTitle["array"]?.url)
    }

    func testLockedDatabaseReportsBusy() throws {
        // In WAL a writer's lock doesn't stop a reader, so the read half would pass or fail with the copy's journal mode. A database made by
        // createIfMissing is WAL; the owner's copy isn't. Rollback mode on this copy holds the lock against both reads and writes.
        TestDB.exec(url, "PRAGMA journal_mode=DELETE")
        XCTAssertEqual(TestDB.scalar(url, "PRAGMA journal_mode"), "delete")
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(TodoPlatformPaths.nativePath(for: url), &other, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        defer { sqlite3_exec(other, "ROLLBACK", nil, nil, nil) }
        XCTAssertThrowsError(try db.loadSnapshot()) { XCTAssertEqual($0 as? TodoError, .busy) }
        XCTAssertThrowsError(try db.addTask(title: "while locked")) { XCTAssertEqual($0 as? TodoError, .busy) }
    }

    func testFingerprintChangesAfterAWrite() throws {
        let before = db.fingerprint()
        Thread.sleep(forTimeInterval: 0.05)
        try db.addTask(title: "fingerprint probe")
        XCTAssertNotEqual(before, db.fingerprint())
    }

    func testCleanWALReadWithBeginDeferredLeavesNoStrayShm() throws {
        // Put the DB in WAL mode, write a task, checkpoint & close cleanly so -wal/-shm are gone,
        // then verify loadSnapshot and loadTodayTasks read cleanly via immutable=1 + BEGIN DEFERRED.
        TestDB.exec(url, "PRAGMA journal_mode=WAL")
        _ = try db.addTask(title: "WAL immutable probe", toToday: true)
        TestDB.exec(url, "PRAGMA wal_checkpoint(TRUNCATE)")
        let basePath = TodoPlatformPaths.nativePath(for: url)
        try? FileManager.default.removeItem(atPath: basePath + "-wal")
        try? FileManager.default.removeItem(atPath: basePath + "-shm")

        let snapshot = try db.loadSnapshot()
        XCTAssertTrue(snapshot.today.contains { $0.title == "WAL immutable probe" })
        let today = try db.loadTodayTasks()
        XCTAssertTrue(today.contains { $0.title == "WAL immutable probe" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: basePath + "-shm"))
    }
}

final class WriteTests: CopyTestCase {
    func testAddDefaultsToThisWeekWithContextAndAuditLog() throws {
        let id = try db.addTask(title: "  Buy printer ink \n")
        let row = TestDB.query(url, "SELECT title, section, status, context, priority, assigned_to, is_focus FROM tasks WHERE id = \(id)")[0]
        XCTAssertEqual(row, ["Buy printer ink", "this_week", "todo", "woozy-todo", "medium", "me", "0"])
        let log = logs(for: id)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0][0], "created")
        XCTAssertNil(log[0][1])
        XCTAssertEqual(log[0][2], "todo")
        XCTAssertTrue(try db.loadSnapshot().later.contains { $0.id == id })
    }

    func testAddToTodayAndRejections() throws {
        let id = try db.addTask(title: "Straight to today", toToday: true)
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(id)"), "today")
        XCTAssertThrowsError(try db.addTask(title: "x")) { XCTAssertEqual($0 as? TodoError, .invalidTitle) }
        XCTAssertThrowsError(try db.addTask(title: "   ")) { XCTAssertEqual($0 as? TodoError, .invalidTitle) }
        XCTAssertThrowsError(try db.addTask(title: "straight TO today")) { XCTAssertEqual($0 as? TodoError, .duplicateOpenTask(id)) }
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM task_logs WHERE task_id != \(id) AND note LIKE 'Created from the Woozy Todo%'"), 0)
    }

    func testMoveAndAddToTodayNeverRefuseForBeingFull() throws {
        let ids = TestDB.seedTasks(url)
        // Seed leaves 3 open in Today (two plain, one blocked). Bring it to 5.
        TestDB.exec(url, "INSERT INTO tasks (title, status, section) VALUES ('T-extra-1', 'todo', 'today'), ('T-extra-2', 'todo', 'today')")
        let openToday = "SELECT COUNT(*) FROM tasks WHERE section = 'today' AND status IN ('todo', 'in_progress')"
        XCTAssertEqual(TestDB.count(url, openToday), 5)

        try db.moveToToday(taskID: ids["T-later-1"]!)
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(ids["T-later-1"]!)"), "today")
        XCTAssertEqual(logs(for: ids["T-later-1"]!).map { $0[0] }, ["section_changed"])
        let added = try db.addTask(title: "Seventh thing", toToday: true)
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(added)"), "today")
        XCTAssertEqual(TestDB.count(url, openToday), 7)
        XCTAssertEqual(try db.loadSnapshot().openTodayCount, 7)

        // Moving one out changes only its section.
        try db.moveOutOfToday(taskID: ids["T-today-2"]!)
        XCTAssertEqual(TestDB.query(url, "SELECT section, status, title FROM tasks WHERE id = \(ids["T-today-2"]!)")[0],
                       ["this_week", "todo", "T-today-2"])
        XCTAssertEqual(logs(for: ids["T-today-2"]!).map { $0[0] }, ["section_changed"])
    }

    func testCompleteSetsFieldsAndLogsOnce() throws {
        let ids = TestDB.seedTasks(url)
        let id = ids["T-today-1"]!
        let previous = try db.complete(taskID: id)
        XCTAssertEqual(previous, "todo")
        let row = TestDB.query(url, "SELECT status, completed_by, completed_at IS NOT NULL, section FROM tasks WHERE id = \(id)")[0]
        XCTAssertEqual(row, ["done", "woozy-todo", "1", "today"])
        let log = logs(for: id)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0][0], "completed")
        XCTAssertEqual(log[0][1], "todo")
        XCTAssertEqual(log[0][2], "done")
        let snapshot = try db.loadSnapshot()
        XCTAssertEqual(snapshot.doneToday, 1)
        XCTAssertEqual(snapshot.todayTotal, 3)
        XCTAssertFalse(snapshot.today.contains { $0.id == id })
        XCTAssertThrowsError(try db.complete(taskID: id)) { XCTAssertEqual($0 as? TodoError, .taskNotOpen) }
        XCTAssertThrowsError(try db.complete(taskID: 999_999)) { XCTAssertEqual($0 as? TodoError, .taskNotFound) }
        XCTAssertEqual(logs(for: id).count, 1)
    }

    func testUndoRestoresStatusAndRefusesForeignCompletions() throws {
        let ids = TestDB.seedTasks(url)
        let id = ids["T-later-2"]!  // in_progress
        let previous = try db.complete(taskID: id)
        XCTAssertEqual(previous, "in_progress")
        try db.undoComplete(taskID: id, restoringStatus: previous)
        XCTAssertEqual(TestDB.query(url, "SELECT status, completed_at, completed_by FROM tasks WHERE id = \(id)")[0],
                       ["in_progress", nil, nil])
        XCTAssertEqual(logs(for: id).map { $0[0] }, ["completed", "uncompleted"])
        XCTAssertThrowsError(try db.undoComplete(taskID: id)) { XCTAssertEqual($0 as? TodoError, .undoNotAllowed) }

        let other = ids["T-today-2"]!
        TestDB.exec(url, "UPDATE tasks SET status = 'done', completed_by = 'chat-task', completed_at = datetime('now') WHERE id = \(other)")
        XCTAssertThrowsError(try db.undoComplete(taskID: other)) { XCTAssertEqual($0 as? TodoError, .undoNotAllowed) }
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(other)"), "done")
        XCTAssertEqual(logs(for: other).count, 0)
    }

    func testUndoPutsATaskBackInTodayWhateverHasFilledItSince() throws {
        let ids = TestDB.seedTasks(url)
        let openToday = "SELECT COUNT(*) FROM tasks WHERE section = 'today' AND status IN ('todo', 'in_progress')"
        XCTAssertEqual(TestDB.count(url, openToday), 3)

        let first = ids["T-today-1"]!
        _ = try db.complete(taskID: first)
        try db.moveToToday(taskID: ids["T-later-1"]!)
        try db.moveToToday(taskID: ids["T-later-2"]!)
        XCTAssertEqual(TestDB.count(url, openToday), 4)
        try db.undoComplete(taskID: first)
        XCTAssertEqual(TestDB.query(url, "SELECT status, section FROM tasks WHERE id = \(first)")[0], ["todo", "today"])
        XCTAssertEqual(TestDB.count(url, openToday), 5)
        XCTAssertEqual(logs(for: first).map { $0[0] }, ["completed", "uncompleted"])
    }

    func testAcceptPromotesSuggestionToThisWeekTask() throws {
        TestDB.insertSuggestion(url, title: "Reply to Alex about the quote", priority: 80, sender: "Email from Alex Example",
                                labels: #"{"origin":"gmail","url":"https://mail.google.com/u/0/#inbox/abc","due_date":"2099-11-07","project":"general"}"#)
        let suggestion = try db.loadSnapshot().suggestions[0]
        let taskID = try db.accept(suggestionID: suggestion.id)

        let task = TestDB.query(url, "SELECT title, section, status, context, priority, due_date, project_id, description FROM tasks WHERE id = \(taskID)")[0]
        XCTAssertEqual(Array(task[0..<6]), ["Reply to Alex about the quote", "this_week", "todo", "woozy-todo", "high", "2099-11-07"])
        XCTAssertEqual(task[6], TestDB.scalar(url, "SELECT id FROM projects WHERE name = 'General'"))
        XCTAssertTrue(task[7]?.contains("Email from Alex Example") == true)
        let intake = TestDB.query(url, "SELECT state, linked_task_id FROM automation_intake WHERE id = \(suggestion.id)")[0]
        XCTAssertEqual(intake, ["promoted", String(taskID)])
        XCTAssertEqual(logs(for: taskID).map { $0[0] }, ["created"])
        XCTAssertTrue(try db.loadSnapshot().suggestions.isEmpty)
        XCTAssertTrue(try db.loadSnapshot().later.contains { $0.id == taskID })
        XCTAssertThrowsError(try db.accept(suggestionID: suggestion.id)) { XCTAssertEqual($0 as? TodoError, .suggestionGone) }
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE title = 'Reply to Alex about the quote'"), 1)
    }

    func testAcceptLinksToExistingOpenTaskInsteadOfDuplicating() throws {
        let ids = TestDB.seedTasks(url)
        TestDB.insertSuggestion(url, title: "t-later-1")
        let suggestion = try db.loadSnapshot().suggestions[0]
        let taskID = try db.accept(suggestionID: suggestion.id)
        XCTAssertEqual(taskID, ids["T-later-1"])
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE lower(title) = 't-later-1'"), 1)
        XCTAssertEqual(logs(for: taskID).map { $0[0] }, ["suggestion_linked"])
        XCTAssertEqual(TestDB.scalar(url, "SELECT state FROM automation_intake WHERE id = \(suggestion.id)"), "promoted")
    }

    func testDismissIsFinalAndCreatesNoTask() throws {
        TestDB.insertSuggestion(url, title: "Not for me")
        let tasksBefore = TestDB.count(url, "SELECT COUNT(*) FROM tasks")
        let logsBefore = TestDB.count(url, "SELECT COUNT(*) FROM task_logs")
        let suggestion = try db.loadSnapshot().suggestions[0]
        try db.dismiss(suggestionID: suggestion.id)
        XCTAssertEqual(TestDB.scalar(url, "SELECT state FROM automation_intake WHERE id = \(suggestion.id)"), "dismissed")
        XCTAssertTrue(try db.loadSnapshot().suggestions.isEmpty)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks"), tasksBefore)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM task_logs"), logsBefore)
        XCTAssertThrowsError(try db.dismiss(suggestionID: suggestion.id)) { XCTAssertEqual($0 as? TodoError, .suggestionGone) }
        XCTAssertThrowsError(try db.accept(suggestionID: suggestion.id)) { XCTAssertEqual($0 as? TodoError, .suggestionGone) }
    }

    func testWritesNeverTouchNonTriageIntakeRows() throws {
        // Seeds its own row so the test also holds on an empty database.
        TestDB.exec(url, """
            INSERT INTO automation_intake (source, external_id, kind, title, state, first_seen_at, last_seen_at)
            VALUES ('gmail', 'test-non-triage-row', 'email', 'A plain email row', 'new', datetime('now'), datetime('now'))
            """)
        let gmailID = Int64(TestDB.scalar(url, "SELECT id FROM automation_intake WHERE source = 'gmail' AND external_id = 'test-non-triage-row'") ?? "0")!
        XCTAssertThrowsError(try db.dismiss(suggestionID: gmailID)) { XCTAssertEqual($0 as? TodoError, .suggestionGone) }
        XCTAssertThrowsError(try db.accept(suggestionID: gmailID)) { XCTAssertEqual($0 as? TodoError, .suggestionGone) }
        XCTAssertEqual(TestDB.scalar(url, "SELECT state FROM automation_intake WHERE id = \(gmailID)"), "new")
    }

    func testAuditLogRowCountsMatchWrites() throws {
        let ids = TestDB.seedTasks(url)
        let start = TestDB.count(url, "SELECT COUNT(*) FROM task_logs")
        _ = try db.addTask(title: "Audit add")                          // +1
        _ = try db.complete(taskID: ids["T-today-1"]!)                  // +1
        try db.undoComplete(taskID: ids["T-today-1"]!)                  // +1
        try db.moveOutOfToday(taskID: ids["T-today-2"]!)                // +1
        try db.moveToToday(taskID: ids["T-later-1"]!)                   // +1
        XCTAssertThrowsError(try db.addTask(title: "Audit add"))        // refused, +0
        XCTAssertThrowsError(try db.complete(taskID: 999_999))          // refused, +0
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM task_logs") - start, 5)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM task_logs WHERE note NOT LIKE '%Woozy Todo panel%' AND id > (SELECT MAX(id) - 5 FROM task_logs)"), 0)
    }

    func testReadsDoNotWrite() throws {
        let before = (TestDB.count(url, "SELECT COUNT(*) FROM tasks"), TestDB.count(url, "SELECT COUNT(*) FROM task_logs"),
                      TestDB.scalar(url, "SELECT MAX(updated_at) FROM tasks"))
        _ = try db.loadSnapshot()
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks"), before.0)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM task_logs"), before.1)
        XCTAssertEqual(TestDB.scalar(url, "SELECT MAX(updated_at) FROM tasks"), before.2)
    }
}

final class PanelWriteTests: CopyTestCase {
    func testAcceptToTodayWithFiveAlreadyThere() throws {
        TestDB.seedTasks(url)
        TestDB.exec(url, "INSERT INTO tasks (title, status, section) VALUES ('T-extra-1', 'todo', 'today'), ('T-extra-2', 'todo', 'today')")
        TestDB.insertSuggestion(url, title: "Sixth suggestion")
        let id = try db.loadSnapshot().suggestions[0].id
        let taskID = try db.accept(suggestionID: id, toToday: true)
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(taskID)"), "today")
        XCTAssertEqual(TestDB.scalar(url, "SELECT state FROM automation_intake WHERE id = \(id)"), "promoted")
    }

    func testMoveToTodayReturnsPreviousSectionAndUndoRestoresIt() throws {
        let ids = TestDB.seedTasks(url)
        TestDB.exec(url, "UPDATE tasks SET section = 'upcoming' WHERE id = \(ids["T-today-1"]!); DELETE FROM tasks WHERE title = 'T-today-2';")
        let id = ids["T-today-1"]!
        let previous = try db.moveToToday(taskID: id)
        XCTAssertEqual(previous, "upcoming")
        try db.moveOutOfToday(taskID: id, toSection: previous)
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(id)"), "upcoming")
    }

    func testSnapshotCarriesWhyFieldsAndHTTPSOriginOnly() throws {
        TestDB.insertSuggestion(url, title: "Linked one", sender: "Email from Alex Example", labels: #"{"url":"https://mail.google.com/x"}"#)
        TestDB.insertSuggestion(url, title: "Linked two", sender: "Email from Sam", labels: #"{"url":"http://example.com/x"}"#)
        let suggestions = try db.loadSnapshot().suggestions
        let one = suggestions.first { $0.title == "Linked one" }!
        let two = suggestions.first { $0.title == "Linked two" }!
        XCTAssertNil(two.url, "plain http isn’t opened")
        let firstTask = try db.accept(suggestionID: one.id)
        let secondTask = try db.accept(suggestionID: two.id)
        let snapshot = try db.loadSnapshot()
        let first = snapshot.later.first { $0.id == firstTask }
        XCTAssertEqual(first?.originSender, "Email from Alex Example")
        XCTAssertEqual(first?.originURL?.absoluteString, "https://mail.google.com/x")
        XCTAssertEqual(first?.context, "woozy-todo")
        XCTAssertNil(snapshot.later.first { $0.id == secondTask }?.originURL)
    }

    func testDueWithinWindowExcludesTodayAndFarDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 12))!
        TestDB.exec(url, """
        INSERT INTO tasks (title, status, section, due_date) VALUES
          ('D-late', 'todo', 'this_week', '2026-11-01'),
          ('D-soon', 'todo', 'upcoming', '2026-11-17'),
          ('D-far', 'todo', 'upcoming', '2026-11-18'),
          ('D-in-today', 'todo', 'today', '2026-11-04'),
          ('D-bad', 'todo', 'upcoming', 'soon');
        """)
        let snapshot = try db.loadSnapshot(now: now)
        // D-late's day has passed, so it shows in Today by its date, and isn't listed a second time here.
        XCTAssertEqual(snapshot.dueSoon.filter { $0.title.hasPrefix("D-") }.map(\.title), ["D-soon"])
        XCTAssertTrue(snapshot.today.contains { $0.title == "D-late" })
        // Kept out of Today, it's back in the Due list.
        TestDB.exec(url, "INSERT INTO task_logs (task_id, action, created_at) SELECT id, '\(TodoDatabase.keptOutAction)', '2026-11-03 01:00:00' FROM tasks WHERE title = 'D-late'")
        XCTAssertEqual(try db.loadSnapshot(now: now).dueSoon.filter { $0.title.hasPrefix("D-") }.map(\.title), ["D-late", "D-soon"])
    }
}
