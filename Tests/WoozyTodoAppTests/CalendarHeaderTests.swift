// Tests that the panel heading's calendar line is off by default, and that its height rule agrees with what is drawn.
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class CalendarHeaderTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let now = PlanTime.parse("2026-11-10T12:01:00+11:00")!

    private func model() throws -> PanelModel {
        let plan = try Plan.decode(Data(contentsOf: root.appendingPathComponent("Tests/fixtures/state-calendar-stale.json")))
        let snapshot = PanelSnapshot(today: [TodoTask(id: 1, title: "Buy milk", section: "today", status: "todo")], openTaskIDs: [1])
        return PanelModel(snapshot: snapshot, readout: .live(plan), now: now, form: .panel, isKey: false, isSample: false)
    }

    func testTheCalendarLineIsOffByDefault() throws {
        let shown = try model()
        XCTAssertNil(shown.headerNextLine)
        XCTAssertEqual(shown.openListShape.headerLines, 1, "no second line to make room for")
    }

    func testTheDefaultBringsItBack() throws {
        let suite = "woozy.calendar-header.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: PanelModel.calendarHeaderKey)
        let shown = try model()
        shown.preferences = defaults
        XCTAssertNotNil(shown.headerNextLine)
    }
}
