// Tests round 5's rules: the deciding question, About lines, why-line gaps, pill cuts, the Moodle hint, whole-row lists, line breaking, wording and keys.
import XCTest
@testable import WoozyTodoCore

final class DecidingQuestionTests: XCTestCase {
    private func question(_ id: Int64, _ title: String, _ priority: Int, about: [Int64] = []) -> Suggestion {
        Suggestion(id: id, title: title, origin: "Your list proposal", isMaybe: false, priority: priority, reason: "", isQuestion: true, aboutTaskIDs: about)
    }

    func testOnlyAQuestionAt80OrMoreIsSurfacedAndTheTopOneWins() {
        XCTAssertNil(decidingQuestion([question(1, "Low", 79)]))
        XCTAssertEqual(decidingQuestion([question(1, "A", 80), question(2, "B", 90), question(3, "C", 90)])?.id, 2, "the list's own order settles a tie")
        let suggestion = Suggestion(id: 4, title: "Reply", origin: "Email", isMaybe: false, priority: 95, reason: "")
        XCTAssertNil(decidingQuestion([suggestion]), "only a question asks")
    }

    func testAQuestionNamesItsOpenTaskAndOnlyThose() {
        let open = TodoTask(id: 413, title: "Book the DSGN2401 testing slot", section: "this_week", status: "todo")
        let snapshot = PanelSnapshot(later: [open], suggestions: [question(1, "Which slot?", 90, about: [413]), question(2, "Was that you?", 65, about: [387])])
        let content = merge(snapshot, .absent(.noFile), now: Date())
        XCTAssertEqual(content.questionTasks[1], ["Book the DSGN2401 testing slot"])
        XCTAssertNil(content.questionTasks[2], "a closed task can't be what it's about, so its source stays")
    }

    func testTheAboutLineIsOneLineCutAtAWordWithOthersCounted() {
        let width: (String) -> CGFloat = { CGFloat($0.count) }
        XCTAssertEqual(questionAboutLine(["Book the slot"], width: 100, measure: width), "About: Book the slot")
        XCTAssertNil(questionAboutLine([], width: 100, measure: width))
        XCTAssertEqual(questionAboutLine(["Confirm the payment landed then send Sharae", "Other"], width: 40, measure: width), "About: Confirm the payment\u{2026} and 1 more")
    }

    func testClearSaysTheTaskIsStillOpenAndKeepsNothingChanged() {
        XCTAssertEqual(clearedOutcome(openTasks: 0), "Cleared. Nothing changed.")
        XCTAssertEqual(clearedOutcome(openTasks: 1), "Cleared. Nothing changed. The task is still open.")
        XCTAssertEqual(clearedOutcome(openTasks: 2), "Cleared. Nothing changed. The tasks are still open.")
    }
}

final class WhyGapTests: XCTestCase {
    private let now = PlanTime.parse("2026-11-04T08:00:00+11:00")!

    func testARowWithASentenceThatWouldWrapShowsItRatherThanNothing() {
        let input = WhyInput(priority: "high", title: "Book the DSGN2401 testing slot", taskDescription: "Testing runs to Fri 6 Nov; the brief had bookings in Week 7. More follows.")
        XCTAssertEqual(whyLine(input, now: now)?.text, "Testing runs to Fri 6 Nov; the brief had bookings in Week 7")
    }

    func testWithNoRoomForTheSentenceTheLabelStays() {
        let input = WhyInput(priority: "high", projectName: "DSGN2401", title: "Book it", taskDescription: "Testing runs to Fri 6 Nov; the brief had bookings in Week 7.")
        XCTAssertEqual(whyLine(input, now: now)?.facts, ["High priority"], "a sentence that would wrap past the name gives way to the label, not to nothing")
    }

    func testAnAgentsAddReadsAsClaudesAndAPanelAddAsHis() {
        XCTAssertEqual(whyLine(WhyInput(context: "woozy-todo-agent"), now: now)?.text, "Added by Claude")
        XCTAssertEqual(whyLine(WhyInput(context: "woozy-todo"), now: now)?.text, "You added this")
        XCTAssertNil(whyLine(WhyInput(context: "woozy-todo-proposal"), now: now))
    }

    func testADeadlinePickNoLongerAdvertisesAMissingControl() {
        let line = whyLine(WhyInput(dueDate: "2026-11-07", isDeadline: true), now: now)
        XCTAssertEqual(line?.text, "Due in 3 days")
    }
}

final class PillCutTests: XCTestCase {
    private let measure: (String) -> CGFloat = { CGFloat($0.count) }

    func testATrailingLabelMeansAWordCutEveryTime() {
        XCTAssertEqual(fitPillTitle("Send Acme the final logo", width: 21, hasTrailing: true, measure: measure), "Send Acme the final\u{2026}")
        XCTAssertEqual(fitPillTitle("Go Supercalifragilistic", width: 12, hasTrailing: true, measure: measure), "Go\u{2026}", "even if it leaves room")
    }

    func testAWordIsOnlyCutWhenStoppingWouldKeepUnderAbout40Percent() {
        XCTAssertEqual(fitPillTitle("Send Acme the final logo", width: 21, measure: measure), "Send Acme the final\u{2026}")
        XCTAssertEqual(fitPillTitle("Go Supercalifragilistic", width: 12, measure: measure), "Go Supercal\u{2026}")
        XCTAssertEqual(fitPillTitle("Abcde Supercalifragilistic", width: 12, measure: measure), "Abcde\u{2026}", "half the room is enough")
    }

    func testACutNeverEndsOnAWeakWord() {
        XCTAssertEqual(fitPillTitle("Send the logo and the invoice today", width: 24, hasTrailing: true, measure: measure), "Send the logo\u{2026}")
    }

    func testThePillNamesAnEndedBlockWhenThatIsExactlyWhatItIs() {
        var content = PanelContent()
        content.today = [TodayRowContent(task: TodoTask(id: 1, title: "T", section: "today", status: "todo"))]
        content.needsLook = 1
        content.endedBlocks = 1
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "")?.trailing, "1 block ended")
        content.needsLook = 2
        content.endedBlocks = 2
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "")?.trailing, "2 blocks ended")
        content.endedBlocks = 1
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "")?.trailing, "2 to check")
    }
}

final class MoodleHintTests: XCTestCase {
    private func row(_ id: Int) -> DueRow { DueRow(id: "task:\(id)", title: "T", days: 2) }

    func testABareOrSmallDueRowSaysMoodleIsDown() {
        var content = PanelContent()
        XCTAssertNil(content.dueHint)
        content.moodleNote = "No upcoming deadlines are loaded: Moodle hasn\u{2019}t been read since 16 Jul."
        XCTAssertEqual(content.dueHint, "Moodle isn\u{2019}t loading")
        content.dueSoon = [row(1), row(2)]
        XCTAssertEqual(content.dueHint, "Moodle isn\u{2019}t loading")
        content.dueSoon = [row(1), row(2), row(3)]
        XCTAssertNil(content.dueHint, "a list this long can't read as nothing being due")
    }
}

final class WholeRowListTests: XCTestCase {
    private func edges(_ bottoms: [CGFloat]) -> [ListRowEdge] { bottoms.map { ListRowEdge(wordsBottom: $0, frameBottom: $0 + 8) } }

    func testAListThatFitsTakesWhatItNeeds() {
        XCTAssertEqual(wholeRowListHeight(edges: edges([40, 80]), contentHeight: 96, available: 300, band: 22, gap: 8), 300, "the list's own content decides, under this cap")
        XCTAssertEqual(wholeRowListHeight(edges: [], contentHeight: 0, available: 300, band: 22, gap: 8), 300)
    }

    func testItStopsOnARowWithTheBandAndGapReserved() {
        let height = wholeRowListHeight(edges: edges(stride(from: 50, through: 500, by: 50).map { CGFloat($0) }), contentHeight: 516, available: 240, band: 22, gap: 8)
        XCTAssertEqual(height, 222, "200 is the last row above 240 less 30, and 22 for its foot")
    }

    func testOneHiddenRowIsShownIfThereIsRoom() {
        let rows = edges([100, 200, 290])
        XCTAssertEqual(wholeRowListHeight(edges: rows, contentHeight: 298, available: 295, band: 22, gap: 8), 295, "its words fit without the band it no longer needs")
    }

    func testItNeverLeavesExactlyOneRowToSayPlusOneAbout() {
        let rows = edges([100, 200, 300])
        let height = wholeRowListHeight(edges: rows, contentHeight: 308, available: 280, band: 22, gap: 8)
        XCTAssertEqual(height, 122, "stopping after 200 would print +1 more, so another goes with it")
        let fold = listFold(edges: rows, offset: 0, regionHeight: height, band: 22, atEnd: false)
        XCTAssertEqual(fold.hiddenCounted, 2)
        XCTAssertEqual(fold.visibleBottom, 108)
    }

    func testTheFirstRowAlwaysStays() {
        XCTAssertEqual(wholeRowListHeight(edges: edges([300, 600]), contentHeight: 608, available: 200, band: 22, gap: 8), 322)
    }

    func testNoRowIsEverCutByTheFold() {
        let rows = edges([60, 120, 180, 240])
        let fold = listFold(edges: rows, offset: 0, regionHeight: 150, band: 22, atEnd: false)
        XCTAssertEqual(fold.visibleBottom, 128, "the words stop at the last row that fits whole above the band")
        XCTAssertEqual(fold.hiddenCounted, 2)
        XCTAssertTrue(listFold(edges: rows, offset: 0, regionHeight: 150, band: 22, atEnd: true).isClear)
    }
}

final class LineBreakingTests: XCTestCase {
    private let measure: (String) -> CGFloat = { CGFloat($0.count) }

    func testADateBreaksAfterItsCommaOnlyWhenThatAvoidsAShortLine() {
        let bound = "Then Studio review, Wed\u{00A0}4\u{00A0}Nov,\u{00A0}8:00\u{00A0}pm"
        XCTAssertEqual(relaxingDateBreak(bound, width: 32, measure: measure), "Then Studio review, Wed\u{00A0}4\u{00A0}Nov, 8:00\u{00A0}pm", "19 of 32 is short, and 31 isn't")
        XCTAssertEqual(relaxingDateBreak(bound, width: 60, measure: measure), bound, "it fits")
        let long = "A much longer event title here, Wed\u{00A0}4\u{00A0}Nov,\u{00A0}8:00\u{00A0}pm"
        XCTAssertEqual(relaxingDateBreak(long, width: 36, measure: measure), long, "the first line was long enough")
    }

    func testAWhyLineIsHeldToItsTwoLines() {
        let lines: (String) -> Int = { ($0.count + 45) / 46 }
        let why = WhyLine(facts: ["Due tomorrow", "Tower file is on the SD card as the new gcode, copied last night and ready for printing soon"], origin: "DSGN2401", originURL: nil)
        let fitted = fitWhyLine(why, maxLines: 2, lineCount: lines)
        XCTAssertNil(fitted.origin, "a plain name goes first")
        XCTAssertLessThanOrEqual(lines(fitted.text), 2)
        XCTAssertTrue(fitted.text.hasSuffix("\u{2026}"))
        XCTAssertTrue(fitted.text.hasPrefix("Due tomorrow. Tower file"))
    }

    func testAWhyLineThatFitsIsLeftAlone() {
        let why = WhyLine(facts: ["Due tomorrow"], origin: "DSGN2401", originURL: nil)
        XCTAssertEqual(fitWhyLine(why, maxLines: 2) { _ in 1 }, why)
    }

    func testALinkStaysOnACutWhyLineAndReadsCleanly() {
        let why = WhyLine(facts: ["A long reason that keeps on going for a good while"], origin: "Email", originURL: URL(string: "https://x.example/a"))
        let fitted = fitWhyLine(why, maxLines: 1) { $0.count > 30 ? 2 : 1 }
        XCTAssertNotNil(fitted.originURL)
        XCTAssertTrue(fitted.factsText.contains("\u{2026} Email"), fitted.factsText)
    }

    func testQuestionDetailKeepsItsHedgeWhole() {
        let lines: (String) -> Int = { ($0.count + 45) / 46 }
        let reason = "Uni subject, 31\u{00A0}Aug: \u{2018}Finalise Onboarding for your Studio Placement\u{2019}. Body not read, Placement portal not seen."
        let fitted = fitParagraph(reason, maxLines: 2, lineCount: lines)
        XCTAssertTrue(fitted.hasSuffix("Body not read, Placement portal not seen."), fitted)
        XCTAssertLessThanOrEqual(lines(fitted), 2)
        XCTAssertTrue(fitted.contains("\u{2026}\u{2019} Body") || fitted.contains("\u{2026} Body"), fitted)
    }

    func testQuestionDetailThatFitsIsUntouched() {
        XCTAssertEqual(fitParagraph("Short. Enough.", maxLines: 2) { _ in 1 }, "Short. Enough.")
    }

    func testADateIsNotASentenceBreak() {
        let lines: (String) -> Int = { $0.count > 40 ? 3 : 1 }
        XCTAssertFalse(fitParagraph("Was due Sun 1 Nov, 11:55 pm with a long run of further words after", maxLines: 2, lineCount: lines).hasPrefix("\u{2026}"))
    }

    func testACardBindsANumberToTheWordItCounts() {
        XCTAssertEqual("Your block for the wheel 5 times ended".boundCounts, "Your block for the wheel 5\u{00A0}times ended")
        XCTAssertEqual("DSGN2401 ended".boundCounts, "DSGN2401 ended", "a code isn't a count")
    }
}

final class RoundFiveWordingTests: XCTestCase {
    private let now = PlanTime.parse("2026-11-04T08:00:00+11:00")!

    func testHelperNotesEndInTheOneStep() {
        let down = merge(PanelSnapshot(), .absent(.noFile), now: now).planStatus
        XCTAssertEqual(down, "Woozy Todo\u{2019}s background helper isn\u{2019}t running, so no times are shown. Open Woozy Todo from Applications to restart it.")
        let unreadable = merge(PanelSnapshot(), .absent(.unreadable), now: now).planStatus
        XCTAssertEqual(unreadable, "Couldn\u{2019}t read the schedule, so no times are shown. Open Woozy Todo from Applications to restart it.")
        XCTAssertFalse(unreadable?.contains("schedule file") == true)
    }

    func testTheRestartStepOnlyShowsWhenNothingIsRewritingTheFile() {
        XCTAssertEqual(FilePlanSource.unreadable(writtenAt: now.addingTimeInterval(-30), now: now), .unreadableRecent)
        XCTAssertEqual(FilePlanSource.unreadable(writtenAt: now.addingTimeInterval(-600), now: now), .unreadable)
        XCTAssertEqual(FilePlanSource.unreadable(writtenAt: nil, now: now), .unreadable)
        let recent = merge(PanelSnapshot(), .absent(.unreadableRecent), now: now).planStatus
        XCTAssertEqual(recent, "Couldn\u{2019}t read the schedule, so no times are shown. Trying again.")
    }

    #if !os(Windows)
    func testTheHelperIsOnlyEverStartedNeverReplaced() {
        XCTAssertEqual(helperStartArguments(uid: 501), ["kickstart", "gui/501/com.woozy.todo-engine"], "no -k, so a running helper is left alone, and no load or bootstrap")
    }
    #endif

    func testCommandZPressesTheLiveUndoOnlyWithNoTextToUndo() {
        let z = KeyInput(code: KeyCode.z, command: true)
        XCTAssertEqual(routeKey(z, KeyContext(hasLiveUndo: true)), .undoStrip)
        XCTAssertEqual(routeKey(z, KeyContext(fieldHasText: true, hasLiveUndo: true)), .textUndo, "what he's typing comes first")
        XCTAssertEqual(routeKey(z, KeyContext()), .swallow)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.z, command: true, isRepeat: true), KeyContext(hasLiveUndo: true)), .swallow, "holding it can't run through the list")
    }

    func testCommandReturnStartsTheRowOnlyWithACursorAndNoText() {
        let enter = KeyInput(code: KeyCode.returnKey, command: true)
        XCTAssertEqual(routeKey(enter, KeyContext(hasCursor: true)), .rowStart)
        XCTAssertEqual(routeKey(enter, KeyContext(fieldHasText: true, hasCursor: true)), .addToToday)
        XCTAssertEqual(routeKey(enter, KeyContext()), .swallow)
        XCTAssertEqual(routeKey(KeyInput(code: KeyCode.returnKey, command: true, isRepeat: true), KeyContext(hasCursor: true)), .swallow)
    }
}
