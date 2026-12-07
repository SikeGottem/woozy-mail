// Tests state.json from an engine on a Mac without the optional tools: not connected reads calm, connected-and-failing and older engines read as before.
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

/// A minute after every fixture was written, so each one is a live plan.
private let now = PlanTime.parse("2026-11-10T12:01:00+11:00")!

private func fixture(_ name: String) throws -> Plan {
    try Plan.decode(Data(contentsOf: TestDB.packageRoot.appendingPathComponent("Tests/fixtures/\(name)")))
}

private func content(_ plan: Plan) -> PanelContent {
    merge(PanelSnapshot(today: [TodoTask(id: 1, title: "Buy milk", section: "today", status: "todo")], openTaskIDs: [1]), .live(plan), now: now, clock: clock)
}

final class NotConnectedTests: XCTestCase {
    func testDecodesTheNewFields() throws {
        let plan = try fixture("state-not-connected.json")
        XCTAssertEqual(plan.notConnectedSources, ["calendar", "github", "intake"])
        XCTAssertEqual(plan.sources["calendar"]?.notConnected, true)
        XCTAssertEqual(plan.intake?.notConnected, true)
        XCTAssertFalse(plan.calendarKnown)
        XCTAssertTrue(plan.calendarNotConnected)
        XCTAssertTrue(plan.isNotConnected("github"))
    }

    func testNotConnectedIsCalm() throws {
        let plan = try fixture("state-not-connected.json")
        XCTAssertFalse(PlanFreshness.isDegraded(.live(plan)), "nothing to vouch for is not out of date")
        let shown = content(plan)
        XCTAssertEqual(shown.nextUp?.line1, clock.longDay(now), "the header is just the date")
        XCTAssertNil(shown.nextUp?.line2)
        XCTAssertNil(shown.githubStatus)
        XCTAssertEqual(shown.intakeStatus, [])
        XCTAssertFalse(shown.intakeStale)
        XCTAssertTrue(shown.attention.isEmpty)
        // Free time is still never shown as free.
        XCTAssertNil(shown.currentEventTitle)
        XCTAssertNil(shown.soonEventTitle)
        XCTAssertFalse(shown.nextUp?.line1.lowercased().contains("free") ?? false)
        let pill = pillLine(content: shown, load: .loaded, confirmation: nil, draft: "", now: now)
        XCTAssertEqual(pill?.title, "Buy milk")
        XCTAssertNotEqual(pill?.tone, .amber)
    }

    func testConnectedAndFailingLooksAsBefore() throws {
        let plan = try fixture("state-calendar-stale.json")
        XCTAssertFalse(plan.calendarNotConnected)
        XCTAssertFalse(plan.isNotConnected("calendar"))
        XCTAssertTrue(PlanFreshness.isDegraded(.live(plan)))
        let shown = content(plan)
        XCTAssertEqual(shown.nextUp?.line1.hasPrefix("Last known"), true)
        XCTAssertEqual(shown.nextUp?.line2?.hasPrefix("Calendar last checked"), true)
        XCTAssertNotNil(shown.githubStatus)
    }

    func testAStaleSourceIsNeverCalledNotConnected() throws {
        // If both are ever said at once, the failure wins: data that was once verified looks stale, never absent.
        var plan = try fixture("state-not-connected.json")
        plan.sources["calendar"]?.stale = true
        plan.staleSources = ["calendar"]
        XCTAssertFalse(plan.calendarNotConnected)
        XCTAssertTrue(PlanFreshness.isDegraded(.live(plan)))
    }

    func testFieldsAbsentLooksAsBefore() throws {
        let plan = try fixture("state-fields-absent.json")
        XCTAssertEqual(plan.notConnectedSources, [])
        XCTAssertFalse(plan.calendarNotConnected)
        XCTAssertNil(plan.intake?.notConnected == true ? true : nil)
        XCTAssertTrue(PlanFreshness.isDegraded(.live(plan)))
        let shown = content(plan)
        XCTAssertEqual(shown.nextUp?.line1, "Calendar unknown")
        XCTAssertEqual(shown.nextUp?.line2, "Times can’t be shown until it’s checked")
        XCTAssertEqual(shown.intakeStatus, ["Chat and email suggestions aren’t running yet."])
        XCTAssertEqual(shown.githubStatus, githubStatusLine(lastChecked: nil, now: now))
    }
}
