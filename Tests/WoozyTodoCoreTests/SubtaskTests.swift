// Subtasks (docs/TODO-PANEL.md, Subtasks): the one-level rules, placing and counting, Tab routing, and the nest, un-nest and completion writes on a copy.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import XCTest
@testable import WoozyTodoCore

private func task(_ id: Int64, _ title: String = "", section: String = "today", due: String? = nil, parent: Int64? = nil,
                  status: String = "todo", blocked: String? = nil) -> TodoTask {
    TodoTask(id: id, title: title.isEmpty ? "Task \(id)" : title, section: section, status: status, dueDate: due, blockedReason: blocked, parentID: parent)
}

private func sydneyDay(_ offset: Int, from now: Date = Date()) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return isoDay(calendar.date(byAdding: .day, value: offset, to: now)!)
}

final class SubtaskRuleTests: XCTestCase {
    // 2 and 3 are subtasks of 1. 4 and 5 are ordinary.
    private let parents: [Int64: Int64] = [2: 1, 3: 1]

    func testNestingOntoAnOrdinaryTask() {
        XCTAssertEqual(nestDecision(task: 4, onto: 5, parentOf: parents), .nest(under: 5))
        XCTAssertEqual(nestDecision(task: 4, onto: 1, parentOf: parents), .nest(under: 1))
    }

    func testADropOnASubtaskGoesUnderItsParent() {
        XCTAssertEqual(nestDecision(task: 4, onto: 2, parentOf: parents), .nest(under: 1))
    }

    func testRefusals() {
        XCTAssertEqual(nestDecision(task: 4, onto: 4, parentOf: parents), .refused(.itself))
        XCTAssertEqual(nestDecision(task: 1, onto: 2, parentOf: parents), .refused(.ownSubtask))
        XCTAssertEqual(nestDecision(task: 1, onto: 5, parentOf: parents), .refused(.hasSubtasks))
        XCTAssertEqual(nestDecision(task: 2, onto: 3, parentOf: parents), .refused(.alreadyThere), "a sibling resolves to the parent it already has")
        XCTAssertEqual(nestDecision(task: 2, onto: 1, parentOf: parents), .refused(.alreadyThere))
        XCTAssertEqual(nestDecision(task: 2, onto: 5, parentOf: parents), .nest(under: 5), "a subtask can move to another parent")
        for reason in [NestRefusal.itself, .ownSubtask, .hasSubtasks, .alreadyThere, .parentIsSubtask, .notSubtask, .nothingAbove] {
            XCTAssertFalse(reason.message.isEmpty)
            XCTAssertLessThan(reason.message.count, 60, "short enough for one line under a row")
        }
    }

    func testTabNestsUnderTheRowAbove() {
        let rows: [Int64] = [1, 2, 3, 4, 5]
        XCTAssertEqual(tabNestDecision(rows: rows, selected: 5, parentOf: parents), .nest(under: 4))
        XCTAssertEqual(tabNestDecision(rows: rows, selected: 4, parentOf: parents), .nest(under: 1), "the row above is a subtask, so its parent")
        XCTAssertEqual(tabNestDecision(rows: rows, selected: 1, parentOf: parents), .refused(.nothingAbove))
        XCTAssertEqual(tabNestDecision(rows: rows, selected: 9, parentOf: parents), .refused(.nothingAbove))
    }

    func testOnlyOpenTopLevelParentsCount() {
        let open = [task(1), task(2, parent: 1), task(3, parent: 99), task(4, parent: 2), task(5, parent: 5)]
        // 3's parent is missing or closed, 4's parent is itself a subtask, and 5 points at itself: all ordinary.
        XCTAssertEqual(subtaskParents(open), [2: 1])
    }

    func testSubtasksGoToTheirParentsLane() {
        let now = Date()
        let arranged = arrangeSubtasks(today: [task(1), task(3, section: "today", parent: 10)],
                                       waiting: [task(4, section: "this_week", parent: 1, blocked: "Waiting on Sam")],
                                       later: [task(10, section: "this_week"), task(2, section: "this_week", parent: 1)], now: now)
        XCTAssertEqual(Set(arranged.today.map(\.id)), [1, 2, 4], "a Today parent pulls its subtasks in, wherever their own section is")
        XCTAssertEqual(Set(arranged.later.map(\.id)), [10, 3], "a pick that's a subtask of a Later task goes under it there")
        XCTAssertTrue(arranged.waiting.isEmpty)
        XCTAssertEqual(arranged.context, [:])
        XCTAssertEqual(arranged.parentOf, [2: 1, 3: 10, 4: 1])
    }

    func testADueSubtaskStaysInTodayUnderItsParentsTitle() {
        let now = Date()
        let arranged = arrangeSubtasks(today: [task(3, "Pay the deposit", section: "this_week", due: sydneyDay(0, from: now), parent: 10)],
                                       waiting: [], later: [task(10, "Organise the party", section: "this_week")], now: now)
        XCTAssertEqual(arranged.today.map(\.id), [3])
        XCTAssertEqual(arranged.context, [3: "Organise the party"])
        XCTAssertEqual(arranged.later.map(\.id), [10], "and isn't listed twice")
    }

    func testNestedOrderPutsSubtasksUnderTheirParent() {
        let ordered = nestedOrder([task(2, parent: 1), task(5), task(1), task(3, parent: 1), task(7, parent: 99)], parentOf: [2: 1, 3: 1, 7: 99])
        XCTAssertEqual(ordered.map(\.id), [5, 1, 2, 3, 7], "a subtask whose parent isn't in the lane keeps its own place")
    }

    func testCountsAreDoneTodayPlusOpen() {
        let counts = subtaskCounts(parentOf: [2: 1, 3: 1, 6: 5], doneToday: [1: 1, 8: 4])
        XCTAssertEqual(counts[1], SubtaskCount(done: 1, open: 2))
        XCTAssertEqual(counts[1]?.text, "1/3")
        XCTAssertEqual(counts[5]?.text, "0/1")
        XCTAssertNil(counts[8], "a parent with nothing open shows no count")
    }

    func testDoneStripWording() {
        XCTAssertEqual(doneOutcome("Pack", subtasks: 0), "Done: Pack")
        XCTAssertEqual(doneOutcome("Pack", subtasks: 1), "Done: Pack and 1 subtask")
        XCTAssertEqual(doneOutcome("Pack", subtasks: 2), "Done: Pack and 2 subtasks")
    }

    func testRowUnderAPoint() {
        let rows: [(key: String, frame: CGRect)] = [("a", CGRect(x: 0, y: 0, width: 400, height: 34)), ("b", CGRect(x: 0, y: 34, width: 400, height: 34))]
        XCTAssertEqual(rowUnder(CGPoint(x: 100, y: 40), in: rows), "b")
        XCTAssertNil(rowUnder(CGPoint(x: 100, y: 90), in: rows))
    }

    func testForDisplayKeepsTheParent() {
        XCTAssertEqual(task(2, "It's mine", parent: 1).forDisplay.parentID, 1)
    }

    func testTabAndShiftTabRouteOnlyOnAChosenRow() {
        let row = KeyContext(hasCursor: true)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab), row), .nestRow)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab, shift: true), row), .unnestRow)
        // The field keeps its own Tab while he's typing, and with no row chosen.
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab), KeyContext(fieldHasText: true, hasCursor: true)), .typing)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab), KeyContext()), .typing)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab), KeyContext(hasMarkedText: true, hasCursor: true)), .passThrough)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.tab, command: true), row), .passThrough, "Command-Tab is the system's")
    }
}

final class SubtaskMergeTests: XCTestCase {
    func testHeaderAndRingCountTopLevelTasksOnly() {
        // Midday, so the count is there whenever the suite runs: after 10 pm the pill drops "+1 more".
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let now = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        var snapshot = PanelSnapshot(today: [task(1, "Pack"), task(2, parent: 1), task(3, parent: 1), task(4, "Book")], doneToday: 1)
        snapshot.subtasksDoneToday = [1: 1]
        let content = merge(snapshot, .absent(.noFile), now: now)
        XCTAssertEqual(content.today.map(\.id), [1, 2, 3, 4])
        XCTAssertEqual(content.openTodayCount, 2)
        XCTAssertEqual(content.todayTotal, 3)
        XCTAssertEqual(content.subtaskCounts[1]?.text, "1/3")
        XCTAssertEqual(content.picksWanted, 1, "suggestions top up by tasks, not subtasks")
        let line = pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now)
        XCTAssertEqual(line?.progress, PillProgress(done: 1, total: 3))
        XCTAssertEqual(line?.trailing, "+1 more")
    }

    func testASubtaskCanBeTheWorkingTask() {
        let now = Date()
        let working = TodoTask(id: 2, title: "Print the passes", section: "this_week", status: "in_progress", startedAt: now.addingTimeInterval(-600), parentID: 1)
        let content = merge(PanelSnapshot(today: [task(1, "Pack"), working]), .absent(.noFile), now: now)
        let line = pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast)
        XCTAssertEqual(line?.kind, .working)
        XCTAssertEqual(line?.title, "Print the passes", "named by its own title")
        XCTAssertEqual(line?.progress?.total, 1)
    }

    func testADueSubtaskInTodayIsntCountedButIsShown() {
        let now = Date()
        let content = merge(PanelSnapshot(today: [task(3, section: "this_week", due: sydneyDay(0, from: now), parent: 10)], later: [task(10, "Party", section: "this_week")]),
                            .absent(.noFile), now: now)
        XCTAssertEqual(content.today.map(\.id), [3])
        XCTAssertEqual(content.subtaskContext[3], "Party")
        XCTAssertEqual(content.openTodayCount, 0)
        XCTAssertEqual(content.todayEmpty, .none, "a row is showing, so it isn't 'Nothing set'")
    }
}

final class SubtaskWriteTests: CopyTestCase {
    private func insert(_ title: String, section: String = "today", parent: Int64? = nil, status: String = "todo", recurring: String? = nil, due: String? = nil) -> Int64 {
        let parentSQL = parent.map(String.init) ?? "NULL"
        let rule = recurring.map { "'\($0)'" } ?? "NULL"
        let date = due.map { "'\($0)'" } ?? "NULL"
        TestDB.exec(url, "INSERT INTO tasks (title, status, priority, section, context, parent_id, recurring, due_date) VALUES ('\(title)', '\(status)', 'medium', '\(section)', 't', \(parentSQL), \(rule), \(date))")
        return Int64(TestDB.scalar(url, "SELECT MAX(id) FROM tasks") ?? "") ?? -1
    }

    private func parent(of id: Int64) -> String? { TestDB.scalar(url, "SELECT parent_id FROM tasks WHERE id = \(id)") }
    private func logCount() -> Int { TestDB.count(url, "SELECT COUNT(*) FROM task_logs") }

    func testNestChangesParentOnlyAndLogsIt() throws {
        let parentID = insert("Sub parent", due: "2026-12-01")
        let child = insert("Sub child", section: "this_week", due: "2026-12-03")
        let before = TestDB.query(url, "SELECT section, due_date, status, recurring FROM tasks WHERE id = \(child)")
        XCTAssertNil(try db.nest(taskID: child, under: parentID))
        XCTAssertEqual(parent(of: child), "\(parentID)")
        XCTAssertEqual(TestDB.query(url, "SELECT section, due_date, status, recurring FROM tasks WHERE id = \(child)"), before, "nothing else changes")
        XCTAssertEqual(logs(for: child).last, ["nested", "todo", "todo", "Made a subtask of #\(parentID)."])

        try db.undoNest(taskID: child, parentID: parentID, previousParentID: nil)
        XCTAssertNil(parent(of: child))
        XCTAssertEqual(logs(for: child).last, ["unnested", "todo", "todo", "No longer a subtask of #\(parentID)."])
    }

    func testUnnestAndItsUndo() throws {
        let parentID = insert("Sub parent")
        let child = insert("Sub child", parent: parentID)
        XCTAssertEqual(try db.unnest(taskID: child), parentID)
        XCTAssertNil(parent(of: child))
        XCTAssertEqual(logs(for: child).last, ["unnested", "todo", "todo", "No longer a subtask of #\(parentID)."])
        try db.undoUnnest(taskID: child, parentID: parentID)
        XCTAssertEqual(parent(of: child), "\(parentID)")
        XCTAssertEqual(logs(for: child).last?.first, "nested")
    }

    func testMovingBetweenParentsUndoesBackToTheFirst() throws {
        let first = insert("Sub first")
        let second = insert("Sub second")
        let child = insert("Sub child", parent: first)
        XCTAssertEqual(try db.nest(taskID: child, under: second), first)
        try db.undoNest(taskID: child, parentID: second, previousParentID: first)
        XCTAssertEqual(parent(of: child), "\(first)")
    }

    func testRefusalsWriteNothing() throws {
        let parentID = insert("Sub parent")
        let child = insert("Sub child", parent: parentID)
        let other = insert("Sub other")
        let closed = insert("Sub closed", status: "done")
        let logs = logCount()
        let rows = TestDB.query(url, "SELECT id, parent_id, updated_at FROM tasks ORDER BY id")
        XCTAssertThrowsError(try db.nest(taskID: other, under: other)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.itself)) }
        XCTAssertThrowsError(try db.nest(taskID: parentID, under: child)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.ownSubtask)) }
        XCTAssertThrowsError(try db.nest(taskID: other, under: child)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.parentIsSubtask)) }
        XCTAssertThrowsError(try db.nest(taskID: parentID, under: other)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.hasSubtasks)) }
        XCTAssertThrowsError(try db.nest(taskID: child, under: parentID)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.alreadyThere)) }
        XCTAssertThrowsError(try db.nest(taskID: other, under: closed)) { XCTAssertEqual($0 as? TodoError, .taskNotOpen) }
        XCTAssertThrowsError(try db.unnest(taskID: other)) { XCTAssertEqual($0 as? TodoError, .nestRefused(.notSubtask)) }
        XCTAssertThrowsError(try db.undoNest(taskID: other, parentID: parentID, previousParentID: nil)) { XCTAssertEqual($0 as? TodoError, .undoNotAllowed) }
        XCTAssertEqual(logCount(), logs)
        XCTAssertEqual(TestDB.query(url, "SELECT id, parent_id, updated_at FROM tasks ORDER BY id"), rows)
    }

    func testTickingAParentCompletesItsOpenSubtasksAndUndoRestoresThem() throws {
        let parentID = insert("Sub parent")
        let open = insert("Sub open", section: "this_week", parent: parentID)
        let started = insert("Sub started", parent: parentID, status: "in_progress")
        let finished = insert("Sub finished", parent: parentID, status: "done")
        let completion = try db.completeWithSubtasks(taskID: parentID)
        XCTAssertEqual(completion.previousStatus, "todo")
        XCTAssertEqual(completion.subtasks, [CompletedSubtask(id: open, previousStatus: "todo"), CompletedSubtask(id: started, previousStatus: "in_progress")])
        for id in [parentID, open, started] {
            XCTAssertEqual(TestDB.query(url, "SELECT status, completed_by FROM tasks WHERE id = \(id)").first, ["done", "woozy-todo"])
            XCTAssertEqual(logs(for: id).last?.first, "completed")
        }
        XCTAssertEqual(logs(for: open).last?[3], "Completed with its parent #\(parentID) from the Woozy Todo panel by explicit user action.")
        XCTAssertEqual(logs(for: finished).count, 0, "one already done is left alone")

        try db.undoComplete(taskID: parentID, restoringStatus: completion.previousStatus, subtasks: completion.subtasks)
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(parentID)"), "todo")
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(open)"), "todo")
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(started)"), "in_progress")
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(finished)"), "done")
        XCTAssertEqual(parent(of: open), "\(parentID)", "still its subtask")
    }

    func testTickingASubtaskCompletesOnlyIt() throws {
        let parentID = insert("Sub parent")
        let child = insert("Sub child", parent: parentID)
        let sibling = insert("Sub sibling", parent: parentID)
        XCTAssertEqual(try db.completeWithSubtasks(taskID: child).subtasks, [])
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(parentID)"), "todo")
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(sibling)"), "todo")
    }

    func testARepeatingParentRollsOverWithNoSubtasks() throws {
        let parentID = insert("Sub weekly", recurring: "weekly_mon", due: sydneyDay(0))
        let child = insert("Sub weekly child", parent: parentID)
        _ = try db.complete(taskID: parentID)
        let successor = Int64(TestDB.scalar(url, "SELECT id FROM tasks WHERE title = 'Sub weekly' AND status = 'todo'") ?? "")
        XCTAssertNotNil(successor)
        XCTAssertEqual(TestDB.count(url, "SELECT COUNT(*) FROM tasks WHERE parent_id = \(successor ?? -1)"), 0)
        XCTAssertNil(TestDB.scalar(url, "SELECT parent_id FROM tasks WHERE id = \(successor ?? -1)"))
        XCTAssertEqual(TestDB.scalar(url, "SELECT status FROM tasks WHERE id = \(child)"), "done")
    }

    func testTheSnapshotReadsParentsAndCountsOnlyTopLevelDone() throws {
        let parentID = insert("Sub parent")
        let child = insert("Sub child", section: "this_week", parent: parentID)
        let doneChild = insert("Sub done child", parent: parentID)
        let plain = insert("Sub plain")
        let before = try db.loadSnapshot().doneToday
        _ = try db.complete(taskID: doneChild)
        _ = try db.complete(taskID: plain)
        let snapshot = try db.loadSnapshot()
        XCTAssertEqual(snapshot.doneToday, before + 1, "the subtask counts in its parent's 1/3, not the day's")
        XCTAssertEqual(snapshot.subtasksDoneToday[parentID], 1)
        XCTAssertEqual((snapshot.today + snapshot.later).first { $0.id == child }?.parentID, parentID)
        XCTAssertEqual(merge(snapshot, .absent(.noFile), now: Date()).subtaskCounts[parentID]?.text, "1/2")
    }
}
