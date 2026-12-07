// Tests the typed-date parser, the plain-words due labels, the Today and Later lane rules, and the writes behind them on a temp database.
import Foundation
import XCTest
@testable import WoozyTodoCore

/// Wednesday 4 November 2026, 11:00 in Sydney.
private let wednesday = PlanTime.parse("2026-11-04T11:00:00+11:00")!

private func parsed(_ text: String, now: Date = wednesday) -> ParsedDue { parseDueText(text, now: now) }

final class DueParserTests: XCTestCase {
    private func assertDue(_ text: String, _ title: String, _ date: String, _ time: String? = nil, now: Date = wednesday, line: UInt = #line) {
        XCTAssertEqual(parsed(text, now: now), ParsedDue(title: title, dueDate: date, dueTime: time), text, line: line)
    }

    /// No date, and the words exactly as typed.
    private func assertPlain(_ text: String, now: Date = wednesday, line: UInt = #line) {
        XCTAssertEqual(parsed(text, now: now), ParsedDue(title: text), text, line: line)
    }

    func testOwnersExample() {
        assertDue("xx for saturday", "xx", "2026-11-07")
    }

    func testRelativeWords() {
        assertDue("Call mum today", "Call mum", "2026-11-04")
        assertDue("Hand it in today", "Hand it in", "2026-11-04")
        assertDue("Call mum tonight", "Call mum", "2026-11-04")
        assertDue("Call mum tomorrow", "Call mum", "2026-11-05")
        assertDue("Call mum tmrw", "Call mum", "2026-11-05")
    }

    func testWeekdaysAndShortForms() {
        let week = [("monday", "2026-11-09"), ("mon", "2026-11-09"), ("tuesday", "2026-11-10"), ("tue", "2026-11-10"), ("tues", "2026-11-10"),
                    ("wednesday", "2026-11-04"), ("wed", "2026-11-04"), ("thursday", "2026-11-05"), ("thu", "2026-11-05"), ("thurs", "2026-11-05"),
                    ("friday", "2026-11-06"), ("fri", "2026-11-06"), ("saturday", "2026-11-07"), ("sat", "2026-11-07"), ("sunday", "2026-11-08"), ("sun", "2026-11-08")]
        for (word, date) in week {
            assertDue("Send it \(word)", "Send it", date)
        }
    }

    func testAWeekdayNamingTodayMeansToday() {
        assertDue("Pay rent for wednesday", "Pay rent", "2026-11-04")
        assertDue("Pay rent this wednesday", "Pay rent", "2026-11-04")
        assertDue("Pay rent next wednesday", "Pay rent", "2026-11-11")
    }

    func testThisAndNext() {
        assertDue("Pay rent this saturday", "Pay rent", "2026-11-07")
        assertDue("Pay rent this monday", "Pay rent", "2026-11-09")
        assertDue("Pay rent next saturday", "Pay rent", "2026-11-14")
        // Monday is already the following week, whichever day it's said on.
        assertDue("Pay rent next monday", "Pay rent", "2026-11-09")
        assertDue("Pay rent next sunday", "Pay rent", "2026-11-15")
        let sunday = PlanTime.parse("2026-11-08T11:00:00+11:00")!
        assertDue("Pay rent next monday", "Pay rent", "2026-11-09", now: sunday)
        assertDue("Pay rent next sunday", "Pay rent", "2026-11-15", now: sunday)
    }

    func testCalendarDates() {
        assertDue("Pay rent 8 nov", "Pay rent", "2026-11-08")
        assertDue("Pay rent nov 8", "Pay rent", "2026-11-08")
        assertDue("Pay rent 8th november", "Pay rent", "2026-11-08")
        assertDue("Pay rent november 8th", "Pay rent", "2026-11-08")
        assertDue("Pay rent 8th of november", "Pay rent", "2026-11-08")
        assertDue("Pay rent 1st dec", "Pay rent", "2026-12-01")
        assertDue("Pay rent 23rd sept", "Pay rent", "2027-09-23")
        assertDue("Pay rent 8/11", "Pay rent", "2026-11-08")
        assertDue("Pay rent 08/11", "Pay rent", "2026-11-08")
    }

    func testSlashDatesAreDayFirst() {
        assertDue("Pay rent 2/12", "Pay rent", "2026-12-02")
        assertPlain("Pay rent 12/25")
    }

    func testAWeekdayWithADateMustAgree() {
        assertDue("Pay rent sat 7 nov", "Pay rent", "2026-11-07")
        assertPlain("Pay rent fri 7 nov")
    }

    func testExplicitYears() {
        assertDue("Pay rent 8/11/2027", "Pay rent", "2027-11-08")
        assertDue("Pay rent 8/11/27", "Pay rent", "2027-11-08")
        assertDue("Pay rent 8 nov 2027", "Pay rent", "2027-11-08")
        assertPlain("Pay rent 8/11/2025")
    }

    func testPastDatesWithNoYearRoll() {
        assertDue("Pay rent 3 nov", "Pay rent", "2027-11-03")
        assertDue("Pay rent 3/11", "Pay rent", "2027-11-03")
        assertDue("Pay rent jan 5", "Pay rent", "2027-01-05")
        assertDue("Pay rent 4 nov", "Pay rent", "2026-11-04")
    }

    func testImpossibleDatesAreJustWords() {
        assertPlain("Pay rent 31/2")
        assertPlain("Pay rent 31 feb")
        assertPlain("Pay rent 32/1")
        assertPlain("Pay rent 0/5")
        assertPlain("Pay rent 5/13")
        assertPlain("Pay rent feb 30")
        // Not a leap year this year or next.
        assertPlain("Pay rent 29/2")
        let leap = PlanTime.parse("2028-01-10T11:00:00+11:00")!
        assertDue("Pay rent 29/2", "Pay rent", "2028-02-29", now: leap)
    }

    func testInDays() {
        assertDue("Pay rent in 3 days", "Pay rent", "2026-11-07")
        assertDue("Pay rent in 1 day", "Pay rent", "2026-11-05")
        assertDue("Pay rent in 30 days", "Pay rent", "2026-12-04")
        assertPlain("Pay rent in 400 days")
        assertPlain("Pay rent in a few days")
    }

    func testNextWeekHasNoHonestDate() {
        assertPlain("Pay rent next week")
        assertPlain("Pay rent by next week")
        assertPlain("Pay rent this week")
    }

    func testLeadIns() {
        for lead in ["for", "by", "on", "due", "before"] {
            assertDue("Pay rent \(lead) saturday", "Pay rent", "2026-11-07")
        }
        assertDue("Essay due by friday", "Essay", "2026-11-06")
        assertDue("Essay due on 8 nov", "Essay", "2026-11-08")
        assertDue("Essay for next saturday", "Essay", "2026-11-14")
    }

    func testTimes() {
        assertDue("Call mum sat at 5pm", "Call mum", "2026-11-07", "17:00")
        assertDue("Call mum sat 5:30pm", "Call mum", "2026-11-07", "17:30")
        assertDue("Call mum sat 5.30pm", "Call mum", "2026-11-07", "17:30")
        assertDue("Call mum sat at 5 pm", "Call mum", "2026-11-07", "17:00")
        assertDue("Call mum sat at 9am", "Call mum", "2026-11-07", "09:00")
        assertDue("Call mum sat at 12pm", "Call mum", "2026-11-07", "12:00")
        assertDue("Call mum sat at 12am", "Call mum", "2026-11-07", "00:00")
        assertDue("Call mum sat at 17:30", "Call mum", "2026-11-07", "17:30")
        assertDue("Call mum sat at 09:30", "Call mum", "2026-11-07", "09:30")
        assertDue("Call mum tomorrow 5pm", "Call mum", "2026-11-05", "17:00")
        assertDue("Call mum tonight at 8pm", "Call mum", "2026-11-04", "20:00")
        assertDue("Call mum 8/11 at 5pm", "Call mum", "2026-11-08", "17:00")
        assertDue("Call mum in 3 days at 5pm", "Call mum", "2026-11-07", "17:00")
    }

    func testATimeBeforeTheDate() {
        assertDue("Call mum at 5pm tomorrow", "Call mum", "2026-11-05", "17:00")
        assertDue("Call mum at 5pm on saturday", "Call mum", "2026-11-07", "17:00")
        assertDue("Call mum 5:30pm sat", "Call mum", "2026-11-07", "17:30")
    }

    func testATimeItCannotReadMeansNoDateAtAll() {
        assertPlain("Call mum sat at 5")
        assertPlain("Call mum sat at 5:30")
        assertPlain("Call mum sat at 13pm")
        assertPlain("Call mum sat at 25:00")
        assertPlain("Call mum sat at 5:75pm")
        assertPlain("Call mum tonight at 8am")
        assertPlain("Call mum at 8am tonight")
    }

    func testATimeWithNoDateIsNotADate() {
        assertPlain("Call mum at 5pm")
    }

    func testCaseDoesNotMatter() {
        assertDue("Pay Rent FOR SATURDAY", "Pay Rent", "2026-11-07")
        assertDue("Pay Rent Next Sat AT 5PM", "Pay Rent", "2026-11-14", "17:00")
        assertDue("PAY RENT 8 NOV", "PAY RENT", "2026-11-08")
    }

    func testADateOnlyCountsAtTheEndOrAfterDueOrBy() {
        assertPlain("Sunday roast prep")
        assertPlain("Call Saturday Club")
        assertPlain("fix the 8/11 bug")
        assertPlain("Today I learned")
        assertPlain("Tomorrow's lunch")
        assertPlain("Review 8 nov notes")
    }

    func testDirectlyAfterDueOrByMayBeMidTitle() {
        assertDue("Report due friday for Alex", "Report for Alex", "2026-11-06")
        assertDue("Pay rent by 8/11 or else", "Pay rent or else", "2026-11-08")
        assertDue("Essay due by monday at 5pm draft two", "Essay draft two", "2026-11-09", "17:00")
    }

    func testAWordThatBindsTheDateToTheTitleKeepsIt() {
        assertPlain("Notes from monday")
        assertPlain("Every saturday")
        assertPlain("Clean up after sunday")
        assertPlain("Plan Black Friday")
        assertPlain("Sale for black friday")
        assertPlain("Get some sun")
        assertPlain("Enjoy the sun")
        assertPlain("Where I sat")
        assertPlain("fix the 8/11")
        assertPlain("Read page 8/11")
    }

    func testTwoDatesAreNotAGuess() {
        assertPlain("Clean sat sun")
        assertPlain("Prep today for tomorrow")
        assertPlain("Meet sat by friday")
        assertPlain("Report by friday for monday")
    }

    func testAnEmptyTitleKeepsTheText() {
        assertPlain("today")
        assertPlain("for saturday")
        assertPlain("x saturday")
        assertPlain("by 8 nov")
        assertPlain("- sat")
        assertPlain("Tomorrow")
        assertPlain("next saturday")
        assertPlain("at 5pm tomorrow")
    }

    func testPunctuationAroundTheDate() {
        assertDue("Pay rent, saturday", "Pay rent", "2026-11-07")
        assertDue("Pay rent - saturday", "Pay rent", "2026-11-07")
        assertDue("Pay rent for saturday.", "Pay rent", "2026-11-07")
        assertDue("Pay rent (sat)", "Pay rent", "2026-11-07")
        assertDue("Pay  rent   for  saturday", "Pay rent", "2026-11-07")
    }

    func testPlainTextIsLeftExactlyAsTyped() {
        XCTAssertEqual(parsed("  two  spaces  ").title, "  two  spaces  ")
        XCTAssertNil(parsed("").dueDate)
        XCTAssertNil(parsed("   ").dueDate)
    }

    func testTheDayIsSydneysNotUTCs() {
        // 00:30 Thursday in Sydney is still Wednesday in UTC.
        let justAfterMidnight = PlanTime.parse("2026-11-05T00:30:00+11:00")!
        assertDue("Pay rent today", "Pay rent", "2026-11-05", now: justAfterMidnight)
        assertDue("Pay rent thursday", "Pay rent", "2026-11-05", now: justAfterMidnight)
        // 23:30 Wednesday in Sydney.
        let lateNight = PlanTime.parse("2026-11-04T23:30:00+11:00")!
        assertDue("Pay rent tomorrow", "Pay rent", "2026-11-05", now: lateNight)
    }

    func testAcrossDaylightSavingAndTheYear() {
        let beforeChange = PlanTime.parse("2026-10-03T11:00:00+10:00")!
        assertDue("Pay rent tomorrow", "Pay rent", "2026-10-04", now: beforeChange)
        assertDue("Pay rent in 2 days", "Pay rent", "2026-10-05", now: beforeChange)
        let newYearsEve = PlanTime.parse("2026-12-31T11:00:00+11:00")!
        assertDue("Pay rent tomorrow", "Pay rent", "2027-01-01", now: newYearsEve)
        assertDue("Pay rent next monday", "Pay rent", "2027-01-04", now: newYearsEve)
    }
}

final class DueLabelTests: XCTestCase {
    private let clock = PanelClock(uses24Hour: false)

    private func label(_ date: String?, _ time: String? = nil, now: Date = wednesday) -> String? {
        dueLabel(date: date, time: time, now: now, clock: clock)
    }

    func testPlainWords() {
        XCTAssertEqual(label("2026-11-07"), "Due Sat 7 Nov")
        XCTAssertEqual(label("2026-11-05"), "Due tomorrow")
        XCTAssertEqual(label("2026-11-04"), "Due today")
        XCTAssertEqual(label("2026-11-02"), "Was due Mon 2 Nov")
        XCTAssertEqual(label("2026-11-03"), "Was due Tue 3 Nov")
    }

    func testWithATime() {
        XCTAssertEqual(label("2026-11-07", "17:00"), "Due Sat 7 Nov, 5 pm")
        XCTAssertEqual(label("2026-11-07", "17:30"), "Due Sat 7 Nov, 5:30 pm")
        XCTAssertEqual(label("2026-11-05", "09:00"), "Due tomorrow, 9 am")
        XCTAssertEqual(label("2026-11-04", "17:00"), "Due today, 5 pm")
        XCTAssertEqual(label("2026-11-02", "17:00"), "Was due Mon 2 Nov, 5 pm")
    }

    func testATimeAlreadyPastToday() {
        XCTAssertEqual(label("2026-11-04", "09:00"), "Was due 9 am")
    }

    func testAnotherYearSaysSo() {
        XCTAssertEqual(label("2027-11-03"), "Due Wed 3 Nov 2027")
        XCTAssertEqual(label("2025-11-03"), "Was due Mon 3 Nov 2025")
    }

    func testNoDateNoLine() {
        XCTAssertNil(label(nil))
        XCTAssertNil(label("soon"))
        XCTAssertNil(label("2026-02-31"))
    }

    func testATwentyFourHourClock() {
        XCTAssertEqual(dueLabel(date: "2026-11-07", time: "17:00", now: wednesday, clock: PanelClock(uses24Hour: true)), "Due Sat 7 Nov, 17:00")
    }
}

final class DueLaneOrderTests: XCTestCase {
    private func task(_ id: Int64, section: String = "this_week", due: String? = nil, time: String? = nil, blocked: String? = nil) -> TodoTask {
        TodoTask(id: id, title: "T\(id)", section: section, status: "todo", dueDate: due, dueTime: time, blockedReason: blocked)
    }

    func testTodayOrderIsOverdueThenDueTodayThenPicks() {
        let tasks = [task(1, section: "today"), task(2, due: "2026-11-04"), task(3, due: "2026-11-01"), task(4, section: "today", due: "2026-11-02"), task(5, section: "today", due: "2026-11-09")]
        XCTAssertEqual(todayLaneOrder(tasks, now: wednesday).map(\.id), [3, 4, 2, 1, 5])
    }

    func testDueTodayGoesByItsTimeAndNoTimeLast() {
        let tasks = [task(1, due: "2026-11-04"), task(2, due: "2026-11-04", time: "17:00"), task(3, due: "2026-11-04", time: "09:00")]
        XCTAssertEqual(todayLaneOrder(tasks, now: wednesday).map(\.id), [3, 2, 1])
    }

    func testWhatQualifiesForToday() {
        let tasks = [task(1, section: "today"), task(2, due: "2026-11-04"), task(3, due: "2026-11-05"), task(4), task(5, due: "2026-11-04", blocked: "Waiting on Alex"),
                     task(6, due: "2026-11-01"), task(7, due: "2026-11-01"), task(8, due: "not a date"), task(9, section: "someday", due: "2026-11-04")]
        XCTAssertEqual(Set(todayLaneTasks(tasks, keptOut: [7], now: wednesday).map(\.id)), [1, 2, 6, 9])
    }

    func testAPickStaysEvenIfKeptOutWasRecordedBeforeHePickedIt() {
        XCTAssertEqual(todayLaneTasks([task(1, section: "today", due: "2026-11-04")], keptOut: [1], now: wednesday).map(\.id), [1])
    }

    func testLaterIsDatedFirstSoonestFirst() {
        let tasks = [task(1), task(2, due: "2026-11-20"), task(3), task(4, due: "2026-11-07"), task(5, due: "soon"), task(6, due: "2026-11-07", time: "09:00")]
        XCTAssertEqual(laterLaneOrder(tasks, now: wednesday).map(\.id), [6, 4, 2, 1, 3, 5])
    }

    func testMergeKeepsThoseOrdersAgainstTheEnginesLanes() {
        var options = SamplePlan.Options()
        options.laterLane = [1, 2, 3]
        options.todayLane = [9, 8]
        let readout = PlanReadout.live(try! Plan.decode(SamplePlan.json(now: wednesday, options)))
        let snapshot = PanelSnapshot(today: [task(9, section: "today"), task(8, due: "2026-11-04")],
                                     later: [task(1), task(2, due: "2026-11-20"), task(3, due: "2026-11-07")])
        let content = merge(snapshot, readout, now: wednesday, clock: PanelClock(uses24Hour: false))
        XCTAssertEqual(content.today.map(\.id), [8, 9])
        XCTAssertEqual(content.later.map(\.id), [3, 2, 1])
    }

    func testRowsSayTheirDateInPlainWords() {
        let snapshot = PanelSnapshot(today: [task(8, due: "2026-11-02"), task(9, section: "today")], later: [task(3, due: "2026-11-07", time: "17:00"), task(1)])
        let content = merge(snapshot, .absent(.noFile), now: wednesday, clock: PanelClock(uses24Hour: false))
        XCTAssertEqual(content.today.map { $0.dueLine?.replacingOccurrences(of: "\u{00A0}", with: " ") }, ["Was due Mon 2 Nov", nil])
        XCTAssertEqual(content.laterWhy[3]?.facts.first?.replacingOccurrences(of: "\u{00A0}", with: " "), "Due Sat 7 Nov, 5 pm")
        XCTAssertNil(content.laterWhy[1])
    }

    func testAKeptOutTaskIsNotOfferedBackAsAPick() {
        var options = SamplePlan.Options()
        options.pickTaskIDs = [21, 22]
        let readout = PlanReadout.live(try! Plan.decode(SamplePlan.json(now: wednesday, options)))
        var snapshot = PanelSnapshot(later: [task(21, due: "2026-11-04"), task(22)])
        func taskPicks() -> [Int64] { merge(snapshot, readout, now: wednesday).picks.filter { $0.kind == "task" }.map(\.itemID) }
        XCTAssertEqual(taskPicks(), [21, 22])
        snapshot.keptOutOfToday = [21]
        XCTAssertEqual(taskPicks(), [22])
    }
}

final class DueDatabaseTests: XCTestCase {
    private var url: URL!
    private var database: TodoDatabase!
    private var today = ""

    override func setUpWithError() throws {
        url = try TestDB.makeCopy()
        database = TodoDatabase(url: url)
        TestDB.exec(url, "UPDATE tasks SET section = 'this_week' WHERE section = 'today'")
        today = isoDay(Date())
    }

    private func day(_ offset: Int) -> String {
        let calendar = sydneyCalendar()
        return isoDay(calendar.date(byAdding: .day, value: offset, to: Date())!)
    }

    private func add(_ title: String, due offset: Int? = nil, time: String? = nil, today toToday: Bool = false, keepOut: Bool = false) throws -> Int64 {
        try database.addTask(title: title, toToday: toToday, dueDate: offset.map(day), dueTime: time, keepOutOfToday: keepOut)
    }

    private func logs(_ id: Int64) -> [String] {
        TestDB.query(url, "SELECT action FROM task_logs WHERE task_id = \(id) ORDER BY id").map { $0[0] ?? "" }
    }

    private func logCount() -> Int { TestDB.count(url, "SELECT COUNT(*) FROM task_logs") }

    func testADateIsSavedWithALog() throws {
        let id = try add("Dated", due: 3, time: "17:00")
        let row = TestDB.query(url, "SELECT title, due_date, due_time, section, context FROM tasks WHERE id = \(id)")[0]
        XCTAssertEqual(row, ["Dated", day(3), "17:00", "this_week", "woozy-todo"])
        XCTAssertEqual(logs(id), ["created"])
        XCTAssertTrue(TestDB.scalar(url, "SELECT note FROM task_logs WHERE task_id = \(id)")?.contains(day(3)) ?? false)
    }

    func testABadDateIsNeverSaved() throws {
        let id = try database.addTask(title: "Bad date", dueDate: "2026-02-31", dueTime: "17:00")
        XCTAssertEqual(TestDB.query(url, "SELECT due_date, due_time FROM tasks WHERE id = \(id)")[0], [nil, nil])
    }

    func testDuplicatesCompareTheCleanedTitle() throws {
        let first = try add("Pay rent", due: 3)
        let again = parseDueText("pay rent for tomorrow", now: Date())
        XCTAssertEqual(again.title, "pay rent")
        XCTAssertThrowsError(try database.addTask(title: again.title, dueDate: again.dueDate)) { error in
            XCTAssertEqual(error as? TodoError, .duplicateOpenTask(first))
        }
    }

    func testADayThatHasComeShowsInTodayWithoutAWrite() throws {
        let dueToday = try add("Due today", due: 0)
        let overdue = try add("Overdue", due: -2)
        let tomorrow = try add("Tomorrow", due: 1)
        let before = logCount()
        let sections = TestDB.query(url, "SELECT id, section, updated_at FROM tasks WHERE id IN (\(dueToday), \(overdue))")
        let snapshot = try database.loadSnapshot()
        XCTAssertEqual(snapshot.today.map(\.id), [overdue, dueToday])
        XCTAssertFalse(snapshot.later.contains { $0.id == dueToday || $0.id == overdue })
        XCTAssertFalse(snapshot.dueSoon.contains { $0.id == dueToday || $0.id == overdue }, "not listed twice")
        XCTAssertTrue(snapshot.later.contains { $0.id == tomorrow })
        XCTAssertEqual(logCount(), before)
        XCTAssertEqual(TestDB.query(url, "SELECT id, section, updated_at FROM tasks WHERE id IN (\(dueToday), \(overdue))"), sections)
    }

    func testTomorrowsTaskArrivesWhenTheClockDoes() throws {
        let id = try add("Tomorrow", due: 1)
        XCTAssertFalse(try database.loadSnapshot().today.contains { $0.id == id })
        let tomorrow = Date().addingTimeInterval(24 * 3600)
        XCTAssertTrue(try database.loadSnapshot(now: tomorrow).today.contains { $0.id == id })
    }

    func testEveryTodayTaskShowsInOrderAndNothingIsHidden() throws {
        let picks = try ["Pick one", "Pick two", "Pick three"].map { try add($0, today: true) }
        let due = try add("Due today", due: 0)
        let overdue = try add("Overdue", due: -1)
        let snapshot = try database.loadSnapshot()
        XCTAssertEqual(snapshot.today.map(\.id), [overdue, due] + picks)
        XCTAssertEqual(snapshot.openTodayCount, 5)
        try database.complete(taskID: overdue)
        let after = try database.loadSnapshot()
        XCTAssertEqual(after.today.map(\.id), [due] + picks)
    }

    func testManyTasksDueTodayAllShowAndNoneAreInLater() throws {
        var ids: [Int64] = []
        for index in 0..<5 { ids.append(try add("Due \(index)", due: 0)) }
        let snapshot = try database.loadSnapshot()
        XCTAssertEqual(Set(snapshot.today.map(\.id)), Set(ids))
        XCTAssertTrue(Set(snapshot.later.map(\.id)).isDisjoint(with: ids))
        XCTAssertTrue(Set(snapshot.dueSoon.map(\.id)).isDisjoint(with: ids))
    }

    func testAWaitingTaskStaysInWaiting() throws {
        let id = try add("Blocked", due: 0)
        TestDB.exec(url, "UPDATE tasks SET blocked_reason = 'Waiting on Alex' WHERE id = \(id)")
        let snapshot = try database.loadSnapshot()
        XCTAssertFalse(snapshot.today.contains { $0.id == id })
        XCTAssertTrue(snapshot.waiting.contains { $0.id == id })
    }

    func testMoveToLaterKeepsADueTaskOutForTheDay() throws {
        let id = try add("Due today", due: 0)
        try database.moveOutOfToday(taskID: id)
        let snapshot = try database.loadSnapshot()
        XCTAssertFalse(snapshot.today.contains { $0.id == id })
        XCTAssertTrue(snapshot.later.contains { $0.id == id })
        XCTAssertEqual(snapshot.keptOutOfToday, [id])
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(id)"), "this_week")
        XCTAssertEqual(logs(id), ["created", TodoDatabase.keptOutAction])
        XCTAssertTrue(try database.loadSnapshot(now: Date().addingTimeInterval(24 * 3600)).today.contains { $0.id == id }, "back the next day, still due")
    }

    func testMoveToLaterOnAPickWithADateAlsoHolds() throws {
        let id = try add("Picked and due", due: 0, today: true)
        try database.moveOutOfToday(taskID: id)
        XCTAssertFalse(try database.loadSnapshot().today.contains { $0.id == id })
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(id)"), "this_week")
        XCTAssertEqual(logs(id), ["created", "section_changed", TodoDatabase.keptOutAction])
        // The usual undo of a pick puts it back in Today.
        _ = try database.moveToToday(taskID: id)
        XCTAssertTrue(try database.loadSnapshot().today.contains { $0.id == id })
    }

    func testMoveToLaterOnAnUndatedPickChangesOnlyItsSection() throws {
        let id = try add("Plain pick", today: true)
        try database.moveOutOfToday(taskID: id)
        XCTAssertEqual(logs(id), ["created", "section_changed"])
        XCTAssertEqual(try database.loadSnapshot().keptOutOfToday, [])
    }

    func testAMoveBackUndoingAMoveInDoesNotKeepItOut() throws {
        let id = try add("Dated", due: 0)
        _ = try database.moveToToday(taskID: id)
        try database.moveOutOfToday(taskID: id, toSection: "this_week")
        XCTAssertTrue(try database.loadSnapshot().today.contains { $0.id == id })
    }

    func testUndoBringsADueTaskBack() throws {
        let id = try add("Due today", due: 0)
        try database.moveOutOfToday(taskID: id)
        try database.returnToToday(taskID: id)
        let snapshot = try database.loadSnapshot()
        XCTAssertTrue(snapshot.today.contains { $0.id == id })
        XCTAssertEqual(snapshot.keptOutOfToday, [])
        XCTAssertEqual(logs(id), ["created", TodoDatabase.keptOutAction, TodoDatabase.returnedAction])
    }

    func testAddToLaterOnADueTaskStaysInLater() throws {
        let id = try add("Due, but later please", due: 0, keepOut: true)
        let snapshot = try database.loadSnapshot()
        XCTAssertFalse(snapshot.today.contains { $0.id == id })
        XCTAssertTrue(snapshot.later.contains { $0.id == id })
    }

    func testCompletingAndUndoingARowInTodayByDate() throws {
        let id = try add("Due today", due: 0)
        let before = try database.loadSnapshot().doneToday
        let status = try database.complete(taskID: id)
        let done = try database.loadSnapshot()
        XCTAssertFalse(done.today.contains { $0.id == id })
        XCTAssertEqual(done.doneToday, before + 1, "counts as done today, like a pick")
        try database.undoComplete(taskID: id, restoringStatus: status)
        XCTAssertTrue(try database.loadSnapshot().today.contains { $0.id == id })
        XCTAssertEqual(TestDB.scalar(url, "SELECT section FROM tasks WHERE id = \(id)"), "this_week")
    }

    func testAFourthPickIsAcceptedWhateverDatesAreShowing() throws {
        _ = try add("Due today", due: 0)
        for title in ["Pick one", "Pick two", "Pick three", "Pick four"] { _ = try add(title, today: true) }
        XCTAssertEqual(try database.loadSnapshot().openTodayCount, 5)
    }
}
