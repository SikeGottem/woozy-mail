// Tests the first-time welcome: a tasks table that has never had a row reads as brand new, the panel and pill say how to start, and it goes with the first task.
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func plan(_ now: Date, _ build: (inout SamplePlan.Options) -> Void = { _ in }) -> Plan {
    var options = SamplePlan.Options()
    build(&options)
    return try! Plan.decode(SamplePlan.json(now: now, options))
}

final class WelcomeDatabaseTests: XCTestCase {
    private var url: URL!
    private let now = date(10, 12)

    override func setUpWithError() throws {
        url = try TestDB.makeCopy()
        // Truly empty: no task of any status, and nothing that points at one.
        TestDB.exec(url, "DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks;")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    private func snapshot() throws -> PanelSnapshot { try TodoDatabase(url: url).loadSnapshot(now: now) }

    func testAnEmptyTasksTableIsBrandNewAndWelcomes() throws {
        let loaded = try snapshot()
        XCTAssertTrue(loaded.isBrandNew)
        XCTAssertEqual(merge(loaded, .absent(.noFile), now: now, clock: clock).todayEmpty, .welcome)
    }

    func testOneTaskOfAnyStatusEndsIt() throws {
        for status in ["todo", "in_progress", "done", "cancelled", "skipped"] {
            TestDB.exec(url, "DELETE FROM tasks; INSERT INTO tasks (id, title, status, priority, section) VALUES (1, 'Essay', '\(status)', 'medium', 'this_week');")
            let loaded = try snapshot()
            XCTAssertFalse(loaded.isBrandNew, status)
            XCTAssertNotEqual(merge(loaded, .absent(.noFile), now: now, clock: clock).todayEmpty, .welcome, status)
        }
    }

    func testDoneLongAgoStillCountsAsBeenHere() throws {
        // Nothing done today, nothing open: the ordinary empty line, not the welcome.
        TestDB.exec(url, "INSERT INTO tasks (id, title, status, priority, section, completed_at) VALUES (1, 'Old', 'done', 'medium', 'today', '2026-01-01 09:00:00');")
        let content = merge(try snapshot(), .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(content.todayEmpty, .nothingSet)
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now)?.title, "Nothing set for today")
    }

    func testTheFirstAddEndsIt() throws {
        XCTAssertTrue(try snapshot().isBrandNew)
        _ = try TodoDatabase(url: url).addTask(title: "Buy milk", toToday: true)
        let loaded = try snapshot()
        XCTAssertFalse(loaded.isBrandNew)
        XCTAssertEqual(merge(loaded, .absent(.noFile), now: now, clock: clock).todayEmpty, .none)
    }
}

final class WelcomePillTests: XCTestCase {
    private let now = date(10, 12)

    private var brandNew: PanelSnapshot {
        var snapshot = PanelSnapshot()
        snapshot.isBrandNew = true
        return snapshot
    }

    private func line(_ snapshot: PanelSnapshot, _ readout: PlanReadout = .absent(.noFile), draft: String = "") -> PillLine? {
        pillLine(content: merge(snapshot, readout, now: now, clock: clock), load: .loaded, confirmation: nil, draft: draft, now: now)
    }

    func testDefaultIsNotBrandNew() {
        XCTAssertFalse(PanelSnapshot().isBrandNew)
        XCTAssertEqual(merge(PanelSnapshot(), .absent(.noFile), now: now, clock: clock).todayEmpty, .nothingSet)
    }

    func testABrandNewDatabaseAsksForTheFirstTaskInTheSameKind() {
        let welcome = line(brandNew)
        XCTAssertEqual(welcome?.title, "Add your first task")
        XCTAssertEqual(welcome?.kind, .nothing, "the state log keeps its words")
        XCTAssertEqual(line(PanelSnapshot())?.title, "Nothing set for today")
    }

    func testEarlierStatesStillWin() {
        let inEvent = PlanReadout.live(plan(now) { $0.inEvent = true })
        XCTAssertEqual(line(brandNew, inEvent)?.kind, .inEvent)
        XCTAssertEqual(line(brandNew, draft: "Buy milk")?.title, "Draft: Buy milk")
        XCTAssertEqual(pillLine(content: merge(brandNew, .absent(.noFile), now: now, clock: clock), load: .loading, confirmation: nil, draft: "", now: now)?.title,
                       "Loading tasks")
        let approvals = PlanReadout.live(plan(now) { $0.confirmationSummaries = ["Mark task #12 as done."] })
        XCTAssertEqual(line(brandNew, approvals)?.kind, .approvals)
    }

    func testCarriedThroughForDisplay() {
        // merge ends in forDisplay, the copy that has dropped new fields before.
        XCTAssertEqual(merge(brandNew, .absent(.noFile), now: now, clock: clock).todayEmpty, .welcome)
    }
}
