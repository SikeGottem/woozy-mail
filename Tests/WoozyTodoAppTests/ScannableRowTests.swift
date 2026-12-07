// Tests the scannable panel's rows: one 34 pt line each, a title cut before layout, buttons that follow the pointer and the keyboard, ticks in every group, and a working card that agrees with the pill.
import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class ScannableRowTests: XCTestCase {
    /// Daytime whenever these run, so the pill's late-night reading never gets in the way.
    private let now = Date().addingTimeInterval(isLateNight(Date()) ? -6 * 3600 : 0)

    private func task(_ id: Int64, _ title: String, section: String = "today", status: String = "todo", due: String? = nil, project: String? = nil,
                      blocked: String? = nil, started: Date? = nil) -> TodoTask {
        TodoTask(id: id, title: title, section: section, status: status, dueDate: due, blockedReason: blocked, projectName: project, startedAt: started)
    }

    private func live(_ build: (inout SamplePlan.Options) -> Void = { _ in }) -> PlanReadout {
        var options = SamplePlan.Options()
        options.pickTaskIDs = []
        build(&options)
        return .live(try! Plan.decode(SamplePlan.json(now: now, options)))
    }

    private func model(_ snapshot: PanelSnapshot, _ readout: PlanReadout = .absent(.noFile), moreOpen: Bool = true) -> PanelModel {
        PanelModel(snapshot: snapshot, readout: readout, now: now, form: .panel, isKey: false, moreOpen: moreOpen, isSample: false)
    }

    private func host(_ model: PanelModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 456, height: 1200), styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: VStack(spacing: 0) {
            PanelBody(model: model)
            PillContent(model: model)
        }
        .coordinateSpace(.named("surface"))
        .environment(\.isSnapshot, true)
        .environment(\.ink, Ink.make(dark: false, increaseContrast: false)))
        window.alphaValue = 0
        window.orderBack(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil) }
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func spin(_ seconds: TimeInterval = 0.4) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private let long = "Open the venue's 29 Oct reply and confirm the hall is free on 5 Nov"

    // MARK: One line

    func testEveryTaskRowIsOneLineAndTheCardIsALittleTaller() {
        let working = task(2, "Plan the posts", status: "in_progress", started: now.addingTimeInterval(-10 * 60))
        let snapshot = PanelSnapshot(today: [task(1, long, due: "2020-01-01", project: "Tidepool"), working, task(3, "Short")],
                                     waiting: [task(7, "Waiting on Sam", section: "upcoming", blocked: "Sam hasn't replied")],
                                     later: [task(5, long, section: "this_week", due: "2031-01-01"), task(6, "Whenever", section: "this_week")])
        let model = model(snapshot)
        model.liveFloor = .distantPast
        let window = host(model)
        spin()
        XCTAssertEqual(StageGeometry.rowHeight, 34)
        for id in [RowID.today(1), .today(3), .later(5), .later(6), .listItem("waiting:7")] {
            XCTAssertEqual(model.frames[id]?.height ?? 0, StageGeometry.rowHeight, accuracy: 0.5, "\(id)")
        }
        XCTAssertEqual(model.frames[.today(2)]?.height ?? 0, StageGeometry.cardHeight, accuracy: 0.5, "the task being worked on is the card")
        XCTAssertEqual(model.displayToday.first?.id, .today(2), "and it leads Today")
        XCTAssertLessThan(model.frames[.today(2)]?.minY ?? 0, model.frames[.today(1)]?.minY ?? 0)
        // Every title starts in the same column, so the eye runs straight down them.
        XCTAssertEqual(model.frames[.todayTitle(1)]?.minX ?? 0, StageGeometry.rowTextLeading, accuracy: 0.5)
        XCTAssertEqual(model.frames[.todayTitle(2)]?.minX ?? 0, StageGeometry.rowTextLeading, accuracy: 0.5)
        XCTAssertEqual((model.frames[.todayTitle(1)]?.minY ?? 0) - (model.frames[.today(1)]?.minY ?? 0), StageGeometry.rowTitleInset, accuracy: 2.5,
                       "which is where a chip is aimed")
        _ = window
    }

    func testARowDrawsExactlyTheLineItWasCutTo() {
        let model = model(PanelSnapshot(today: [task(1, long, due: "2020-01-01", project: "Tidepool"), task(2, "Short")]))
        let spec = TodayRowView.spec(model.displayToday[0], model: model)
        // The title as the panel shows it, with its typographic apostrophe.
        XCTAssertEqual(spec.fitted, TextMeasure.fitLine(model.displayToday[0].title, width: spec.titleWidth, weight: .regular))
        XCTAssertTrue(spec.fitted.hasSuffix("\u{2026}"))
        XCTAssertLessThan(spec.titleWidth, RowSpec.textWidth, "the date and the dot keep their room first")
        XCTAssertLessThanOrEqual(TextMeasure.body(spec.fitted, weight: .regular), spec.titleWidth)

        let window = host(model)
        spin()
        XCTAssertEqual(model.rowLine(.today(1)), spec.fitted, "what the row reports is what was measured")
        XCTAssertEqual(model.rowLine(.today(2)), "Short")
        XCTAssertLessThanOrEqual(model.frames[.todayTitle(1)]?.width ?? .infinity, spec.titleWidth + 0.5, "and it's drawn inside that room")
        _ = window
    }

    // MARK: Reveal

    func testButtonsFollowThePointerAndTheKeyboardAndWriteNothing() {
        let model = model(PanelSnapshot(today: [task(1, "One"), task(2, "Two")], later: [task(5, "Five", section: "this_week")]))
        func today(_ id: Int64) -> RowSpec { TodayRowView.spec(model.displayToday.first { $0.id == .today(id) }!, model: model) }

        XCTAssertFalse(today(1).showsButtons, "at rest a row is its title and its date")
        XCTAssertEqual(today(1).buttons.map(\.title), ["Start", "Later"], "quiet words, with the full phrase kept for the tooltip and VoiceOver")
        XCTAssertEqual(today(1).buttons.map(\.label), ["Start in Claude: One", "Move to Later: One"])

        model.hoveredRow = .today(1)
        XCTAssertTrue(today(1).showsButtons)
        XCTAssertFalse(today(2).showsButtons, "only the row the pointer is on")

        model.hoveredRow = nil
        model.cursor = .today(2)
        XCTAssertTrue(today(2).showsButtons, "the keyboard's row shows them too")
        XCTAssertFalse(today(1).showsButtons)
        XCTAssertTrue(model.reveals(.today(2)))
        XCTAssertFalse(model.reveals(.later(5)))

        XCTAssertTrue(model.ghosts.isEmpty, "showing buttons changes nothing")
        XCTAssertTrue(model.flights.isEmpty)
    }

    func testATickedRowOffersUndoWithoutAHover() {
        let model = model(PanelSnapshot(today: [task(1, "One"), task(2, "Two")]))
        let row = model.content.today[0]
        model.holdForTest(Ghost(id: .today(1), title: "One", lane: .today, index: 0, today: row, phase: .checked, undoOffered: true))
        let spec = TodayRowView.spec(model.displayToday[0], model: model)
        XCTAssertTrue(spec.showsButtons, "Undo is never behind a hover")
        XCTAssertEqual(spec.buttons.map(\.title), ["Undo"])
        XCTAssertTrue(spec.struck)
        XCTAssertTrue(spec.quiet)
    }

    func testTheCursorRunsDownTheListAsItsDrawn() {
        let snapshot = PanelSnapshot(today: [task(1, "One")],
                                     later: [task(6, "Whenever", section: "this_week"), task(5, "Dated", section: "this_week", due: "2031-01-01")],
                                     suggestions: [Suggestion(id: 9, title: "Reply", origin: "Email", isMaybe: false, priority: 50, reason: "Can you?")])
        let model = model(snapshot)
        XCTAssertEqual(model.displayComingUp.map(\.id), [.later(5)])
        XCTAssertEqual(model.displayWhenever.map(\.id), [.later(6)])
        XCTAssertEqual(model.actionableRows, [.today(1), .later(5), .later(6), .suggestion(9)], "Today, Coming up, Whenever, then suggestions")
        model.setMore(open: false)
        XCTAssertEqual(model.actionableRows, [.today(1)])
    }

    // MARK: The working card and the pill

    func testTheCardAndThePillNameTheSameTaskEvenBehindAnEvent() {
        let working = task(2, "Plan the posts", status: "in_progress", started: now.addingTimeInterval(-24 * 60))
        let snapshot = PanelSnapshot(today: [task(1, "One"), working, task(3, "Three")])

        let free = model(snapshot, live())
        free.liveFloor = .distantPast
        XCTAssertEqual(free.pill?.kind, .working)
        XCTAssertEqual(free.pill?.taskID, 2)
        XCTAssertEqual(free.displayToday.first?.card?.taskID, 2)
        XCTAssertEqual(free.displayToday.first?.card?.live, true)
        XCTAssertEqual(free.firstOpenTodayID, .today(2), "so the pill's title has the card to land on")
        let spec = TodayRowView.spec(free.displayToday[0], model: free)
        XCTAssertTrue(spec.card)
        XCTAssertEqual(spec.weight, .medium)
        if case .timer(let text, let isLive) = spec.trailing {
            XCTAssertEqual(text, free.pill?.trailing, "the same timer, in the same words")
            XCTAssertTrue(isLive)
        } else {
            XCTFail("the card shows the timer")
        }

        // Not live: the same honesty as the pill. A still dot, and when it started.
        let asleep = model(snapshot, live())
        asleep.liveFloor = nil
        XCTAssertEqual(asleep.pill?.kind, .workingSince)
        let stillSpec = TodayRowView.spec(asleep.displayToday[0], model: asleep)
        if case .timer(let text, let isLive) = stillSpec.trailing {
            XCTAssertEqual(text, asleep.pill?.trailing)
            XCTAssertTrue(text.hasPrefix("since "))
            XCTAssertFalse(isLive)
        } else {
            XCTFail("the card shows since when")
        }

        // In an event the pill names the event. The work hasn't stopped, so the card still names the task.
        let busy = model(snapshot, live { $0.inEvent = true })
        busy.liveFloor = .distantPast
        XCTAssertEqual(busy.pill?.kind, .inEvent)
        XCTAssertEqual(busy.displayToday.first?.card?.taskID, 2)
        XCTAssertEqual(busy.working?.taskID, 2)

        // Nothing started: no card, and the rows keep their order.
        let idle = model(PanelSnapshot(today: [task(1, "One"), task(3, "Three")]), live())
        idle.liveFloor = .distantPast
        XCTAssertNil(idle.working)
        XCTAssertTrue(idle.displayToday.allSatisfy { $0.card == nil })
        XCTAssertEqual(idle.displayToday.map(\.id), [.today(1), .today(3)])
    }

    // MARK: A tick in any group

    private func database() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-rows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: url)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
        DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks; DELETE FROM automation_intake;
        INSERT INTO tasks (id, title, status, priority, section, context) VALUES
          (1, 'Jury', 'todo', 'high', 'today', 't'), (3, 'Wheel', 'todo', 'high', 'this_week', 't');
        INSERT INTO tasks (id, title, status, priority, section, context, blocked_reason) VALUES
          (4, 'Invoice', 'todo', 'high', 'upcoming', 't', 'Waiting on Sam to accept');
        """, nil, nil, nil), SQLITE_OK)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return url
    }

    private func status(_ url: URL, _ id: Int64) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT status FROM tasks WHERE id = \(id)", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_text(statement, 0).map { String(cString: $0) } : nil
    }

    private func settle(_ check: () -> Bool) async {
        for _ in 0..<200 where !check() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testATickOnAWheneverRowCompletesItAndOffersUndo() async throws {
        let url = try database()
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)), planSource: FilePlanSource(url: url.deletingLastPathComponent().appendingPathComponent("no-state.json")))
        await model.refresh()
        model.form = .panel
        model.setMore(open: true)
        let wheel = try XCTUnwrap(model.content.later.first { $0.id == 3 })
        XCTAssertEqual(model.displayWhenever.map(\.id), [.later(3)])

        model.complete(wheel, from: .later(3))
        XCTAssertEqual(model.ghosts[.later(3)]?.phase, .checked, "the tick lands at once, and the row holds its place")
        XCTAssertEqual(model.displayWhenever.first?.undoOffered, true, "with Undo from the first moment")
        XCTAssertTrue(model.hasLiveUndo)
        await settle { self.status(url, 3) == "done" }
        XCTAssertEqual(status(url, 3), "done")
        XCTAssertEqual(status(url, 1), "todo", "and nothing else was touched")
        await settle { model.counts.later == 0 }
        XCTAssertEqual(model.displayWhenever.map(\.id), [.later(3)], "still on show, ticked, while Undo is offered")

        model.undo(.later(3))
        await settle { self.status(url, 3) == "todo" }
        XCTAssertEqual(status(url, 3), "todo")
        await settle { model.ghosts[.later(3)] == nil }
        XCTAssertEqual(model.content.later.map(\.id), [3])
    }

    func testATickOnAWaitingRowCompletesItAndOffersUndo() async throws {
        let url = try database()
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)), planSource: FilePlanSource(url: url.deletingLastPathComponent().appendingPathComponent("no-state.json")))
        await model.refresh()
        model.form = .panel
        model.setMore(open: true)
        let invoice = try XCTUnwrap(model.content.waiting.first { $0.id == 4 })
        let id = PanelModel.waitingID(4)

        model.complete(invoice, from: id)
        XCTAssertEqual(model.ghosts[id]?.phase, .checked)
        XCTAssertEqual(model.displayWaiting.first?.undoOffered, true)
        await settle { self.status(url, 4) == "done" }
        XCTAssertEqual(status(url, 4), "done")
        await settle { model.content.waiting.isEmpty }
        XCTAssertEqual(model.displayWaiting.map(\.id), [id], "it holds its place, ticked, so Undo has somewhere to be")
        XCTAssertTrue(model.sectionIsShown(.waiting))

        model.undoLatestStrip()
        await settle { self.status(url, 4) == "todo" }
        XCTAssertEqual(status(url, 4), "todo", "Command-Z reaches it like any other tick")
    }

    func testNothingCompletesWithoutTheClick() async throws {
        let url = try database()
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)), planSource: FilePlanSource(url: url.deletingLastPathComponent().appendingPathComponent("no-state.json")))
        await model.refresh()
        model.form = .panel
        model.setMore(open: true)
        model.hoveredRow = .later(3)
        model.cursor = .later(3)
        model.hoveredRow = PanelModel.waitingID(4)
        model.cursor = nil
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(status(url, 3), "todo", "a hover and a keyboard focus write nothing")
        XCTAssertEqual(status(url, 4), "todo")
        XCTAssertTrue(model.ghosts.isEmpty)
    }
}
