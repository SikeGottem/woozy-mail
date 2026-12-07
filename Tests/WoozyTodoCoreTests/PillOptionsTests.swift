// Tests the Settings switches that reach the pill: each one in both positions, falling through to the next true state, never a false pill.
import XCTest
@testable import WoozyTodoCore

private func sydney(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

final class PillOptionsTests: XCTestCase {
    private let now = sydney(7, 14)

    private func row(_ id: Int64, _ title: String, started: Date? = nil) -> TodayRowContent {
        TodayRowContent(task: TodoTask(id: id, title: title, section: "today", status: started == nil ? "todo" : "in_progress", startedAt: started))
    }

    private func content(_ rows: [TodayRowContent], edit: (inout PanelContent) -> Void = { _ in }) -> PanelContent {
        var value = PanelContent()
        value.today = rows
        value.doneToday = 1
        edit(&value)
        return value
    }

    private func decide(_ content: PanelContent, _ options: PillOptions, at time: Date? = nil, recent: RecentCompletion? = nil) -> (line: PillLine?, trace: PillTrace) {
        pillDecision(content: content, load: .loaded, confirmation: nil, draft: "", now: time ?? now, liveFloor: .distantPast, recentCompletion: recent,
                     clock: clock, options: options)
    }

    func testDefaultsAreTodaysPill() {
        XCTAssertEqual(PillOptions(), PillOptions(showRing: true, showLiveTimer: true, lateNightMode: true, eventStates: true, doneElsewhere: true))
        let busy = content([row(1, "First")]) { $0.currentEventTitle = "Studio" }
        XCTAssertEqual(decide(busy, PillOptions()).line?.kind, .inEvent)
    }

    func testRingOffRemovesProgressFromEveryLineAndOnKeepsIt() {
        let rows = content([row(1, "First"), row(2, "Second")])
        XCTAssertNotNil(decide(rows, PillOptions()).line?.progress)
        let off = decide(rows, PillOptions(showRing: false)).line
        XCTAssertNil(off?.progress)
        XCTAssertEqual(off?.kind, .ready, "only the mark goes; the reading is the same")
        XCTAssertEqual(off?.title, "First")
    }

    func testLiveTimerOffReadsSinceAndStaysTrue() {
        let started = now.addingTimeInterval(-20 * 60)
        let rows = content([row(416, "Form", started: started), row(2, "Other")])
        let on = decide(rows, PillOptions()).line
        XCTAssertEqual(on?.kind, .working)
        XCTAssertTrue(on?.live ?? false)
        let off = decide(rows, PillOptions(showLiveTimer: false))
        XCTAssertEqual(off.line?.kind, .workingSince)
        XCTAssertFalse(off.line?.live ?? true, "never a breathing dot or a green timer")
        XCTAssertEqual(off.line?.trailing, "since 1:40 pm")
        XCTAssertEqual(off.line?.taskID, 416)
        XCTAssertTrue(off.trace.suppressed.contains { $0.contains("live timer") }, "the log says why")
    }

    func testLateNightOffFallsThroughToReady() {
        let late = sydney(7, 23)
        let rows = content([row(1, "First"), row(2, "Second")])
        XCTAssertEqual(decide(rows, PillOptions(), at: late).line?.kind, .lateNight)
        let off = decide(rows, PillOptions(lateNightMode: false), at: late)
        XCTAssertEqual(off.line?.kind, .ready)
        XCTAssertEqual(off.line?.trailing, "+1 more")
        XCTAssertFalse(off.line?.dimRing ?? true)
        XCTAssertTrue(off.trace.suppressed.contains { $0.hasPrefix("late_night") })
    }

    func testEventStatesOffNeverShowsAnEventAndFallsToTheNextTrueState() {
        let started = now.addingTimeInterval(-20 * 60)
        let inEvent = content([row(416, "Form", started: started)]) { $0.currentEventTitle = "Studio"; $0.currentEventUntil = "until 4:00 pm" }
        XCTAssertEqual(decide(inEvent, PillOptions()).line?.kind, .inEvent)
        let off = decide(inEvent, PillOptions(eventStates: false))
        XCTAssertEqual(off.line?.kind, .working, "the next true state: the task in progress")
        XCTAssertNotEqual(off.line?.title, "Studio")
        let soon = content([row(1, "First")]) { $0.soonEventTitle = "Call Nadia"; $0.soonEventIn = "in 9 min" }
        XCTAssertEqual(decide(soon, PillOptions()).line?.kind, .eventSoon)
        let soonOff = decide(soon, PillOptions(eventStates: false))
        XCTAssertEqual(soonOff.line?.kind, .ready)
        XCTAssertEqual(soonOff.line?.title, "First")
        XCTAssertTrue(soonOff.trace.suppressed.contains { $0.hasPrefix("event_soon") })
    }

    func testDoneElsewhereOffSkipsTheFlash() {
        let rows = content([row(1, "First")])
        let recent = RecentCompletion(id: 9, title: "Reply to Nadia")
        XCTAssertEqual(decide(rows, PillOptions(), recent: recent).line?.kind, .doneElsewhere)
        let off = decide(rows, PillOptions(doneElsewhere: false), recent: recent)
        XCTAssertEqual(off.line?.kind, .ready)
        XCTAssertFalse(off.line?.title.contains("Reply to Nadia") ?? true)
        XCTAssertTrue(off.trace.suppressed.contains { $0.hasPrefix("done_elsewhere") })
    }

    func testEverySwitchOffTogetherStillGivesATrueLine() {
        let all = PillOptions(showRing: false, showLiveTimer: false, lateNightMode: false, eventStates: false, doneElsewhere: false)
        let busy = content([row(1, "First")]) { $0.currentEventTitle = "Studio"; $0.soonEventTitle = "x"; $0.soonEventIn = "in 1 min" }
        let line = decide(busy, all, at: sydney(7, 23), recent: RecentCompletion(id: 9, title: "Z")).line
        XCTAssertEqual(line?.kind, .ready)
        XCTAssertEqual(line?.title, "First")
        XCTAssertNil(line?.progress)
    }
}
