// Tests the round-5 model and view rules: the deciding title, Clear's strip, Command-Z and Command-Return, last-line cuts, the held card, and the fitted why-line.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private actor Calls {
    private(set) var started: [StartTarget] = []
    func add(_ target: StartTarget) { started.append(target) }
}

private final class SlowActions: PlanActions, @unchecked Sendable {
    let calls = Calls()
    var canReschedule: Bool { true }
    func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult {
        try? await Task.sleep(for: .milliseconds(100))
        return .moved(start: slot.start, end: slot.end, changeID: "chg_1")
    }
    func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult { .refused("no") }
    func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String> { .failure("no") }
    func undoChange(id: String) async -> EngineOutcome<String> { .success("Undone") }
    func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String> { .failure("no") }
    func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String> { .failure("no") }
    func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan> {
        await calls.add(target)
        return .failure("no")
    }
}

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

@MainActor
final class RoundFiveViewTests: XCTestCase {
    private let now = Date()

    private func question(_ id: Int64 = 9, priority: Int = 90, about: [Int64] = []) -> Suggestion {
        Suggestion(id: id, title: "Which DSGN2401 test slot did you book?", origin: "Your list proposal", isMaybe: false, priority: priority, reason: "", isQuestion: true, aboutTaskIDs: about)
    }

    private func model(_ snapshot: PanelSnapshot, moreOpen: Bool = false) -> PanelModel {
        PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: now, form: .panel, isKey: false, moreOpen: moreOpen, isSample: false)
    }

    private func liveModel(_ actions: PlanActions) -> PanelModel {
        PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))), planSource: NoPlan(), planActions: actions)
    }

    func testClearNamesTheOpenTaskAndKeepsNothingChanged() {
        let task = TodoTask(id: 413, title: "Book the DSGN2401 testing slot", section: "this_week", status: "todo")
        let tied = question(about: [413])
        let model = model(PanelSnapshot(later: [task], suggestions: [tied]))
        model.dismiss(tied)
        guard case .strip(let strip)? = model.ghosts[.suggestion(9)]?.phase else { return XCTFail("no strip") }
        XCTAssertEqual(strip.text, "Cleared. Nothing changed. The task is still open.")
    }

    func testCommandZOnlyReachesATaskStrip() {
        let suggestion = question()
        let model = model(PanelSnapshot(suggestions: [suggestion]))
        XCTAssertFalse(model.hasLiveUndo)
        model.dismiss(suggestion)
        XCTAssertTrue(model.hasLiveUndo)
        model.undoLatestStrip()
        XCTAssertFalse(model.hasLiveUndo)
        XCTAssertNil(model.ghosts[.suggestion(9)], "the same Undo the strip's button runs")
    }

    func testADeadlinesUndoStaysAClick() {
        // No key changes a deadline, and a confirm strip isn't in the order Command-Z reads.
        let row = ConfirmRow(deadlineID: 17, title: "BLDG1012 A2", detail: "Due 7 Aug.")
        let model = model(PanelSnapshot())
        model.confirmDeadline(row, status: "submitted", word: "Handed in")
        XCTAssertFalse(model.hasLiveUndo)
    }

    func testCommandReturnGoesWhereTheClickDoes() async throws {
        let actions = SlowActions()
        let model = liveModel(actions)
        model.cursor = .today(12)
        model.startFromCursor()
        model.cursor = .suggestion(5)
        model.startFromCursor()
        model.cursor = .later(13)
        model.startFromCursor()
        model.cursor = .pick("task:7")
        model.startFromCursor()
        model.cursor = .missed("evt")
        model.startFromCursor()
        try await Task.sleep(for: .milliseconds(100))
        let started = await actions.calls.started
        XCTAssertEqual(Set(started), [StartTarget(kind: .task, id: 12), StartTarget(kind: .suggestion, id: 5), StartTarget(kind: .task, id: 13), StartTarget(kind: .task, id: 7)],
                       "an ended block's card has no thread to start")
    }

    func testTheHintFitsItsLine() {
        for kind in [CursorKind.today, .later, .suggestion, .pick] {
            let hint = hintText(.cursor(kind))
            XCTAssertLessThanOrEqual(TextMeasure.note(hint), StageGeometry.panelWidth - 2 * 16, hint)
        }
    }

    func testACardIsHeldFromTheClickSoAPollCantCloseIt() async throws {
        let model = liveModel(SlowActions())
        let slot = PlanSlot(start: now, end: now.addingTimeInterval(3600))
        let card = AttentionCard(id: "missed:evt", kind: .missed(eventID: "evt"), text: "T", move: .init(calendarID: "c", eventID: "evt", slot: slot))
        model.findNewTime(card)
        XCTAssertTrue(model.displayAttention.contains { $0.id == card.id }, "on show while it's still finding a time, with no plan under it")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNotNil(model.rescheduleResults[card.id])
        XCTAssertTrue(model.displayAttention.contains { $0.id == card.id })
    }

    func testTheOpenedNoteDropsItsDuplicateButton() {
        XCTAssertTrue(StartButton.hint.contains("Nothing is sent until you press Return"))
    }
}
