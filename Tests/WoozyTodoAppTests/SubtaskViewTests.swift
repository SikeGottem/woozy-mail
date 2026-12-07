// Subtasks in the panel on a database copy: indented rows, folding, Tab and Shift-Tab, dragging a row onto another, and ticking a parent.
import Foundation
import SQLite3
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

@MainActor
final class SubtaskViewTests: XCTestCase {
    private var copy: URL!
    private var database: TodoDatabase!
    private var model: PanelModel!
    private var defaults: UserDefaults!
    private let suite = "woozy-subtask-tests-\(UUID().uuidString)"
    private var ids: [String: Int64] = [:]

    override func setUp() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-subtasks-\(UUID().uuidString)")
        copy = dir.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: copy)
        database = TodoDatabase(url: copy)
        for task in try database.loadSnapshot().today { try database.moveOutOfToday(taskID: task.id) }
        exec("""
        INSERT INTO tasks (title, status, priority, section, context) VALUES ('Pack for the trip', 'todo', 'medium', 'today', 't');
        INSERT INTO tasks (title, status, priority, section, context) VALUES ('Book the venue', 'todo', 'medium', 'today', 't');
        INSERT INTO tasks (title, status, priority, section, context) VALUES ('Send the invoice', 'todo', 'medium', 'today', 't');
        """)
        for title in ["Pack for the trip", "Book the venue", "Send the invoice"] {
            ids[title] = Int64(scalar("SELECT id FROM tasks WHERE title = '\(title)'") ?? "")
        }
        exec("""
        INSERT INTO tasks (title, status, priority, section, context, parent_id) VALUES ('Print the passes', 'todo', 'medium', 'this_week', 't', \(ids["Pack for the trip"]!));
        INSERT INTO tasks (title, status, priority, section, context, parent_id) VALUES ('Charge the camera', 'todo', 'medium', 'today', 't', \(ids["Pack for the trip"]!));
        """)
        for title in ["Print the passes", "Charge the camera"] { ids[title] = Int64(scalar("SELECT id FROM tasks WHERE title = '\(title)'") ?? "") }
        defaults = UserDefaults(suiteName: suite)
        model = PanelModel(service: TodoService(database: database), planSource: NoPlan())
        model.preferences = defaults
        model.form = .panel
        model.bodyHeight = 600
        await model.refresh()
    }

    override func tearDown() async throws {
        defaults?.removePersistentDomain(forName: suite)
        if let copy { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
    }

    private func exec(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func scalar(_ sql: String) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) }
    }

    private func id(_ title: String) -> Int64 { ids[title]! }
    private func parent(of title: String) -> String? { scalar("SELECT parent_id FROM tasks WHERE id = \(id(title))") }
    private func logCount() -> Int { Int(scalar("SELECT COUNT(*) FROM task_logs") ?? "") ?? -1 }

    private func waitFor(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<150 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what)
    }

    // MARK: Showing

    func testSubtasksSitIndentedUnderTheirParentWithItsCount() {
        let titles = model.displayToday.map(\.title)
        XCTAssertEqual(titles.first, "Pack for the trip")
        XCTAssertEqual(Set(titles.dropFirst().prefix(2)), ["Print the passes", "Charge the camera"], "its subtasks, directly under it")
        let parentRow = model.displayToday[0]
        XCTAssertEqual(parentRow.nest.count?.text, "0/2")
        XCTAssertTrue(parentRow.nest.foldable)
        XCTAssertEqual(model.displayToday[1].nest.parentID, id("Pack for the trip"))
        XCTAssertEqual(model.counts.openToday, 3, "the header counts tasks, not subtasks")

        let parentSpec = TodayRowView.spec(parentRow, model: model)
        let childSpec = TodayRowView.spec(model.displayToday[1], model: model)
        XCTAssertNotNil(parentSpec.badge)
        XCTAssertEqual(childSpec.indent, RowSpec.subtaskIndent)
        XCTAssertTrue(childSpec.draggable)
        XCTAssertLessThanOrEqual(TextMeasure.body(childSpec.fitted, weight: .regular), childSpec.titleWidth)
        XCTAssertLessThanOrEqual(childSpec.titleWidth + childSpec.indent, RowSpec.textWidth)
    }

    func testFoldingIsRememberedOutsideTheDatabase() {
        let logs = logCount()
        model.cursor = .today(id("Print the passes"))
        model.toggleSubtasks(id("Pack for the trip"))
        XCTAssertFalse(model.displayToday.contains { $0.title == "Print the passes" })
        XCTAssertEqual(model.cursor, .today(id("Pack for the trip")), "the keyboard's row isn't left folded away")
        XCTAssertEqual((defaults.array(forKey: PanelModel.collapsedKey) as? [NSNumber])?.map(\.int64Value), [id("Pack for the trip")])
        XCTAssertEqual(logCount(), logs, "a viewer preference, never a write")

        let another = PanelModel(service: TodoService(database: database), planSource: NoPlan())
        another.preferences = defaults
        XCTAssertTrue(another.collapsedParents.contains(id("Pack for the trip")))
        model.toggleSubtasks(id("Pack for the trip"))
        XCTAssertTrue(model.displayToday.contains { $0.title == "Print the passes" })
    }

    // MARK: Keyboard

    func testTabNestsUnderTheRowAboveAndShiftTabUndoesIt() async throws {
        model.cursor = .today(id("Send the invoice"))
        // Above it is "Book the venue".
        model.nestCursorUnderAbove()
        try await waitFor("nested") { parent(of: "Send the invoice") == "\(id("Book the venue"))" }
        try await waitFor("the row offers Undo") { model.nestUndoOffered.contains(id("Send the invoice")) }
        XCTAssertEqual(scalar("SELECT action FROM task_logs WHERE task_id = \(id("Send the invoice")) ORDER BY id DESC LIMIT 1"), "nested")
        XCTAssertTrue(model.hasLiveUndo, "Command-Z can take it back")

        model.cursor = .today(id("Send the invoice"))
        model.unnestCursor()
        try await waitFor("un-nested") { parent(of: "Send the invoice") == nil }
        XCTAssertEqual(scalar("SELECT note FROM task_logs WHERE task_id = \(id("Send the invoice")) ORDER BY id DESC LIMIT 1"),
                       "No longer a subtask of #\(id("Book the venue")).")
    }

    func testTabUnderASubtaskGoesUnderItsParent() async throws {
        // Above "Book the venue" is the last subtask of "Pack for the trip".
        model.cursor = .today(id("Book the venue"))
        model.nestCursorUnderAbove()
        try await waitFor("nested under the parent") { parent(of: "Book the venue") == "\(id("Pack for the trip"))" }
    }

    func testTabOnTheFirstRowIsRefusedInline() async throws {
        let logs = logCount()
        model.cursor = .today(id("Pack for the trip"))
        model.nestCursorUnderAbove()
        XCTAssertEqual(model.inlineMessages[.today(id("Pack for the trip"))], NestRefusal.nothingAbove.message)
        model.cursor = .today(id("Book the venue"))
        model.unnestCursor()
        XCTAssertEqual(model.inlineMessages[.today(id("Book the venue"))], NestRefusal.notSubtask.message)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(logCount(), logs, "nothing written")
    }

    // MARK: Dragging

    private func layOutFrames() {
        for (index, row) in model.displayToday.enumerated() {
            model.frames[row.id] = CGRect(x: 0, y: 100 + CGFloat(index) * 34, width: StageGeometry.panelWidth, height: 34)
        }
    }

    func testDraggingARowOntoAnotherNestsItAndHighlightsTheTarget() async throws {
        layOutFrames()
        let source = RowID.today(id("Send the invoice"))
        let target = model.frames[.today(id("Book the venue"))]!
        model.dragRow(source, location: CGPoint(x: 200, y: target.midY))
        XCTAssertEqual(model.rowDrag?.taskID, id("Send the invoice"))
        XCTAssertEqual(model.dropHighlight, .today(id("Book the venue")))
        XCTAssertTrue(TodayRowView.spec(model.displayToday.first { $0.id == .today(id("Book the venue")) }!, model: model).dropTarget)
        XCTAssertTrue(TodayRowView.spec(model.displayToday.first { $0.id == source }!, model: model).lifted, "the row in hand goes quiet")
        model.endRowDrag(at: CGPoint(x: 200, y: target.midY))
        XCTAssertNil(model.rowDrag)
        try await waitFor("nested") { parent(of: "Send the invoice") == "\(id("Book the venue"))" }
    }

    /// The owner, 2026-11-10: "why cant i drag code model into code presentation". The presentation was due soon, so the engine offered it
    /// and it was drawn under Suggested, where rows weren't drop targets.
    func testATaskDrawnUnderSuggestedIsADropTargetAndCanBePickedUp() async throws {
        exec("INSERT INTO tasks (title, status, priority, section, context, due_date) VALUES ('Code presentation', 'todo', 'medium', 'this_week', 't', date('now', '+5 days'))")
        let presentation = Int64(scalar("SELECT id FROM tasks WHERE title = 'Code presentation'") ?? "")!
        await model.refresh()
        model.editContentForSnapshot { $0.picks = [PickContent(kind: "task", itemID: presentation, title: "Code presentation")] }
        layOutFrames()
        let pickRow = RowID.pick("task:\(presentation)")
        model.frames[pickRow] = CGRect(x: 0, y: 400, width: StageGeometry.panelWidth, height: 34)
        model.dragRow(.today(id("Send the invoice")), location: CGPoint(x: 200, y: 417))
        XCTAssertEqual(model.rowDrag?.target, .row(pickRow, decision: .nest(under: presentation)))
        XCTAssertEqual(model.dropHighlight, pickRow, "the row he is holding over lights up")
        model.endRowDrag(at: CGPoint(x: 200, y: 417))
        try await waitFor("nested under the suggested task") { parent(of: "Send the invoice") == "\(presentation)" }
    }

    func testASuggestedTaskRowCanBePickedUp() async throws {
        exec("INSERT INTO tasks (title, status, priority, section, context) VALUES ('Code model', 'todo', 'medium', 'this_week', 't')")
        let codeModel = Int64(scalar("SELECT id FROM tasks WHERE title = 'Code model'") ?? "")!
        await model.refresh()
        model.editContentForSnapshot { $0.picks = [PickContent(kind: "task", itemID: codeModel, title: "Code model")] }
        layOutFrames()
        let pickRow = RowID.pick("task:\(codeModel)")
        let target = model.frames[.today(id("Book the venue"))]!
        model.dragRow(pickRow, location: CGPoint(x: 200, y: target.midY))
        XCTAssertEqual(model.rowDrag?.taskID, codeModel)
        model.endRowDrag(at: CGPoint(x: 200, y: target.midY))
        try await waitFor("nested from Suggested") { scalar("SELECT parent_id FROM tasks WHERE id = \(codeModel)") == "\(id("Book the venue"))" }
    }

    func testDraggingOntoASubtaskHighlightsItsParent() {
        layOutFrames()
        let child = model.frames[.today(id("Print the passes"))]!
        model.dragRow(.today(id("Send the invoice")), location: CGPoint(x: 200, y: child.midY))
        XCTAssertEqual(model.dropHighlight, .today(id("Pack for the trip")))
        model.cancelRowDrag(.today(id("Send the invoice")))
        XCTAssertNil(model.rowDrag)
    }

    func testDraggingASubtaskToEmptySpaceUnnestsIt() async throws {
        layOutFrames()
        let source = RowID.today(id("Print the passes"))
        model.dragRow(source, location: CGPoint(x: 200, y: 40))
        XCTAssertEqual(model.rowDrag?.target, .unnest)
        model.endRowDrag(at: CGPoint(x: 200, y: 40))
        try await waitFor("un-nested") { parent(of: "Print the passes") == nil }
        XCTAssertEqual(scalar("SELECT section FROM tasks WHERE id = \(id("Print the passes"))"), "this_week", "its section is untouched")
    }

    func testRefusedDropsSayWhyAndWriteNothing() async throws {
        layOutFrames()
        let logs = logCount()
        let parentRow = RowID.today(id("Pack for the trip"))
        let child = model.frames[.today(id("Charge the camera"))]!
        model.dragRow(parentRow, location: CGPoint(x: 200, y: child.midY))
        XCTAssertNil(model.dropHighlight, "nothing lights up for a drop that can't happen")
        model.endRowDrag(at: CGPoint(x: 200, y: child.midY))
        XCTAssertEqual(model.inlineMessages[parentRow], NestRefusal.ownSubtask.message)

        let venue = RowID.today(id("Book the venue"))
        model.dragRow(venue, location: CGPoint(x: 200, y: model.frames[venue]!.midY))
        model.endRowDrag(at: CGPoint(x: 200, y: model.frames[venue]!.midY))
        XCTAssertEqual(model.inlineMessages[venue], NestRefusal.itself.message)

        // An ordinary task let go outside any row is simply put back.
        let invoice = RowID.today(id("Send the invoice"))
        model.dragRow(invoice, location: CGPoint(x: 200, y: 40))
        XCTAssertNil(model.rowDrag?.target)
        model.endRowDrag(at: CGPoint(x: 200, y: 40))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(logCount(), logs)
    }

    // MARK: Ticking a parent

    func testTickingAParentCompletesItsSubtasksAndUndoBringsThemBack() async throws {
        let row = model.content.today.first { $0.id == id("Pack for the trip") }!
        model.complete(row)
        let rowID = RowID.today(id("Pack for the trip"))
        try await waitFor("the strip names the subtasks") {
            if case .strip(let strip)? = model.ghosts[rowID]?.phase { return strip.text == "Done: Pack for the trip and 2 subtasks" }
            return false
        }
        XCTAssertEqual(scalar("SELECT COUNT(*) FROM tasks WHERE parent_id = \(id("Pack for the trip")) AND status = 'done'"), "2")
        model.undo(rowID)
        try await waitFor("all three back") {
            scalar("SELECT COUNT(*) FROM tasks WHERE id IN (\(id("Pack for the trip")), \(id("Print the passes")), \(id("Charge the camera"))) AND status = 'todo'") == "3"
        }
    }
}
