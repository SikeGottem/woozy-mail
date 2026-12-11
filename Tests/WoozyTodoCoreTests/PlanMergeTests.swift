// Tests the plan schema decoding, merge rules, why-line, pill first-match order, stage geometry and key routing.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func task(_ id: Int64, _ title: String = "Task", section: String = "today", priority: String = "medium", due: String? = nil,
                  status: String = "todo", project: String? = nil, context: String? = nil, sender: String? = nil, url: URL? = nil) -> TodoTask {
    TodoTask(id: id, title: title, section: section, status: status, priority: priority, dueDate: due, projectName: project,
             context: context, originSender: sender, originURL: url)
}

/// The words, with the non-breaking spaces that keep a date and time on one line read as plain ones.
private func plain(_ text: String?) -> String? { text?.replacingOccurrences(of: "\u{00A0}", with: " ") }

private func plan(_ now: Date, _ build: (inout SamplePlan.Options) -> Void = { _ in }) -> Plan {
    var options = SamplePlan.Options()
    build(&options)
    return try! Plan.decode(SamplePlan.json(now: now, options))
}

final class PlanDecodingTests: XCTestCase {
    func testToleratesUnknownKindsMissingFieldsAndExtraKeys() throws {
        let json = #"""
        {"schema_version":1,"generated_at":"2026-11-03T22:07:38+11:00","calendar_known":true,"new_field":{"a":1},
         "today_picks":[{"kind":"task","id":1,"title":"A"},{"kind":"mystery","id":2},{"id":"not-a-number"}],
         "next_up":{"current_event":null,"next_event":{"id":"e","title":"T","start":"2026-11-04T20:00:00+11:00","end":"2026-11-04T21:00:00+11:00"},
                    "free_now":false,"free_until":null,"calendar_stale":false}}
        """#
        let plan = try Plan.decode(Data(json.utf8))
        XCTAssertEqual(plan.todayPicks.map(\.id), [1])
        XCTAssertEqual(plan.nextUp?.nextEvent?.title, "T")
        XCTAssertEqual(plan.conflicts, [])
    }

    func testClassifyUsesTheThreeMinuteRule() {
        let now = date(3, 12)
        XCTAssertTrue({ if case .live = PlanFreshness.classify(plan(now), now: now) { true } else { false } }())
        let old = plan(now) { $0.ageMinutes = 4 }
        XCTAssertTrue({ if case .aged = PlanFreshness.classify(old, now: now) { true } else { false } }())
    }

    func testNewerSchemaIsAbsent() throws {
        let newer = try Plan.decode(Data(#"{"schema_version":2,"generated_at":"2026-11-03T22:07:38+11:00"}"#.utf8))
        XCTAssertEqual(PlanFreshness.classify(newer, now: date(3, 12)), .absent(.newerSchema))
    }

    func testFileSourceReportsNoFileAndUnreadable() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.json")
        let source = FilePlanSource(url: url)
        let missing = await source.read(now: Date())
        XCTAssertEqual(missing, .absent(.noFile))
        try Data("not json".utf8).write(to: url)
        let broken = await source.read(now: Date())
        XCTAssertEqual(broken, .absent(.unreadableRecent), "just written, so whatever wrote it is still there to replace it")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: url.path)
        let abandoned = await source.read(now: Date())
        XCTAssertEqual(abandoned, .absent(.unreadable), "nothing has rewritten it, so the helper has stopped")
        let now = Date()
        try SamplePlan.json(now: now).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(5)], ofItemAtPath: url.path)
        let good = await source.read(now: now)
        XCTAssertTrue({ if case .live = good { true } else { false } }())
    }
}

final class WhyLineTests: XCTestCase {
    func testFactsOrderCapAndOriginLink() {
        let url = URL(string: "https://mail.google.com/x")!
        let now = date(3, 12)
        let why = whyLine(WhyInput(dueDate: "2026-11-04", status: "in_progress", dependentsOpen: 2, priority: "high",
                                   originSender: "Email from Alex Example", originURL: url, projectName: "Acme"), now: now)
        XCTAssertEqual(why?.facts, ["Due tomorrow", "In progress"], "at most two facts, in order")
        XCTAssertEqual(why?.text, "Due tomorrow. In progress. Email from Alex Example \u{2197}")
        XCTAssertEqual(why?.originURL, url)
    }

    func testMediumPriorityIsNotAFactAndNothingKnownOmitsTheLine() {
        XCTAssertNil(whyLine(WhyInput(priority: "medium"), now: date(3, 12)))
    }

    func testOriginFallsBackToProjectThenYouAddedThis() {
        let now = date(3, 12)
        XCTAssertEqual(whyLine(WhyInput(projectName: "Kelp"), now: now)?.text, "Kelp")
        XCTAssertEqual(whyLine(WhyInput(context: "woozy-todo"), now: now)?.text, "You added this")
        XCTAssertNil(whyLine(WhyInput(context: "woozy.db:tasks"), now: now), "raw tokens are never printed")
    }

    func testCatchAllProjectIsTreatedAsNoProject() {
        let now = date(3, 12)
        XCTAssertNil(whyLine(WhyInput(projectName: "General"), now: now), "a catch-all bucket says nothing")
        XCTAssertEqual(whyLine(WhyInput(status: "in_progress", priority: "high", projectName: "General"), now: now)?.text,
                       "In progress", "a priority label only stays when there's nothing better")
        XCTAssertEqual(whyLine(WhyInput(projectName: " general "), now: now)?.origin, nil)
        XCTAssertEqual(whyLine(WhyInput(projectName: "General", context: "woozy-todo"), now: now)?.text, "You added this")
        XCTAssertEqual(whyLine(WhyInput(projectName: "General Assembly"), now: now)?.text, "General Assembly", "only exact bucket names")
    }

    func testDueWordingCountsFromLocalMidnight() {
        // 23:30 on the 3rd is still "tomorrow" for the 4th, and the 2nd is 1 day late.
        let now = date(3, 23, 30)
        XCTAssertEqual(dueDays("2026-11-04", now: now), 1)
        XCTAssertEqual(duePhrase(days: dueDays("2026-11-02", now: now)!), "1 day late")
        XCTAssertEqual(duePhrase(days: dueDays("2026-11-01", now: now)!), "2 days late")
        XCTAssertNil(dueDays("garbage", now: now))
    }

    func testWeightAndDependents() {
        let why = whyLine(WhyInput(dependentsOpen: 1, weight: 40), now: date(3, 12))
        XCTAssertEqual(why?.facts, ["1 task waiting on it", "Worth 40% of the grade"])
    }
}

final class MergeTests: XCTestCase {
    private let now = date(3, 12)

    private func merged(_ snapshot: PanelSnapshot, _ readout: PlanReadout) -> PanelContent {
        merge(snapshot, readout, now: now, clock: clock)
    }

    private func merged(_ readout: PlanReadout) -> PanelContent { merged(PanelSnapshot(), readout) }

    private func live(_ build: (inout SamplePlan.Options) -> Void = { _ in }) -> PlanReadout { .live(plan(now, build)) }

    func testAbsentPlanShowsOnlyWhatTheDatabaseProves() {
        let snapshot = PanelSnapshot(today: [task(1)], later: [task(2, section: "this_week")],
                                     dueSoon: [task(3, "Due thing", section: "upcoming", due: "2026-11-06")])
        let content = merged(snapshot, .absent(.noFile))
        XCTAssertEqual(content.nextUp?.line1, "Tuesday 3 November")
        XCTAssertNil(content.nextUp?.trailing)
        XCTAssertTrue(content.picks.isEmpty)
        XCTAssertTrue(content.attention.isEmpty)
        XCTAssertEqual(content.dueSoon.map(\.title), ["Due thing"])
        XCTAssertEqual(content.planStatus, "Woozy Todo’s background helper isn’t running, so no times are shown. Open Woozy Todo from Applications to restart it.")
        XCTAssertNil(content.currentEventTitle)
        XCTAssertNil(content.soonEventTitle)
    }

    func testAbsentReasonsHaveTheirOwnWords() {
        XCTAssertEqual(merged(.absent(.unreadable)).planStatus, "Couldn’t read the schedule, so no times are shown. Open Woozy Todo from Applications to restart it.")
        XCTAssertEqual(merged(.absent(.newerSchema)).planStatus, "Woozy Todo’s background helper is newer than this panel, so no times are shown. Quit and reopen Woozy Todo.")
    }

    func testFreeNowSaysUntilWhenAndWhatFollows() {
        let content = merged(live())
        XCTAssertEqual(plain(content.nextUp?.line1), "Free until 1:40 pm")
        XCTAssertEqual(content.nextUp?.trailing, "1 h 40 min")
        XCTAssertEqual(plain(content.nextUp?.line2), "Then Studio, 1:40 pm to 3:40 pm")
        XCTAssertEqual(plain(content.nextUp?.alsoOn), "Also on: Flight to Melbourne, 12:50 pm (doesn’t block time)")
    }

    func testInEventAndOutsideWakingHours() {
        XCTAssertEqual(plain(merged(live { $0.inEvent = true }).nextUp?.line1), "In Studio until 1:20 pm")
        let outside = merged(live { $0.freeNow = false })
        XCTAssertEqual(plain(outside.nextUp?.line1), "Next: Studio, 1:40 pm")
        XCTAssertNil(outside.nextUp?.trailing)
    }

    func testUsesTheLocalClockNotTheFile() {
        // The file says free until 13:40, but the clock has passed it: no free claim survives.
        let stale = plan(now)
        let later = now.addingTimeInterval(2 * 3600)
        let content = merge(PanelSnapshot(), .live(stale), now: later, clock: clock)
        XCTAssertNotEqual(plain(content.nextUp?.line1), "Free until 1:40 pm")
        XCTAssertEqual(plain(content.nextUp?.line1), "In Studio until 3:40 pm")
    }

    func testStaleCalendarNeverClaimsFreeTime() {
        let content = merged(live { $0.calendarStale = true })
        XCTAssertEqual(plain(content.nextUp?.line1), "Last known: next is Studio, 1:40 pm")
        XCTAssertEqual(content.nextUp?.line2, "Calendar last checked 3 h ago")
        XCTAssertNil(content.nextUp?.trailing)
        XCTAssertNil(content.soonEventTitle)
        XCTAssertNil(content.currentEventTitle, "no time in the pill")
    }

    func testCalendarUnknown() {
        let content = merged(live { $0.calendarKnown = false })
        XCTAssertEqual(content.nextUp?.line1, "Calendar unknown")
        XCTAssertEqual(content.nextUp?.line2, "Times can’t be shown until it’s checked")
    }

    func testFourMinuteOldPlanIsAgedAndRemovesReschedule() {
        let old = plan(now) { $0.ageMinutes = 4; $0.missedTaskID = 1 }
        let snapshot = PanelSnapshot(today: [task(1)])
        let content = merged(snapshot, PlanFreshness.classify(old, now: now))
        XCTAssertNil(content.planStatus, "the header says it, and a fault is stated once")
        XCTAssertTrue(content.nextUp?.line1.hasPrefix("Last known:") == true)
        XCTAssertTrue(content.nextUp?.line2?.hasPrefix("Calendar last checked") == true)
        XCTAssertFalse(content.attention.first?.canReschedule ?? true)
        XCTAssertEqual(content.attention.first?.note, "Calendar is out of date, so this can’t move yet")
    }

    func testPastSixHoursNoFreeOrNextClaimsAtAll() {
        let old = plan(now) { $0.ageMinutes = 400 }
        let content = merged(PanelSnapshot(), PlanFreshness.classify(old, now: now))
        XCTAssertEqual(content.nextUp?.line1, "Tuesday 3 November")
        XCTAssertEqual(content.nextUp?.line2, "Times are 6 h old, so none are shown", "it goes in the header, where the times would be")
        XCTAssertNil(content.planStatus, "and not in the footer too")
    }

    func testMissedAndConflictsFilterClosedTasksAndSkipALegacyOverCapNote() {
        let snapshot = PanelSnapshot(today: [task(1)])
        let open = merged(snapshot, live { $0.missedTaskID = 1; $0.doubleBookedToday = true; $0.extraConflicts = [(kind: "today_over_cap", text: "Today holds 4 tasks; the cap is 3.", refs: [])] })
        XCTAssertEqual(open.attention.count, 2, "a legacy today_over_cap is never shown")
        XCTAssertTrue(open.dueNotes.isEmpty)
        XCTAssertTrue(open.attention[0].text.hasPrefix("Your block for \u{201C}Acme invoice\u{201D} ended at"), open.attention[0].text)
        XCTAssertTrue(open.attention[0].canReschedule)
        let closed = merged(PanelSnapshot(today: [task(2)]), live { $0.missedTaskID = 1 })
        XCTAssertTrue(closed.attention.isEmpty, "a card goes when every task it names has closed")
    }

    func testPicksUseRoomFromTheDatabaseAndKeepDeadlineWords() {
        let later = [task(5, section: "this_week"), task(6, section: "this_week"), task(7, section: "this_week")]
        let readout = live { $0.pickTaskIDs = [5, 6, 99] }
        let two = merged(PanelSnapshot(today: [task(1), task(2)], later: later), readout)
        XCTAssertEqual(two.picks.map(\.id), ["task:5"], "only one slot left")
        let empty = merged(PanelSnapshot(later: later), readout)
        XCTAssertEqual(empty.picks.map(\.id), ["task:5", "task:6", "deadline:77"], "closed task 99 is dropped")
        XCTAssertTrue(empty.picks[2].isDeadline)
        let full = merged(PanelSnapshot(today: [task(1), task(2), task(3)], later: later), readout)
        XCTAssertTrue(full.picks.isEmpty)
    }

    func testLanesAlwaysComeFromTheDatabase() {
        let snapshot = PanelSnapshot(today: [task(1, "DB row")])
        XCTAssertEqual(merged(snapshot, live()).today.map(\.task.title), ["DB row"])
    }

    func testDueRowsAreComputedAndSorted() {
        let snapshot = PanelSnapshot(dueSoon: [task(1, "Late", section: "upcoming", due: "2026-11-01"),
                                               task(2, "Soon", section: "upcoming", due: "2026-11-06")])
        let rows = merged(snapshot, live()).dueSoon
        XCTAssertEqual(rows.map(\.title), ["Late", "Soon", "MKTG1100 essay"])
        XCTAssertEqual(rows[0].countdown, "2 days late")
        XCTAssertTrue(rows[0].isOverdue)
        XCTAssertEqual(rows[1].countdown, "in 3 days")
        XCTAssertTrue(rows[2].why?.facts.contains("Worth 40% of the grade") == true)
    }

    func testLooksDoneNeverCompletes() {
        let content = merged(PanelSnapshot(today: [task(1)]), live { $0.looksDoneTaskID = 1 })
        XCTAssertEqual(content.today[0].looksDone, "Looks done: all 3 of its subtasks are done.")
        XCTAssertEqual(content.today[0].task.status, "todo")
    }

    func testEmptyStates() {
        let later = [task(5, section: "this_week")]
        XCTAssertEqual(merged(PanelSnapshot(later: later), .absent(.noFile)).todayEmpty, .chooseFromLater(1))
        XCTAssertEqual(merged(PanelSnapshot(later: later), live { $0.pickTaskIDs = [5] }).todayEmpty, .nothingSet)
        XCTAssertEqual(merged(PanelSnapshot(), .absent(.noFile)).todayEmpty, .nothingSet)
        XCTAssertEqual(merged(PanelSnapshot(doneToday: 3), .absent(.noFile)).todayEmpty, .allDone(3))
        XCTAssertEqual(merged(PanelSnapshot(today: [task(1)]), .absent(.noFile)).todayEmpty, .none)
    }
}

final class PillLineTests: XCTestCase {
    private let now = date(3, 12)
    private let rows = PanelSnapshot(today: [task(1, "First"), task(2, "Second"), task(3, "Third")])

    private func line(_ snapshot: PanelSnapshot, _ readout: PlanReadout = .absent(.noFile), load: PillLoadState = .loaded,
                      confirmation: PillConfirmation? = nil, draft: String = "") -> PillLine? {
        pillLine(content: merge(snapshot, readout, now: now, clock: clock), load: load, confirmation: confirmation, draft: draft, now: now)
    }

    func testNothingBeforeTheFirstLoadThenWords() {
        XCTAssertNil(line(rows, load: .waiting))
        XCTAssertEqual(line(rows, load: .loading)?.title, "Loading tasks")
        XCTAssertEqual(line(rows, load: .unreadable)?.trailing, "Retrying")
    }

    func testFirstMatchOrder() {
        let readout = PlanReadout.live(plan(now) { $0.inEvent = true; $0.missedTaskID = 1 })
        XCTAssertEqual(line(rows, readout, confirmation: .done(taskID: 7, title: "X"), draft: "d")?.title, "Done: X")
        XCTAssertEqual(line(rows, readout, confirmation: .done(taskID: 7, title: "X"))?.trailing, "Undo")
        XCTAssertEqual(line(rows, readout, draft: "book")?.title, "Draft: book")
        XCTAssertEqual(line(rows, readout)?.title, "Studio")
        XCTAssertEqual(line(rows, readout)?.trailing, "until 1:20 pm")
    }

    func testEventSoonThenTask() {
        let soon = PlanReadout.live(plan(now) { $0.eventSoon = true })
        XCTAssertEqual(line(rows, soon)?.trailing, "in 12 min")
        XCTAssertEqual(line(rows, .live(plan(now)))?.title, "First", "an event 100 minutes away doesn’t take the pill")
    }

    func testStaleCalendarNeverReachesThePill() {
        let stale = PlanReadout.live(plan(now) { $0.inEvent = true; $0.calendarStale = true })
        XCTAssertEqual(line(rows, stale)?.title, "First")
        let aged = PlanFreshness.classify(plan(now) { $0.inEvent = true; $0.ageMinutes = 5 }, now: now)
        XCTAssertEqual(line(rows, aged)?.title, "First")
    }

    func testTrailingOrder() {
        XCTAssertEqual(line(rows)?.trailing, "+2 more")
        let needs = PlanReadout.live(plan(now) { $0.missedTaskID = 1 })
        XCTAssertEqual(line(rows, needs)?.trailing, "1 block ended")
        XCTAssertEqual(line(rows, needs)?.tone, .amber)
        var suggested = rows
        suggested.suggestions = [Suggestion(id: 1, title: "S", origin: "x", isMaybe: false, priority: 1, reason: "")]
        XCTAssertEqual(line(suggested)?.trailing, "1 suggestion")
        suggested.suggestions.append(Suggestion(id: 2, title: "T", origin: "x", isMaybe: false, priority: 1, reason: ""))
        XCTAssertEqual(line(suggested)?.trailing, "2 suggestions")
        XCTAssertNil(line(PanelSnapshot(today: [task(1)]))?.trailing)
    }

    func testEmptyTodayFallthrough() {
        let later = PanelSnapshot(later: [task(5, "Pick me", section: "this_week")])
        let withItem = PlanReadout.live(plan(now) { $0.pickTaskIDs = [5] })
        XCTAssertEqual(line(later, withItem)?.title, "Suggested: Pick 5")
        XCTAssertEqual(line(PanelSnapshot(doneToday: 3))?.title, "All 3 done")
        XCTAssertEqual(line(PanelSnapshot())?.title, "Nothing set for today")
    }

    func testAgedPlanDoesNotSuggest() {
        let later = PanelSnapshot(later: [task(5, section: "this_week")])
        let aged = PlanFreshness.classify(plan(now) { $0.pickTaskIDs = [5]; $0.ageMinutes = 5 }, now: now)
        XCTAssertEqual(line(later, aged)?.title, "Nothing set for today")
    }
}

final class ClockTests: XCTestCase {
    func testTwelveAndTwentyFourHour() {
        let at = date(4, 20)
        XCTAssertEqual(clock.full(at), "8:00 pm")
        XCTAssertEqual(PanelClock(uses24Hour: true).full(at), "20:00")
        XCTAssertEqual(clock.moment(at, now: date(3, 12)), "Wed 4 Nov, 8:00 pm")
        XCTAssertEqual(spanPhrase(minutes: 100), "1 h 40 min")
        XCTAssertEqual(spanPhrase(minutes: 45), "45 min")
        XCTAssertEqual(agePhrase(from: date(3, 9), to: date(3, 12)), "3 h ago")
    }

    func testGithubStatusHiddenWhenFresh() {
        let now = date(3, 12)
        XCTAssertNil(githubStatusLine(lastChecked: now.addingTimeInterval(-60), now: now))
        XCTAssertEqual(githubStatusLine(lastChecked: nil, now: now), "GitHub hasn’t been checked yet")
        XCTAssertEqual(githubStatusLine(lastChecked: now.addingTimeInterval(-7200), now: now), "GitHub last checked 2 h ago")
    }
}

final class StageGeometryTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)

    func testStageRoundTripsTheCornerForEveryAnchor() {
        let stage = StageGeometry.stageSize(maxPanelHeight: 640)
        XCTAssertEqual(stage.width, 496)
        XCTAssertEqual(stage.height, 760)
        for anchor in StageAnchor.allCases {
            let corner = CGPoint(x: 700, y: 400)
            let origin = StageGeometry.stageOrigin(corner: corner, anchor: anchor, stage: stage)
            XCTAssertEqual(StageGeometry.corner(stageOrigin: origin, anchor: anchor, stage: stage), corner)
        }
    }

    func testAnchoredCornerNeverMovesAsTheShapeGrows() {
        for anchor in StageAnchor.allCases {
            let corner = CGPoint(x: 500, y: 500)
            let pill = StageGeometry.shapeRect(corner: corner, anchor: anchor, size: CGSize(width: 200, height: 40))
            let panel = StageGeometry.shapeRect(corner: corner, anchor: anchor, size: CGSize(width: 360, height: 400))
            XCTAssertEqual(StageGeometry.cornerPoint(of: pill, anchor: anchor), corner)
            XCTAssertEqual(StageGeometry.cornerPoint(of: panel, anchor: anchor), corner)
        }
    }

    func testMaxHeightUsesRoomToTheFarEdge() {
        XCTAssertEqual(StageGeometry.maxPanelHeight(corner: CGPoint(x: 0, y: 900), anchor: .topLeft, visible: visible), 880)
        XCTAssertEqual(StageGeometry.maxPanelHeight(corner: CGPoint(x: 0, y: 300), anchor: .topLeft, visible: visible), 288)
        XCTAssertEqual(StageGeometry.maxPanelHeight(corner: CGPoint(x: 0, y: 700), anchor: .bottomLeft, visible: visible), 232)
    }

    func testQuadrantsComeFromTheShapeCentre() {
        let topLeft = CGRect(x: 10, y: 800, width: 100, height: 40)
        XCTAssertEqual(StageGeometry.anchor(forShape: topLeft, visible: visible), .topLeft)
        XCTAssertEqual(StageGeometry.anchor(forShape: topLeft.offsetBy(dx: 1200, dy: -700), visible: visible), .bottomRight)
    }

    func testSnapsNearEdgesAndOtherwiseStays() {
        let middle = CGRect(x: 600, y: 400, width: 200, height: 40)
        XCTAssertEqual(StageGeometry.settle(shape: middle, velocity: .zero, visible: visible), middle)
        let nearLeft = CGRect(x: 20, y: 400, width: 200, height: 40)
        XCTAssertEqual(StageGeometry.settle(shape: nearLeft, velocity: .zero, visible: visible).minX, 12)
        let thrown = StageGeometry.settle(shape: middle, velocity: CGVector(dx: 8000, dy: 0), visible: visible)
        XCTAssertEqual(thrown.maxX, 1500, "a throw projects 0.12 s ahead and snaps to the 12 pt inset")
        let off = CGRect(x: 600, y: 930, width: 200, height: 40)
        XCTAssertEqual(StageGeometry.settle(shape: off, velocity: .zero, visible: visible).maxY, 932)
    }

    func testVelocityUsesTheLastThreeSamples() {
        let samples: [(time: TimeInterval, point: CGPoint)] = [(0, .zero), (1, CGPoint(x: 1000, y: 0)), (1.01, CGPoint(x: 1010, y: 0)), (1.02, CGPoint(x: 1020, y: 10))]
        let velocity = StageGeometry.releaseVelocity(samples: samples)
        XCTAssertEqual(velocity.dx, 1000, accuracy: 0.01)
        XCTAssertEqual(velocity.dy, 500, accuracy: 0.01)
    }
}

final class KeyRoutingTests: XCTestCase {
    func testCompositionOwnsEverything() {
        let context = KeyContext(hasMarkedText: true, fieldHasText: true, hasCursor: true)
        for code in [KeyCode.returnKey, KeyCode.escape, KeyCode.up, KeyCode.delete] {
            XCTAssertEqual(routeKey(KeyInput(code: code), context), .passThrough)
        }
    }

    func testReturnDependsOnTheField() {
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey), KeyContext(fieldHasText: true)), .addFromReturn)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, command: true), KeyContext(fieldHasText: true)), .addToToday)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey), KeyContext()), .leave)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey), KeyContext(hasCursor: true)), .rowPrimary)
    }

    func testHoldingReturnCannotRepeat() {
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, isRepeat: true), KeyContext(hasCursor: true)), .swallow)
    }

    func testEscLeavesKeepingTheDraft() {
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.escape), KeyContext(fieldHasText: true)), .leave)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.w, command: true), KeyContext()), .leave)
    }

    func testArrowsOnlyMoveTheCursorWithAnEmptyField() {
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.down), KeyContext()), .cursorDown)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.up), KeyContext(fieldHasText: true)), .passThrough)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.delete), KeyContext(fieldHasText: true)), .passThrough)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.delete), KeyContext()), .passThrough)
    }

    func testOnlyAClickOrReturnCanWriteATask() {
        let writes: [KeyAction] = [.addFromReturn, .addToToday, .rowPrimary]
        for code in [KeyCode.delete, KeyCode.forwardDelete] {
            XCTAssertEqual(routeKey(KeyInput(code: code), KeyContext(hasCursor: true)), .passThrough, "Delete on a row writes nothing")
            XCTAssertFalse(writes.contains(routeKey(KeyInput(code: code, isRepeat: true), KeyContext(hasCursor: true))))
        }
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.z, command: true), KeyContext(hasCursor: true)), .swallow, "Command-Z undoes no task")
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.z, command: true, isRepeat: true), KeyContext()), .swallow)
    }

    func testCommandZAndEditing() {
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.z, command: true), KeyContext(fieldHasText: true)), .textUndo)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.z, command: true), KeyContext()), .swallow)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.v, command: true), KeyContext()), .edit(.paste))
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.space, option: true), KeyContext(fieldHasText: true)), .leave)
        XCTAssertEqual(routeKey(KeyInput(code: 4), KeyContext(hasCursor: true)), .typing)
    }

    func testCursorMovement() {
        XCTAssertEqual(moveCursor(nil, in: [1, 2, 3], down: true), 1)
        XCTAssertEqual(moveCursor(1, in: [1, 2, 3], down: false), nil, "up from the first row returns to the field")
        XCTAssertEqual(moveCursor(3, in: [1, 2, 3], down: true), 3)
        XCTAssertEqual(moveCursor(2, in: [1, 2, 3], down: true), 3)
        XCTAssertNil(moveCursor(nil as Int?, in: [], down: true))
    }

    func testHintsSayWhatKeysDo() {
        XCTAssertEqual(hintText(.empty), "Type to add a task. Esc to close.")
        XCTAssertEqual(hintText(.text), "Return adds to Today. Shift-Return puts it on the sticky, as typed.")
        XCTAssertEqual(hintText(.cursor(.today)), "Return marks done. \u{2318}\u{23CE} Start in Claude.")
        XCTAssertEqual(hintText(.cursor(.suggestion)), "Return adds it to Later. \u{2318}\u{23CE} Start in Claude.")
    }
}

final class PillTitleFitTests: XCTestCase {
    /// Every character is 10 pt wide.
    private func fit(_ title: String, _ width: CGFloat) -> String {
        fitPillTitle(title, width: width) { CGFloat($0.count) * 10 }
    }

    func testATitleThatFitsIsUntouched() {
        XCTAssertEqual(fit("Short", 100), "Short")
    }

    func testCutsBetweenWords() {
        XCTAssertEqual(fit("Build the first warm outreach list", 200), "Build the first\u{2026}")
    }

    func testCutsAWordWhenWordsWouldWasteTheRoom() {
        XCTAssertEqual(fit("Go Supercalifragilisticexpialidocious", 150), "Go Supercalifr\u{2026}")
    }

    func testNeverOverflows() {
        for width in stride(from: CGFloat(10), through: 300, by: 10) {
            XCTAssertLessThanOrEqual(CGFloat(fit("Build the first warm outreach list and referral offer", width).count) * 10, width)
        }
    }
}

final class UndoLedgerTests: XCTestCase {
    func testAFailureWithNoUndoWaitingLeavesNothingBehind() {
        var ledger = UndoLedger<Int>()
        ledger.writeStarted(1)
        ledger.writeFailed(1)
        ledger.writeStarted(1)
        ledger.undoRequested(1)
        XCTAssertTrue(ledger.takeUndo(1), "the second write succeeded, so its Undo has to run")
    }

    func testAFailureWithoutARetryStillCannotSwallowAnUndo() {
        var ledger = UndoLedger<Int>()
        ledger.writeFailed(1)
        ledger.undoRequested(1)
        XCTAssertTrue(ledger.takeUndo(1))
    }

    func testAnUndoBehindAFailedWriteHasNothingToReverse() {
        var ledger = UndoLedger<Int>()
        ledger.writeStarted(1)
        ledger.undoRequested(1)
        ledger.writeFailed(1)
        XCTAssertFalse(ledger.takeUndo(1))
        ledger.undoRequested(1)
        XCTAssertTrue(ledger.takeUndo(1), "that failure only counts once")
    }

    func testRowsDoNotAffectEachOther() {
        var ledger = UndoLedger<Int>()
        ledger.undoRequested(1)
        ledger.writeFailed(1)
        ledger.undoRequested(2)
        XCTAssertTrue(ledger.takeUndo(2))
    }
}

final class ScreenAndFullscreenTests: XCTestCase {
    private let pill = CGSize(width: 200, height: 40)

    func testACornerOnAGoneDisplayIsOffScreen() {
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let external = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let corner = CGPoint(x: 3000, y: 1000)
        XCTAssertTrue(StageGeometry.isOnScreen(corner: corner, anchor: .topRight, pill: pill, screens: [laptop, external]))
        XCTAssertFalse(StageGeometry.isOnScreen(corner: corner, anchor: .topRight, pill: pill, screens: [laptop]))
    }

    func testFullscreenAndZoomedWindowsOnANotchedDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let belowNotch = CGRect(x: 0, y: 32, width: 1512, height: 950)
        let zoomed = CGRect(x: 0, y: 33, width: 1512, height: 949)
        XCTAssertTrue(StageGeometry.windowFillsDisplay(window: display, display: display, safeTop: 32))
        XCTAssertTrue(StageGeometry.windowFillsDisplay(window: belowNotch, display: display, safeTop: 32))
        XCTAssertFalse(StageGeometry.windowFillsDisplay(window: zoomed, display: display, safeTop: 32), "a zoomed window isn’t fullscreen")
        XCTAssertTrue(StageGeometry.pillStepsOut(forFrontmost: "com.woozy.mail"), "Woozy Mail shows the list itself")
        XCTAssertFalse(StageGeometry.pillStepsOut(forFrontmost: "com.apple.Safari"))
        XCTAssertFalse(StageGeometry.pillStepsOut(forFrontmost: nil))
    }

    func testAZoomedWindowOnAPlainDisplayIsNotFullscreen() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertFalse(StageGeometry.windowFillsDisplay(window: CGRect(x: 0, y: 25, width: 1920, height: 1055), display: display, safeTop: 0))
        XCTAssertTrue(StageGeometry.windowFillsDisplay(window: display, display: display, safeTop: 0))
    }
}

final class LayoutSignatureTests: XCTestCase {
    func testALineAppearingInNextUpCountsAsAShift() {
        var content = PanelContent()
        content.nextUp = NextUpLines(line1: "In Studio until 4:03")
        var freed = content
        freed.nextUp = NextUpLines(line1: "Free until 2:03", line2: "Then Studio")
        XCTAssertNotEqual(content.layoutSignature, freed.layoutSignature)
    }

    func testAClockChangeAloneDoesNot() {
        var content = PanelContent()
        content.nextUp = NextUpLines(line1: "Free until 2:03", trailing: "4 min", line2: "Then Studio")
        var ticked = content
        ticked.nextUp = NextUpLines(line1: "Free until 2:03", trailing: "3 min", line2: "Then Studio")
        XCTAssertEqual(content.layoutSignature, ticked.layoutSignature)
    }
}
