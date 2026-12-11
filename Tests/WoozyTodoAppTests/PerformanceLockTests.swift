// Locks in the performance fixes: a hover or cursor move touches only the rows it crosses, measurement is cached until the theme changes, and a refresh with nothing new publishes nothing.
import AppKit
import Observation
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

/// Counts the changes to whatever `read` touches, for as long as the test keeps re-arming it.
@MainActor
private final class ChangeCounter {
    private(set) var count = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        arm()
    }

    private func arm() {
        withObservationTracking { read() } onChange: { [weak self] in
            Task { @MainActor in
                self?.count += 1
                self?.arm()
            }
        }
    }
}

@MainActor
final class PerformanceLockTests: XCTestCase {
    private let now = Date()

    private func task(_ id: Int64, _ title: String) -> TodoTask {
        TodoTask(id: id, title: title, section: "today", status: "todo")
    }

    private func staticModel() -> PanelModel {
        let snapshot = PanelSnapshot(today: [task(1, "One"), task(2, "Two"), task(3, "Three")])
        return PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: false, isSample: false)
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    // MARK: Hover and cursor

    func testAHoverMovingDownTheListTouchesOnlyTheRowsItLeavesAndReaches() async {
        let model = staticModel()
        let one = RowID.today(1), two = RowID.today(2), three = RowID.today(3)
        // What a row reads while it renders.
        let rowOne = ChangeCounter { _ = model.isHovered(one); _ = model.isCursor(one); _ = model.reveals(one) }
        let rowTwo = ChangeCounter { _ = model.isHovered(two); _ = model.isCursor(two); _ = model.reveals(two) }
        let rowThree = ChangeCounter { _ = model.isHovered(three); _ = model.isCursor(three); _ = model.reveals(three) }

        model.hoveredRow = one
        await settle()
        model.hoveredRow = two
        await settle()
        XCTAssertGreaterThan(rowOne.count, 0)
        XCTAssertGreaterThan(rowTwo.count, 0)
        XCTAssertEqual(rowThree.count, 0, "a row the pointer never reached must not re-render")
        XCTAssertTrue(model.reveals(two))
        XCTAssertFalse(model.reveals(one))

        model.cursor = three
        await settle()
        XCTAssertTrue(model.isCursor(three))
        XCTAssertTrue(model.reveals(three))
        XCTAssertGreaterThan(rowThree.count, 0)
        model.cursor = nil
        model.hoveredRow = nil
        await settle()
        XCTAssertFalse(model.reveals(two) || model.reveals(three))
    }

    func testARowAskingForItsStateBeforeAnyHoverStillSeesTheHoverThatWasAlreadyThere() {
        let model = staticModel()
        model.hoveredRow = .today(2)
        model.cursor = .today(3)
        // Entries made after the fact start from the model's own values.
        XCTAssertTrue(model.isHovered(.today(2)))
        XCTAssertTrue(model.isCursor(.today(3)))
        XCTAssertFalse(model.isHovered(.today(1)))
    }

    // MARK: Measuring

    func testMeasuringIsRememberedUntilTheThemeChanges() {
        let saved = Theme.active
        defer { Theme.active = saved }
        Theme.active = .classic
        let title = "Measure me once \(UUID().uuidString)"
        let start = TextMeasure.computed
        let first = TextMeasure.body(title, weight: .regular)
        let afterFirst = TextMeasure.computed
        let second = TextMeasure.body(title, weight: .regular)
        XCTAssertEqual(first, second)
        XCTAssertEqual(TextMeasure.computed, afterFirst, "the second ask is remembered")
        XCTAssertGreaterThan(afterFirst, start)

        // The same number the uncached measure gives.
        let font = Theme.classic.type.nsFont(.body, .regular, role: .content)
        let direct = ceil(NSAttributedString(string: title, attributes: Theme.classic.type.attributes(font, role: .content)).size().width)
        XCTAssertEqual(first, direct)

        // A theme change, even to the same theme at another text size, forgets everything.
        Theme.active = Theme.classic.scaled(by: 1.25)
        let larger = TextMeasure.body(title, weight: .regular)
        XCTAssertGreaterThan(TextMeasure.computed, afterFirst)
        XCTAssertGreaterThan(larger, first)
        Theme.active = .classic
        XCTAssertEqual(TextMeasure.body(title, weight: .regular), first)

        // A cut line is the same as before caching, and remembered too.
        let long = String(repeating: "A long title that runs well past the room ", count: 3)
        let cut = TextMeasure.fitLine(long, width: 200, weight: .medium)
        XCTAssertTrue(cut.hasSuffix(Theme.classic.type.ellipsis))
        XCTAssertLessThanOrEqual(TextMeasure.body(cut, weight: .medium), 200)
        XCTAssertEqual(TextMeasure.fitLine(long, width: 200, weight: .medium), cut)
    }

    // MARK: Refresh

    func testRowsClockMovesOnlyWhenTheMinuteDoes() async {
        let model = staticModel()
        let minuteStart = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        model.advanceNow(minuteStart.addingTimeInterval(61))
        let rows = ChangeCounter { _ = model.rowNow }
        model.advanceNow(minuteStart.addingTimeInterval(75))
        model.advanceNow(minuteStart.addingTimeInterval(119))
        await settle()
        XCTAssertEqual(rows.count, 0, "within one minute no row's words change")
        XCTAssertEqual(model.now, minuteStart.addingTimeInterval(119), "the model's own clock still keeps the second")
        model.advanceNow(minuteStart.addingTimeInterval(120))
        await settle()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(model.rowNow, minuteStart.addingTimeInterval(120))
        // A clock set back is a different minute too.
        model.advanceNow(minuteStart)
        await settle()
        XCTAssertEqual(model.rowNow, minuteStart)
    }

    func testARefreshWithNothingChangedPublishesNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-perf-\(UUID().uuidString)")
        let copy = dir.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: copy)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: copy)), planSource: NoPlan())
        await model.refresh()
        XCTAssertEqual(model.loadState, .loaded)
        let minute = { (date: Date) in (date.timeIntervalSinceReferenceDate / 60).rounded(.down) }
        let before = Date()
        let content = ChangeCounter { _ = model.content; _ = model.counts; _ = model.snapshot; _ = model.readout }
        let rowClock = ChangeCounter { _ = model.rowNow }
        await model.refresh()
        await model.pollForChanges()
        await model.refresh()
        await settle()
        XCTAssertEqual(content.count, 0, "the same rows read again must not re-render the list")
        if minute(before) == minute(Date()) {
            XCTAssertEqual(rowClock.count, 0, "a refresh inside the same minute must not move the clock every row reads")
        }
    }

    // MARK: Formatters

    func testSharedFormattersSayWhatFreshOnesDo() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = DateFormatter()
        fresh.calendar = Calendar(identifier: .gregorian)
        fresh.locale = Locale(identifier: "en_AU")
        fresh.timeZone = TodoDatabase.timeZone
        fresh.dateFormat = "EEE d MMM h:mm a"
        fresh.amSymbol = "am"
        fresh.pmSymbol = "pm"
        let shared = Formatters.date("EEE d MMM h:mm a", locale: "en_AU", timeZone: TodoDatabase.timeZone, lowerAmPm: true)
        XCTAssertEqual(shared.string(from: date), fresh.string(from: date))
        XCTAssertTrue(shared === Formatters.date("EEE d MMM h:mm a", locale: "en_AU", timeZone: TodoDatabase.timeZone, lowerAmPm: true))
        XCTAssertEqual(PlanTime.parse("2026-11-11T09:30:00+11:00"), Date(timeIntervalSince1970: 1_794_349_800))
        XCTAssertEqual(dueDays("2026-11-13", now: Date(timeIntervalSince1970: 1_794_349_800)), 2)
        XCTAssertFalse(TodoDatabase.isISODate("2026-02-30"))
    }

    // MARK: O(1) rowNest & cached display lists (TP-10)

    func testRowNestAndCachedDisplayListsPreserveParityAndInvalidateOnChanges() {
        let todayISO = Formatters.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TodoDatabase.timeZone).string(from: now)
        let parentToday = TodoTask(id: 10, title: "Parent Today", section: "today", status: "todo", dueDate: todayISO)
        let childToday = TodoTask(id: 11, title: "Child Today", section: "today", status: "todo", parentID: 10)
        let datedParentLater = TodoTask(id: 20, title: "Dated Parent", section: "this_week", status: "todo", dueDate: "2026-12-20")
        let undatedChildOfDatedParent = TodoTask(id: 21, title: "Child of Dated", section: "this_week", status: "todo", parentID: 20)
        let undatedLater = TodoTask(id: 22, title: "Undated Later", section: "this_week", status: "todo")
        let crossLaneChild = TodoTask(id: 23, title: "Child in Today", section: "today", status: "todo", dueDate: todayISO, parentID: 22)

        let snapshot = PanelSnapshot(
            today: [parentToday, childToday, crossLaneChild],
            later: [datedParentLater, undatedChildOfDatedParent, undatedLater],
            openTaskIDs: [10, 11, 20, 21, 22, 23]
        )
        let model = PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: true, isSample: false)

        // Verify O(1) rowNest parity.
        let parentNest = model.rowNest(10)
        XCTAssertTrue(parentNest.foldable, "parent with same-lane subtask is foldable")
        XCTAssertFalse(parentNest.isSubtask)
        XCTAssertEqual(model.rowNest(11).parentID, 10)
        XCTAssertNil(model.rowNest(11).context)
        // Cross-lane child has context set, so its parent (22) has no in-lane children to fold.
        XCTAssertFalse(model.rowNest(22).foldable, "parent whose only subtask sits in another lane is not foldable")
        XCTAssertEqual(model.rowNest(23).context, "Undated Later")

        // Verify Coming up vs Whenever grouping (subtask follows its dated parent).
        let comingUp = model.displayComingUp
        let whenever = model.displayWhenever
        XCTAssertEqual(comingUp.map(\.id), [.later(20), .later(21)])
        XCTAssertEqual(whenever.map(\.id), [.later(22)])
        let laterComputesAfterBoth = model.displayLaterComputesForTest

        // Repeated reads of displayToday, displayComingUp, displayWhenever hit cache (0 recomputes).
        let todayFirst = model.displayToday
        let todayComputes = model.displayTodayComputesForTest
        XCTAssertEqual(model.displayToday, todayFirst)
        XCTAssertEqual(model.displayTodayComputesForTest, todayComputes)
        XCTAssertEqual(model.displayComingUp, comingUp)
        XCTAssertEqual(model.displayWhenever, whenever)
        XCTAssertEqual(model.displayLaterComputesForTest, laterComputesAfterBoth, "repeated reads must hit cache")

        // Collapsing a parent invalidates both Today and Later caches and hides its subtasks.
        model.toggleSubtasks(10)
        XCTAssertEqual(model.displayToday.map(\.id), [.today(10), .today(23)])
        XCTAssertEqual(model.displayTodayComputesForTest, todayComputes + 1)

        model.toggleSubtasks(20)
        XCTAssertEqual(model.displayComingUp.map(\.id), [.later(20)])
        XCTAssertEqual(model.displayLaterComputesForTest, laterComputesAfterBoth + 1)

        // Turning off nestSubtasks invalidates caches and shows subtasks flat.
        model.settings.update { $0.nestSubtasks = false }
        XCTAssertEqual(model.rowNest(10), RowNest())
        XCTAssertEqual(model.displayToday.map(\.id), [.today(10), .today(11), .today(23)])
        // With nesting off, child 21 has no parent link and no due date of its own, so it moves to Whenever.
        XCTAssertEqual(model.displayComingUp.map(\.id), [.later(20)])
        XCTAssertEqual(model.displayWhenever.map(\.id), [.later(21), .later(22)])

        // Adding a ghost invalidates displayToday.
        let computesBeforeGhost = model.displayTodayComputesForTest
        model.holdForTest(Ghost(id: .today(10), title: "Parent Today", lane: .today, index: 0, phase: .checked))
        XCTAssertEqual(model.displayToday.first?.phase, .checked)
        XCTAssertEqual(model.displayTodayComputesForTest, computesBeforeGhost + 1)
    }
}
