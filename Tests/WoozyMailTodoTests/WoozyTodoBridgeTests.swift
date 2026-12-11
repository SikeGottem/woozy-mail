// Checks the Woozy Todo bridge: exact woozyctl arguments, refusals turned into plain errors, and one run of the real engine against a temp database.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo

final class FakeRunner: CommandRunning, @unchecked Sendable {
    struct Call { var executable: String; var arguments: [String]; var environment: [String: String]? }
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable ([String]) -> ShellResult
    init(_ handler: @escaping @Sendable ([String]) -> ShellResult) { self.handler = handler }
    var calls: [Call] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(Call(executable: executable, arguments: arguments, environment: environment)) }
        return handler(arguments)
    }
}

/// An existing file to stand in for woozyctl, so the bridge's "is it installed" check passes while the fake runner answers.
private let fakeWoozyctl: String = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-tests-woozyctl")
    FileManager.default.createFile(atPath: url.path, contents: Data())
    return url.path
}()

private func fixedNow() -> Date { ISO8601DateFormatter().date(from: "2026-11-26T03:00:00Z")! }  // Thu 26 Nov, 2 pm Sydney

private func bridge(_ runner: FakeRunner) -> WoozyTodoBridge {
    WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_DB": "/tmp/x.db"], woozyctlPath: fakeWoozyctl, now: { fixedNow() })
}

@Test func addTaskWithDeadlinePassesEveryValueAsOneArgument() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"task":{"id":42,"title":"Send Nadia the drafts"}}"#, stderr: "") }
    let task = NewTask(title: "Send Nadia the drafts", project: "Juniper", priority: .high,
                       deadline: BriefDeadline(date: "2026-11-27", time: "17:00", quote: "by Friday 27 November"),
                       threadURL: URL(string: "https://mail.google.com/mail/u/?authuser=a@example.test#inbox/abc"), senderLine: "Nadia (Juniper)")
    let created = try await bridge(runner).addTask(task)
    #expect(created == CreatedTask(id: 42, title: "Send Nadia the drafts"))
    let call = try #require(runner.calls.first)
    #if os(Windows)
    #expect(!call.executable.isEmpty && call.executable.lowercased().hasSuffix(".exe"))
    #else
    #expect(call.executable == "/usr/bin/python3")
    #endif
    #expect(call.arguments == [
        fakeWoozyctl, "--json", "add-task", "--section=this_week", "--priority=high",
        "--due-date=2026-11-27", "--due-time=17:00", "--due-source=Email from Nadia (Juniper): \"by Friday 27 November\"",
        "--description=Source: email from Nadia (Juniper)\nEmail: https://mail.google.com/mail/u/?authuser=a@example.test#inbox/abc",
        "--project=Juniper", "--note=Made from an email in Woozy Mail.", "--", "Send Nadia the drafts",
    ])
    #expect(call.environment?["WOOZY_TODO_ACTOR"] == "woozy-mail")
    #expect(call.environment?["WOOZY_TODO_DB"] == "/tmp/x.db")
}

@Test func noDeadlineMeansNoDueDateAndADashTitleStaysATitle() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"task":{"id":7,"title":"--rm everything"}}"#, stderr: "") }
    _ = try await bridge(runner).addTask(NewTask(title: "--rm everything\nsecond line"))
    let arguments = try #require(runner.calls.first?.arguments)
    #expect(!arguments.contains { $0.hasPrefix("--due") })
    #expect(arguments.suffix(2) == ["--", "--rm everything second line"])
    #expect(arguments.contains("--section=this_week"))
}

@Test func dueTodayGoesInToday() {
    #expect(WoozyTodoBridge.section(for: BriefDeadline(date: "2026-11-26", quote: "today"), today: "2026-11-26") == "today")
    #expect(WoozyTodoBridge.section(for: BriefDeadline(date: "2026-11-25", quote: "yesterday"), today: "2026-11-26") == "today")
    #expect(WoozyTodoBridge.section(for: BriefDeadline(date: "2026-12-01", quote: "1 Dec"), today: "2026-11-26") == "this_week")
    #expect(WoozyTodoBridge.section(for: nil, today: "2026-11-26") == "this_week")
}

@Test func completeTaskCarriesTheConfirmationAndANote() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"task":{"id":9}}"#, stderr: "") }
    try await bridge(runner).completeTask(id: 9)
    let arguments = try #require(runner.calls.first?.arguments)
    #expect(arguments == [fakeWoozyctl, "--json", "complete-task", "9", "--confirmed-by-ethan",
                          "--note=Clicked Mark done in Woozy Mail after replying to the email."])
}

@Test func refusalsBecomePlainErrors() async {
    let duplicate = FakeRunner { _ in ShellResult(status: 2, stdout: #"{"ok":false,"refused":"Open task #431 already has this title.","already_task_id":431}"#, stderr: "") }
    await #expect(throws: MailError("Woozy Todo said: Open task #431 already has this title.")) {
        _ = try await bridge(duplicate).addTask(NewTask(title: "Same"))
    }
    let parked = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"needs_ethan":true,"confirmation_id":"c1"}"#, stderr: "") }
    await #expect(throws: MailError("Woozy Todo parked this for your approval in its panel. Nothing changed yet.")) {
        try await bridge(parked).completeTask(id: 1)
    }
    let crashed = FakeRunner { _ in ShellResult(status: 1, stdout: "", stderr: "Traceback\nsqlite3.OperationalError: database is locked") }
    await #expect(throws: MailError("Woozy Todo failed: sqlite3.OperationalError: database is locked")) {
        _ = try await bridge(crashed).addTask(NewTask(title: "x"))
    }
    let noTask = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true}"#, stderr: "") }
    await #expect(throws: MailError.self) { _ = try await bridge(noTask).addTask(NewTask(title: "x")) }
}

@Test func projectsAndAvailabilityAreReadOnlyCalls() async {
    let runner = FakeRunner { arguments in
        if arguments.contains("get-state") { return ShellResult(status: 0, stdout: #"{"projects":["Fernhill","Juniper",""]}"#, stderr: "") }
        return ShellResult(status: 0, stdout: #"{"tasks":[]}"#, stderr: "")
    }
    let todo = bridge(runner)
    #expect(await todo.projects() == ["Fernhill", "Juniper"])
    #expect(await todo.isAvailable())
    #expect(runner.calls.map { Array($0.arguments.dropFirst(2)) } == [["get-state", "--no-network"], ["list-tasks"]])
    let missing = WoozyTodoBridge(runner: runner, woozyctlPath: "/nonexistent/woozyctl")
    #expect(await missing.isAvailable() == false)
    #expect(await missing.projects() == [])
}

/// Runs the real engine (add-task and complete-task), only ever against a database and home made in a temp folder for this test.
/// Off unless WOOZY_MAIL_TODO_ENGINE_TEST=1 is set by Alex, and skipped when Woozy Todo isn't on this Mac.
@Test(.enabled(if: ProcessInfo.processInfo.environment["WOOZY_MAIL_TODO_ENGINE_TEST"] == "1"
               && FileManager.default.fileExists(atPath: WoozyTodoBridge.defaultWoozyctl())))
func realEngineAgainstATempDatabase() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let db = folder.appendingPathComponent("woozy.db").path
    let environment = [
        "WOOZY_TODO_DB": db,
        "WOOZY_TODO_HOME": folder.appendingPathComponent("home").path,
        "WOOZY_TODO_GOG": folder.appendingPathComponent("no-gog").path,
        "WOOZY_TODO_GH": folder.appendingPathComponent("no-gh").path,
    ]
    let script = WoozyTodoBridge.defaultWoozyctl()
    let initResult = try await ProcessRunner().run("/usr/bin/python3", [script, "--json", "init-db"], stdin: nil, environment: environment, timeout: 60)
    let initObject = try JSONSerialization.jsonObject(with: Data(initResult.stdout.utf8)) as? [String: Any]
    // Nothing below runs unless the engine itself says it is using the temp database.
    try #require((initObject?["db_path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == URL(fileURLWithPath: db).resolvingSymlinksInPath().path)

    let todo = WoozyTodoBridge(environment: environment, now: { fixedNow() })
    #expect(await todo.isAvailable())
    let created = try await todo.addTask(NewTask(title: "Reply to the made-up test email", priority: .medium,
                                                 deadline: BriefDeadline(date: "2026-12-04", quote: "by 4 December"),
                                                 threadURL: URL(string: "https://example.test/thread/1"), senderLine: "Test Sender"))
    #expect(created.id > 0)
    #expect(created.title == "Reply to the made-up test email")
    await #expect(throws: MailError.self) { _ = try await todo.addTask(NewTask(title: "Reply to the made-up test email")) }
    try await todo.completeTask(id: created.id)
    await #expect(throws: MailError.self) { try await todo.completeTask(id: created.id) }
    #expect(await todo.projects() == [])

    let task = try await ProcessRunner().run("/usr/bin/python3", [script, "--json", "get-task", String(created.id)], stdin: nil, environment: environment, timeout: 60)
    let row = (try JSONSerialization.jsonObject(with: Data(task.stdout.utf8)) as? [String: Any])
    let fields = (row?["task"] as? [String: Any]) ?? row ?? [:]
    #expect(fields["status"] as? String == "done")
    #expect(fields["due_date"] as? String == "2026-12-04")
}
