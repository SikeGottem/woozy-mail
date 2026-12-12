// Tests the round-2 model rules on a real temp database: the cold-launch pill, the empty-read guard, flights with and without a list, questions, the blank header and the status dot.
import AppKit
import SQLite3
import SwiftUI
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class RoundTwoViewTests: XCTestCase {
    private var folder: URL!
    private var url: URL!

    override func setUpWithError() throws {
        let reduceMotion = Motion.reduce
        Motion.reduce = false
        addTeardownBlock { @MainActor in Motion.reduce = reduceMotion }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-round2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: url)
        exec("""
        DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks; DELETE FROM automation_intake;
        INSERT INTO tasks (id, title, status, priority, section, context) VALUES
          (1, 'Jury', 'todo', 'high', 'today', 't'), (2, 'Tower', 'todo', 'high', 'today', 't'), (3, 'Wheel', 'todo', 'high', 'this_week', 't');
        """)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func exec(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func liveModel() -> PanelModel {
        PanelModel(service: TodoService(database: TodoDatabase(url: url)), planSource: FilePlanSource(url: folder.appendingPathComponent("no-state.json")))
    }

    /// Hosted, because the bug only shows with the pill's onChange really wired up.
    private func host(_ model: PanelModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 456, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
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
        return window
    }

    private func spin(_ seconds: TimeInterval = 0.2) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testAColdLoadNeverPrintsTheEmptyLine() async {
        let model = liveModel()
        var printed: [String] = []
        model.testLog = { if $0.hasPrefix("PILL ") { printed.append(String($0.dropFirst(5))) } }
        let window = host(model)
        try? await Task.sleep(for: .milliseconds(150))
        await model.refresh()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(printed.contains("Nothing set for today"), "\(printed)")
        XCTAssertEqual(model.displayedPill?.title, "Jury")
        XCTAssertEqual(model.loadState, .loaded)
        _ = window
    }

    func testEveryWordOfTheFirstLoadArrivesTogether() async {
        let model = liveModel()
        await model.refresh()
        XCTAssertEqual(model.content.today.map(\.task.title), ["Jury", "Tower"])
        XCTAssertEqual(model.pill?.title, "Jury")
        XCTAssertEqual(model.displayedPill?.title, "Jury", "the pill is printed by the model itself, whatever the view is doing")
    }

    func testAnEmptyReadIsSeenTwiceBeforeTheListGoes() async {
        let model = liveModel()
        await model.refresh()
        XCTAssertEqual(model.snapshot.openTaskIDs.count, 3)
        // The database is being put back: empty for a moment, then whole again before a second look.
        exec("UPDATE tasks SET status = 'done' WHERE status = 'todo'")
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            self.exec("UPDATE tasks SET status = 'todo' WHERE id IN (1, 2, 3)")
        }
        await model.refresh()
        XCTAssertEqual(model.snapshot.openTaskIDs.count, 3, "the last-known list stands")
        XCTAssertEqual(model.pill?.title, "Jury")
    }

    func testATrulyEmptyListStillShowsOnceConfirmed() async {
        let model = liveModel()
        await model.refresh()
        exec("UPDATE tasks SET status = 'done' WHERE status = 'todo'")
        await model.refresh()
        XCTAssertEqual(model.snapshot.openTaskIDs, [])
        XCTAssertEqual(model.pill?.title, "Nothing set for today")
    }

    func testHisOwnWriteNeedsNoSecondLook() async {
        let model = liveModel()
        await model.refresh()
        exec("UPDATE tasks SET status = 'done' WHERE status = 'todo'")
        let started = Date()
        await model.refresh(cause: .own)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3)
        XCTAssertEqual(model.snapshot.openTaskIDs, [])
    }

    func testAChangeDuringAReadIsReadAgainOnTheNextPoll() async {
        let model = liveModel()
        await model.refresh()
        exec("INSERT INTO tasks (id, title, status, priority, section, context) VALUES (4, 'Arrived', 'todo', 'medium', 'this_week', 't')")
        await model.pollForChanges()
        XCTAssertTrue(model.snapshot.openTaskIDs.contains(4))
    }

    func testTheHeaderIsNeverBlankBeforeTheFirstRead() {
        let model = liveModel()
        XCTAssertNil(model.content.nextUp)
        XCTAssertEqual(model.headerLines.line1, PanelClock().longDay(model.now))
        XCTAssertFalse(model.headerLines.line1.isEmpty)
    }

    func testAMissingDatabaseStaysUnreadableWithADatedHeader() async {
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: folder.appendingPathComponent("gone.db"))), planSource: FilePlanSource(url: folder.appendingPathComponent("no-state.json")))
        await model.refresh()
        XCTAssertEqual(model.loadState, .unreadable)
        XCTAssertFalse(model.headerLines.line1.isEmpty)
    }

    private func panelModel() async -> (PanelModel, TodayRowContent) {
        let model = liveModel()
        await model.refresh()
        model.form = .panel
        let row = model.content.today[0]
        model.frames[.todayTitle(row.id)] = CGRect(x: 46, y: 100, width: 200, height: 19)
        model.frames[.section(.later)] = CGRect(x: 0, y: 400, width: 360, height: 40)
        model.frames[.sectionCount(.later)] = CGRect(x: 80, y: 410, width: 20, height: 19)
        return (model, row)
    }

    // Landing runs in three main-actor steps that can resume late on a busy runner.
    private func waitForLanding(_ model: PanelModel) async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while !model.flights.isEmpty, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testWithTheListOpenTheChipLandsOnTheArrivingRow() async {
        let (model, row) = await panelModel()
        model.setMore(open: true)
        XCTAssertTrue(model.moreOpen)
        // Where the row will be once it's in Later: every row's title starts beside its tick, a little under the row's top edge.
        let arriving = CGRect(x: 0, y: 300, width: StageGeometry.panelWidth, height: StageGeometry.rowHeight)
        model.frames[.later(row.id)] = arriving
        // Tall enough that the row is on show: one scrolled out of view lands on the panel's visible edge instead.
        model.maxPanelHeight = 800
        model.bodyHeight = 700
        model.moveOutOfToday(row)
        XCTAssertEqual(model.flights.count, 1, "a task changing group travels there, with the list open too")
        XCTAssertTrue(model.flightHolds(.today(row.id)), "the chip is the only copy")
        for _ in 0..<60 where model.flights.first?.to == nil { try? await Task.sleep(for: .milliseconds(5)) }
        let landing = model.flights.first?.to
        XCTAssertEqual(landing?.minX, arriving.minX + StageGeometry.rowTextLeading, "on the row's own words, not on a label's count")
        XCTAssertEqual(landing?.minY, arriving.minY + StageGeometry.rowTitleInset)
        XCTAssertNotNil(model.ghosts[.today(row.id)], "the row it left is its strip by now")
        await waitForLanding(model)
        XCTAssertTrue(model.flights.isEmpty)
        XCTAssertEqual(model.counts.later, 2, "and the count ticks as it lands")
    }

    func testAFlightHidesItsSourceAtOnceAndOnlyThenLeaves() async {
        let (model, row) = await panelModel()
        // With the list closed there's no arriving row to land on, so the chip heads for the count on the Everything else row.
        model.setMore(open: false)
        model.moveOutOfToday(row)
        XCTAssertEqual(model.flights.count, 1)
        XCTAssertNil(model.flights[0].to, "it sits on the source's words until it knows where it’s going")
        XCTAssertTrue(model.flightHolds(.today(row.id)), "the chip is the only copy")
        XCTAssertNil(model.ghosts[.today(row.id)], "the row hides for a frame before it’s replaced, so its fade can’t show")
        // One frame later, on the 17 ms sleep. A fixed wait a little past that lost the race on a busy machine.
        for _ in 0..<40 where model.ghosts[.today(row.id)] == nil { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(model.ghosts[.today(row.id)])
        for _ in 0..<40 where model.flights.first?.to == nil { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(model.flights.first?.to)
        XCTAssertEqual(model.counts.later, 1, "the count waits for the chip")
        await waitForLanding(model)
        XCTAssertTrue(model.flights.isEmpty)
        XCTAssertFalse(model.flightHolds(.today(row.id)))
        XCTAssertEqual(model.counts.later, 2)
    }

    private func question(_ id: Int64 = 9) -> Suggestion {
        Suggestion(id: id, title: "Decide: is Waystone still yours?", origin: "Your list proposal", isMaybe: false, priority: 70, reason: "Repos last committed 4 Sep.", isQuestion: true)
    }

    func testAQuestionCantBeAcceptedAndAnsweringItCanBeUndone() {
        let snapshot = PanelSnapshot(today: [TodoTask(id: 1, title: "One", section: "today", status: "todo")], suggestions: [question()])
        let model = PanelModel(snapshot: snapshot, readout: .absent(.noFile), now: Date(), form: .panel, isKey: false, moreOpen: true, isSample: false)
        XCTAssertFalse(model.actionableRows.contains(.suggestion(9)), "Return can’t reach it: it would add a twin of an open task")
        model.accept(question(), toToday: false)
        XCTAssertTrue(model.delayed.isEmpty)
        XCTAssertNil(model.ghosts[.suggestion(9)])
        model.dismiss(question())
        guard case .strip(let strip)? = model.ghosts[.suggestion(9)]?.phase else { return XCTFail("no strip") }
        XCTAssertEqual(strip.text, "Cleared. Nothing changed.")
        XCTAssertTrue(strip.canUndo)
        model.undo(.suggestion(9))
        XCTAssertNil(model.ghosts[.suggestion(9)])
        XCTAssertTrue(model.delayed.isEmpty)
    }

    private func readout(intake: String?) -> PlanReadout {
        var options = SamplePlan.Options()
        options.intakeJSON = intake
        return .live(try! Plan.decode(SamplePlan.json(now: Date(), options)))
    }

    func testTheDotOnlyMeansStaleAfterARealRun() {
        let snapshot = PanelSnapshot(today: [TodoTask(id: 1, title: "One", section: "today", status: "todo")])
        func model(_ intake: String?) -> PanelModel {
            PanelModel(snapshot: snapshot, readout: readout(intake: intake), now: Date(), form: .pill, isKey: false, isSample: false)
        }
        XCTAssertFalse(model(nil).pillDegraded)
        let never = model(#"{"stale":true,"last_run":null,"last_ok":null,"message":"Triage has never run"}"#)
        XCTAssertFalse(never.pillDegraded, "not before install")
        XCTAssertEqual(never.statusLines, ["Chat and email suggestions aren’t running yet."])
        let stale = model(#"{"stale":true,"last_run":"2026-11-01T03:00:00+11:00","last_ok":"2026-11-01T03:00:00+11:00","ok":true,"message":"Chat and email suggestions may be missing: triage last finished clean Sun 1 Nov 03:00"}"#)
        XCTAssertTrue(stale.pillDegraded)
        XCTAssertTrue(stale.pillStatusHelp.hasPrefix("Chat and email"), "the dot says what it’s about")
        XCTAssertEqual(stale.statusLines.count, 1)
    }

    func testADeadMoodleMakesTheDotDegradedAndSaysWhy() {
        let snapshot = PanelSnapshot(today: [TodoTask(id: 1, title: "One", section: "today", status: "todo")])
        func model(_ intake: String?) -> PanelModel {
            PanelModel(snapshot: snapshot, readout: readout(intake: intake), now: Date(), form: .pill, isKey: false, isSample: false)
        }
        let healthy = #"{"stale":false,"ok":true,"last_run":"2026-11-01T03:00:00+11:00","last_ok":"2026-11-01T03:00:00+11:00","moodle":{"known":true,"blocked":false,"message":null}}"#
        XCTAssertFalse(model(healthy).pillDegraded, "a working Moodle says nothing")
        let dead = #"{"stale":false,"ok":true,"last_run":"2026-11-01T03:00:00+11:00","last_ok":"2026-11-01T03:00:00+11:00","moodle":{"known":true,"blocked":true,"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"#
        let shown = model(dead)
        XCTAssertFalse(shown.content.intakeStale)
        XCTAssertTrue(shown.pillDegraded)
        XCTAssertEqual(shown.pillStatusHelp, "Moodle dates aren’t being read: last pull failed on 16\u{00A0}Jul. Open the panel to see why.")
        XCTAssertEqual(shown.moodleProblem, "Moodle dates aren’t being read: last pull failed on 16\u{00A0}Jul")
        // Stale intake keeps its own words, and Moodle never hides them.
        let both = model(#"{"stale":true,"last_run":"2026-11-01T03:00:00+11:00","last_ok":"2026-11-01T03:00:00+11:00","ok":true,"moodle":{"message":"Moodle dates aren't being read: last pull failed on 16 Jul"}}"#)
        XCTAssertTrue(both.pillStatusHelp.hasPrefix("Chat and email"))
    }

    func testIssuesLiveOnThePlanAndNothingInLaterIsGone() {
        var options = SamplePlan.Options()
        options.issueTitles = ["Fix spawn"]
        let model = PanelModel(snapshot: PanelSnapshot(), readout: .live(try! Plan.decode(SamplePlan.json(now: Date(), options))), now: Date(), form: .panel, isKey: false, moreOpen: true, isSample: false)
        XCTAssertEqual(model.content.repoIssues.map(\.title), ["Fix spawn"])
        XCTAssertTrue(model.sectionIsShown(.later))
        let window = host(model)
        spin()
        XCTAssertNotNil(model.frames[.listItem("issue:https://github.com/woozy-example/tidepool/issues/30")])
        _ = window
    }

    func testAClickThatChangesTheHeaderCrossfadesAndABackgroundOneDoesnt() async {
        let model = liveModel()
        await model.refresh()
        var options = SamplePlan.Options()
        options.inEvent = true
        let changed = merge(model.snapshot, .live(try! Plan.decode(SamplePlan.json(now: Date(), options))), now: Date())
        let before = model.headerSwap
        model.present(changed, cause: .background)
        XCTAssertEqual(model.headerSwap, before)
        var other = changed
        other.nextUp = NextUpLines(line1: "Different")
        model.present(other, cause: .own)
        XCTAssertEqual(model.headerSwap, before + 1)
    }
}
