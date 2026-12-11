// Tests the round-2 panel rules: all-day wording, one order, plan-only issues, Today's reasons, cutting between words, deadlines, questions, intake lines, WAL reads and labels.
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 11) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TodoDatabase.timeZone
    return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private func plain(_ text: String?) -> String? { text?.replacingOccurrences(of: "\u{00A0}", with: " ") }

private func task(_ id: Int64, _ title: String = "Task", section: String = "this_week", priority: String = "medium", due: String? = nil,
                  status: String = "todo", project: String? = nil, description: String? = nil) -> TodoTask {
    TodoTask(id: id, title: title, section: section, status: status, priority: priority, dueDate: due, projectName: project, taskDescription: description)
}

private func plan(_ fields: String = "", generated: String = "2026-11-04T12:00:00+11:00") throws -> Plan {
    let extra = fields.isEmpty ? "" : ", \(fields)"
    return try Plan.decode(Data(#"{"schema_version":1,"generated_at":"\#(generated)","calendar_known":true\#(extra)}"#.utf8))
}

final class AllDayWordingTests: XCTestCase {
    private let now = date(4, 12)

    /// The real row from the calendar on 4 Nov: free-marked, 2 to 5 Nov with an exclusive end.
    private let directorInterviews = #""free_today":{"known":true,"blocks":[{"start":"2026-11-04T08:00:00+11:00","end":"2026-11-04T22:00:00+11:00","overlaps_free_marked":[{"title":"director interviews","start":"2026-11-02","end":"2026-11-05","all_day":true,"why_not_busy":"marked free"}]}]},"next_up":{"free_now":true,"free_until":"2026-11-04T22:00:00+11:00","calendar_stale":false}"#

    func testTheRealDirectorInterviewsRowHasNoInventedTime() throws {
        let lines = composeNextUp(plan: try plan(directorInterviews), aged: false, dead: false, now: now, clock: clock)
        XCTAssertEqual(plain(lines.alsoOn), "Also on: director interviews, through Wed 4 Nov")
        XCTAssertFalse(lines.alsoOn?.contains("12:00") ?? true)
    }

    func testAnOlderFileWithNoAllDayFlagIsStillReadFromItsBareDates() throws {
        let fields = directorInterviews.replacingOccurrences(of: #""all_day":true,"#, with: "")
        let lines = composeNextUp(plan: try plan(fields), aged: false, dead: false, now: now, clock: clock)
        XCTAssertEqual(plain(lines.alsoOn), "Also on: director interviews, through Wed 4 Nov")
    }

    func testATimedRowFromAnEarlierDaySaysSince() throws {
        let fields = #""free_today":{"known":true,"blocks":[{"start":"2026-11-04T08:00:00+11:00","end":"2026-11-04T22:00:00+11:00","overlaps_free_marked":[{"title":"Marketing retreat","start":"2026-11-02T09:00:00+11:00","end":"2026-11-06T17:00:00+11:00","all_day":false}]}]},"next_up":{"free_now":true,"free_until":"2026-11-04T22:00:00+11:00"}"#
        let lines = composeNextUp(plan: try plan(fields), aged: false, dead: false, now: now, clock: clock)
        XCTAssertEqual(plain(lines.alsoOn), "Also on: Marketing retreat, since Mon (doesn’t block time)")
    }

    func testATimedRowStartingTodayKeepsItsTime() throws {
        let fields = #""free_today":{"known":true,"blocks":[{"start":"2026-11-04T08:00:00+11:00","end":"2026-11-04T22:00:00+11:00","overlaps_free_marked":[{"title":"Flight","start":"2026-11-04T15:00:00+11:00","end":"2026-11-04T16:00:00+11:00"}]}]},"next_up":{"free_now":true,"free_until":"2026-11-04T22:00:00+11:00"}"#
        XCTAssertEqual(plain(composeNextUp(plan: try plan(fields), aged: false, dead: false, now: now, clock: clock).alsoOn), "Also on: Flight, 3:00 pm (doesn’t block time)")
    }

    func testSinceFallsBackToADateBeyondAWeek() {
        XCTAssertEqual(clock.since(date(28, 9, month: 10), now: now), "since 28 Oct")
        XCTAssertEqual(clock.since(date(29, 9, month: 10), now: now), "since Thu")
    }

    private let away = #""next_up":{"current_event":{"id":"a","title":"Away at conference","start":"2026-11-02","end":"2026-11-06","all_day":true,"busy":true},"free_now":false,"calendar_stale":false}"#

    func testABusyAllDayEventSaysThroughInBothHeaderAndPill() throws {
        let readout = PlanReadout.live(try plan(away))
        let content = merge(PanelSnapshot(today: [task(1, "One", section: "today")]), readout, now: now, clock: clock)
        XCTAssertEqual(plain(content.nextUp?.line1), "In Away at conference through Thu 5 Nov")
        XCTAssertEqual(content.currentEventTitle, "Away at conference")
        XCTAssertEqual(content.currentEventUntil, "through Thu 5 Nov")
        let pill = pillLine(content: content, load: .loaded, confirmation: nil, draft: "")
        XCTAssertEqual(pill?.title, "Away at conference")
        XCTAssertEqual(pill?.trailing, "through Thu 5 Nov")
    }

    func testAStaleCalendarSaysThroughToo() throws {
        let fields = away + #","stale_sources":["calendar"]"#
        let lines = composeNextUp(plan: try plan(fields), aged: false, dead: false, now: now, clock: clock)
        XCTAssertEqual(plain(lines.line1), "Last known: Away at conference through Thu 5 Nov")
    }

    func testAnAllDayRowAcrossTheDaylightChangeStillLandsOnItsLastDay() {
        // Clocks go back on 5 Apr 2026 in Sydney. Minus one day, not minus 24 hours.
        let end = PlanTime.parse("2026-04-06")!
        XCTAssertEqual(clock.through(allDayEnd: end), "through Sun 5 Apr")
    }
}

final class OneOrderTests: XCTestCase {
    private let now = date(4, 12)

    func testLaterAndTodayFollowTheEnginesLanes() throws {
        let fields = #""lanes":{"today":[{"kind":"task","id":3,"title":"C"},{"kind":"task","id":1,"title":"A"},{"kind":"task","id":2,"title":"B"}],"waiting":[],"later":[{"kind":"task","id":12,"title":"Due 9 Nov"},{"kind":"task","id":10,"title":"Waystone"},{"kind":"task","id":11,"title":"Grasshopper"}]}"#
        let snapshot = PanelSnapshot(today: [task(1, "A", section: "today"), task(2, "B", section: "today"), task(3, "C", section: "today")],
                                     later: [task(10, "Waystone", priority: "high"), task(11, "Grasshopper", priority: "high"), task(12, "Due 9 Nov", due: "2026-11-09")])
        let content = merge(snapshot, .live(try plan(fields)), now: now, clock: clock)
        XCTAssertEqual(content.later.map(\.id), [12, 10, 11])
        XCTAssertEqual(content.today.map(\.id), [3, 1, 2])
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "")?.title, "C")
    }

    func testARowThePlanHasntSeenGoesLastInItsOwnOrder() throws {
        let fields = #""lanes":{"today":[],"waiting":[],"later":[{"kind":"task","id":12,"title":"Known"}]}"#
        let snapshot = PanelSnapshot(later: [task(10, "New A"), task(11, "New B"), task(12, "Known")])
        XCTAssertEqual(merge(snapshot, .live(try plan(fields)), now: now, clock: clock).later.map(\.id), [12, 10, 11])
    }

    func testWithNoPlanTheDatabaseOrderStands() {
        let snapshot = PanelSnapshot(later: [task(12, "Due"), task(10, "Other")])
        XCTAssertEqual(merge(snapshot, .absent(.noFile), now: now, clock: clock).later.map(\.id), [12, 10])
    }
}

final class FallbackOrderTests: CopyTestCase {
    func testDueDateComesBeforePriorityWithNoPlan() throws {
        TestDB.exec(url, """
        DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks;
        INSERT INTO tasks (id, title, status, priority, section, due_date, context) VALUES
          (1, 'High, undated', 'todo', 'high', 'this_week', NULL, 't'),
          (2, 'Medium, due later', 'todo', 'medium', 'this_week', '2026-11-20', 't'),
          (3, 'Low, due soon', 'todo', 'low', 'this_week', '2026-11-09', 't'),
          (4, 'Critical, undated', 'todo', 'critical', 'this_week', NULL, 't'),
          (5, 'Low, same day', 'todo', 'low', 'today', '2026-11-05', 't'),
          (6, 'High, same day', 'todo', 'high', 'today', '2026-11-05', 't');
        """)
        let snapshot = try db.loadSnapshot(now: date(4, 12))
        XCTAssertEqual(snapshot.later.map(\.id), [3, 2, 4, 1])
        XCTAssertEqual(snapshot.today.map(\.id), [6, 5], "on the same date the label still decides")
    }
}

final class PlanIssuesTests: XCTestCase {
    private let now = date(4, 12)

    func testIssuesComeFromThePlanAndBadLinksAreDropped() throws {
        let fields = #""repo_issues":[{"repository":"tidepool","number":12,"title":"Fix spawn","url":"https://github.com/woozy-example/tidepool/issues/12"},{"repository":"x","number":1,"title":"Bad scheme","url":"javascript:alert(1)"},{"title":"No url","number":2},{"repository":"y","number":3,"title":"","url":"https://github.com/a/b/issues/3"}]"#
        let content = merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock)
        XCTAssertEqual(content.repoIssues.map(\.title), ["Fix spawn"])
        XCTAssertEqual(content.repoIssues.first?.repository, "tidepool")
        XCTAssertTrue(content.layoutSignature.contains { $0.hasPrefix("i") })
    }

    func testWithNoPlanThereAreNoIssuesAndNoGitHubLine() {
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            let content = merge(PanelSnapshot(), .absent(reason), now: now, clock: clock)
            XCTAssertEqual(content.repoIssues, [])
            XCTAssertNil(content.githubStatus)
        }
    }

    func testAStaleGitHubSourceSaysSoAndAFreshOneDoesnt() throws {
        let stale = #""sources":{"github":{"verified_at":"2026-11-04T09:00:00+11:00","stale":true}}"#
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan(stale)), now: now, clock: clock).githubStatus, "GitHub last checked 3 h ago")
        let fresh = #""sources":{"github":{"verified_at":"2026-11-04T09:00:00+11:00","stale":false}}"#
        XCTAssertNil(merge(PanelSnapshot(), .live(try plan(fresh)), now: now, clock: clock).githubStatus, "the engine decides what stale means for this source")
    }
}

final class TodayReasonTests: XCTestCase {
    private let now = date(4, 12)
    private let clash = WhyInput(dueDate: "2026-11-05", priority: "high", title: "Open the Builder's reply",
                                taskDescription: "Clashes with Thu's test if not excused. The test is probably in Thu's tutorial.")

    func testTodayAlwaysShowsTheSentenceAfterTheDueFact() {
        XCTAssertEqual(whyLine(clash, now: now, clock: clock, todayLane: true)?.text, "Due tomorrow. Clashes with Thu's test if not excused.")
    }

    func testOtherListsKeepTheOneLineBudget() {
        XCTAssertEqual(whyLine(clash, now: now, clock: clock)?.text, "Due tomorrow", "this sentence would make a Later row grow a line")
    }

    func testAShortSentenceStillCounts() {
        let input = WhyInput(dueDate: "2026-11-05", title: "Time 5 wheel releases", taskDescription: "Same test. More after that.")
        XCTAssertEqual(whyLine(input, now: now, clock: clock, todayLane: true)?.text, "Due tomorrow. Same test.")
    }

    func testHighPriorityGoesWheneverASentenceExists() {
        let long = "This reason is far too long to fit any why-line in the Later list without pushing the row onto another line."
        XCTAssertEqual(whyLine(WhyInput(priority: "high", title: "T", taskDescription: long), now: now, clock: clock)?.text, "High priority", "no usable sentence in the one-line budget")
        XCTAssertFalse(whyLine(WhyInput(priority: "high", title: "T", taskDescription: long), now: now, clock: clock, todayLane: true)?.text.contains("High priority") ?? true, "Today always has room for it")
        XCTAssertEqual(whyLine(WhyInput(priority: "high", title: "T", taskDescription: "Clashes with the test."), now: now, clock: clock)?.text, "Clashes with the test")
        let today = whyLine(WhyInput(priority: "high", title: "T", taskDescription: "Clashes with the test."), now: now, clock: clock, todayLane: true)
        XCTAssertEqual(today?.text, "Clashes with the test.")
        XCTAssertEqual(whyLine(WhyInput(priority: "high"), now: now, clock: clock, todayLane: true)?.text, "High priority", "still there when nothing else is known")
    }

    func testAnOverlongSentenceIsCutBetweenWords() throws {
        let long = "Create and send the final invoice only after Beau accepts the launch and handoff milestone from the signed scope"
        let why = try XCTUnwrap(whyLine(WhyInput(title: "T", taskDescription: long), now: now, clock: clock, todayLane: true))
        XCTAssertTrue(why.text.hasSuffix("\u{2026}"), why.text)
        XCTAssertLessThanOrEqual(why.text.count, todayReasonCharacters)
        XCTAssertTrue(long.hasPrefix(String(why.text.dropLast())), why.text)
        XCTAssertTrue(long.dropFirst(why.text.count - 1).hasPrefix(" "), "cut at a space: \(why.text)")
    }

    func testAnAbbreviationIsNotASentence() {
        XCTAssertNil(whyLine(WhyInput(title: "T", taskDescription: "e.g. this"), now: now, clock: clock, todayLane: true))
    }

    func testTheHonestWasDueLineSurvives() {
        let input = WhyInput(title: "Check Moodle shows your ARTS2301 A2 PDF as submitted", taskDescription: "Was due Sun 1 Nov; no receipt seen. Final PDF was ready.")
        XCTAssertEqual(whyLine(input, now: now, clock: clock, todayLane: true)?.text, "Was due Sun 1 Nov; no receipt seen.")
    }

    func testALinkAlwaysKeepsItsPlaceAndAPlainNameOnlyIfItFits() {
        let url = URL(string: "https://mail.google.com/x")!
        let withLink = WhyInput(dueDate: "2026-11-05", originSender: "Email from Alex Example", originURL: url, title: "T",
                                taskDescription: "A reason that takes up a good deal of the room on the second line here.")
        XCTAssertEqual(whyLine(withLink, now: now, clock: clock, todayLane: true)?.originURL, url)
        let tight = WhyInput(dueDate: "2026-11-05", projectName: "Fernhill Early Learning", title: "T",
                             taskDescription: "A reason that takes up a good deal of the room on the second line here.")
        XCTAssertNil(whyLine(tight, now: now, clock: clock, todayLane: true)?.origin)
        let roomy = WhyInput(dueDate: "2026-11-05", projectName: "Kelp", title: "T", taskDescription: "Clashes with the test.")
        XCTAssertEqual(whyLine(roomy, now: now, clock: clock, todayLane: true)?.text, "Due tomorrow. Clashes with the test. Kelp")
    }

    func testMergeUsesTheReasonOnlyInTheTodayLane() throws {
        let row = task(1, "Jury", section: "today", due: "2026-11-05", description: "Clashes with Thu's test if not excused. More.")
        let later = task(2, "Jury later", due: "2026-11-05", description: "Clashes with Thu's test if not excused. More.")
        let content = merge(PanelSnapshot(today: [row], later: [later]), .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(content.today.first?.why?.text, "Due tomorrow. Clashes with Thu\u{2019}s test if not excused.")
        XCTAssertEqual(content.laterWhy[2]?.text, "Due tomorrow")
    }
}

final class CuttingWordsTests: XCTestCase {
    /// One point a character, which is all these rules need.
    private func measure(_ text: String) -> CGFloat { CGFloat(text.count) }

    func testNoSingleTrailingLetter() {
        // Three letters and an ellipsis fill under 70% of the room, so this used to carry on into the next word and stop at "Abc d...".
        XCTAssertEqual(fitPillTitle("Abc defg", width: 6, measure: measure), "Abc\u{2026}")
    }

    func testAPillStillCutsALongWordWhenWordsWouldLeaveTheRoomEmpty() {
        XCTAssertEqual(fitPillTitle("Go Supercalifragilistic", width: 12, measure: measure), "Go Supercal\u{2026}")
    }

    func testFitWordsAlwaysCutsBetweenWords() {
        XCTAssertEqual(fitWords("Print the open-roof tower for the machine", width: 25, measure: measure), "Print the open-roof\u{2026}")
        XCTAssertEqual(fitWords("Short", width: 25, measure: measure), "Short")
        XCTAssertEqual(fitWords("Supercalifragilisticexpialidocious", width: 10, measure: measure), "Supercali\u{2026}", "one word and no room for it")
    }

    func testAMissedCardNamesTheBlockInQuotes() throws {
        let fields = #""missed_blocks":[{"event_id":"e","calendar_id":"c","task_id":1,"task_title":"Plan Kelp posts","start":"2026-11-04T00:00:00+11:00","end":"2026-11-04T00:10:00+11:00","minutes":10}]"#
        let content = merge(PanelSnapshot(today: [task(1, "Plan Kelp posts", section: "today")]), .live(try plan(fields)), now: date(4, 12), clock: clock)
        XCTAssertEqual(content.attention.first?.text, "Your block for \u{201C}Plan Kelp posts\u{201D} ended at 12:10\u{00A0}am. Task is still open.")
    }
}

final class DeadlineHonestyTests: XCTestCase {
    private let now = date(4, 12)
    private let reflection = #""overdue":[{"kind":"deadline","id":22,"title":"MKTG1100 Reflection","status":"upcoming","due_date":"2026-11-02"}],"config":{"overdue_grace_days":14}"#

    func testAPastDeadlineStatesTheDateAndNotLateness() throws {
        let row = try XCTUnwrap(merge(PanelSnapshot(), .live(try plan(reflection)), now: now, clock: clock).dueSoon.first)
        XCTAssertEqual(row.countdown, "2 days ago")
        XCTAssertEqual(row.dueSummary, "2 days ago")
        XCTAssertFalse(row.isOverdue, "no red")
        XCTAssertTrue(row.isPastDeadline, "primary ink")
        XCTAssertEqual(row.why?.text, "Not marked handed in")
    }

    func testOneDayReadsInTheSingular() throws {
        let fields = #""overdue":[{"kind":"deadline","id":22,"title":"X","due_date":"2026-11-03"}]"#
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).dueSoon.first?.countdown, "1 day ago")
    }

    func testATaskKeepsItsLateness() {
        let snapshot = PanelSnapshot(dueSoon: [task(1, "Tax form", due: "2026-11-02")])
        let row = merge(snapshot, .absent(.noFile), now: now, clock: clock).dueSoon[0]
        XCTAssertEqual(row.countdown, "2 days late")
        XCTAssertEqual(row.dueSummary, "2 days late")
        XCTAssertTrue(row.isOverdue)
        XCTAssertFalse(row.isPastDeadline)
    }

    func testPicksSayDueAndNoTask() throws {
        let fields = #""today_picks":[{"kind":"deadline","id":22,"title":"MKTG1100 Reflection","due_date":"2026-11-02","weight":10},{"kind":"deadline","id":23,"title":"Studio","due_date":"2026-11-07"},{"kind":"deadline","id":24,"title":"Soon","due_date":"2026-11-05"}]"#
        let picks = merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).picks
        XCTAssertEqual(picks.map { $0.why?.facts.first }, ["Due 2 days ago", "Due in 3 days", "Due tomorrow"])
        XCTAssertEqual(picks[0].why?.text, "Due 2 days ago. Worth 10% of the grade")
    }

    func testAFutureDeadlineInTheDueListSaysWhenInItsColumnAlone() throws {
        let fields = #""due_soon":[{"kind":"deadline","id":23,"title":"Studio","due_date":"2026-11-09"}]"#
        let row = try XCTUnwrap(merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock).dueSoon.first)
        XCTAssertEqual(row.countdown, "in 5 days")
        XCTAssertEqual(row.dueSummary, "in 5 days")
        XCTAssertNil(row.why)
    }
}

final class QuestionRowTests: CopyTestCase {
    func testLabelsQuestionIsRead() throws {
        TestDB.insertSuggestion(url, title: "Decide: is Waystone still yours?", labels: #"{"origin":"claude","question":true,"about_task_ids":[404]}"#)
        TestDB.insertSuggestion(url, title: "Reply to Alex", labels: #"{"origin":"gmail"}"#)
        let rows = try db.loadSnapshot().suggestions
        XCTAssertEqual(rows.first { $0.title.hasPrefix("Decide") }?.isQuestion, true)
        XCTAssertEqual(rows.first { $0.title == "Reply to Alex" }?.isQuestion, false)
    }

    func testOutcomeLinesStripDecideAndNeverStackColons() {
        XCTAssertEqual(outcomeLine("Done", "Decide: is Waystone still yours?"), "Done: is Waystone still yours?")
        XCTAssertEqual(outcomeLine("Dismissed", "Decide: did it upload?"), "Dismissed: did it upload?")
        XCTAssertEqual(outcomeLine("Handed in", "BLDG1012 A2: 3D-Print Readiness Check"), "Handed in, BLDG1012 A2: 3D-Print Readiness Check")
        XCTAssertEqual(outcomeLine("Done", "Plan Kelp posts"), "Done: Plan Kelp posts")
        XCTAssertEqual(pillLine(content: PanelContent(), load: .loaded, confirmation: .done(taskID: 1, title: "BLDG1012 A2: Check"), draft: "")?.title, "Done, BLDG1012 A2: Check")
    }
}

final class IntakeLineTests: XCTestCase {
    private let now = date(4, 12)

    private func intake(_ json: String) throws -> PlanIntake { try JSONDecoder().decode(PlanIntake.self, from: Data(json.utf8)) }

    func testAnExpiredLoginSaysSoWithTheFix() throws {
        let value = try intake(#"{"last_run":"2026-11-04T11:00:00+11:00","last_ok":null,"ok":false,"message":"Chat and email suggestions are paused: Claude login expired","fix":"Run claude auth login"}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Chat and email suggestions are paused: Claude login expired. Run claude auth login in Terminal."])
        XCTAssertTrue(value.hasGoneStale(now: now))
    }

    func testNeverRunSaysSoAndIsNotStale() throws {
        let value = try intake(#"{"last_run":null,"last_ok":null}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Chat and email suggestions aren’t running yet."])
        XCTAssertFalse(value.hasGoneStale(now: now), "before install there's nothing to have gone stale, so no dot")
    }

    func testTheEnginesReallyMissingFileShape() throws {
        let value = try intake(#"{"verified_at":null,"stale":true,"error":"Triage has never run","last_ok":null,"last_run":null,"ok":null,"error_kind":null,"message":"Triage has never run","fix":null,"moodle":null}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Chat and email suggestions aren’t running yet."])
        XCTAssertFalse(value.hasGoneStale(now: now))
    }

    func testAnUnreadableStatusFileIsNotPassedOffAsNotInstalled() throws {
        let value = try intake(#"{"stale":true,"last_ok":null,"last_run":null,"message":"Triage's status file could not be read"}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Triage's status file could not be read."])
    }

    func testOneFailedRunSpeaksBeforeItGoesStale() throws {
        let value = try intake(#"{"stale":false,"last_ok":"2026-11-04T11:00:00+11:00","last_run":"2026-11-04T11:55:00+11:00","ok":false,"message":"Email suggestions may be missing: Gmail could not be read"}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Email suggestions may be missing: Gmail could not be read."])
        XCTAssertFalse(value.hasGoneStale(now: now), "the engine says it isn’t, so no dot yet")
    }

    func testACleanRecentRunSaysNothing() throws {
        let value = try intake(#"{"last_run":"2026-11-04T11:00:00+11:00","last_ok":"2026-11-04T11:00:00+11:00","ok":true}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), [])
        XCTAssertFalse(value.hasGoneStale(now: now))
    }

    func testAnOldCleanRunGoesStaleAfterTwoHours() throws {
        let value = try intake(#"{"last_run":"2026-11-04T09:00:00+11:00","last_ok":"2026-11-04T09:00:00+11:00","ok":true}"#)
        XCTAssertTrue(value.hasGoneStale(now: now))
        XCTAssertEqual(intakeStatusLines(value, now: now), ["Chat and email suggestions last ran 3 h ago."])
        XCTAssertFalse(try intake(#"{"last_run":"2026-11-04T10:30:00+11:00","last_ok":"2026-11-04T10:30:00+11:00","ok":true}"#).hasGoneStale(now: now))
    }

    func testMoodleSpeaksTheSameWayEvenWhenChatsAreFine() throws {
        let value = try intake(#"{"last_run":"2026-11-04T11:00:00+11:00","last_ok":"2026-11-04T11:00:00+11:00","ok":true,"moodle":{"known":true,"blocked":true,"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"#)
        XCTAssertEqual(intakeStatusLines(value, now: now), [], "a fact about dates, so it isn't a footer line")
        let content = merge(PanelSnapshot(), .live(try plan(#""intake":{"last_run":"2026-11-04T11:00:00+11:00","last_ok":"2026-11-04T11:00:00+11:00","ok":true,"moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"#)), now: now, clock: clock)
        XCTAssertEqual(content.moodleNote, "Moodle dates aren\u{2019}t being read: last pull failed on 16\u{00A0}Jul.", "the engine's own wording, in the Due list")
        XCTAssertEqual(content.intakeStatus, [])
    }

    func testMergeCarriesItAndAFileWithoutItSaysSo() throws {
        let fields = #""intake":{"last_run":null,"last_ok":null}"#
        let content = merge(PanelSnapshot(), .live(try plan(fields)), now: now, clock: clock)
        XCTAssertEqual(content.intakeStatus, ["Chat and email suggestions aren’t running yet."])
        XCTAssertFalse(content.intakeStale)
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan()), now: now, clock: clock).intakeStatus, ["Chat and email status unknown: background helper is out of date."], "an engine that doesn’t report it can’t look like a quiet inbox")
        XCTAssertEqual(merge(PanelSnapshot(), .absent(.noFile), now: now, clock: clock).intakeStatus, [])
    }
}

final class ReadOnlyWALTests: XCTestCase {
    /// A WAL database whose last connection has closed, which takes its sidecars with it. SQLite then refuses a plain read-only open.
    private func walDatabaseWithNoSidecars() throws -> URL {
        let copy = try TestDB.makeCopy()
        let copyPath = TodoPlatformPaths.nativePath(for: copy)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(copyPath, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=WAL; INSERT INTO tasks (title, status, priority, section, context) VALUES ('From WAL', 'todo', 'medium', 'today', 't');", nil, nil, nil), SQLITE_OK)
        // Python's SQLite removes both as the last connection closes, and that's the engine. The system SQLite here keeps them, so this finishes the job.
        XCTAssertEqual(sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        try? FileManager.default.removeItem(atPath: copyPath + "-wal")
        try? FileManager.default.removeItem(atPath: copyPath + "-shm")
        addTeardownBlock { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        return copy
    }

    func testAWALDatabaseWithNoSidecarsStillReads() throws {
        let copy = try walDatabaseWithNoSidecars()
        let copyPath = TodoPlatformPaths.nativePath(for: copy)
        #if !os(Windows)
        // First, that this is the failure in question on macOS's system SQLite: a plain read-only open can't read it.
        var plain: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(copyPath, &plain, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(plain, "SELECT 1 FROM sqlite_master LIMIT 1", nil, nil, nil) & 0xff, SQLITE_CANTOPEN)
        sqlite3_close(plain)
        #endif
        let snapshot = try TodoDatabase(url: copy).loadSnapshot()
        XCTAssertTrue(snapshot.today.contains { $0.title == "From WAL" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyPath + "-shm"), "reading never creates a file beside the database")
    }

    func testAPathThatNeedsEscapingStillReads() throws {
        let plain = try walDatabaseWithNoSidecars()
        #if os(Windows)
        let folderName = "with space & #hash"
        #else
        let folderName = "with space & #hash?"
        #endif
        let folder = plain.deletingLastPathComponent().appendingPathComponent(folderName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let moved = folder.appendingPathComponent("woozy.db")
        try FileManager.default.copyItem(at: plain, to: moved)
        XCTAssertTrue(try TodoDatabase(url: moved).loadSnapshot().today.contains { $0.title == "From WAL" })
    }

    func testRowsStillInAWALAreRead() throws {
        // A live writer with rows not yet in the main file. Reading this as immutable would hide them, so it has to take the normal path.
        let copy = try TestDB.makeCopy()
        let copyPath = TodoPlatformPaths.nativePath(for: copy)
        addTeardownBlock { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        var writer: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(copyPath, &writer, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(writer) }
        XCTAssertEqual(sqlite3_exec(writer, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; INSERT INTO tasks (title, status, priority, section, context) VALUES ('Only in WAL', 'todo', 'medium', 'today', 't');", nil, nil, nil), SQLITE_OK)
        let wal = try FileManager.default.attributesOfItem(atPath: copyPath + "-wal")[.size] as? NSNumber
        XCTAssertGreaterThan(wal?.intValue ?? 0, 0)
        XCTAssertTrue(try TodoDatabase(url: copy).loadSnapshot().today.contains { $0.title == "Only in WAL" })
    }

    func testAMissingDatabaseIsStillUnavailable() {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("no-\(UUID().uuidString).db")
        XCTAssertThrowsError(try TodoDatabase(url: gone).loadSnapshot()) { XCTAssertEqual($0 as? TodoError, .unavailable) }
    }
}

final class UntouchedAgreementTests: XCTestCase {
    /// #403: a real timestamp, at the small hour when counting 24-hour blocks came out a week short.
    private let touched = PlanTime.parse("2026-09-09T11:20:23+10:00")
    private let now = date(4, 3, 38)

    func testSydneyCalendarDaysWithNoPlanCount() {
        XCTAssertEqual(calendarDays(from: touched!, to: now), 56)
        XCTAssertEqual(untouchedPhrase(since: touched, now: now), "no edit in 8 weeks")
    }

    func testThePlansCountWins() {
        XCTAssertEqual(untouchedPhrase(days: 49, since: touched, now: now), "no edit in 7 weeks")
    }

    func testTheWhyLineUsesThePlansCount() throws {
        let item = try JSONDecoder().decode(PlanItem.self, from: Data(#"{"kind":"task","id":403,"title":"T","last_touched":"2026-09-09T11:20:23+10:00","untouched_days":56}"#.utf8))
        XCTAssertEqual(item.untouchedDays, 56)
        let why = whyLine(WhyInput(task: task(403, status: "in_progress"), item: item), now: now, clock: clock)
        XCTAssertEqual(why?.facts.first, "In progress, no edit in 8 weeks")
    }
}

final class LabelsTests: XCTestCase {
    private let now = date(4, 12)

    func testFootersNameNoEngine() throws {
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            let line = merge(PanelSnapshot(), .absent(reason), now: now, clock: clock).planStatus ?? ""
            XCTAssertFalse(line.lowercased().contains("engine"), line)
            XCTAssertFalse(line.isEmpty)
        }
        XCTAssertEqual(merge(PanelSnapshot(), .absent(.noFile), now: now, clock: clock).planStatus, "Woozy Todo’s background helper isn’t running, so no times are shown. Open Woozy Todo from Applications to restart it.")
    }

    func testMenuBarCountsOpenTodayOnly() {
        let snapshot = PanelSnapshot(today: [task(1, section: "today"), task(2, section: "today"), task(4, section: "today")], doneToday: 5, later: [task(3)],
                                     suggestions: [Suggestion(id: 1, title: "S", origin: "o", isMaybe: false, priority: 1, reason: "")], suggestionsMore: 4)
        XCTAssertEqual(snapshot.menuBarCount, 3)
    }

    func testDueInDaysReadsAsASentenceBesideTheWordDue() {
        let row = DueRow(id: "task:1", title: "T", days: 5)
        XCTAssertEqual(row.dueSummary, "in 5 days")
        XCTAssertEqual(row.countdown, "in 5 days", "so it can't read as an age under a row that says 2 days ago")
        XCTAssertEqual(DueRow(id: "task:1", title: "T", days: 1).dueSummary, "Tomorrow")
    }
}
