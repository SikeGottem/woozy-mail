// Tests the round-4 rules with no window: one failure voice, claims that match the row, Remove block, counts, spoken joins and the display-text pass.
import Foundation
import XCTest
@testable import WoozyTodoCore

private let clock = PanelClock(timeZone: TodoDatabase.timeZone, uses24Hour: false)
private let now = PlanTime.parse("2026-11-04T12:00:00+11:00")!

private func plan(_ fields: String = "", generated: String = "2026-11-04T12:00:00+11:00") throws -> Plan {
    let extra = fields.isEmpty ? "" : ", \(fields)"
    return try Plan.decode(Data(#"{"schema_version":1,"generated_at":"\#(generated)","calendar_known":true\#(extra)}"#.utf8))
}

private func task(_ id: Int64, _ title: String = "Task", section: String = "today", status: String = "todo", context: String? = nil, description: String? = nil) -> TodoTask {
    TodoTask(id: id, title: title, section: section, status: status, context: context, taskDescription: description)
}

final class FailureVoiceTests: XCTestCase {
    func testAFixIsOneFactAndOnePlainRemedyWithACommandToCopy() throws {
        let intake = PlanIntake(lastRun: now, ok: false, message: "Chat and email suggestions are paused: Claude login expired", fix: "Run claude auth login")
        XCTAssertEqual(intakeStatusLines(intake, now: now), ["Chat and email suggestions are paused: Claude login expired. Run claude auth login in Terminal."])
        XCTAssertEqual(intakeFixCommand(intake), "claude auth login")
        let other = PlanIntake(lastRun: now, ok: false, message: "Something else", fix: "Open Gmail once")
        XCTAssertEqual(intakeStatusLines(other, now: now), ["Something else. Open Gmail once."])
        XCTAssertNil(intakeFixCommand(other), "not a command, so a click has nothing to copy")
    }

    func testAMissedCardOnlyMentionsAnOldCalendarWhenThatsWhyItsActionHasGone() throws {
        let row = #""event_id":"b","task_id":1,"task_title":"Acme","end":"2026-11-04T10:00:00+11:00","has_later_block":false"#
        let open = PanelSnapshot(today: [task(1)], openTaskIDs: [1])
        let old = "2026-11-04T11:40:00+11:00"
        let blocked = try plan(#""missed_blocks":[{\#(row),"calendar_id":"cal"}]"#, generated: old)
        XCTAssertEqual(merge(open, .aged(blocked, generatedAt: blocked.generatedAt!), now: now, clock: clock).attention.first?.note, "Calendar is out of date, so this can’t move yet")
        let noAction = try plan(#""missed_blocks":[{\#(row)}]"#, generated: old)
        XCTAssertNil(merge(open, .aged(noAction, generatedAt: noAction.generatedAt!), now: now, clock: clock).attention.first?.note, "nothing was on offer, so it's the header's to say")
    }

    func testABriefCalendarFailureLeavesThePillAloneAndTheHeaderHonest() throws {
        let start = "2026-11-04T11:30:00+11:00", end = "2026-11-04T13:00:00+11:00"
        let event = #"{"id":"e","title":"Studio","start":"\#(start)","end":"\#(end)","busy":true}"#
        let failing = try plan(#""stale_sources":["calendar"],"sources":{"calendar":{"stale":true,"verified_at":"2026-11-04T11:58:00+11:00"}},"next_up":{"current_event":\#(event),"calendar_stale":true}"#)
        let readout = PlanReadout.live(failing)

        XCTAssertTrue(PlanFreshness.calendarBlip(readout, failingSince: now.addingTimeInterval(-30), now: now))
        XCTAssertFalse(PlanFreshness.calendarBlip(readout, failingSince: now.addingTimeInterval(-61), now: now), "past about a minute it's a real failure")
        XCTAssertFalse(PlanFreshness.calendarBlip(readout, failingSince: nil, now: now))
        let staleGood = try plan(#""sources":{"calendar":{"stale":true,"verified_at":"2026-11-04T11:50:00+11:00"}}"#)
        XCTAssertFalse(PlanFreshness.calendarBlip(.live(staleGood), failingSince: now, now: now), "the last good read has to be recent")
        XCTAssertFalse(PlanFreshness.calendarBlip(.aged(failing, generatedAt: now), failingSince: now, now: now))

        let snapshot = PanelSnapshot(today: [task(1)], openTaskIDs: [1])
        let held = merge(snapshot, readout, now: now, clock: clock, calendarBlip: true)
        XCTAssertEqual(held.currentEventTitle, "Studio", "the pill's title doesn't change")
        XCTAssertTrue(held.nextUp?.line1.hasPrefix("Last known:") == true, "the header stays honest")
        XCTAssertNil(merge(snapshot, readout, now: now, clock: clock).currentEventTitle, "past the blip, stale times leave the pill")
    }
}

final class ClaimTests: XCTestCase {
    func testYouAddedThisOnlyForThePanelsOwnContextAndNothingWhenUnknown() {
        XCTAssertEqual(whyLine(WhyInput(context: "woozy-todo"), now: now, clock: clock)?.text, "You added this")
        XCTAssertNil(whyLine(WhyInput(context: "claude-code"), now: now, clock: clock), "an agent add claims nothing")
        XCTAssertNil(whyLine(WhyInput(context: nil), now: now, clock: clock))
    }

    func testAnUntouchedRowOnlyClaimsNoEdit() {
        let touched = now.addingTimeInterval(-56 * 86400)
        XCTAssertEqual(whyLine(WhyInput(lastTouched: touched, status: "in_progress"), now: now, clock: clock)?.text, "In progress, no edit in 8 weeks")
        XCTAssertFalse(whyLine(WhyInput(lastTouched: touched, status: "in_progress"), now: now, clock: clock)?.text.contains("untouched") ?? true)
    }

    func testAClearedQuestionSaysNothingChanged() {
        XCTAssertEqual(clearedOutcome, "Cleared. Nothing changed.")
    }
}

final class FinishedBlockTests: XCTestCase {
    private let event = #"{"id":"blk","calendar_id":"cal-1","title":"Study block","start":"2026-11-04T15:00:00+11:00","end":"2026-11-04T16:00:00+11:00","tagged":true,"task_id":7,"busy":false}"#
    private let conflict = #"{"kind":"finished_block","text":"Block for finished Essay at 3 pm is still on your calendar.","refs":["event:blk"],"stale":false}"#

    func testTheCardOffersItsOneActionWithTheEventsOwnCalendar() throws {
        let content = merge(PanelSnapshot(openTaskIDs: []), .live(try plan(#""events_today":[\#(event)],"conflicts":[\#(conflict)]"#)), now: now, clock: clock)
        let card = try XCTUnwrap(content.attention.first)
        XCTAssertEqual(card.kind, .finishedBlock(eventID: "blk"))
        XCTAssertEqual(card.removal, AttentionCard.Removal(calendarID: "cal-1", eventID: "blk"))
        XCTAssertNil(card.move)
        XCTAssertEqual(content.needsLook, 1)
    }

    func testAnOldCalendarOffersNoRemovalAndSaysWhy() throws {
        let old = try plan(#""events_today":[\#(event)],"conflicts":[\#(conflict)]"#, generated: "2026-11-04T11:40:00+11:00")
        let card = try XCTUnwrap(merge(PanelSnapshot(), .aged(old, generatedAt: old.generatedAt!), now: now, clock: clock).attention.first)
        XCTAssertNil(card.removal)
        XCTAssertEqual(card.note, "Calendar is out of date, so this can’t be removed yet")
        XCTAssertTrue(card.text.hasPrefix("Last known: "))
    }

    func testAnEngineThatDoesntNameTheCalendarOffersNothing() throws {
        let bare = #"{"id":"blk","title":"Study block","start":"2026-11-04T15:00:00+11:00","end":"2026-11-04T16:00:00+11:00","tagged":true,"task_id":7}"#
        let card = try XCTUnwrap(merge(PanelSnapshot(), .live(try plan(#""events_today":[\#(bare)],"conflicts":[\#(conflict)]"#)), now: now, clock: clock).attention.first)
        XCTAssertNil(card.removal)
    }

    func testTheHeaderNoLongerRepeatsAFinishedBlockButKeepsOtherFreeMarkedRows() throws {
        let finished = #"{"title":"Study block","start":"2026-11-04T15:00:00+11:00","why_not_busy":"block for a finished task"}"#
        let other = #"{"title":"Flight to Melbourne","start":"2026-11-04T13:00:00+11:00","why_not_busy":"marked free"}"#
        func fields(_ marks: String) -> String {
            #""next_up":{"free_now":true,"free_until":"2026-11-04T18:00:00+11:00"},"free_today":{"known":true,"blocks":[{"start":"2026-11-04T11:00:00+11:00","end":"2026-11-04T18:00:00+11:00","overlaps_free_marked":[\#(marks)]}]}"#
        }
        XCTAssertNil(merge(PanelSnapshot(), .live(try plan(fields(finished))), now: now, clock: clock).nextUp?.alsoOn)
        XCTAssertEqual(merge(PanelSnapshot(), .live(try plan(fields(finished + "," + other))), now: now, clock: clock).nextUp?.alsoOn, "Also on: Flight to Melbourne, 1:00\u{00A0}pm (doesn\u{2019}t block time)")
        // A tagged event in the day's list gives it away too, even without the engine's reason.
        let marked = #"{"title":"Study block","start":"2026-11-04T15:00:00+11:00"}"#
        let list = #""events_today":[\#(event)],"# + fields(marked)
        XCTAssertNil(merge(PanelSnapshot(openTaskIDs: []), .live(try plan(list)), now: now, clock: clock).nextUp?.alsoOn)
        XCTAssertNotNil(merge(PanelSnapshot(openTaskIDs: [7]), .live(try plan(list)), now: now, clock: clock).nextUp?.alsoOn, "its task is open, so it isn't finished")
    }
}

final class UnconfirmedTimeTests: XCTestCase {
    func testTheEnginesNoteReplacesFreeUntilAndNoEndIsPrinted() throws {
        let event = #"{"id":"b","title":"Basketball","start":"2026-11-04T18:00:00+11:00","end":"2026-11-04T19:00:00+11:00","busy":true,"time_unconfirmed":true}"#
        let free = try plan(#""next_up":{"free_now":true,"free_until":"2026-11-04T18:00:00+11:00","free_note":"Free until about 6 pm; Basketball time is TBC","next_event":\#(event)}"#)
        let lines = try XCTUnwrap(merge(PanelSnapshot(), .live(free), now: now, clock: clock).nextUp)
        XCTAssertEqual(lines.line1, "Free until about 6 pm; Basketball time is TBC")
        XCTAssertNil(lines.line2)
        XCTAssertNil(lines.trailing)

        let running = #"{"id":"b","title":"Basketball","start":"2026-11-04T11:30:00+11:00","end":"2026-11-04T13:00:00+11:00","busy":true,"time_unconfirmed":true}"#
        let during = merge(PanelSnapshot(), .live(try plan(#""next_up":{"current_event":\#(running)}"#)), now: now, clock: clock)
        XCTAssertEqual(during.nextUp?.line1, "In Basketball")
        let pill = pillLine(content: during, load: .loaded, confirmation: nil, draft: "")
        XCTAssertEqual(pill?.title, "Basketball")
        XCTAssertNil(pill?.trailing, "no end nobody has settled")
    }
}

final class CountTests: XCTestCase {
    func testTheFoldCountsRowsPastTheBandUntilTheEnd() {
        // The fold counts the rows past the band, unless the list has reached the line that says those itself.
        let rows = [100, 200, 300].map { ListRowEdge(wordsBottom: CGFloat($0), frameBottom: CGFloat($0)) }
        XCTAssertEqual(listFold(edges: rows, offset: 0, regionHeight: 272, band: 22, atEnd: false).hiddenCounted, 1, "one row")
        XCTAssertTrue(listFold(edges: rows, offset: 0, regionHeight: 300, band: 22, atEnd: true).isClear, "the list's own last line says those")
    }

    func testTheClosedDueRowStopsReadingAsOneThing() {
        let rows = [DueRow(id: "task:1", title: "A", days: 2), DueRow(id: "task:2", title: "B", days: 3), DueRow(id: "task:3", title: "C", days: 9)]
        XCTAssertEqual(dueLabelText(rows), "3, earliest in 2 days")
        XCTAssertEqual(dueLabelText(Array(rows.prefix(1))), "in 2 days")
        XCTAssertEqual(dueLabelText([DueRow(id: "task:1", title: "A", days: 0), rows[0]]), "2, earliest today")
        XCTAssertNil(dueLabelText([]))
    }
}

final class SpokenTextTests: XCTestCase {
    func testPartsJoinWithOneStop() {
        XCTAssertEqual(spokenParts(["No booking in any chat since.", "From your list review"]), "No booking in any chat since. From your list review")
        XCTAssertEqual(spokenParts([nil, "One. ", "", "Two."]), "One. Two")
        XCTAssertEqual(spokenParts([nil]), "")
        XCTAssertEqual(spokenParts(["Was that you?", "From your list review"]), "Was that you? From your list review")
    }

    func testSuggestionOriginIsOneLine() {
        XCTAssertEqual(originPhrase("Claude chat", isMaybe: true), "Claude chat, might be a task")
        XCTAssertEqual(originPhrase("Claude chat", isMaybe: false), "Claude chat")
    }
}

final class DisplayTextTests: XCTestCase {
    func testQuotesAndApostrophesCurl() {
        XCTAssertEqual("Open the Builder's reply".curled, "Open the Builder\u{2019}s reply")
        XCTAssertEqual("the students' work".curled, "the students\u{2019} work")
        XCTAssertEqual(#"He said "send it" twice"#.curled, "He said \u{201C}send it\u{201D} twice")
        XCTAssertEqual("'quoted' words".curled, "\u{2018}quoted\u{2019} words")
        XCTAssertEqual("(\"a\")".curled, "(\u{201C}a\u{201D})")
    }

    func testWhatIsntProseStaysStraight() {
        XCTAssertEqual(#"5'11" tall and a 12" board"#.curled, #"5'11" tall and a 12" board"#)
        XCTAssertEqual("Run `x='y'` now".curled, "Run `x='y'` now")
        XCTAssertEqual("See https://a.com/it's here, it's fine".curled, "See https://a.com/it's here, it\u{2019}s fine")
        XCTAssertEqual("back in the '90s".curled, "back in the \u{2019}90s")
    }

    func testCurlingTwiceChangesNothing() {
        let once = #"Builder's "reply""#.curled
        XCTAssertEqual(once.curled, once)
    }

    func testDatesAndTimesBind() {
        XCTAssertEqual("Due 6 Nov at 10:37 pm".boundDates, "Due 6\u{00A0}Nov at 10:37\u{00A0}pm")
        XCTAssertEqual("testing runs Mon 2 to Fri 6 Nov".boundDates, "testing runs Mon\u{00A0}2 to Fri\u{00A0}6\u{00A0}Nov")
        XCTAssertEqual("about 22 people, 3 pm".boundDates, "about 22 people, 3\u{00A0}pm")
        XCTAssertEqual("Nov 6".boundDates, "Nov\u{00A0}6")
        XCTAssertEqual("Fixed in may 12 people".boundDates, "Fixed in may 12 people", "only as dates are written")
    }

    func testThePassIsOnWhatPrintsAndNeverOnWhatsStored() throws {
        let stored = task(1, "Open the Builder's reply", description: "Clashes on 6 Nov if it isn't sorted.")
        let snapshot = PanelSnapshot(today: [stored], later: [task(2, "Nadia's posts", section: "later")], openTaskIDs: [1, 2])
        let content = merge(snapshot, .absent(.noFile), now: now, clock: clock)
        XCTAssertEqual(content.today[0].task.title, "Open the Builder\u{2019}s reply")
        XCTAssertEqual(content.later[0].title, "Nadia\u{2019}s posts")
        XCTAssertEqual(content.today[0].why?.facts.last, "Clashes on 6\u{00A0}Nov if it isn\u{2019}t sorted.")
        XCTAssertEqual(snapshot.today[0].title, "Open the Builder's reply", "the snapshot keeps the stored words")
        XCTAssertEqual(content.today[0].task.id, 1)
        XCTAssertEqual(content.today[0].task.section, "today")
    }

    func testAQuestionsReasonAndATitleBothPrintCurled() {
        let question = Suggestion(id: 1, title: "Is it Thu's tutorial?", origin: "Your list proposal", isMaybe: false, priority: 1,
                                  reason: "Runs Mon 2 to Fri 6 Nov, and it wasn't booked.", isQuestion: true)
        let shown = merge(PanelSnapshot(suggestions: [question]), .absent(.noFile), now: now, clock: clock).suggestions[0]
        XCTAssertEqual(shown.title, "Is it Thu\u{2019}s tutorial?")
        XCTAssertEqual(shown.reason, "Runs Mon\u{00A0}2 to Fri\u{00A0}6\u{00A0}Nov, and it wasn\u{2019}t booked.")
    }
}
