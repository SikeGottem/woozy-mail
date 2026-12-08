// Tests the pill on a Mac without the calendar tool: no "times may be out of date" for a calendar that was never connected, and the same warning as before for one that is failing.
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class NotConnectedViewTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let now = PlanTime.parse("2026-11-10T12:01:00+11:00")!

    private func model(_ fixture: String) throws -> PanelModel {
        let plan = try Plan.decode(Data(contentsOf: root.appendingPathComponent("Tests/fixtures/\(fixture)")))
        let snapshot = PanelSnapshot(today: [TodoTask(id: 1, title: "Buy milk", section: "today", status: "todo")], openTaskIDs: [1])
        return PanelModel(snapshot: snapshot, readout: .live(plan), now: now, form: .pill, isKey: false, isSample: false)
    }

    func testNotConnectedHasNoWarning() throws {
        let shown = try model("state-not-connected.json")
        XCTAssertFalse(shown.timesDegraded)
        XCTAssertFalse(shown.pillDegraded)
        XCTAssertEqual(shown.pill?.title, "Buy milk")
        XCTAssertFalse(shown.statusLines.contains { $0.lowercased().contains("calendar") })
        XCTAssertNil(shown.headerLines.line2)
    }

    func testConnectedAndStaleWarnsAsBefore() throws {
        let shown = try model("state-calendar-stale.json")
        XCTAssertTrue(shown.timesDegraded)
        XCTAssertTrue(shown.pillDegraded)
        XCTAssertEqual(shown.pillStatusHelp, "Times may be out of date. Open the panel to see why.")
    }

    func testFieldsAbsentWarnsAsBefore() throws {
        let shown = try model("state-fields-absent.json")
        XCTAssertTrue(shown.pillDegraded)
        XCTAssertEqual(shown.headerLines.line1, "Calendar unknown")
    }
}
