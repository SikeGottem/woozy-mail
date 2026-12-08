// Tests the round-1 panel rules: To confirm, the honest Due list, why-line reasons, failure words, free slots, list counts and line-break helpers.
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func task(_ id: Int64, _ title: String = "Task", section: String = "this_week", priority: String = "medium", due: String? = nil, dueTime: String? = nil,
                  estimate: Int? = nil, status: String = "todo", project: String? = nil, description: String? = nil) -> TodoTask {
    TodoTask(id: id, title: title, section: section, status: status, priority: priority, dueDate: due, dueTime: dueTime, estimatedMinutes: estimate,
             projectName: project, taskDescription: description)
}

private func plain(_ text: String?) -> String? { text?.replacingOccurrences(of: "\u{00A0}", with: " ") }

/// Builds a plan from JSON fragments, relative to the fixed test clock.
private func plan(_ fields: String = "") throws -> Plan {
    let extra = fields.isEmpty ? "" : ", \(fields)"
    return try Plan.decode(Data(#"{"schema_version":1,"generated_at":"2026-11-03T12:00:00+11:00","calendar_known":true\#(extra)}"#.utf8))
}

final class ToConfirmTests: XCTestCase {
    private let now = date(4, 12)

    private func overdue(days: [(Int64, String, String)]) -> String {
        let rows = days.map { #"{"kind":"deadline","id":\#($0.0),"title":"\#($0.1)","status":"upcoming","due_date":"\#($0.2)"}"# }
        return #""overdue":[\#(rows.joined(separator: ","))],"config":{"overdue_grace_days":14}"#
    }

    func testDeadlinesPastGraceAreAskedAboutNotListedAsDue() throws {
        let readout = PlanReadout.live(try plan(overdue(days: [(5, "BLDG1012 A2: 3D-Print Readiness Check", "2026-08-07"), (6, "Recent one", "2026-11-01")])))
        let content = merge(PanelSnapshot(), readout, now: now, clock: clock)
        XCTAssertEqual(content.toConfirm.map(\.title), ["BLDG1012 A2: 3D-Print Readiness Check"])
        XCTAssertEqual(content.toConfirm.first?.detail, "Due 7 Aug. Did you hand it in?")
        XCTAssertEqual(content.dueSoon.map(\.title), ["Recent one"], "inside the grace period it’s still just late")
        XCTAssertFalse(content.dueSoon.contains { $0.title.hasPrefix("BLDG") })
    }

    func testTheEnginesOwnListIsUsedAndNotDoubled() throws {
        let fields = #""to_confirm":[{"kind":"stale_deadline","deadline_id":17,"title":"BLDG1012 A2: 3D-Print Readiness Check","due_date":"2026-08-07","text":"...Confirm what happened."},{"deadline_id":"bad"}],"overdue":[{"kind":"deadline","id":17,"title":"Same one","due_date":"2026-08-07"},{"kind":"deadline","id":18,"title":"Older file","due_date":"2026-08-08"}]"#
        let rows = merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).toConfirm
        XCTAssertEqual(rows.map(\.deadlineID), [17, 18])
        XCTAssertEqual(rows[0].title, "BLDG1012 A2: 3D-Print Readiness Check")
        XCTAssertEqual(rows[0].startTarget, StartTarget(kind: .deadline, id: 17))
    }

    func testTheGraceBoundaryIsExact() throws {
        let readout = PlanReadout.live(try plan(overdue(days: [(1, "Fourteen", "2026-10-21"), (2, "Fifteen", "2026-10-20")])))
        let content = merge(PanelSnapshot(), readout, now: now, clock: clock)
        XCTAssertEqual(content.dueSoon.map(\.title), ["Fourteen"])
        XCTAssertEqual(content.toConfirm.map(\.title), ["Fifteen"])
    }

    func testTheGracePeriodComesFromTheEngine() throws {
        let fields = #""overdue":[{"kind":"deadline","id":1,"title":"X","due_date":"2026-11-01"}],"config":{"overdue_grace_days":2}"#
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).toConfirm.map(\.title), ["X"])
    }

    func testStaleDeadlinesNeverReachTheAmberCardOrThePillCount() throws {
        let fields = overdue(days: [(5, "Old", "2026-08-07")]) + #","conflicts":[{"kind":"stale_deadline","text":"Old was due. Confirm what happened.","refs":["deadline:5"]},{"kind":"long_overdue","text":"Older task.","refs":["task:1"]}]"#
        let content = merge(PanelSnapshot(today: [task(1, section: "today")]), .live(try plan(fields)), now: now, clock: clock)
        XCTAssertTrue(content.attention.isEmpty)
        XCTAssertEqual(content.needsLook, 0)
        XCTAssertTrue(content.dueNotes.isEmpty, "the row and the list already say these")
        XCTAssertTrue(content.layoutSignature.contains("deadline:5"), "a row appearing can move what's under the pointer")
    }

    func testPastGraceTasksLeaveDueButStayInTheirList() {
        let old = task(9, "Long overdue", due: "2026-08-01")
        let snapshot = PanelSnapshot(later: [old], dueSoon: [old, task(8, "Recent", due: "2026-11-03")])
        let content = merge(snapshot, .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(content.dueSoon.map(\.title), ["Recent"])
        XCTAssertEqual(content.later.map(\.title), ["Long overdue"])
        XCTAssertEqual(content.laterWhy[9]?.facts.first?.replacingOccurrences(of: "\u{00A0}", with: " "), "Was due Sat 1 Aug", "it still says so, once, where it lives")
    }
}

final class AmberCardRulesTests: XCTestCase {
    private let now = date(4, 12)

    func testOnlyWhatNeedsHimInTheNextHoursIsAmber() throws {
        let fields = #"""
        "lanes":{"today":[{"kind":"task","id":1,"title":"A","due_date":"2026-11-05"},{"kind":"task","id":2,"title":"B","due_date":"2026-11-12"}]},
        "events_today":[{"id":"e1","title":"E","start":"2026-11-04T15:00:00+11:00","end":"2026-11-04T16:00:00+11:00"}],
        "conflicts":[
          {"kind":"blocked_due_soon","text":"A is due tomorrow but blocked.","refs":["task:1"]},
          {"kind":"blocked_due_soon","text":"B is due in 8 days but blocked.","refs":["task:2"]},
          {"kind":"not_enough_time","text":"B has too little time.","refs":["task:2"]},
          {"kind":"double_booked","text":"E and F overlap today.","refs":["event:e1","event:f1"]},
          {"kind":"double_booked","text":"G and H overlap Friday.","refs":["event:g","event:h"]},
          {"kind":"today_over_cap","text":"Over cap.","refs":[]}
        ]
        """#
        let snapshot = PanelSnapshot(today: [task(1, section: "today"), task(2, section: "today")])
        let content = merge(snapshot, .live(try plan(fields)), now: now, clock: clock)
        XCTAssertEqual(content.attention.map(\.text), ["A is due tomorrow but blocked.", "E and F overlap today."])
        XCTAssertEqual(content.dueNotes, ["B is due in 8 days but blocked.", "B has too little time.", "G and H overlap Friday."])
    }

    func testAnOldPlanStillSaysLastKnownOnBoth() throws {
        let fields = #""events_today":[{"id":"e1","title":"E","start":"2026-11-04T15:00:00+11:00","end":"2026-11-04T16:00:00+11:00"}],"conflicts":[{"kind":"double_booked","text":"Now.","refs":["event:e1"]},{"kind":"not_enough_time","text":"Later.","refs":[]}]"#
        let content = merge(PanelSnapshot(), .aged(try plan(fields), generatedAt: now.addingTimeInterval(-600)), now: now, clock: clock)
        XCTAssertEqual(content.attention.map(\.text), ["Last known: Now."])
        XCTAssertEqual(content.dueNotes, ["Last known: Later."])
    }

    func testAttentionIndexCopesWithAnythingTheModelHolds() {
        XCTAssertNil(attentionDisplayIndex(requested: 0, count: 0), "the crash: a card on its way out, with nothing left to show")
        XCTAssertNil(attentionDisplayIndex(requested: 3, count: 0))
        XCTAssertEqual(attentionDisplayIndex(requested: 5, count: 2), 1)
        XCTAssertEqual(attentionDisplayIndex(requested: -2, count: 2), 0)
        XCTAssertEqual(attentionDisplayIndex(requested: 1, count: 3), 1)
    }
}

final class DueListHonestyTests: XCTestCase {
    private let now = date(4, 12)

    private func rows(_ tasks: [TodoTask]) -> [DueRow] {
        merge(PanelSnapshot(dueSoon: tasks), .absent(.noFile), now: now, clock: clock).dueSoon
    }

    func testLatenessIsSaidOncePerRow() {
        let row = rows([task(1, "Tax form", due: "2026-11-02", project: "Admin")])[0]
        XCTAssertEqual(row.countdown, "2 days late")
        XCTAssertTrue(row.isOverdue)
        XCTAssertEqual(row.why?.text, "Admin", "the sub-line is for something else")
    }

    func testFutureRowsDontRepeatTheColumnEither() {
        let row = rows([task(1, "Essay", priority: "high", due: "2026-11-07")])[0]
        XCTAssertEqual(row.countdown, "in 3 days")
        XCTAssertEqual(row.why?.text, "High priority")
    }

    func testADueTimeThatHasPassedShowsAsLate() {
        let row = rows([task(1, "Form", due: "2026-11-04", dueTime: "00:30")])[0]
        XCTAssertEqual(row.minutesLate, 690)
        XCTAssertEqual(row.countdown, "11h late")
        XCTAssertTrue(row.isOverdue)
        XCTAssertEqual(row.why?.text, "Was\u{00A0}due\u{00A0}12:30\u{00A0}am")
    }

    func testADueTimeStillToComeSaysWhen() {
        let row = rows([task(1, "Form", due: "2026-11-04", dueTime: "21:00")])[0]
        XCTAssertNil(row.minutesLate)
        XCTAssertEqual(row.countdown, "Today")
        XCTAssertEqual(row.why?.text, "Due\u{00A0}9:00\u{00A0}pm\u{00A0}today", "a fact that doesn't split across lines")
    }

    func testMinutesUnderAnHour() {
        let row = rows([task(1, "Form", due: "2026-11-04", dueTime: "11:20")])[0]
        XCTAssertEqual(row.countdown, "40m late")
    }

    func testAnUnreadableTimeIsIgnoredNotGuessed() {
        let row = rows([task(1, "Form", due: "2026-11-04", dueTime: "soon")])[0]
        XCTAssertEqual(row.countdown, "Today")
        XCTAssertNil(row.why)
    }
}

final class WhyReasonTests: XCTestCase {
    private let now = date(4, 12)

    func testAShortFirstSentenceReplacesTheLabel() {
        let why = whyLine(WhyInput(priority: "high", projectName: "Kelp", title: "Post", taskDescription: "Nadia needs the November set. Then more detail follows here."), now: now, clock: clock)
        XCTAssertEqual(why?.text, "Nadia needs the November set. Kelp")
    }

    func testTheLabelStaysOnlyWhenThereIsNothingBetter() {
        XCTAssertEqual(whyLine(WhyInput(priority: "high", projectName: "Kelp"), now: now, clock: clock)?.text, "High priority. Kelp")
        XCTAssertEqual(whyLine(WhyInput(priority: "critical"), now: now, clock: clock)?.text, "Critical priority")
        XCTAssertEqual(whyLine(WhyInput(dueDate: "2026-11-05", priority: "high"), now: now, clock: clock)?.text, "Due tomorrow")
    }

    func testALongDescriptionIsNeverShown() {
        let long = String(repeating: "word ", count: 20) + "end."
        XCTAssertEqual(whyLine(WhyInput(priority: "high", taskDescription: long), now: now, clock: clock)?.text, "High priority")
    }

    func testTheRowCannotGrowALine() {
        // Without the sentence this is one line. With it, it would be two, so the sentence stays out.
        let input = WhyInput(dueDate: "2026-11-05", priority: "high", originSender: "Alex",
                             taskDescription: "Final logo files and invoice for rebrand work.")
        let why = whyLine(input, now: now, clock: clock)
        XCTAssertEqual(why?.text, "Due tomorrow. Alex")
    }

    func testFirstSentenceRules() {
        XCTAssertEqual(shortFirstSentence("Final files for the rebrand. More here."), "Final files for the rebrand")
        XCTAssertEqual(shortFirstSentence("Ask Jordan about this\nSecond line"), "Ask Jordan about this")
        XCTAssertNil(shortFirstSentence("e.g. this"), "a fragment cut at an abbreviation says nothing")
        XCTAssertNil(shortFirstSentence("Same as title here", title: "same as title here"))
        XCTAssertNil(shortFirstSentence(nil))
        XCTAssertNil(shortFirstSentence("   "))
        XCTAssertEqual(shortFirstSentence("Version 1.2 of the logo needs review"), "Version 1.2 of the logo needs review", "a dot inside a word doesn’t end a sentence")
    }

    func testInProgressShowsItsAgeFromTheEngine() {
        let touched = now.addingTimeInterval(-56 * 86400)
        XCTAssertEqual(whyLine(WhyInput(lastTouched: touched, status: "in_progress"), now: now, clock: clock)?.text, "In progress, no edit in 8 weeks")
        XCTAssertEqual(whyLine(WhyInput(lastTouched: now.addingTimeInterval(-86400), status: "in_progress"), now: now, clock: clock)?.text, "In progress")
        XCTAssertEqual(whyLine(WhyInput(lastTouched: now.addingTimeInterval(-9 * 86400), status: "in_progress"), now: now, clock: clock)?.text, "In progress, no edit in 9 days")
        XCTAssertEqual(whyLine(WhyInput(status: "in_progress"), now: now, clock: clock)?.text, "In progress", "no invented age when the engine doesn’t say")
        XCTAssertEqual(whyLine(WhyInput(lastTouched: touched, status: "todo"), now: now, clock: clock)?.facts, nil)
    }

    func testLastTouchedDecodesInTheEnginesFormsAndToleratesItsAbsence() throws {
        let decoded = try plan(#""overdue":[{"kind":"task","id":1,"title":"A","last_touched":"2026-09-01T10:00:00+10:00","due_time":"09:00","minutes_late":30,"estimated_minutes":45},{"kind":"task","id":2,"title":"B"},{"kind":"task","id":3,"title":"C","last_touched":"2026-09-01 10:00:00"}]"#)
        XCTAssertEqual(decoded.overdue[0].lastTouched, PlanTime.parse("2026-09-01T00:00:00Z"))
        XCTAssertEqual(decoded.overdue[0].dueTime, "09:00")
        XCTAssertEqual(decoded.overdue[0].minutesLate, 30)
        XCTAssertEqual(decoded.overdue[0].estimatedMinutes, 45)
        XCTAssertNil(decoded.overdue[1].lastTouched)
        XCTAssertNotNil(decoded.overdue[2].lastTouched)
    }

    func testTodayRowsCarryTheEnginesAge() throws {
        let fields = #""lanes":{"today":[{"kind":"task","id":1,"title":"A","last_touched":"2026-09-01T10:00:00+10:00"}]}"#
        let content = merge(PanelSnapshot(today: [task(1, section: "today", status: "in_progress")]), .live(try plan(fields)), now: now, clock: clock)
        XCTAssertEqual(content.today[0].why?.text, "In progress, no edit in 9 weeks")
    }

}

final class FailureWordsTests: XCTestCase {
    private let now = date(4, 12)
    private func generated(minutes: Double) throws -> Plan {
        let stamp = ISO8601DateFormatter().string(from: now.addingTimeInterval(minutes * 60))
        return try Plan.decode(Data(#"{"schema_version":1,"generated_at":"\#(stamp)","calendar_known":true}"#.utf8))
    }

    func testAPlanFromTheFutureIsAged() throws {
        XCTAssertTrue({ if case .live = PlanFreshness.classify(try! generated(minutes: 0.5), now: now) { true } else { false } }(), "30 s ahead is ordinary drift")
        let ahead = PlanFreshness.classify(try generated(minutes: 2), now: now)
        XCTAssertTrue({ if case .aged = ahead { true } else { false } }())
        let content = merge(PanelSnapshot(), ahead, now: now, clock: clock)
        XCTAssertEqual(content.planStatus, "The plan’s clock is ahead of this Mac, so times may be wrong. Check the date and time.")
        XCTAssertEqual(content.nextUp?.line1.hasPrefix("Last known:"), true, "it can’t claim free time")
    }

    func testAFutureDateOnAnotherDaySaysSoInTheHeader() throws {
        let content = merge(PanelSnapshot(), PlanFreshness.classify(try generated(minutes: 48 * 60), now: now), now: now, clock: clock)
        XCTAssertEqual(content.nextUp?.line2, "The plan’s clock is ahead of this Mac, so no times are shown")
    }

    func testDegradedCoversAbsentAgedDeadAndABadCalendarButNotAGoodPlan() throws {
        XCTAssertFalse(PlanFreshness.isDegraded(.live(try plan())))
        XCTAssertTrue(PlanFreshness.isDegraded(.aged(try plan(), generatedAt: now)))
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            XCTAssertTrue(PlanFreshness.isDegraded(.absent(reason)))
        }
        XCTAssertTrue(PlanFreshness.isDegraded(.live(try Plan.decode(Data(#"{"schema_version":1,"generated_at":"2026-11-03T12:00:00+11:00","calendar_known":false}"#.utf8)))))
        XCTAssertTrue(PlanFreshness.isDegraded(.live(try plan(#""stale_sources":["calendar"]"#))))
    }

    func testRefreshFlagIsRateLimited() {
        XCTAssertTrue(EngineRefreshFlag.shouldTouch(now: now, last: nil))
        XCTAssertFalse(EngineRefreshFlag.shouldTouch(now: now, last: now.addingTimeInterval(-19)))
        XCTAssertTrue(EngineRefreshFlag.shouldTouch(now: now, last: now.addingTimeInterval(-20)))
        XCTAssertTrue(EngineRefreshFlag.shouldTouch(now: now, last: now.addingTimeInterval(30)), "a clock that went backward can’t silence it")
    }

    func testRefreshFlagTouchesOnlyAnExistingHome() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let flag = EngineRefreshFlag(planURL: dir.appendingPathComponent("state.json"))
        XCTAssertEqual(flag.url.lastPathComponent, "refresh-request")
        XCTAssertFalse(flag.touch(), "never creates the home")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(flag.touch(now: Date(timeIntervalSince1970: 1000)))
        XCTAssertTrue(flag.touch(now: Date(timeIntervalSince1970: 2000)))
        let stamp = try FileManager.default.attributesOfItem(atPath: flag.url.path)[.modificationDate] as? Date
        XCTAssertEqual(stamp, Date(timeIntervalSince1970: 2000), "the watcher looks at the mtime")
    }
}

final class CalendarControlRulesTests: XCTestCase {
    private let now = date(4, 12)

    private func free(_ pairs: [(String, String)]) -> String {
        let blocks = pairs.map { #"{"start":"\#($0.0)","end":"\#($0.1)","minutes":1,"overlaps_free_marked":[]}"# }.joined(separator: ",")
        return #""free_today":{"known":true,"blocks":[\#(blocks)]}"#
    }

    func testSlotsStartOnFiveMinuteMarksInsideABlockThatFits() throws {
        let blocks = try plan(free([("2026-11-04T13:02:00+11:00", "2026-11-04T13:40:00+11:00"), ("2026-11-04T15:00:00+11:00", "2026-11-04T17:00:00+11:00")])).freeToday!.blocks
        let thirty = nextFreeSlot(minutes: 30, blocks: blocks, earliest: now)
        XCTAssertEqual(thirty?.start, date(4, 13, 5))
        XCTAssertEqual(thirty?.end, date(4, 13, 35))
        XCTAssertEqual(nextFreeSlot(minutes: 60, blocks: blocks, earliest: now)?.start, date(4, 15), "the first block is too short")
        XCTAssertNil(nextFreeSlot(minutes: 180, blocks: blocks, earliest: now), "no size is forced in")
        XCTAssertNil(nextFreeSlot(minutes: 0, blocks: blocks, earliest: now))
        XCTAssertNil(nextFreeSlot(minutes: 60, blocks: blocks, earliest: now, latest: date(4, 15, 30)), "never past the due moment")
    }

    func testBlockTimeNeedsARealEstimate() throws {
        let readout = PlanReadout.live(try plan(free([("2026-11-04T13:00:00+11:00", "2026-11-04T17:00:00+11:00")])))
        let snapshot = PanelSnapshot(today: [task(1, section: "today", estimate: 60), task(2, section: "today"), task(3, section: "today", estimate: 0)])
        let rows = merge(snapshot, readout, now: now, clock: clock).today
        XCTAssertEqual(rows[0].blockSlot?.start, date(4, 13))
        XCTAssertEqual(rows[0].blockSlot?.minutes, 60)
        XCTAssertNil(rows[1].blockSlot, "no estimate, nothing offered, no size invented")
        XCTAssertNil(rows[2].blockSlot)
    }

    func testBlockTimeRefusesAStaleCalendarAndATaskAlreadyBlocked() throws {
        let fields = free([("2026-11-04T13:00:00+11:00", "2026-11-04T17:00:00+11:00")])
        let snapshot = PanelSnapshot(today: [task(1, section: "today", estimate: 60)])
        XCTAssertNil(merge(snapshot, .live(try plan(fields + #","stale_sources":["calendar"]"#)), now: now, clock: clock).today[0].blockSlot)
        XCTAssertNil(merge(snapshot, .aged(try plan(fields), generatedAt: now.addingTimeInterval(-600)), now: now, clock: clock).today[0].blockSlot)
        let booked = fields + #","events_today":[{"id":"b","title":"B","start":"2026-11-04T18:00:00+11:00","end":"2026-11-04T19:00:00+11:00","tagged":true,"task_id":1}]"#
        XCTAssertNil(merge(snapshot, .live(try plan(booked)), now: now, clock: clock).today[0].blockSlot)
        let unknown = try Plan.decode(Data(#"{"schema_version":1,"generated_at":"2026-11-04T12:00:00+11:00","calendar_known":false,"free_today":{"known":false,"blocks":null}}"#.utf8))
        XCTAssertNil(merge(snapshot, .live(unknown), now: now, clock: clock).today[0].blockSlot, "an unknown calendar is never free time")
    }

    func testBlockTimeLooksAheadThroughTheWeekButNotPastTheDueDate() throws {
        let week = #""free_today":{"known":true,"blocks":[]},"free_week":{"known":true,"days":[{"blocks":[{"start":"2026-11-06T10:00:00+11:00","end":"2026-11-06T12:00:00+11:00","overlaps_free_marked":[]}]}]}"#
        let readout = PlanReadout.live(try plan(week))
        XCTAssertEqual(merge(PanelSnapshot(today: [task(1, section: "today", estimate: 60)]), readout, now: now, clock: clock).today[0].blockSlot?.start, date(6, 10))
        XCTAssertNil(merge(PanelSnapshot(today: [task(1, section: "today", due: "2026-11-05", estimate: 60)]), readout, now: now, clock: clock).today[0].blockSlot)
    }

    func testPicksCarryTheEnginesEstimate() throws {
        let fields = free([("2026-11-04T13:00:00+11:00", "2026-11-04T17:00:00+11:00")]) + #","today_picks":[{"kind":"task","id":5,"title":"P","estimated_minutes":30},{"kind":"task","id":6,"title":"Q"},{"kind":"deadline","id":7,"title":"D","estimated_minutes":30}]"#
        let picks = merge(PanelSnapshot(later: [task(5), task(6)]), .live(try plan(fields)), now: now, clock: clock).picks
        XCTAssertEqual(picks.map { $0.blockSlot?.minutes }, [30, nil, nil], "a deadline has no task to block for")
    }

    func testFindANewTimeMovesOnlyWithACalendarAFitAndFreshData() throws {
        let missed = #""missed_blocks":[{"event_id":"e","calendar_id":"c","task_id":1,"task_title":"T","start":"2026-11-04T09:00:00+11:00","end":"2026-11-04T10:00:00+11:00","minutes":60,"has_later_block":false,"stale":false}]"#
        let snapshot = PanelSnapshot(today: [task(1, section: "today")])
        let fits = merge(snapshot, .live(try plan(missed + "," + free([("2026-11-04T13:00:00+11:00", "2026-11-04T17:00:00+11:00")]))), now: now, clock: clock).attention[0]
        XCTAssertEqual(fits.move, AttentionCard.Move(calendarID: "c", eventID: "e", slot: PlanSlot(start: date(4, 13), end: date(4, 14))))
        XCTAssertEqual(fits.text, "Your block for \u{201C}T\u{201D} ended at 10:00\u{00A0}am. Task is still open.", "ended, task open: not an accusation that he skipped it")

        let noRoom = merge(snapshot, .live(try plan(missed + "," + free([]))), now: now, clock: clock).attention[0]
        XCTAssertFalse(noRoom.canReschedule)
        XCTAssertEqual(noRoom.note, "No free time fits in the next week")

        let aged = merge(snapshot, .aged(try plan(missed + "," + free([("2026-11-04T13:00:00+11:00", "2026-11-04T17:00:00+11:00")])), generatedAt: now.addingTimeInterval(-600)), now: now, clock: clock).attention[0]
        XCTAssertFalse(aged.canReschedule)
        XCTAssertEqual(aged.note, "Calendar is out of date, so this can’t move yet")
    }
}

final class ListCountTests: XCTestCase {
    private func edges(_ count: Int, step: CGFloat = 40) -> [ListRowEdge] {
        (1...count).map { ListRowEdge(wordsBottom: CGFloat($0) * step, frameBottom: CGFloat($0) * step) }
    }

    func testTheCountIsTheRowsMinusThoseSeen() {
        let rows = edges(28)
        XCTAssertEqual(listFold(edges: rows, offset: 0, regionHeight: 262, band: 22, atEnd: false).hiddenCounted, 22, "6 fully visible above the band")
        XCTAssertEqual(listFold(edges: rows, offset: 0, regionHeight: 260, band: 22, atEnd: false).hiddenCounted, 23, "a clipped row still counts as more")
        XCTAssertEqual(listFold(edges: rows, offset: 0, regionHeight: 262, band: 22, atEnd: true).hiddenCounted, 0)
        XCTAssertEqual(listFold(edges: rows, offset: 40, regionHeight: 262, band: 22, atEnd: false).hiddenCounted, 21, "scrolling down takes one off")
    }

    func testAFoldOnlyCountsWhatTheLabelCounts() {
        let rows = edges(2) + [ListRowEdge(wordsBottom: 400, frameBottom: 400, counted: false)]
        let fold = listFold(edges: rows, offset: 0, regionHeight: 200, band: 22, atEnd: false)
        XCTAssertEqual(fold.hiddenCounted, 0)
        XCTAssertFalse(fold.isClear, "something is still down there, so the foot can't go quiet")
    }
}

final class LineBreakTests: XCTestCase {
    func testALongTitleNeverEndsOnOneWord() {
        XCTAssertEqual("Send Alex the logo".keepingLastWordsTogether, "Send Alex the\u{00A0}logo")
        XCTAssertEqual("Book venue".keepingLastWordsTogether, "Book venue", "two words have nothing to protect")
        XCTAssertEqual("Word".keepingLastWordsTogether, "Word")
        let long = "See https://example.com/a/very/long/path/that/would/overflow here"
        XCTAssertEqual(long.keepingLastWordsTogether, long, "a pair too wide to fit on a line is left alone")
    }

    func testTheHeaderBreaksBeforeTheDateNotInsideIt() throws {
        let readout = PlanReadout.live(try plan(#""next_up":{"next_event":{"id":"e","title":"AAYA meeting","start":"2026-11-06T20:00:00+11:00","end":"2026-11-06T21:00:00+11:00"},"free_now":false}"#))
        let line = merge(PanelSnapshot(), readout, now: date(4, 12), clock: clock).nextUp?.line1
        XCTAssertEqual(line, "Next: AAYA meeting, Fri\u{00A0}6\u{00A0}Nov,\u{00A0}8:00\u{00A0}pm")
    }

    func testLeadStartGoesWhereThereIsRoom() {
        XCTAssertEqual(leadStartPlacement(whyWidth: 100, available: 298, wordWidth: 90, iconWidth: 16), .whyWord)
        XCTAssertEqual(leadStartPlacement(whyWidth: 250, available: 298, wordWidth: 90, iconWidth: 16), .whyIcon)
        XCTAssertEqual(leadStartPlacement(whyWidth: 290, available: 298, wordWidth: 90, iconWidth: 16), .firstLine)
        XCTAssertEqual(leadStartPlacement(whyWidth: nil, available: 298, wordWidth: 90, iconWidth: 16), .firstLine)
    }
}
