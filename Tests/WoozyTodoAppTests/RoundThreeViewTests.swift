// Tests the round-3 model and measuring rules: the title's trip carries the row's own words, picks wait for a ticked row, and the Due column fits its words.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class RoundThreeViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let reduceMotion = Motion.reduce
        Motion.reduce = false
        addTeardownBlock { @MainActor in Motion.reduce = reduceMotion }
    }

    /// Daytime whenever these run: late at night the pill drops its trailing words, which these tests are about.
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    private func task(_ id: Int64, _ title: String, section: String = "today") -> TodoTask { TodoTask(id: id, title: title, section: section, status: "todo") }

    private func live(_ build: (inout SamplePlan.Options) -> Void = { _ in }) -> PlanReadout {
        var options = SamplePlan.Options()
        options.pickTaskIDs = []
        build(&options)
        return .live(try! Plan.decode(SamplePlan.json(now: now, options)))
    }

    private func model(_ snapshot: PanelSnapshot, _ readout: PlanReadout, form: SurfaceForm = .panel) -> PanelModel {
        PanelModel(snapshot: snapshot, readout: readout, now: now, form: form, isKey: false, isSample: false)
    }

    // MARK: The title's trip

    func testTheTripCarriesTheRowsFirstLineAndHoldsTheRowBack() {
        let title = "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov"
        let model = model(PanelSnapshot(today: [task(1, title)]), live(), form: .pill)
        model.frames[.todayTitle(1)] = CGRect(x: 46, y: 40, width: 200, height: 40)
        model.syncPill()
        let line = "Open the Builder's 29 Oct reply and confirm"
        model.noteFirstLine(1, line)

        model.settleTravel()
        XCTAssertEqual(model.travellingTitle, line, "never the pill's own cut, so the two strings match when it lands")
        XCTAssertNil(model.displayedPill?.trailing, "with nothing trailing it takes the whole line at once")
        XCTAssertEqual(model.titleHold, 1)
        model.form = .panel
        XCTAssertEqual(model.travelRow, 1)
    }

    func testTheWholeLineWaitsForThePillsTrailingWords() async throws {
        let title = "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov"
        let snapshot = PanelSnapshot(today: [task(1, title), task(2, "Two")])
        let model = model(snapshot, live(), form: .pill)
        model.frames[.todayTitle(1)] = CGRect(x: 46, y: 40, width: 200, height: 40)
        model.syncPill()
        XCTAssertNotNil(model.displayedPill?.trailing)
        model.noteFirstLine(1, "Open the Builder's 29 Oct reply and confirm")
        model.settleTravel()
        XCTAssertNil(model.travellingTitle, "\"+1 more\" is still on show where the words would run")
        XCTAssertEqual(model.titleHold, 1)
        try await Task.sleep(for: .seconds(Motion.trailingClears + 0.15))
        XCTAssertEqual(model.travellingTitle, "Open the Builder's 29 Oct reply and confirm")
    }

    func testNoTripNoHold() {
        let model = model(PanelSnapshot(today: [task(1, "One")]), live { $0.missedTaskID = 1 }, form: .pill)
        model.frames[.todayTitle(1)] = CGRect(x: 46, y: 100, width: 200, height: 17)
        model.syncPill()
        model.noteFirstLine(1, "One")
        model.settleTravel()
        XCTAssertNil(model.travellingTitle)
        XCTAssertNil(model.titleHold, "with an amber card in the way the row just fades in")
    }

    func testTheRowComesUpUnderTheTitleBeforeItLetsGo() async throws {
        let model = model(PanelSnapshot(today: [task(1, "One")]), live(), form: .pill)
        model.frames[.todayTitle(1)] = CGRect(x: 46, y: 100, width: 200, height: 17)
        model.syncPill()
        model.noteFirstLine(1, "One")
        model.settleTravel()
        model.form = .panel
        XCTAssertEqual(model.titleHold, 1)
        XCTAssertFalse(model.titleLetGo)
        XCTAssertFalse(model.titleDimmed, "only the trip home changes words")
        try await Task.sleep(for: .seconds(Motion.rowTakesOver + 0.3))
        XCTAssertNil(model.titleHold)
        XCTAssertTrue(model.titleLetGo)
        XCTAssertFalse(model.titleDimmed)
    }

    // MARK: Word measuring

    func testAPillTitleLandsOnTheRowsWholeFirstLine() throws {
        // A row is one line now. Its title is cut before layout, to the room its date leaves, and the pill's title lands on exactly that string.
        let words = "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov"
        for weight in [Font.Weight.regular, .medium] {
            let line = TextMeasure.fitLine(words, width: TodayRowView.textWidth, weight: weight)
            XCTAssertTrue(line.hasSuffix("\u{2026}"), "too long for one line, so it says there's more: \(line)")
            XCTAssertLessThanOrEqual(TextMeasure.body(line, weight: weight), TodayRowView.textWidth)
            XCTAssertTrue(words.hasPrefix(String(line.dropLast()).trimmingCharacters(in: .whitespaces)), line)
            // One more character wouldn't have fitted: the line is as long as its room allows.
            let longer = String(words.prefix(line.count)) + "\u{2026}"
            XCTAssertGreaterThan(TextMeasure.body(longer, weight: weight), TodayRowView.textWidth)
        }
        XCTAssertEqual(TextMeasure.fitLine("Book the venue", width: TodayRowView.textWidth, weight: .regular), "Book the venue", "a title that fits is left whole")

        // The row hands the pill the same string it draws.
        let model = model(PanelSnapshot(today: [task(1, words)]), live())
        let spec = TodayRowView.spec(model.displayToday[0], model: model)
        // The title as the panel shows it, with its typographic apostrophe.
        XCTAssertEqual(spec.fitted, TextMeasure.fitLine(model.displayToday[0].title, width: spec.titleWidth, weight: spec.weight))
        model.noteRowLine(.today(1), spec.fitted)
        model.form = .pill
        model.frames[.todayTitle(1)] = CGRect(x: 54, y: 100, width: 200, height: 19)
        model.syncPill()
        model.settleTravel()
        XCTAssertEqual(model.travellingTitle, spec.fitted)
    }

    func testEveryDueColumnWordFitsItsColumn() {
        for days in [14, 9, 5] {
            let text = DueRow(id: "task:1", title: "T", days: days).countdown
            let width = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: TypeStyle.note.size, weight: .medium)]).size().width
            XCTAssertLessThanOrEqual(width, 80, text)
        }
    }

    // MARK: Complete, one reflow

    func testAPickWaitsForTheTickedRowsDoneStrip() {
        let pickID: Int64 = 21
        let one = task(1, "One"), two = task(2, "Two"), three = task(3, "Three")
        let later = task(pickID, "Pick me", section: "this_week")
        let full = PanelSnapshot(today: [one, two, three], later: [later], openTaskIDs: [1, 2, 3, pickID])
        let readout = live { $0.pickTaskIDs = [pickID] }
        let model = model(full, readout)
        XCTAssertTrue(model.displayPicks.isEmpty, "Today already has three open tasks, so nothing to suggest")

        // The write has landed: the row has gone from the snapshot and is held as a checked ghost, and there's room.
        let row = model.content.today[0]
        let after = PanelSnapshot(today: [two, three], doneToday: 1, later: [later], openTaskIDs: [2, 3, pickID])
        model.holdForTest(Ghost(id: .today(1), title: "One", lane: .today, index: 0, today: row, phase: .checked, leadWeight: true, undoOffered: true))
        model.present(merge(after, readout, now: now), cause: .firstLoad)
        XCTAssertEqual(model.picksWanted, 1)
        XCTAssertTrue(model.displayPicks.isEmpty, "the pick waits while the tick is still settling under the pointer")

        model.holdForTest(Ghost(id: .today(1), title: "One", lane: .today, index: 0, today: row,
                                phase: .strip(Strip(text: "Done: One", token: UUID(), keepsRow: true)), leadWeight: true))
        XCTAssertFalse(model.displayPicks.isEmpty, "the row is its Done strip now, and the room is there to use")
    }

    func testPicksOnlyTopUpToThreeOpenTasks() {
        let pickIDs: [Int64] = [21, 22, 23]
        let laterTasks = pickIDs.map { task($0, "Pick \($0)", section: "this_week") }
        let readout = live { $0.pickTaskIDs = pickIDs }
        func picks(inToday count: Int) -> Int {
            let today = (1...max(1, count)).prefix(count).map { task(Int64($0), "Task \($0)") }
            let snapshot = PanelSnapshot(today: Array(today), later: laterTasks, openTaskIDs: Set(today.map(\.id) + pickIDs))
            return model(snapshot, readout).displayPicks.count
        }
        XCTAssertEqual(picks(inToday: 0), 3)
        XCTAssertEqual(picks(inToday: 1), 2)
        XCTAssertEqual(picks(inToday: 2), 1)
        XCTAssertEqual(picks(inToday: 3), 0, "three open tasks is enough: nothing to suggest")
        XCTAssertEqual(picks(inToday: 5), 0)
        XCTAssertEqual(picks(inToday: 12), 0)
    }

    func testAllTwelveTodayRowsDisplay() {
        let rows = (1...12).map { task(Int64($0), "Task \($0)") }
        let model = model(PanelSnapshot(today: rows, openTaskIDs: Set(rows.map(\.id))), live())
        XCTAssertEqual(model.displayToday.count, 12)
        XCTAssertEqual(model.content.openTodayCount, 12)
        XCTAssertEqual(model.content.today.map(\.id), rows.map(\.id))
    }

    func testAPickAlreadyShowingDoesNotLeaveWhenARowIsTicked() {
        let pickID: Int64 = 21
        let one = task(1, "One"), two = task(2, "Two")
        let later = task(pickID, "Pick me", section: "this_week")
        let readout = live { $0.pickTaskIDs = [pickID] }
        let model = model(PanelSnapshot(today: [one, two], later: [later], openTaskIDs: [1, 2, pickID]), readout)
        XCTAssertEqual(model.displayPicks.count, 1)
        // Still in the snapshot, because the write hasn't landed: no room has been handed out, so none is held back.
        model.holdForTest(Ghost(id: .today(1), title: "One", lane: .today, index: 0, today: model.content.today[0], phase: .checked, undoOffered: true))
        XCTAssertEqual(model.displayPicks.count, 1)
    }
}
