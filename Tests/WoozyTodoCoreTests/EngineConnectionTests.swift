// Tests the panel's connection to the engine: pending approvals, the plan path and database check, brief validation, and that sample data stays off the normal launch path.
import XCTest
@testable import WoozyTodoCore

final class ConfirmationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_700_000)

    private func plan(_ summaries: [String]) -> Plan {
        var options = SamplePlan.Options()
        options.confirmationSummaries = summaries
        return try! Plan.decode(SamplePlan.json(now: now, options))
    }

    func testPendingConfirmationsBecomeCardsAndCountAsNeedingALook() {
        let content = merge(PanelSnapshot(), .live(plan(["Mark task #12 as done."])), now: now)
        XCTAssertEqual(content.confirmations.map(\.summary), ["Mark task #12 as done."])
        XCTAssertEqual(content.needsLook, 1)
        XCTAssertTrue(content.layoutSignature.contains("cfm_sample0"))
    }

    func testAnExpiredRequestIsNotOffered() throws {
        let json = #"""
        {"schema_version":1,"generated_at":"2026-11-03T22:07:38+11:00","calendar_known":true,
         "pending_confirmations":[{"id":"cfm_old","summary":"Old","expires_at":"2020-01-01T00:00:00+11:00"},{"id":"cfm_live","summary":"Live"},{"summary":"no id"}]}
        """#
        let decoded = try Plan.decode(Data(json.utf8))
        let content = merge(PanelSnapshot(), .live(decoded), now: now)
        XCTAssertEqual(content.confirmations.map(\.id), ["cfm_live"])
    }

    func testPillNamesAWaitingApprovalWhenNothingElseIsThere() {
        let content = merge(PanelSnapshot(), .live(plan(["A", "B"])), now: now)
        XCTAssertEqual(pillLine(content: content, load: .loaded, confirmation: nil, draft: "")?.title, "2 approvals waiting")
    }

    func testUnverifiedCalendarsAreNamed() {
        var options = SamplePlan.Options()
        options.calendarKnown = false
        options.unverifiedCalendars = ["Personal Events"]
        let content = merge(PanelSnapshot(), .live(try! Plan.decode(SamplePlan.json(now: now, options))), now: now)
        XCTAssertEqual(content.nextUp?.line1, "Calendar unknown")
        XCTAssertEqual(content.nextUp?.line2, "Not loaded yet: Personal Events")
    }
}

final class PlanPathTests: XCTestCase {
    func testNormalRunReadsTheRealHome() {
        XCTAssertEqual(FilePlanSource.defaultURL(environment: [:], homeDirectory: "/tmp/e-home").path, "/tmp/e-home/.woozy-todo/state.json")
    }

    func testExplicitHomeWins() {
        let env = ["WOOZY_TODO_HOME": "/tmp/h", "WOOZY_TODO_DB": "/tmp/x.db"]
        XCTAssertEqual(FilePlanSource.defaultURL(environment: env, homeDirectory: "/tmp/e-home").path, "/tmp/h/state.json")
    }

    func testADatabaseCopyNeverReadsTheRealHome() {
        let env = ["WOOZY_TODO_DB": "/tmp/copy.db"]
        XCTAssertEqual(FilePlanSource.defaultURL(environment: env, homeDirectory: "/tmp/e-home").path, "/tmp/copy.db.home/state.json")
    }

    func testPointingAtTheRealDatabaseIsNotACopy() {
        let env = ["WOOZY_TODO_DB": "/tmp/e-home/.openclaw/workspace/woozy.db"]
        XCTAssertEqual(FilePlanSource.defaultURL(environment: env, homeDirectory: "/tmp/e-home").path, "/tmp/e-home/.woozy-todo/state.json")
    }

    func testAPlanFromAnotherDatabaseIsNotShown() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.json")
        let stamp = ISO8601DateFormatter().string(from: Date())
        try Data(#"{"schema_version":1,"generated_at":"\#(stamp)","calendar_known":true,"db_path":"/real/woozy.db"}"#.utf8).write(to: url)

        let other = await FilePlanSource(url: url, database: URL(fileURLWithPath: "/tmp/copy.db")).read(now: Date())
        XCTAssertEqual(other, .absent(.otherDatabase))
        let same = await FilePlanSource(url: url, database: URL(fileURLWithPath: "/real/woozy.db")).read(now: Date())
        if case .live = same {} else { XCTFail("expected live, got \(same)") }
        XCTAssertEqual(FilePlanSource.readOnce(url: url, database: URL(fileURLWithPath: "/tmp/copy.db"), now: Date()), .absent(.otherDatabase))
        XCTAssertEqual(merge(PanelSnapshot(), .absent(.otherDatabase), now: Date()).planStatus, "The plan belongs to another database, so it’s hidden. Restart Woozy Todo’s background helper on this one.")
    }

    func testAMissingFileSaysSoAndNeverFallsBackToSampleData() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let readout = await FilePlanSource(url: missing).read(now: Date())
        XCTAssertEqual(readout, .absent(.noFile))
        let content = merge(PanelSnapshot(), readout, now: Date())
        XCTAssertEqual(content.picks, [])
        XCTAssertEqual(content.planStatus, "Woozy Todo’s background helper isn’t running, so no times are shown. Open Woozy Todo from Applications to restart it.")
    }

    /// No engine on this Mac at all (the to-do bar inside Woozy Mail): no plan is expected, so nothing is said about a helper.
    func testNoEngineIsQuiet() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let readout = await FilePlanSource(url: missing, engineInstalled: false).read(now: Date())
        XCTAssertEqual(readout, .absent(.noEngine))
        let content = merge(PanelSnapshot(today: [TodoTask(id: 1, title: "Buy milk", section: "today", status: "todo")], openTaskIDs: [1]), readout, now: Date())
        XCTAssertNil(content.planStatus)
        XCTAssertEqual(content.today.map(\.task.title), ["Buy milk"])
        XCTAssertTrue(content.attention.isEmpty)
        XCTAssertFalse(EngineCommands(woozyctl: "/nonexistent/woozyctl").isInstalled)
    }

    func testWithoutTheEngineTheHintsLeaveOutStartInClaude() {
        XCTAssertEqual(hintText(.cursor(.today), startsInClaude: false), "Return marks done.")
        XCTAssertEqual(hintText(.cursor(.pick), startsInClaude: false), "Return adds it to Today.")
        XCTAssertEqual(hintText(.cursor(.today)), "Return marks done. \u{2318}\u{23CE} Start in Claude.")
    }

    /// The app target can't be imported here, so this reads its source: sample data may appear only in the --snapshot renderer.
    func testSampleDataIsOnlyInTheSnapshotRenderer() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/WoozyTodo")
        var users: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: TodoPlatformPaths.nativePath(for: sources)) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            let code = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            if code.contains("SamplePlan") { users.append(name) }
        }
        XCTAssertEqual(users, ["Snapshot.swift"])
        let main = try String(contentsOf: sources.appendingPathComponent("main.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains("exit(MainActor.assumeIsolated { runSnapshot(options) })"), "the renderer must exit before the app starts")
    }
}

final class StartPlanTests: XCTestCase {
    #if os(Windows)
    private static let sampleScript = #"C:\home\briefs\task-1.command"#
    private static let sampleBrief = #"C:\home\briefs\task-1.md"#
    private static let sampleFolder = #"C:\a"#
    #else
    private static let sampleScript = "/home/briefs/task-1.command"
    private static let sampleBrief = "/home/briefs/task-1.md"
    private static let sampleFolder = "/a"
    #endif

    private func json(url: String = "claude://code/new?prompt=Hi", script: String = StartPlanTests.sampleScript, ok: Bool = true) -> Data {
        try! JSONSerialization.data(withJSONObject: ["ok": ok, "url": url, "terminal_script": script, "brief_path": Self.sampleBrief, "title": "T", "folder": Self.sampleFolder])
    }

    func testAcceptsAWellFormedBrief() {
        let plan = StartPlan.decode(json())
        XCTAssertEqual(plan?.url.absoluteString, "claude://code/new?prompt=Hi")
        XCTAssertEqual(plan?.folder, Self.sampleFolder)
        XCTAssertEqual(plan.map { TodoPlatformPaths.nativePath(for: $0.terminalScript) }, Self.sampleScript)
    }

    func testRefusesAnythingElse() {
        for bad in ["https://example.com", "claude://claude.ai/new?q=x", "claude://code/continue?session=last", "claude://cowork/new?q=x", "file:///etc/passwd"] {
            XCTAssertNil(StartPlan.decode(json(url: bad)), bad)
        }
        XCTAssertNil(StartPlan.decode(json(script: "/Applications/Calculator.app")))
        XCTAssertNil(StartPlan.decode(json(script: "/elsewhere/x.command")))
        XCTAssertNil(StartPlan.decode(json(script: "relative/briefs/x.command")))
        XCTAssertNil(StartPlan.decode(json(ok: false)))
        XCTAssertNil(StartPlan.decode(Data("not json".utf8)))
    }

    func testTargetKeys() {
        XCTAssertEqual(StartTarget(key: "task:12"), StartTarget(kind: .task, id: 12))
        XCTAssertEqual(StartTarget(key: "deadline:3"), StartTarget(kind: .deadline, id: 3))
        XCTAssertNil(StartTarget(key: "task:-4"))
        XCTAssertNil(StartTarget(key: "event:abc"))
        XCTAssertNil(StartTarget(key: "task"))
    }
}

final class EngineCommandsTests: XCTestCase {
    private var dir: URL!
    private var argsLog: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        argsLog = dir.appendingPathComponent("args")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// Stands in for woozyctl, recording its arguments and printing a fixed answer.
    private func commands(output: String, exit code: Int = 0, sleep: Double = 0, timeoutSeconds: TimeInterval = 30) throws -> EngineCommands {
        let script = dir.appendingPathComponent("woozyctl")
        let body = """
        import json, sys, time
        open(\(String(reflecting: TodoPlatformPaths.nativePath(for: argsLog))), "w").write(json.dumps(sys.argv[1:]))
        time.sleep(\(sleep))
        print(\(String(reflecting: output)))
        sys.exit(\(code))
        """
        try Data(body.utf8).write(to: script)
        return EngineCommands(woozyctl: TodoPlatformPaths.nativePath(for: script), timeoutSeconds: timeoutSeconds)
    }

    private func loggedArguments() throws -> [String] {
        try JSONDecoder().decode([String].self, from: Data(contentsOf: argsLog))
    }

    func testApproveAndRejectSendTheExactReadmeCommand() async throws {
        let engine = try commands(output: #"{"ok": true}"#)
        let approved = await engine.resolveConfirmation(id: "cfm_1", approve: true)
        XCTAssertEqual(approved, .success("Approved"))
        XCTAssertEqual(try loggedArguments(), ["confirm", "cfm_1", "--panel-click", "--json"])
        let rejected = await engine.resolveConfirmation(id: "cfm_1", approve: false)
        XCTAssertEqual(rejected, .success("Rejected"))
        XCTAssertEqual(try loggedArguments(), ["confirm", "cfm_1", "--panel-click", "--reject", "--json"])
    }

    func testARefusalComesBackAsItsSentence() async throws {
        let engine = try commands(output: #"{"ok": false, "refused": "That approval is not waiting."}"#, exit: 2)
        let outcome = await engine.resolveConfirmation(id: "cfm_1", approve: true)
        XCTAssertEqual(outcome, .failure("That approval is not waiting."))
    }

    func testAMissingEngineIsNamed() async {
        let engine = EngineCommands(woozyctl: "/nonexistent/woozyctl")
        let outcome = await engine.resolveConfirmation(id: "cfm_1", approve: true)
        XCTAssertEqual(outcome, .failure("Woozy Todo’s background helper wasn’t found at /nonexistent/woozyctl."))
    }

    func testAHungEngineFailsVisibly() async throws {
        let engine = try commands(output: "{}", sleep: 5, timeoutSeconds: 1)
        let outcome = await engine.resolveConfirmation(id: "cfm_1", approve: true)
        guard case .failure(let message) = outcome else { return XCTFail("expected failure") }
        XCTAssertTrue(message.contains("too long"), message)
    }

    func testDeadlineWordsSendTheExactCommandAndKeepTheChangeForUndo() async throws {
        let engine = try commands(output: #"{"ok": true, "change_id": "chg_1", "deadline_id": 18}"#)
        let outcome = await engine.updateDeadline(id: 18, status: "submitted")
        XCTAssertEqual(outcome, .success("chg_1"))
        XCTAssertEqual(try loggedArguments(), ["update-deadline", "18", "--status", "submitted", "--json"])
        let undone = await engine.undoChange(id: "chg_1")
        XCTAssertEqual(undone, .success("Undone"))
        XCTAssertEqual(try loggedArguments(), ["undo-change", "chg_1", "--json"])
    }

    func testMoveAndBlockSendSydneyTimesAndAFilledSlotIsSaidPlainly() async throws {
        let start = Date(timeIntervalSince1970: 1_797_000_000)
        let slot = PlanSlot(start: start, end: start.addingTimeInterval(3600))
        let stamp = { (date: Date) in EngineCommands.iso(date) }
        XCTAssertTrue(stamp(start).hasSuffix("+11:00"), stamp(start))

        let engine = try commands(output: #"{"ok": true, "change_id": "chg_2"}"#)
        let moved = await engine.reschedule(calendarID: "cal", eventID: "evt", slot: slot)
        XCTAssertEqual(moved, .moved(start: slot.start, end: slot.end, changeID: "chg_2"))
        XCTAssertEqual(try loggedArguments(), ["move-event", "cal", "evt", "--start", stamp(slot.start), "--end", stamp(slot.end), "--json"])
        let blocked = await engine.blockTime(taskID: 7, slot: slot)
        XCTAssertEqual(blocked, .moved(start: slot.start, end: slot.end, changeID: "chg_2"))
        XCTAssertEqual(try loggedArguments(), ["block-time", "--start", stamp(slot.start), "--end", stamp(slot.end), "--task-id", "7", "--json"])

        let refused = try commands(output: #"{"ok": false, "refused": "That slot overlaps busy events. Pass allow_overlap only if the owner wants it anyway."}"#)
        let filled = await refused.blockTime(taskID: 7, slot: slot)
        XCTAssertEqual(filled, .refused("That time has just filled. Try again in a moment."))
    }

    func testStartBriefAsksForTheRightTargetAndChecksTheAnswer() async throws {
        #if os(Windows)
        let good = #"{"ok":true,"url":"claude://code/new?prompt=x","terminal_script":"C:\\h\\briefs\\task-5.command","brief_path":"C:\\h\\briefs\\task-5.md","title":"T","folder":null}"#
        #else
        let good = #"{"ok":true,"url":"claude://code/new?prompt=x","terminal_script":"/h/briefs/task-5.command","brief_path":"/h/briefs/task-5.md","title":"T","folder":null}"#
        #endif
        let engine = try commands(output: good)
        let outcome = await engine.startBrief(StartTarget(kind: .task, id: 5))
        XCTAssertEqual(try loggedArguments(), ["start-brief", "task", "5", "--json"])
        guard case .success(let plan) = outcome else { return XCTFail("expected success") }
        XCTAssertNil(plan.folder)

        let bad = try commands(output: #"{"ok":true,"url":"https://evil.example","terminal_script":"/h/briefs/a.command","brief_path":"/h/a.md"}"#)
        let refused = await bad.startBrief(StartTarget(kind: .task, id: 5))
        XCTAssertEqual(refused, .failure("Woozy Todo’s background helper gave an answer that couldn’t be used, so nothing was opened."))
    }
}
