// Tests what a one-line row says beside its title: every date chip branch, project colours, the Later groups, the working card's state against the pill, and the fit rule.
#if canImport(AppKit)
import AppKit
#endif
import XCTest
@testable import WoozyTodoCore

final class RowChipsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        return calendar
    }

    private let clock = PanelClock(uses24Hour: false)

    /// Tuesday 10 November 2026, Sydney time.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func chip(_ date: String?, _ time: String? = nil, recurring: String? = nil, deadline: Bool = false, now: Date? = nil) -> DateChip? {
        dateChip(date: date, time: time, recurring: recurring, isDeadline: deadline, now: now ?? at(14, 30), clock: clock)
    }

    // MARK: The date chip

    func testNoReadableDateHasNoChip() {
        XCTAssertNil(chip(nil))
        XCTAssertNil(chip("soon"))
        XCTAssertNil(chip("2026-13-40"))
        XCTAssertNil(chip(nil, recurring: "daily"), "a rule with no date says nothing a row can show")
    }

    func testAPastDaySaysCalmlyWhereItCameFrom() {
        XCTAssertEqual(chip("2026-11-09"), DateChip(text: "From Mon", tone: .plain))
        XCTAssertEqual(chip("2026-11-04"), DateChip(text: "From Wed", tone: .plain), "six days back is still a weekday")
        XCTAssertEqual(chip("2026-11-03"), DateChip(text: "Earlier", tone: .plain), "a week back, the weekday would be ambiguous")
        XCTAssertEqual(chip("2025-01-01"), DateChip(text: "Earlier", tone: .plain))
    }

    func testTodayWithATimeGoneBySaysHowLateInThePillsWords() {
        XCTAssertEqual(chip("2026-11-10", "13:50"), DateChip(text: "40m late", tone: .late))
        XCTAssertEqual(chip("2026-11-10", "12:20"), DateChip(text: "2h late", tone: .late))
        for time in ["13:50", "12:20", "00:01"] {
            XCTAssertEqual(chip("2026-11-10", time)?.text, overdueWords(dueDate: "2026-11-10", dueTime: time, now: at(14, 30), clock: clock),
                           "the chip and the pill say lateness the same way")
        }
    }

    func testTodayWithATimeAheadShowsTheTimeInAmber() {
        XCTAssertEqual(chip("2026-11-10", "17:00"), DateChip(text: "5 pm", tone: .today))
        XCTAssertEqual(chip("2026-11-10", "17:30"), DateChip(text: "5:30 pm", tone: .today))
    }

    func testTodayWithNoTimeSaysToday() {
        XCTAssertEqual(chip("2026-11-10"), DateChip(text: "Today", tone: .today))
        XCTAssertEqual(chip("2026-11-10", "nonsense"), DateChip(text: "Today", tone: .today), "an unreadable time is no time")
    }

    func testTheComingWeekIsNamedByItsDay() {
        XCTAssertEqual(chip("2026-11-11"), DateChip(text: "Tomorrow", tone: .plain))
        XCTAssertEqual(chip("2026-11-12"), DateChip(text: "Thu", tone: .plain))
        XCTAssertEqual(chip("2026-11-16"), DateChip(text: "Mon", tone: .plain), "six days out is still a weekday")
        XCTAssertEqual(chip("2026-11-17"), DateChip(text: "17 Nov", tone: .plain), "a week out, the weekday would be ambiguous")
    }

    func testFurtherOutIsADateAndAnotherYearSaysSo() {
        XCTAssertEqual(chip("2026-12-01"), DateChip(text: "1 Dec", tone: .plain))
        XCTAssertEqual(chip("2027-12-01"), DateChip(text: "1 Dec 2027", tone: .plain))
    }

    func testMidnightEdges() {
        XCTAssertEqual(chip("2026-11-10", now: at(23, 59)), DateChip(text: "Today", tone: .today))
        XCTAssertEqual(chip("2026-11-10", now: at(0, 0, day: 11)), DateChip(text: "From Tue", tone: .plain), "a minute later it's a day that has gone by")
        XCTAssertEqual(chip("2026-11-11", now: at(23, 59)), DateChip(text: "Tomorrow", tone: .plain))
        XCTAssertEqual(chip("2026-11-11", now: at(0, 0, day: 11)), DateChip(text: "Today", tone: .today))
        XCTAssertEqual(chip("2026-11-10", "23:59", now: at(23, 58)), DateChip(text: "11:59 pm", tone: .today))
        XCTAssertEqual(chip("2026-11-10", "00:01", now: at(0, 0)), DateChip(text: "12:01 am", tone: .today))
    }

    func testADeadlineIsNeverLate() {
        XCTAssertEqual(chip("2026-08-07", deadline: true), DateChip(text: "7 Aug", tone: .plain), "it may well have gone in")
        XCTAssertEqual(chip("2025-08-07", deadline: true), DateChip(text: "7 Aug 2025", tone: .plain))
        XCTAssertEqual(chip("2026-11-10", "09:00", deadline: true), DateChip(text: "Today", tone: .today), "a time gone by isn't said as lateness either")
        XCTAssertEqual(chip("2026-11-12", deadline: true), DateChip(text: "Thu", tone: .plain))
    }

    func testAReadableRuleShowsTheRepeatGlyph() {
        XCTAssertEqual(chip("2026-11-16", recurring: "weekly_mon"), DateChip(text: "Mon", tone: .plain, repeats: true))
        XCTAssertEqual(chip("2026-11-10", recurring: "daily")?.repeats, true)
        XCTAssertEqual(chip("2026-11-16", recurring: "whenever")?.repeats, false, "an unreadable rule is no repeat")
        XCTAssertEqual(chip("2026-11-16", recurring: "")?.repeats, false)
    }

    #if canImport(AppKit)
    func testEveryChipFitsItsColumn() {
        var texts: [String] = []
        for offset in -3...400 {
            let day = calendar.date(byAdding: .day, value: offset, to: at(12))!
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let iso = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            texts.append(chip(iso)?.text ?? "")
            texts.append(chip(iso, deadline: true)?.text ?? "")
        }
        for minute in stride(from: 0, to: 24 * 60, by: 7) {
            let time = String(format: "%02d:%02d", minute / 60, minute % 60)
            texts.append(chip("2026-11-10", time, now: at(0, 0))?.text ?? "")
            texts.append(chip("2026-11-10", time, now: at(23, 59))?.text ?? "")
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        for text in Set(texts) {
            let width = NSAttributedString(string: text, attributes: [.font: font]).size().width
            XCTAssertLessThanOrEqual(width, 96, text)
        }
    }
    #endif

    func testRowsCarryTheirChipFromStoredFields() {
        let now = at(14, 30)
        let today = [TodoTask(id: 1, title: "Late", section: "today", status: "todo", dueDate: "2026-11-10", dueTime: "12:20", projectName: "Tidepool"),
                     TodoTask(id: 2, title: "Plain", section: "today", status: "todo", projectName: "General"),
                     TodoTask(id: 3, title: "Weekly", section: "today", status: "todo", dueDate: "2026-11-10", recurring: "weekly_tue")]
        let content = merge(PanelSnapshot(today: today), .absent(.noFile), now: now, clock: clock)
        let rows = Dictionary(uniqueKeysWithValues: content.today.map { ($0.id, $0) })
        XCTAssertEqual(rows[1]?.chip, DateChip(text: "2h late", tone: .late))
        XCTAssertEqual(rows[1]?.project, "Tidepool")
        XCTAssertNil(rows[2]?.chip)
        XCTAssertNil(rows[2]?.project, "a catch-all project says nothing")
        XCTAssertEqual(rows[3]?.chip, DateChip(text: "Today", tone: .today, repeats: true))
        XCTAssertNotNil(rows[3]?.dueLine, "the full sentence is still there for the tooltip")
    }

    // MARK: Project colours

    func testAProjectKeepsItsColour() {
        XCTAssertEqual(projectColourIndex("Tidepool"), projectColourIndex("Tidepool"))
        XCTAssertEqual(projectColourIndex("Tidepool"), projectColourIndex("  tidepool "), "case and stray spaces don't make a new project")
        XCTAssertEqual(projectColourIndex("Kelp Skincare"), projectColourIndex("kelp skincare"))
        // FNV-1a 64 of "tidepool", worked out by hand once: the same on every launch, unlike Swift's own hash.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "tidepool".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        XCTAssertEqual(projectColourIndex("Tidepool"), Int(hash % 8))
        for name in ["Tidepool", "Fernhill", "Kelp Skincare", "Drift", "Uni", "Lumen", "Juniper"] {
            XCTAssertTrue((0..<projectColourCount).contains(projectColourIndex(name) ?? -1), name)
        }
    }

    func testNoProjectAndCatchAllsHaveNoColour() {
        XCTAssertNil(projectColourIndex(nil))
        XCTAssertNil(projectColourIndex(""))
        XCTAssertNil(projectColourIndex("   "))
        XCTAssertNil(projectColourIndex("General"))
        XCTAssertTrue(isCatchAllProject("General"))
    }

    // MARK: Later, in two groups

    func testLaterSplitsByDateAndKeepsItsOrder() {
        let now = at(14, 30)
        let tasks = [TodoTask(id: 1, title: "No date", section: "this_week", status: "todo"),
                     TodoTask(id: 2, title: "Far", section: "this_week", status: "todo", dueDate: "2026-12-20"),
                     TodoTask(id: 3, title: "Unreadable", section: "this_week", status: "todo", dueDate: "sometime"),
                     TodoTask(id: 4, title: "Near", section: "this_week", status: "todo", dueDate: "2026-11-12"),
                     TodoTask(id: 5, title: "Also none", section: "upcoming", status: "todo")]
        let groups = laterGroups(laterLaneOrder(tasks, now: now), now: now)
        XCTAssertEqual(groups.comingUp.map(\.id), [4, 2], "soonest first")
        XCTAssertEqual(groups.whenever.map(\.id), [1, 3, 5], "as they were")
        XCTAssertEqual(groups.comingUp.count + groups.whenever.count, tasks.count, "every row is in exactly one")
    }

    // MARK: The task being worked on

    private func working(_ id: Int64, _ title: String, minutesAgo: Double, now: Date) -> TodoTask {
        TodoTask(id: id, title: title, section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testWorkingStateIsLiveStillOrNothingAndAgreesWithThePill() {
        let now = at(14, 30)
        let plain = TodoTask(id: 1, title: "Plain", section: "today", status: "todo")
        func content(_ today: [TodoTask]) -> PanelContent { merge(PanelSnapshot(today: today), .absent(.noFile), now: now, clock: clock) }

        // Live: a recent start, since the Mac last woke.
        let live = content([plain, working(2, "Posts", minutesAgo: 24, now: now)])
        let liveState = workingState(content: live, now: now, liveFloor: .distantPast)
        XCTAssertEqual(liveState, WorkingState(taskID: 2, title: "Posts", started: now.addingTimeInterval(-24 * 60), live: true))
        let livePill = pillLine(content: live, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock)
        XCTAssertEqual(livePill?.kind, .working)
        XCTAssertEqual(livePill?.taskID, liveState?.taskID)
        XCTAssertEqual(livePill?.workingSince, liveState?.started)

        // Still: started before the last wake, an unknown wake, or past the live window.
        for (floor, minutes) in [(Date?.some(now.addingTimeInterval(-10 * 60)), 24.0), (nil, 24.0), (Date?.some(.distantPast), 250.0)] {
            let still = content([plain, working(2, "Posts", minutesAgo: minutes, now: now)])
            let state = workingState(content: still, now: now, liveFloor: floor)
            XCTAssertEqual(state?.live, false)
            XCTAssertEqual(state?.taskID, 2)
            let pill = pillLine(content: still, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: floor, clock: clock)
            XCTAssertEqual(pill?.kind, .workingSince)
            XCTAssertEqual(pill?.taskID, state?.taskID)
        }

        // Nothing: not started, no recorded start, or a start too old to vouch for at all.
        XCTAssertNil(workingState(content: content([plain]), now: now, liveFloor: .distantPast))
        let unrecorded = TodoTask(id: 3, title: "No start", section: "today", status: "in_progress")
        XCTAssertNil(workingState(content: content([unrecorded]), now: now, liveFloor: .distantPast))
        let stale = content([working(4, "Old", minutesAgo: 13 * 60, now: now)])
        XCTAssertNil(workingState(content: stale, now: now, liveFloor: .distantPast))
        XCTAssertEqual(pillLine(content: stale, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock)?.kind, .ready)
    }

    func testTheNewestStartWinsAndAnEventOnThePillDoesNotHideTheWork() {
        let now = at(14, 30)
        var content = merge(PanelSnapshot(today: [working(1, "Earlier", minutesAgo: 120, now: now), working(2, "Latest", minutesAgo: 14, now: now)]),
                            .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(workingState(content: content, now: now, liveFloor: .distantPast)?.taskID, 2)
        content.currentEventTitle = "Studio"
        content.currentEventUntil = "until 3:50 pm"
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "", now: now, liveFloor: .distantPast, clock: clock)?.kind, .inEvent)
        XCTAssertEqual(workingState(content: content, now: now, liveFloor: .distantPast)?.taskID, 2, "the card still names the task while the pill names the event")
    }

    // MARK: Does the list fit?

    func testTheListOpensOnlyWhenAllOfItFits() {
        XCTAssertTrue(listFitsOpen(estimatedHeight: 500, viewport: 580))
        XCTAssertTrue(listFitsOpen(estimatedHeight: 580, viewport: 580))
        XCTAssertFalse(listFitsOpen(estimatedHeight: 581, viewport: 580))

        var short = OpenListShape()
        short.todayRows = 4
        short.rows = 5
        short.groups = 3
        var long = short
        long.rows = 30
        XCTAssertLessThan(estimatedOpenBodyHeight(short), estimatedOpenBodyHeight(long))
        XCTAssertEqual(estimatedOpenBodyHeight(long) - estimatedOpenBodyHeight(short), 25 * StageGeometry.rowHeight, "a row is a row")
        XCTAssertTrue(listFitsOpen(estimatedHeight: estimatedOpenBodyHeight(short), viewport: 820))
        XCTAssertFalse(listFitsOpen(estimatedHeight: estimatedOpenBodyHeight(long), viewport: 820))
        var card = short
        card.hasCard = true
        XCTAssertGreaterThan(estimatedOpenBodyHeight(card), estimatedOpenBodyHeight(short))
    }
}
