// Tests what Return and the add buttons do on a real database copy: Today whatever it already holds, Later when the date is later, and the words that say so.
import Foundation
import SQLite3
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

/// A plain read of the file, outside the code under test.
private func rows(_ url: URL, _ sql: String) -> [[String?]] {
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_close(db) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
    defer { sqlite3_finalize(statement) }
    var found: [[String?]] = []
    while sqlite3_step(statement) == SQLITE_ROW {
        found.append((0..<sqlite3_column_count(statement)).map { index in sqlite3_column_text(statement, index).map { String(cString: $0) } })
    }
    return found
}

@MainActor
final class ReturnAddsToTodayTests: XCTestCase {
    private var copy: URL!
    private var database: TodoDatabase!
    private var model: PanelModel!

    override func setUp() async throws {
        copy = try Self.emptyCopy()
        database = TodoDatabase(url: copy)
        model = PanelModel(service: TodoService(database: database), planSource: NoPlan())
        await model.refresh()
    }

    /// A consistent copy through SQLite itself, so a -wal beside the master can't leave it half-written. The master is only opened read-only.
    private static func emptyCopy() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-return-\(UUID().uuidString)")
        let copy = dir.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: copy)
        let database = TodoDatabase(url: copy)
        for task in try database.loadSnapshot().today { try database.moveOutOfToday(taskID: task.id) }
        return copy
    }

    private func saved(_ title: String) async throws -> PanelSnapshot {
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(30))
            let snapshot = try database.loadSnapshot()
            if (snapshot.today + snapshot.later).contains(where: { $0.title == title }), !model.captureBusy { return snapshot }
        }
        XCTFail("\(title) was never saved")
        return try database.loadSnapshot()
    }

    /// Types it and presses Return, as the key router does.
    @discardableResult
    private func press(_ text: String, savedAs title: String? = nil) async throws -> PanelSnapshot {
        await model.refresh()
        model.draft = text
        model.submitFromReturn()
        let snapshot = try await saved(title ?? text)
        await model.refresh()
        return snapshot
    }

    private func click(_ text: String, today: Bool, savedAs title: String) async throws -> PanelSnapshot {
        await model.refresh()
        model.draft = text
        model.submitCapture(toToday: today)
        let snapshot = try await saved(title)
        await model.refresh()
        return snapshot
    }

    private func saturdayISO() -> String {
        let calendar = sydneyCalendar()
        let today = calendar.startOfDay(for: Date())
        return isoDay(calendar.date(byAdding: .day, value: (7 - calendar.component(.weekday, from: today) + 7) % 7, to: today)!)
    }

    private func iso(_ offset: Int) -> String {
        let calendar = sydneyCalendar()
        return isoDay(calendar.date(byAdding: .day, value: offset, to: Date())!)
    }

    private func row(_ title: String) -> [String?]? {
        rows(copy, "SELECT section, due_date, due_time, context FROM tasks WHERE title = '\(title)' AND status = 'todo'").first
    }

    // MARK: Return

    func testEveryReturnGoesToTodayIncludingTheFifth() async throws {
        let titles = ["Return one", "Return two", "Return three", "Return four", "Return five"]
        for title in titles {
            let snapshot = try await press(title)
            XCTAssertTrue(snapshot.today.contains { $0.title == title }, "\(title) belongs in Today")
        }
        XCTAssertEqual(model.content.today.filter { $0.task.title.hasPrefix("Return ") }.count, 5)
        XCTAssertEqual(model.displayToday.count, 5, "every row is on show")
        XCTAssertEqual(rows(copy, "SELECT COUNT(*) FROM tasks WHERE title = 'Return five' AND section = 'today'")[0][0], "1")
    }

    func testTheHintSaysWhereReturnGoes() async throws {
        model.draft = "Something"
        XCTAssertEqual(model.hint, "Return adds to Today. Shift-Return puts it on the sticky, as typed.")
        XCTAssertTrue(model.returnGoesToToday)
    }

    // MARK: Dates through the model

    func testALaterDateGoesToLaterOnReturnAndSaysSo() async throws {
        model.draft = "Book the venue in 3 days"
        XCTAssertEqual(model.hint, "Return adds to Later, as it isn\u{2019}t due today. Shift-Return puts it on the sticky, as typed.")
        XCTAssertFalse(model.returnGoesToToday)
        XCTAssertNotNil(model.draftDueLine)

        let snapshot = try await press("Book the venue in 3 days", savedAs: "Book the venue")
        XCTAssertTrue(snapshot.later.contains { $0.title == "Book the venue" })
        XCTAssertFalse(snapshot.today.contains { $0.title == "Book the venue" })
        XCTAssertEqual(row("Book the venue"), ["this_week", iso(3), nil, "woozy-todo"])
        XCTAssertEqual(rows(copy, "SELECT COUNT(*) FROM task_logs l JOIN tasks t ON t.id = l.task_id WHERE t.title = 'Book the venue' AND l.action = 'created'")[0][0], "1")
        XCTAssertEqual(model.draft, "", "the field clears on success")
        for _ in 0..<100 where model.activeConfirmation == nil { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(model.activeConfirmation, .added(to: "Later, " + dueLabel(date: iso(3), time: nil, now: Date(), clock: model.clock)!.lowercasedFirst))
    }

    func testOwnersSaturdayExample() async throws {
        try await press("xx for saturday", savedAs: "xx")
        let saved = try XCTUnwrap(row("xx"))
        XCTAssertEqual(saved[1], saturdayISO())
        // On a Saturday it's due today, so it's in Today. Any other day it's waiting in Later.
        XCTAssertEqual(saved[0], iso(0) == saturdayISO() ? "today" : "this_week")
    }

    func testDueTodayGoesInTodayWithItsDateAndTime() async throws {
        let snapshot = try await press("Hand it in today at 11:59pm", savedAs: "Hand it in")
        XCTAssertTrue(snapshot.today.contains { $0.title == "Hand it in" })
        XCTAssertEqual(row("Hand it in"), ["today", iso(0), "23:59", "woozy-todo"])
    }

    func testDueTodayWithFiveInTodayGoesToTodayAndLeads() async throws {
        for title in ["Pick one", "Pick two", "Pick three", "Pick four", "Pick five"] { try await press(title) }
        model.draft = "Hand it in today"
        XCTAssertEqual(model.hint, "Return adds to Today. Shift-Return puts it on the sticky, as typed.")
        let snapshot = try await press("Hand it in today", savedAs: "Hand it in")
        XCTAssertEqual(snapshot.today.first?.title, "Hand it in", "what's due leads")
        XCTAssertEqual(snapshot.today.count, 6)
        XCTAssertEqual(row("Hand it in")?[0], "today")
    }

    func testAddToTodayButtonKeepsTheDate() async throws {
        let snapshot = try await click("Book the venue in 3 days", today: true, savedAs: "Book the venue")
        XCTAssertTrue(snapshot.today.contains { $0.title == "Book the venue" })
        XCTAssertEqual(row("Book the venue"), ["today", iso(3), nil, "woozy-todo"])
    }

    func testAddToLaterButtonMeansLaterEvenWhenDueToday() async throws {
        let snapshot = try await click("Hand it in today", today: false, savedAs: "Hand it in")
        XCTAssertTrue(snapshot.later.contains { $0.title == "Hand it in" })
        XCTAssertFalse(snapshot.today.contains { $0.title == "Hand it in" })
        XCTAssertEqual(row("Hand it in")?[1], iso(0))
    }

    func testKeepAsTypedSavesTheWordsWithNoDate() async throws {
        model.draft = "Call Bob on friday"
        XCTAssertNotNil(model.draftDueLine)
        model.keepDraftAsTyped()
        XCTAssertNil(model.draftDueLine)
        XCTAssertTrue(model.draftDateIsKeptOff)
        XCTAssertEqual(model.hint, "Return adds to Today. Shift-Return puts it on the sticky, as typed.")
        model.useDraftDate()
        XCTAssertNotNil(model.draftDueLine)
        model.keepDraftAsTyped()
        // Editing it means reading it afresh.
        model.draft = "Call Bob on friday!"
        XCTAssertNotNil(model.draftDueLine)
        model.keepDraftAsTyped()
        model.submitFromReturn()
        _ = try await saved("Call Bob on friday!")
        XCTAssertEqual(row("Call Bob on friday!")?[1], nil)
        XCTAssertNil(model.keptDraft, "it doesn't carry over to the next task")
    }

    func testAMisreadStaysAsTyped() async throws {
        model.draft = "fix the 8/11 bug"
        XCTAssertNil(model.draftDueLine)
        XCTAssertFalse(model.draftDateIsKeptOff)
        try await press("fix the 8/11 bug")
        XCTAssertEqual(row("fix the 8/11 bug")?[1], nil)
    }

    func testADuplicateIsCaughtOnTheCleanedTitle() async throws {
        try await press("Pay the rent tomorrow", savedAs: "Pay the rent")
        model.draft = "pay the rent friday"
        model.submitFromReturn()
        for _ in 0..<100 where !model.captureRejected { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertTrue(model.captureRejected)
        XCTAssertEqual(rows(copy, "SELECT COUNT(*) FROM tasks WHERE lower(title) = 'pay the rent' AND status = 'todo'")[0][0], "1")
    }

    func testADatedTaskInLaterIsOneThingInEverythingElse() async throws {
        try await press("Book the venue in 3 days", savedAs: "Book the venue")
        XCTAssertEqual(model.content.later.filter { $0.title == "Book the venue" }.count, 1)
        XCTAssertFalse(model.content.dueSoon.contains { $0.title == "Book the venue" }, "its date is on its Later row")
    }

    // MARK: A row in Today by its date

    private func addArrived(_ title: String) throws -> TodayRowContent {
        let id = try database.addTask(title: title, dueDate: iso(0))
        return TodayRowContent(task: TodoTask(id: id, title: title, section: "this_week", status: "todo", dueDate: iso(0)))
    }

    func testMoveToLaterKeepsItOutAndUndoBringsItBack() async throws {
        let arrived = try addArrived("Due and here")
        await model.refresh()
        XCTAssertEqual(model.content.today.first?.id, arrived.id)
        model.moveOutOfToday(arrived)
        for _ in 0..<100 where !(try database.loadSnapshot().keptOutOfToday.contains(arrived.id)) { try await Task.sleep(for: .milliseconds(30)) }
        await model.refresh()
        XCTAssertFalse(model.content.today.contains { $0.id == arrived.id })
        XCTAssertTrue(model.content.later.contains { $0.id == arrived.id })
        XCTAssertEqual(rows(copy, "SELECT section FROM tasks WHERE id = \(arrived.id)")[0][0], "this_week")

        model.undo(.today(arrived.id))
        for _ in 0..<100 where try database.loadSnapshot().keptOutOfToday.contains(arrived.id) { try await Task.sleep(for: .milliseconds(30)) }
        await model.refresh()
        XCTAssertTrue(model.content.today.contains { $0.id == arrived.id })
        XCTAssertEqual(rows(copy, "SELECT section FROM tasks WHERE id = \(arrived.id)")[0][0], "this_week", "it was never a pick, and an undo doesn't make it one")
    }

    func testCompletingARowInTodayByDate() async throws {
        let arrived = try addArrived("Due and done")
        await model.refresh()
        let row = try XCTUnwrap(model.content.today.first { $0.id == arrived.id })
        model.complete(row)
        for _ in 0..<100 where rows(copy, "SELECT status FROM tasks WHERE id = \(arrived.id)")[0][0] != "done" { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(rows(copy, "SELECT status, completed_by FROM tasks WHERE id = \(arrived.id)")[0], ["done", "woozy-todo"])
    }

    func testMovingFromLaterWithFiveInTodayWorks() async throws {
        for index in 0..<3 { _ = try addArrived("Due \(index)") }
        for index in 0..<2 { _ = try database.addTask(title: "Pick \(index)", toToday: true) }
        await model.refresh()
        XCTAssertEqual(model.content.today.count, 5)
        let later = try database.addTask(title: "Waiting its turn")
        await model.refresh()
        let task = try XCTUnwrap(model.content.later.first { $0.id == later })
        model.moveLaterToToday(task)
        for _ in 0..<100 where rows(copy, "SELECT section FROM tasks WHERE id = \(later)")[0][0] != "today" { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertEqual(rows(copy, "SELECT section FROM tasks WHERE id = \(later)")[0][0], "today")
        await model.refresh()
        XCTAssertNil(model.inlineMessages[.later(later)])
        XCTAssertEqual(model.content.today.count, 6)
        XCTAssertEqual(model.displayToday.count, 6, "all of them display")
    }

    /// Run with the temp copy's path printed, so the rows can be read from outside.
    func testEndToEndRowsOnDisk() async throws {
        try await press("Book the venue for saturday at 5pm", savedAs: "Book the venue")
        try await press("Call Saturday Club")
        try await press("fix the 8/11 bug")
        try await press("Pay rent by friday or else", savedAs: "Pay rent or else")
        print("E2E_DB=\(copy.path)")
        XCTAssertEqual(row("Book the venue")?[1], saturdayISO())
        XCTAssertEqual(row("Book the venue")?[2], "17:00")
        XCTAssertEqual(row("Call Saturday Club")?[1], nil)
        XCTAssertEqual(row("fix the 8/11 bug")?[1], nil)
        XCTAssertNotNil(row("Pay rent or else")?[1])
    }
}
