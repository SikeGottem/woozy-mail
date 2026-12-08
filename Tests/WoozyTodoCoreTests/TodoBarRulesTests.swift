// Tests the to-do bar's rules inside Woozy Mail: when Mail starts it, when a stand-alone Woozy Todo makes it stand down, and when a running copy is replaced after an update.
import XCTest
@testable import WoozyTodoCore

final class TodoBarRulesTests: XCTestCase {
    private let here = TodoBarLaunchRecord.Identity(build: "0.4.0 (5) 1800000000", path: "/Applications/Woozy Mail.app/Contents/Helpers/Woozy Todo.app")

    private func embedded(pid: Int32 = 42, path: String? = nil) -> RunningApp {
        RunningApp(pid: pid, bundleID: TodoBar.bundleID, executableName: "WoozyTodo", bundlePath: path ?? here.path)
    }

    private func situation(demo: Bool = false, on: Bool = true, standalone: Bool = false, helper: Bool = true,
                           running: RunningApp? = nil, record: TodoBarLaunchRecord? = nil) -> TodoBarSituation {
        TodoBarSituation(isDemoOrTest: demo, switchOn: on, standalonePresent: standalone, helperPresent: helper, running: running,
                         record: record, current: here)
    }

    // MARK: Launch decision

    func testTheDemoAndTestsNeverStartIt() {
        XCTAssertEqual(todoBarAction(situation(demo: true)), TodoBarAction.none)
        XCTAssertEqual(todoBarAction(situation(demo: true, running: embedded())), TodoBarAction.none, "and leave a running one alone")
    }

    func testSwitchedOffItDoesNotStartAndARunningOneIsQuit() {
        XCTAssertEqual(todoBarAction(situation(on: false)), TodoBarAction.none)
        XCTAssertEqual(todoBarAction(situation(on: false, running: embedded())), .stop)
    }

    func testAStandaloneInstallMeansItStandsDown() {
        XCTAssertEqual(todoBarAction(situation(standalone: true)), .standDown)
        XCTAssertEqual(todoBarAction(situation(standalone: true, running: embedded())), .standDown)
    }

    func testOtherwiseItStarts() {
        XCTAssertEqual(todoBarAction(situation()), .start)
    }

    func testNoHelperInTheBuildFolderMeansNothingToStart() {
        XCTAssertEqual(todoBarAction(situation(helper: false)), TodoBarAction.none)
    }

    func testThisBuildsCopyAlreadyRunningIsKept() {
        let record = TodoBarLaunchRecord(pid: 42, identity: here)
        XCTAssertEqual(todoBarAction(situation(running: embedded(), record: record)), .keep)
    }

    // MARK: Replace after an update

    func testAfterAnUpdateTheOldCopyIsReplaced() {
        // Sparkle swaps the bundle in place: same path, new build. The helper Mail started before still runs the old code.
        let old = TodoBarLaunchRecord(pid: 42, identity: .init(build: "0.3.1 (4) 1790000000", path: here.path))
        XCTAssertEqual(todoBarAction(situation(running: embedded(), record: old)), .replace(pid: 42))
    }

    func testACopyFromAnotherPlaceIsReplaced() {
        let record = TodoBarLaunchRecord(pid: 42, identity: here)
        XCTAssertTrue(todoBarNeedsReplacing(running: embedded(path: "/Volumes/Old Copy/Woozy Mail.app/Contents/Helpers/Woozy Todo.app"),
                                            record: record, current: here))
    }

    func testACopyMailNeverStartedIsReplaced() {
        XCTAssertTrue(todoBarNeedsReplacing(running: embedded(), record: nil, current: here))
        XCTAssertTrue(todoBarNeedsReplacing(running: embedded(pid: 7), record: TodoBarLaunchRecord(pid: 42, identity: here), current: here),
                      "a recorded process that has since gone, and another in its place")
    }

    func testTheSameCopyIsNotReplaced() {
        XCTAssertFalse(todoBarNeedsReplacing(running: embedded(), record: TodoBarLaunchRecord(pid: 42, identity: here), current: here))
    }

    func testTheRecordSurvivesItsStoredForm() {
        let record = TodoBarLaunchRecord(pid: 42, identity: .init(build: "0.4.0 (5) 1800000000", path: "/A|B/Woozy Todo.app"))
        XCTAssertEqual(TodoBarLaunchRecord(stored: record.stored), record, "a bar in the path stays in the path")
        XCTAssertNil(TodoBarLaunchRecord(stored: nil))
        XCTAssertNil(TodoBarLaunchRecord(stored: "x|y"))
    }

    // MARK: Stand-alone detection

    func testTheStandaloneAppIsFoundByItsExecutableUnderAnyOtherBundleID() {
        let standalone = RunningApp(pid: 9, bundleID: "com.example.woozy-todo", executableName: "WoozyTodo", bundlePath: "/Applications/Woozy Todo.app")
        XCTAssertTrue(standaloneTodoPresent(running: [standalone], agentInstalled: false))
        XCTAssertFalse(standaloneTodoPresent(running: [embedded()], agentInstalled: false), "the embedded copy is not the stand-alone one")
        XCTAssertFalse(standaloneTodoPresent(running: [RunningApp(pid: 3, bundleID: "com.woozy.mail", executableName: "WoozyMail", bundlePath: nil)],
                                             agentInstalled: false))
    }

    func testAnInstalledAgentCountsEvenWhenItIsNotRunning() {
        XCTAssertTrue(standaloneTodoPresent(running: [], agentInstalled: true))
        XCTAssertEqual(TodoBar.standaloneAgentURL(homeDirectory: "/tmp/h").path, "/tmp/h/Library/LaunchAgents/com.woozy.todo-panel.plist")
    }
}
