// Locks in that the sticky note never makes the list re-render: typing, the caret, the pointer and the Make task offer touch only the sticky's own state, and the working card's sticky touches only that card.
import Foundation
import Observation
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

/// Counts the changes to whatever `read` touches, re-arming after each.
@MainActor
private final class Changes {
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
final class StickyPerformanceTests: XCTestCase {
    private func model() -> PanelModel {
        let now = Date()
        let tasks = [TodoTask(id: 1, title: "Working on it", section: "today", status: "in_progress", startedAt: now.addingTimeInterval(-600)),
                     TodoTask(id: 2, title: "Two", section: "today", status: "todo"),
                     TodoTask(id: 3, title: "Three", section: "today", status: "todo")]
        let model = PanelModel(snapshot: PanelSnapshot(today: tasks), readout: .absent(.noFile), now: now, form: .panel, isKey: true,
                               moreOpen: false, isSample: false)
        model.liveFloor = .distantPast
        return model
    }

    private func settle() async {
        for _ in 0..<8 { await Task.yield() }
    }

    /// Everything a Today row reads while it renders, the working card included.
    private func rows(_ model: PanelModel) -> [Int64: Changes] {
        var counters: [Int64: Changes] = [:]
        for display in model.displayToday {
            guard case .today(let id) = display.id else { continue }
            counters[id] = Changes {
                _ = TodayRowView.spec(display, model: model)
                _ = model.isHovered(display.id)
                _ = model.isCursor(display.id)
                _ = model.reveals(display.id)
                if display.card != nil { _ = model.taskSticky(id); _ = model.sticky.editingTask == id }
            }
        }
        return counters
    }

    func testTypingInTheNoteReRendersNoRow() async {
        let model = model()
        let counters = rows(model)
        XCTAssertEqual(counters.count, 3)
        let list = Changes { _ = model.displayToday; _ = model.counts; _ = model.rowNow }
        // A burst of typing, with everything the note's own views update as it goes.
        model.sticky.focus = .note
        for (index, character) in "Call the dentist friday\nslide 4".enumerated() {
            model.sticky.edited(String("Call the dentist friday\nslide 4".prefix(index + 1)))
            model.sticky.caretLine = character == "\n" ? 1 : model.sticky.caretLine ?? 0
            model.sticky.contentHeight = CGFloat(20 + index)
            model.sticky.lineFrames = [CGRect(x: 0, y: 0, width: 300, height: 20)]
        }
        model.sticky.hoverLine = 0
        model.sticky.offerHovered = true
        model.sticky.say("Added to Today: Call the dentist")
        await settle()
        for (id, counter) in counters { XCTAssertEqual(counter.count, 0, "row \(id) re-rendered while he typed in the note") }
        XCTAssertEqual(list.count, 0, "the list itself didn't change")
    }

    func testReadingAnEarlierDayReRendersNoRow() async {
        let model = model()
        let counters = rows(model)
        let list = Changes { _ = model.displayToday; _ = model.counts; _ = model.rowNow }
        model.sticky.showJournalForSnapshot(today: "today", day: "2026-11-11", pastDays: ["2026-11-05", "2026-11-09"])
        model.sticky.focus = .note
        model.sticky.showJournalForSnapshot(today: "today", day: "2026-11-11", pastDays: ["2026-11-05", "2026-11-09"],
                                            shown: "2026-11-09", shownText: "Call the dentist\nslide 4")
        model.sticky.hoverLine = 1
        model.sticky.caretLine = 0
        model.sticky.showToday()
        await settle()
        for (id, counter) in counters { XCTAssertEqual(counter.count, 0, "row \(id) re-rendered while he read an earlier day") }
        XCTAssertEqual(list.count, 0)
    }

    func testTheCardStickyTouchesOnlyTheCard() async {
        let model = model()
        guard model.displayToday.first?.card != nil else { return XCTFail("no working card") }
        let counters = rows(model)
        model.beginTaskSticky(1)
        model.sticky.focus = .task(1)
        await settle()
        XCTAssertGreaterThan(counters[1]?.count ?? 0, 0, "the card shows its field")
        XCTAssertEqual(counters[2]?.count, 0)
        XCTAssertEqual(counters[3]?.count, 0)
    }
}
