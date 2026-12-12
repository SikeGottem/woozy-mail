// Tests the first-run tutorial through the model on a real temp database: it starts only on an empty tasks table, moves on his own actions, and is remembered in settings.
import SQLite3
import XCTest
@testable import WoozyTodo
@testable import WoozyTodoCore

@MainActor
final class WelcomeViewTests: XCTestCase {
    private var folder: URL!
    private var url: URL!
    private var suite: String!
    private var settings: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-welcome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("woozy.db")
        try AppTestDB.copy(to: url)
        exec("DELETE FROM task_dependencies; DELETE FROM task_logs; DELETE FROM tasks; DELETE FROM automation_intake;")
        suite = "woozy-welcome-test-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        settings?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func exec(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func liveModel() -> PanelModel {
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)), planSource: FilePlanSource(url: folder.appendingPathComponent("no-state.json")))
        model.preferences = settings
        return model
    }

    private func waitFor(_ condition: @autoclosure () -> Bool, _ what: String) async {
        for _ in 0..<150 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), what)
    }

    private var stored: String? { settings.string(forKey: TutorialState.preferenceKey) }

    func testABrandNewDatabaseRunsTheWholeTutorialOnHisOwnActions() async {
        let model = liveModel()
        await model.refresh()
        XCTAssertTrue(model.snapshot.isBrandNew)
        XCTAssertEqual(model.content.todayEmpty, .welcome)
        XCTAssertEqual(model.pill?.title, "Add your first task")
        XCTAssertEqual(model.pill?.kind, .nothing)
        XCTAssertEqual(model.tutorialStep, .add)
        XCTAssertEqual(stored, "add")
        XCTAssertNil(model.tutorialTickTarget)

        // 1. Add, through Return.
        model.draft = "Buy milk"
        model.submitFromReturn()
        await waitFor(model.tutorialStep == .tick, "adding moves to the tick step")
        // The write releases the field before the asynchronous refresh puts the new row into the snapshot.
        await waitFor(!model.captureBusy && !model.snapshot.isBrandNew, "the first add reaches the list")
        XCTAssertFalse(model.snapshot.isBrandNew)
        let milk = model.content.today.first { $0.task.title == "Buy milk" }
        XCTAssertNotNil(milk)
        XCTAssertEqual(model.tutorialTickTarget, milk.map { RowID.today($0.id) }, "the circle pointed at is the task he just added")
        XCTAssertEqual(stored, "tick")

        // Another task keeps something open after the tick, so it's the tick itself that moves on.
        exec("INSERT INTO tasks (title, status, priority, section, context) VALUES ('Call home', 'todo', 'medium', 'this_week', 't');")
        await model.refresh(cause: .own)
        XCTAssertEqual(model.tutorialStep, .tick)

        // 2. Tick, by his own click. Nothing is completed for him.
        if let milk { model.complete(milk) }
        await waitFor(model.tutorialStep == .date, "his tick moves to the date step")
        XCTAssertEqual(stored, "date")

        // 3. A task with no day doesn't count; one with a day does.
        model.draft = "Water plants"
        model.submitFromReturn()
        await waitFor(!model.captureBusy && model.snapshot.openTaskIDs.count == 2, "the undated add lands")
        XCTAssertEqual(model.tutorialStep, .date)
        model.draft = "essay fri"
        model.submitFromReturn()
        await waitFor(model.tutorialStep == .hide, "a dated add moves to the hide step")
        await waitFor(!model.captureBusy, "the add finishes")

        // 4. Closing to the pill, by any route, finishes it for good. The tick's Done and its Undo are still live here, and they keep the pill.
        model.surfaceCollapsed()
        XCTAssertNil(model.tutorialStep)
        XCTAssertEqual(stored, "over")
        if case .done? = model.activeConfirmation {} else { XCTFail("a live Done keeps its Undo in the pill") }
    }

    /// The to-do bar inside Woozy Mail on a Mac with no engine: a brand-new database still shows the tutorial, nothing reads as an
    /// error, and no Start in Claude button, menu item, hint or key is offered, so no control can only fail.
    func testWithoutTheEngineNothingErrorsAndStartInClaudeIsGone() async {
        let model = PanelModel(service: TodoService(database: TodoDatabase(url: url)),
                               planSource: FilePlanSource(url: folder.appendingPathComponent("no-state.json"), engineInstalled: false),
                               planActions: NoPlanActions())
        model.preferences = settings
        model.startsInClaude = false
        await model.refresh()
        XCTAssertEqual(model.content.todayEmpty, .welcome)
        XCTAssertEqual(model.tutorialStep, .add)
        XCTAssertNil(model.content.planStatus, "no note about a helper this Mac never had")
        exec("INSERT INTO tasks (title, status, section) VALUES ('Buy milk', 'todo', 'today')")
        await model.refresh()
        let id = model.content.today.first!.task.id
        XCTAssertNil(model.startButton(StartTarget(kind: .task, id: id), row: .today(id), title: "Buy milk"))
        model.cursor = .today(id)
        XCTAssertFalse(model.hint.contains("Claude"), model.hint)
        model.startFromCursor()
        model.startInClaude(StartTarget(kind: .task, id: id), from: .today(id))
        XCTAssertTrue(model.startNotes.isEmpty, "nothing was tried, so nothing says it couldn’t start")
    }

    func testFinishingSaysSoOnceInThePill() async {
        exec("INSERT INTO tasks (title, status, priority, section, context) VALUES ('Essay', 'todo', 'medium', 'this_week', 't');")
        settings.set("hide", forKey: TutorialState.preferenceKey)
        let model = liveModel()
        await model.refresh()
        XCTAssertEqual(model.tutorialStep, .hide)
        model.surfaceCollapsed()
        XCTAssertNil(model.tutorialStep)
        XCTAssertEqual(model.activeConfirmation, .note("You\u{2019}re all set"))
        model.surfaceCollapsed()
        XCTAssertEqual(stored, "over")
    }

    func testProgressSurvivesARelaunchAndSkipEndsIt() async {
        let first = liveModel()
        await first.refresh()
        XCTAssertEqual(first.tutorialStep, .add)
        exec("INSERT INTO tasks (title, status, priority, section, context) VALUES ('Buy milk', 'todo', 'medium', 'today', 't');")
        settings.set("date", forKey: TutorialState.preferenceKey)

        let relaunched = liveModel()
        await relaunched.refresh()
        XCTAssertEqual(relaunched.tutorialStep, .date, "picks up where it was, though the list is no longer new")
        relaunched.skipTutorial()
        XCTAssertNil(relaunched.tutorialStep)
        XCTAssertEqual(stored, "over")

        let again = liveModel()
        await again.refresh()
        XCTAssertNil(again.tutorialStep)
    }

    func testAnExistingListNeverStartsIt() async {
        exec("INSERT INTO tasks (title, status, priority, section, completed_at) VALUES ('Old', 'done', 'medium', 'today', '2026-01-01 09:00:00');")
        let model = liveModel()
        await model.refresh()
        XCTAssertNil(model.tutorialStep)
        XCTAssertEqual(stored, "over")
        XCTAssertEqual(model.pill?.title, "Nothing set for today")
        // Emptied later, it still doesn't come back.
        exec("DELETE FROM tasks;")
        let relaunched = liveModel()
        await relaunched.refresh()
        XCTAssertNil(relaunched.tutorialStep)
    }

    func testTheTickStepIsSkippedWhenNothingIsOpen() async {
        let model = liveModel()
        await model.refresh()
        settings.set("tick", forKey: TutorialState.preferenceKey)
        let relaunched = liveModel()
        XCTAssertEqual(relaunched.tutorialStep, .tick)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.tutorialStep, .date)
    }

    func testTheFirstLoadOpensThePanelOnceForTheFirstStep() async {
        let model = liveModel()
        var opened = 0
        model.onTutorialFirstStepAtLaunch = { opened += 1 }
        await model.refresh()
        XCTAssertEqual(opened, 1, "a brand-new database opens the panel for step 1, however the file was made")
        await model.refresh(cause: .own)
        XCTAssertEqual(opened, 1, "only at launch")
    }

    func testAnExistingUserIsNeverOpenedFor() async {
        exec("INSERT INTO tasks (title, status, priority, section, context) VALUES ('Buy milk', 'todo', 'medium', 'today', 't');")
        let model = liveModel()
        var opened = 0
        model.onTutorialFirstStepAtLaunch = { opened += 1 }
        await model.refresh()
        XCTAssertEqual(opened, 0)
    }

    func testADatedFirstTaskStillHasAVisibleCircle() async {
        let model = liveModel()
        await model.refresh()
        // Closed, as it is whenever the list doesn't fit or he has closed it.
        model.setMore(open: false)
        XCTAssertFalse(model.moreOpen)
        // A weekday three days off: never today, so the task lands outside Today.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TodoDatabase.timeZone
        let day = calendar.component(.weekday, from: Date().addingTimeInterval(3 * 86400))
        let name = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"][day - 1]
        model.draft = "essay \(name)"
        model.submitFromReturn()
        await waitFor(model.tutorialStep == .tick && !model.captureBusy && !model.snapshot.later.isEmpty,
                      "a dated first task finishes step 1 and reaches Later")
        let essay = model.snapshot.later.first { $0.title.lowercased() == "essay" }
        XCTAssertNotNil(essay, "it lands outside Today")
        XCTAssertTrue(model.displayToday.isEmpty)
        XCTAssertTrue(model.moreOpen, "Everything else opens so the circle can be seen")
        XCTAssertEqual(model.tutorialTickTarget, essay.map { RowID.later($0.id) })
    }
}
