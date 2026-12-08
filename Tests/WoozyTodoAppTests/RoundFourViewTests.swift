// Tests the round-4 model rules: notes above the field, the copy click, Clear, Remove block with its Undo, VoiceOver values, the window's name, and a test instance's place.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

private struct RemoveActions: PlanActions {
    let outcome: EngineOutcome<String>
    var canReschedule: Bool { true }
    func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult { .refused("no") }
    func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult { .refused("no") }
    func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String> { outcome }
    func undoChange(id: String) async -> EngineOutcome<String> { .success("Undone") }
    func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String> { .failure("no") }
    func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String> { .failure("no") }
    func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan> { .failure("no") }
}

private struct NoPlan: PlanSource {
    func read(now: Date) async -> PlanReadout { .absent(.noFile) }
}

@MainActor
final class RoundFourViewTests: XCTestCase {
    private let now = Date()

    private func live(_ build: (inout SamplePlan.Options) -> Void = { _ in }) -> PlanReadout {
        var options = SamplePlan.Options()
        options.pickTaskIDs = []
        build(&options)
        return .live(try! Plan.decode(SamplePlan.json(now: now, options)))
    }

    private func model(_ snapshot: PanelSnapshot = PanelSnapshot(), _ readout: PlanReadout = .absent(.noFile), moreOpen: Bool = false) -> PanelModel {
        PanelModel(snapshot: snapshot, readout: readout, now: now, form: .panel, isKey: false, moreOpen: moreOpen, isSample: false)
    }

    func testANoteWithACommandCopiesItAndSaysSo() async throws {
        let intake = #"{"last_run":"2026-11-04T03:00:00+11:00","last_ok":null,"ok":false,"message":"Chat and email suggestions are paused: Claude login expired","fix":"Run claude auth login"}"#
        let model = model(PanelSnapshot(), live { $0.intakeJSON = intake })
        var copied: [String] = []
        model.copier = { copied.append($0) }
        let note = try XCTUnwrap(model.statusNotes.first { $0.copies != nil })
        XCTAssertTrue(note.text.hasSuffix("Run claude auth login in Terminal."))
        model.copyCommand(of: note)
        XCTAssertEqual(copied, ["claude auth login"])
        XCTAssertEqual(model.copiedNote, note.text)
        model.copyCommand(of: StatusNote(text: "No command"))
        XCTAssertEqual(copied.count, 1)
    }

    func testAFooterOfAnOldPlanHasNoCalendarNoteOrPath() {
        let model = model(PanelSnapshot(), live { $0.ageMinutes = 40 })
        XCTAssertFalse(model.statusLines.contains { $0.contains("Calendar") || $0.contains("/") }, "\(model.statusLines)")
    }

    func testClearLeavesItsOwnStripAndTheSameUndo() {
        let question = Suggestion(id: 9, title: "Decide: is Waystone still yours?", origin: "Your list proposal", isMaybe: false, priority: 1, reason: "", isQuestion: true)
        let model = model(PanelSnapshot(suggestions: [question]))
        model.dismiss(question)
        guard case .strip(let strip)? = model.ghosts[.suggestion(9)]?.phase else { return XCTFail("no strip") }
        XCTAssertEqual(strip.text, "Cleared. Nothing changed.")
        XCTAssertTrue(strip.canUndo)
    }

    func testRemoveBlockHoldsTheCardWithAnUndoAndUndoLetsItGo() async throws {
        let actions = RemoveActions(outcome: .success("chg_1"))
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))), planSource: NoPlan(), planActions: actions)
        let card = AttentionCard(id: "finished:blk", kind: .finishedBlock(eventID: "blk"), text: "Block for finished Essay", removal: .init(calendarID: "c", eventID: "blk"))
        model.removeBlock(card)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(model.rescheduleResults[card.id], "Block removed")
        XCTAssertEqual(model.rescheduleChanges[card.id], "chg_1")
        XCTAssertTrue(model.displayAttention.contains { $0.id == card.id }, "the way back doesn't vanish with the card")
        XCTAssertTrue(model.blocksIdleClose)
        model.undoReschedule(card)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(model.rescheduleResults[card.id])
        XCTAssertFalse(model.displayAttention.contains { $0.id == card.id })
    }

    func testARefusedRemovalSaysWhyAndHasNoUndo() async throws {
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))), planSource: NoPlan(),
                               planActions: RemoveActions(outcome: .failure("Refused: this event has other people on it (2).")))
        let card = AttentionCard(id: "finished:blk", kind: .finishedBlock(eventID: "blk"), text: "T", removal: .init(calendarID: "c", eventID: "blk"))
        model.removeBlock(card)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(model.rescheduleResults[card.id], "Refused: this event has other people on it (2).")
        XCTAssertNil(model.rescheduleChanges[card.id])
    }

    func testTheWindowHasANameAndIsntADialog() {
        let panel = FloatingPanel()
        XCTAssertEqual(panel.accessibilityTitle(), "Woozy Todo")
        XCTAssertEqual(panel.accessibilitySubrole(), .floatingWindow)
        XCTAssertEqual(CaptureFieldBox.shared.field.accessibilityLabel(), "Add a task")
    }

    func testIncreaseContrastGivesLightModeASolidDarkRim() {
        XCTAssertEqual(Ink.make(dark: false, increaseContrast: true).rim, .black.opacity(0.42), "white would vanish on the near-white surface")
        XCTAssertEqual(Ink.make(dark: true, increaseContrast: true).rim, .white.opacity(0.3))
        XCTAssertEqual(Ink.make(dark: false, increaseContrast: false).rim, .black.opacity(0.10))
        XCTAssertEqual(Ink.make(dark: false, increaseContrast: true).hairlineWidth, 1)
    }

    /// A plan with nothing to say: no deadlines, no notes. So nothing but the tasks themselves can fill Everything else.
    private func quietPlan() -> PlanReadout {
        // SamplePlan stamps its clean intake run at `now`. A fixed time here went stale two hours later, whenever these tests ran with a real clock.
        var json = try! JSONSerialization.jsonObject(with: SamplePlan.json(now: now, SamplePlan.Options())) as! [String: Any]
        json["due_soon"] = [Any]()
        return .live(try! Plan.decode(try! JSONSerialization.data(withJSONObject: json)))
    }

    func testEverythingElseIsOneDoorThatOnlyExistsWithSomethingBehindIt() {
        let later = TodoTask(id: 2, title: "Two", section: "later", status: "todo")
        XCTAssertFalse(model(PanelSnapshot(today: [TodoTask(id: 1, title: "One", section: "today", status: "todo")]), quietPlan()).hasMore)
        let withLater = model(PanelSnapshot(later: [later]))
        XCTAssertTrue(withLater.hasMore)
        XCTAssertEqual(withLater.moreCount, 1)
        XCTAssertFalse(withLater.actionableRows.contains(.later(2)), "the cursor can't land on a row that isn't on show")
        withLater.toggleMore()
        XCTAssertTrue(withLater.moreOpen)
        XCTAssertTrue(withLater.actionableRows.contains(.later(2)))
        withLater.toggleMore()
        XCTAssertFalse(withLater.moreOpen, "the collapse is kept")
        XCTAssertFalse(withLater.actionableRows.contains(.later(2)))
    }

    func testAShortListOpensByDefaultAndALongOneStartsClosed() {
        let later = TodoTask(id: 2, title: "Two", section: "later", status: "todo")
        let short = model(PanelSnapshot(later: [later]))
        short.maxPanelHeight = 640
        short.settleMore()
        XCTAssertTrue(short.moreOpen, "all of it fits, so he doesn't need a click to see his list")
        XCTAssertTrue(short.actionableRows.contains(.later(2)))

        let many = (1...40).map { TodoTask(id: Int64($0), title: "Task \($0)", section: "later", status: "todo") }
        let long = model(PanelSnapshot(later: many))
        long.maxPanelHeight = 640
        long.settleMore()
        XCTAssertFalse(long.moreOpen, "it wouldn't fit without scrolling, so it starts behind its row")
        long.toggleMore()
        XCTAssertTrue(long.moreOpen, "and one click still opens it")

        let nothing = model(PanelSnapshot(today: [TodoTask(id: 1, title: "One", section: "today", status: "todo")]), quietPlan())
        nothing.settleMore()
        XCTAssertFalse(nothing.moreOpen, "with nothing behind it there's no door to open")
    }

    func testStaleReadsStayOnTheShortViewAndTheFinePrintDoesnt() {
        let model = model()
        XCTAssertEqual(model.listReadNotes, [])
        XCTAssertEqual(model.statusNotes.map(\.text), model.moreNotes.map(\.text))
    }
}
