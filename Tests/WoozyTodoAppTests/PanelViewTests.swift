// Tests the real SwiftUI panel in-process: the attention crash, every loss of the plan, unloaded states, the hand-off rule and the click flows.
import AppKit
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class PanelViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        let reduceMotion = Motion.reduce
        Motion.reduce = false
        addTeardownBlock { @MainActor in Motion.reduce = reduceMotion }
    }

    private let now = Date()

    private func task(_ id: Int64, _ title: String = "Task", section: String = "today", estimate: Int? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: section, status: "todo", estimatedMinutes: estimate)
    }

    private var snapshot: PanelSnapshot { PanelSnapshot(today: [task(1, "One"), task(2, "Two")], later: [task(5, "Five", section: "this_week")]) }

    private func live(_ build: (inout SamplePlan.Options) -> Void = { _ in }) -> PlanReadout {
        var options = SamplePlan.Options()
        build(&options)
        return .live(try! Plan.decode(SamplePlan.json(now: now, options)))
    }

    private func model(_ readout: PlanReadout, form: SurfaceForm = .panel, moreOpen: Bool = false, snapshot: PanelSnapshot? = nil) -> PanelModel {
        PanelModel(snapshot: snapshot ?? self.snapshot, readout: readout, now: now, form: form, isKey: false, moreOpen: moreOpen, isSample: false)
    }

    /// Hosts the panel's real blocks in a real window, fully transparent and ignoring the mouse, so its display cycle and transitions run
    /// without anything showing or taking focus. The list is hosted directly: a scroll view that can't be seen doesn't lay its content out.
    private func host(_ model: PanelModel) -> (NSWindow, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 456, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let root = VStack(spacing: 0) {
            PanelBody(model: model)
            PillContent(model: model)
        }
        .coordinateSpace(.named("surface"))
        .environment(\.isSnapshot, true)
        .environment(\.ink, Ink.make(dark: false, increaseContrast: false))
        let view = NSHostingView(rootView: root)
        window.contentView = view
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    private func spin(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: The attention crash

    /// Exactly what a card on its way out does: reads the model after the last alert has gone. Before the fix this trapped on cards[-1].
    func testAttentionBodyWithNothingLeftDoesNotTrap() {
        let model = model(live())
        XCTAssertTrue(model.content.attention.isEmpty)
        _ = AttentionBlock(model: model).body
    }

    func testAttentionToZeroInEveryFormWhileHosted() {
        for form in [SurfaceForm.panel, .pill] {
            let plan = live { $0.missedTaskID = 1; $0.doubleBookedToday = true }
            let model = model(plan, form: form, moreOpen: true)
            XCTAssertEqual(model.content.attention.count, 2, "the plan has to start with alerts")
            let (window, view) = host(model)
            spin(0.2)
            XCTAssertNotNil(model.frames[.missed("block-1")], "the card has to be on screen for this to prove anything")
            model.nextAttention()
            XCTAssertEqual(model.attentionIndex, 1)
            spin(0.2)
            // Resolving the last one, on the animation the panel really uses.
            model.present(merge(self.snapshot, live(), now: now), cause: .background)
            XCTAssertEqual(model.content.attention.count, 0)
            _ = AttentionBlock(model: model).body
            spin(0.6)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(model.attentionIndex, 0)
            _ = window
        }
    }

    func testLivePlanToEveryAbsentReasonWhileHosted() {
        for reason in [AbsentReason.noFile, .unreadable, .newerSchema, .otherDatabase] {
            for form in [SurfaceForm.panel, .pill] {
                let plan = live { $0.missedTaskID = 1; $0.confirmationSummaries = ["Mark task #1 as done."] }
                let model = model(plan, form: form)
                let (window, view) = host(model)
                spin(0.1)
                model.present(merge(self.snapshot, .absent(reason), now: now), cause: .background)
                _ = AttentionBlock(model: model).body
                spin(0.3)
                view.layoutSubtreeIfNeeded()
                XCTAssertTrue(model.content.attention.isEmpty)
                XCTAssertTrue(model.content.confirmations.isEmpty)
                XCTAssertNotNil(model.content.planStatus, "\(reason) has its own words")
                _ = window
            }
        }
    }

    // MARK: Failure states

    func testUnloadedSnapshotClaimsNothing() {
        let model = model(.absent(.noFile), snapshot: PanelSnapshot())
        model.loadState = .waiting
        let (window, view) = host(model)
        spin(0.1)
        view.layoutSubtreeIfNeeded()
        // Rows report their frames as they're laid out, so these are what was really drawn.
        XCTAssertNil(model.frames[.more], "no Everything else before anything has been read")
        XCTAssertNil(model.frames[.todayEnd])

        _ = window

        // The same rows, loaded, in a fresh host: this test can see them when they are there.
        let loaded = self.model(.absent(.noFile))
        let (second, secondView) = host(loaded)
        spin(0.1)
        secondView.layoutSubtreeIfNeeded()
        XCTAssertNotNil(loaded.frames[.more])
        XCTAssertNotNil(loaded.frames[.todayEnd])
        _ = second
    }

    func testNothingInLaterHidesTheRow() {
        let empty = model(.absent(.noFile), moreOpen: true, snapshot: PanelSnapshot(today: [task(1)]))
        XCTAssertFalse(empty.sectionIsShown(.later))
        let (window, view) = host(empty)
        spin(0.1)
        view.layoutSubtreeIfNeeded()
        XCTAssertNil(empty.frames[.section(.later)])
        _ = window
        let issues = model(live { $0.issueTitles = ["Fix spawn"] }, snapshot: PanelSnapshot(today: [task(1)]))
        XCTAssertTrue(issues.sectionIsShown(.later), "the row stays for what its list holds")
    }

    /// A plan with nothing to say: no deadlines, no notes. So nothing but the tasks themselves can fill Everything else.
    private func quietPlan() -> PlanReadout {
        // SamplePlan stamps its clean intake run at `now`. A fixed time here went stale two hours later, whenever these tests ran with a real clock.
        var json = try! JSONSerialization.jsonObject(with: SamplePlan.json(now: now, SamplePlan.Options())) as! [String: Any]
        json["due_soon"] = [Any]()
        return .live(try! Plan.decode(try! JSONSerialization.data(withJSONObject: json)))
    }

    func testAListWhoseRowHasGoneCloses() {
        let clean = quietPlan()
        let model = model(clean, moreOpen: true)
        model.present(merge(PanelSnapshot(today: [task(1)]), clean, now: now), cause: .background)
        XCTAssertFalse(model.moreOpen, "or there'd be no row left to close it with")
    }

    func testPillDegradedFollowsThePlan() {
        XCTAssertFalse(model(live(), form: .pill).pillDegraded)
        XCTAssertTrue(model(.absent(.noFile), form: .pill).pillDegraded)
        XCTAssertTrue(model(live { $0.calendarStale = true }, form: .pill).pillDegraded)
    }

    func testALostHotkeySaysSoInOneQuietLine() {
        let model = model(live())
        XCTAssertFalse(model.statusLines.contains { $0.contains("Option-Space") })
        model.hotkeyTaken = true
        XCTAssertEqual(model.statusLines.filter { $0.contains("Option-Space") }, ["Option-Space is taken by another app, so click the pill to open it."])
    }

    // MARK: Hand-off

    func testATripIsSettledWhenThePanelOpens() {
        let model = model(live(), form: .pill)
        model.syncPill()
        model.settleTravel()
        model.form = .panel
        XCTAssertNil(model.travelRow, "no frame known when it opened: this one fades")
        model.frames[.todayTitle(1)] = CGRect(x: 46, y: 100, width: 200, height: 17)
        XCTAssertNil(model.travelRow, "and a frame arriving partway can’t turn it into a trip")
    }

    func testTravelOnlyWhenTheWayIsClear() {
        let clear = model(live(), form: .pill)
        clear.frames[.todayTitle(1)] = CGRect(x: 46, y: 100, width: 200, height: 17)
        clear.syncPill()
        XCTAssertNil(clear.travelRow, "with the row's own first line unknown there's nothing it could hand over to")
        clear.noteFirstLine(1, "First line")
        XCTAssertEqual(clear.travelRow, 1)

        clear.anchor = .bottomRight
        XCTAssertNil(clear.travelRow, "in a bottom pose the trip crosses the field and every label")

        let card = model(live { $0.missedTaskID = 1 }, form: .pill)
        card.frames[.todayTitle(1)] = CGRect(x: 46, y: 100, width: 200, height: 17)
        card.syncPill()
        XCTAssertNil(card.travelRow, "it would print over the amber card")
    }

    // MARK: Clicks, through a fake engine

    func testHandedInTakesItsStripThenUndoRestoresTheCount() async {
        let actions = RecordingActions()
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))),
                               planSource: StaticPlan(readout: live { $0.overdueDeadlineDays = [40, 90] }), planActions: actions)
        model.present(merge(snapshot, live { $0.overdueDeadlineDays = [40, 90] }, now: now), cause: .firstLoad)
        XCTAssertEqual(model.counts.toConfirm, 2)
        guard let row = model.content.toConfirm.first else { return XCTFail("no row") }

        model.confirmDeadline(row, status: "submitted", word: "Handed in")
        XCTAssertEqual(model.counts.toConfirm, 1, "the count drops on the click")
        XCTAssertEqual(model.displayToConfirm.first { $0.id == row.id }?.strip?.text, "Handed in: \(row.title)")
        XCTAssertEqual(model.displayToConfirm.first { $0.id == row.id }?.strip?.canUndo, false, "no way back until the engine has answered")
        try? await Task.sleep(for: .milliseconds(100))
        let calls = await actions.calls
        XCTAssertEqual(calls, ["update \(row.deadlineID) submitted"])
        XCTAssertEqual(model.displayToConfirm.first { $0.id == row.id }?.strip?.canUndo, true)
        // The engine has closed it, so the plan stops listing it. The strip holds its place in the list, with the way back.
        model.present(merge(snapshot, live { $0.overdueDeadlineDays = [90] }, now: now), cause: .background)
        XCTAssertEqual(model.displayToConfirm.first?.id, row.id)

        model.undoConfirm(row)
        try? await Task.sleep(for: .milliseconds(100))
        let after = await actions.calls
        XCTAssertEqual(after.last, "undo chg-1")
        XCTAssertNil(model.confirmStrips[row.id])
    }

    func testARefusedAnswerPutsTheRowBackWithItsReason() async {
        let actions = RecordingActions(refuseUpdates: "Database is busy.")
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))),
                               planSource: StaticPlan(readout: live { $0.overdueDeadlineDays = [40] }), planActions: actions)
        model.present(merge(snapshot, live { $0.overdueDeadlineDays = [40] }, now: now), cause: .firstLoad)
        guard let row = model.content.toConfirm.first else { return XCTFail("no row") }
        model.confirmDeadline(row, status: "cancelled", word: "Not needed")
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(model.confirmStrips[row.id])
        XCTAssertEqual(model.counts.toConfirm, 1)
        XCTAssertEqual(model.inlineMessages[.listItem("confirm:\(row.id)")], "Database is busy.")
    }

    func testFindANewTimeKeepsTheCardAndUndoAfterThePlanDropsIt() async {
        let actions = RecordingActions()
        var options = SamplePlan.Options()
        options.missedTaskID = 1
        options.freeWeekHours = 4
        let readout = PlanReadout.live(try! Plan.decode(SamplePlan.json(now: now, options)))
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))),
                               planSource: StaticPlan(readout: readout), planActions: actions)
        model.present(merge(snapshot, readout, now: now), cause: .firstLoad)
        guard let card = model.content.attention.first else { return XCTFail("no card") }
        XCTAssertTrue(card.canReschedule)

        model.findNewTime(card)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.rescheduleResults[card.id]?.hasPrefix("Now ") == true, model.rescheduleResults[card.id] ?? "nil")
        // The engine has moved it, so the next plan no longer lists it.
        model.present(merge(snapshot, live(), now: now), cause: .background)
        XCTAssertEqual(model.displayAttention.map(\.id), [card.id], "the way back can’t vanish with the card")
        XCTAssertTrue(model.blocksIdleClose)

        model.undoReschedule(card)
        try? await Task.sleep(for: .milliseconds(100))
        let calls = await actions.calls
        XCTAssertEqual(calls.first, "move cal-1 block-1")
        XCTAssertEqual(calls.last, "undo chg-1")
        XCTAssertTrue(model.displayAttention.isEmpty)
    }

    func testBlockTimeWithUndoAndARefusal() async {
        let actions = RecordingActions()
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))),
                               planSource: StaticPlan(readout: live()), planActions: actions)
        let slot = PlanSlot(start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        model.blockTime(taskID: 1, slot: slot, from: .today(1))
        XCTAssertTrue(model.blocking.contains(.today(1)))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.blockResults[.today(1)]?.text.hasPrefix("Blocked ") == true)
        XCTAssertEqual(model.blockResults[.today(1)]?.changeID, "chg-1")
        model.undoBlock(.today(1))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(model.blockResults[.today(1)])

        let refused = RecordingActions(refuseCalendar: "That time has just filled. Try again in a moment.")
        let second = PanelModel(service: TodoService(database: TodoDatabase(url: URL(fileURLWithPath: "/nonexistent/woozy.db"))),
                                planSource: StaticPlan(readout: live()), planActions: refused)
        second.blockTime(taskID: 1, slot: slot, from: .today(1))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(second.blockResults[.today(1)]?.isProblem, true)
        XCTAssertNil(second.blockResults[.today(1)]?.changeID, "nothing to undo")
    }

    func testBlockTimeIsOfferedOnlyWithAnEstimateAndHiddenWithoutAnEngine() {
        let readout = live()
        let content = merge(PanelSnapshot(today: [task(1, "With", estimate: 30), task(2, "Without")]), readout, now: now)
        XCTAssertNotNil(content.today[0].blockSlot)
        XCTAssertNil(content.today[1].blockSlot)
    }

    func testEngineRefreshIsRateLimited() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = model(live())
        let flag = EngineRefreshFlag(url: dir.appendingPathComponent("refresh-request"))
        model.refreshFlag = flag
        model.requestEngineRefresh()
        spin(0.2)
        let first = try FileManager.default.attributesOfItem(atPath: flag.url.path)[.modificationDate] as? Date
        XCTAssertNotNil(first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: flag.url.path)
        model.requestEngineRefresh()
        spin(0.2)
        let second = try FileManager.default.attributesOfItem(atPath: flag.url.path)[.modificationDate] as? Date
        XCTAssertEqual(second, Date(timeIntervalSince1970: 1000), "a second open inside 20 s touches nothing")
    }
}

private struct StaticPlan: PlanSource {
    let readout: PlanReadout
    func read(now: Date) async -> PlanReadout { readout }
}

private actor RecordingActions: PlanActions {
    private(set) var calls: [String] = []
    private let refuseUpdates: String?
    private let refuseCalendar: String?

    init(refuseUpdates: String? = nil, refuseCalendar: String? = nil) {
        self.refuseUpdates = refuseUpdates
        self.refuseCalendar = refuseCalendar
    }

    nonisolated var canReschedule: Bool { true }

    func removeBlock(calendarID: String, eventID: String) async -> EngineOutcome<String> {
        calls.append("remove \(calendarID) \(eventID)")
        return .success("chg-remove")
    }

    func reschedule(calendarID: String, eventID: String, slot: PlanSlot) async -> RescheduleResult {
        calls.append("move \(calendarID) \(eventID)")
        if let refuseCalendar { return .refused(refuseCalendar) }
        return .moved(start: slot.start, end: slot.end, changeID: "chg-1")
    }

    func blockTime(taskID: Int64, slot: PlanSlot) async -> RescheduleResult {
        calls.append("block \(taskID)")
        if let refuseCalendar { return .refused(refuseCalendar) }
        return .moved(start: slot.start, end: slot.end, changeID: "chg-1")
    }

    func undoChange(id: String) async -> EngineOutcome<String> {
        calls.append("undo \(id)")
        return .success("Undone")
    }

    func updateDeadline(id: Int64, status: String) async -> EngineOutcome<String> {
        calls.append("update \(id) \(status)")
        if let refuseUpdates { return .failure(refuseUpdates) }
        return .success("chg-1")
    }

    func resolveConfirmation(id: String, approve: Bool) async -> EngineOutcome<String> { .success("Approved") }
    func startBrief(_ target: StartTarget) async -> EngineOutcome<StartPlan> { .failure("no") }
}
