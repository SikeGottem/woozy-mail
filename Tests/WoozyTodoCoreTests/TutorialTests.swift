// Tests the first-run tutorial's state machine: how it starts, what each event does at each step, skipping, settling, and how it's stored.
import XCTest
@testable import WoozyTodoCore

final class TutorialTests: XCTestCase {
    private let added = TutorialEvent.taskAdded(hasDueDate: false)
    private let addedDated = TutorialEvent.taskAdded(hasDueDate: true)

    func testStartsOnlyOnABrandNewDatabase() {
        XCTAssertEqual(TutorialState.notStarted.launched(brandNew: true), .running(.add))
        XCTAssertEqual(TutorialState.notStarted.launched(brandNew: false), .over, "an existing user never sees it, even if the list empties later")
        XCTAssertEqual(TutorialState.running(.date).launched(brandNew: false), .running(.date), "a relaunch mid-way carries on")
        XCTAssertEqual(TutorialState.over.launched(brandNew: true), .over, "finished or skipped is for good")
    }

    func testTheHappyPath() {
        var state = TutorialState.notStarted.launched(brandNew: true)
        state = state.handle(added)
        XCTAssertEqual(state, .running(.tick))
        state = state.handle(.taskCompleted)
        XCTAssertEqual(state, .running(.date))
        state = state.handle(addedDated)
        XCTAssertEqual(state, .running(.hide))
        state = state.handle(.collapsed)
        XCTAssertEqual(state, .over)
    }

    func testEachStepWaitsForItsOwnAction() {
        let add = TutorialState.running(.add)
        XCTAssertEqual(add.handle(.taskCompleted), add)
        XCTAssertEqual(add.handle(.collapsed), add, "closing the panel early doesn't count as doing it")
        let tick = TutorialState.running(.tick)
        XCTAssertEqual(tick.handle(added), tick)
        XCTAssertEqual(tick.handle(addedDated), tick)
        XCTAssertEqual(tick.handle(.collapsed), tick)
        let date = TutorialState.running(.date)
        XCTAssertEqual(date.handle(added), date, "a task with no day doesn't teach dates")
        XCTAssertEqual(date.handle(.taskCompleted), date)
        XCTAssertEqual(date.handle(.collapsed), date)
        let hide = TutorialState.running(.hide)
        XCTAssertEqual(hide.handle(addedDated), hide)
        XCTAssertEqual(hide.handle(.taskCompleted), hide)
    }

    func testOneActionNeverSkipsTwoSteps() {
        XCTAssertEqual(TutorialState.running(.add).handle(addedDated), .running(.tick), "a dated first task finishes step 1 only")
    }

    func testSkipEndsItFromAnyStep() {
        for step in TutorialStep.allCases {
            XCTAssertEqual(TutorialState.running(step).handle(.skipped), .over, step.rawValue)
        }
    }

    func testNothingMovesWhenNotRunning() {
        for event in [added, addedDated, .taskCompleted, .collapsed, .skipped] {
            XCTAssertEqual(TutorialState.notStarted.handle(event), .notStarted)
            XCTAssertEqual(TutorialState.over.handle(event), .over)
        }
    }

    func testTickingIsSkippedWithNothingToTick() {
        XCTAssertEqual(TutorialState.running(.tick).settled(openTasks: 0), .running(.date))
        XCTAssertEqual(TutorialState.running(.tick).settled(openTasks: 1), .running(.tick))
        XCTAssertEqual(TutorialState.running(.add).settled(openTasks: 0), .running(.add))
        XCTAssertEqual(TutorialState.running(.date).settled(openTasks: 0), .running(.date))
        XCTAssertEqual(TutorialState.running(.hide).settled(openTasks: 0), .running(.hide))
    }

    func testStoredRoundTrip() {
        for state in [TutorialState.running(.add), .running(.tick), .running(.date), .running(.hide), .over] {
            XCTAssertEqual(TutorialState(stored: state.stored), state)
        }
        XCTAssertNil(TutorialState.notStarted.stored)
        XCTAssertEqual(TutorialState(stored: nil), .notStarted)
        XCTAssertEqual(TutorialState(stored: "garbage"), .over, "an unreadable value never brings it back")
    }

    func testWording() {
        XCTAssertEqual(TutorialStep.allCases.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(TutorialStep.count, 4)
        for step in TutorialStep.allCases {
            XCTAssertFalse(step.instruction.contains("!"), step.rawValue)
            XCTAssertFalse(step.instruction.lowercased().contains("just"), step.rawValue)
            XCTAssertFalse(step.instruction.lowercased().contains("simply"), step.rawValue)
        }
    }
}
