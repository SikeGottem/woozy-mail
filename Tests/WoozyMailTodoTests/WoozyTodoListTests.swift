// Checks reading Woozy Todo's Today lane from its state file, and the exact engine calls a tick and a typed task make.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo

private let fakeEngine: String = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-list-tests-woozyctl")
    FileManager.default.createFile(atPath: url.path, contents: Data())
    return url.path
}()

private let plan = """
{"schema_version": 3, "generated_at": "2026-11-26T14:05:09+11:00",
 "lanes": {"today": [
   {"kind": "task", "id": 437, "title": "plan the trip itnerary", "status": "in_progress", "priority": "medium", "due_date": null, "project": null},
   {"kind": "task", "id": 439, "title": " water the plants ", "status": "todo", "due_date": "2026-11-26", "due_time": "18:30", "minutes_late": 0, "project": "Home"},
   {"kind": "deadline", "id": 12, "title": "Census date", "due_date": "2026-11-26"},
   {"kind": "task", "id": 440, "title": "   "},
   {"kind": "task", "title": "no id"}
 ], "waiting": [{"kind": "task", "id": 500, "title": "Waiting on Nadia"}], "later": [], "later_count": 0}}
"""

@Test func theTodayLaneIsReadInItsOwnOrderWithoutDeadlinesOrBlankRows() throws {
    let day = try WoozyTodoBridge.readDay(Data(plan.utf8))
    #expect(day.tasks.map(\.id) == [437, 439])
    #expect(day.tasks[0] == TodoItem(id: 437, title: "plan the trip itnerary", inProgress: true))
    #expect(day.tasks[1] == TodoItem(id: 439, title: "water the plants", dueDate: "2026-11-26", dueTime: "18:30", minutesLate: 0, project: "Home"))
    #expect(day.asOf == ISO8601DateFormatter().date(from: "2026-11-26T03:05:09Z"))
}

@Test func aPlanWithNoLanesIsAnEmptyDayAndRubbishIsAnError() throws {
    #expect(try WoozyTodoBridge.readDay(Data(#"{"generated_at": "2026-11-26T14:05:09.250+11:00"}"#.utf8)).tasks.isEmpty)
    #expect(try WoozyTodoBridge.readDay(Data(#"{"generated_at": "2026-11-26T14:05:09.250+11:00"}"#.utf8)).asOf != nil, "fractions of a second are read")
    #expect(throws: MailError.self) { try WoozyTodoBridge.readDay(Data("not json".utf8)) }
}

@Test func theListIsReadFromWoozyTodosHomeAndAMissingFileSaysSo() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-list-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: "{}", stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_HOME": home.path], woozyctlPath: fakeEngine)
    let statePath = WoozyTodoBridge.stateFile(environment: ["WOOZY_TODO_HOME": home.path])
    #expect(statePath.replacingOccurrences(of: "\\", with: "/") == home.appendingPathComponent("state.json").path.replacingOccurrences(of: "\\", with: "/"))
    #expect(WoozyTodoBridge.stateFile(environment: [:]).replacingOccurrences(of: "\\", with: "/").hasSuffix("/.woozy-todo/state.json"))
    await #expect(throws: MailError.self) { try await bridge.today() }
    try Data(plan.utf8).write(to: home.appendingPathComponent("state.json"))
    #expect(try await bridge.today().tasks.count == 2)
    #expect(runner.calls.isEmpty, "reading runs nothing")
}

@Test func aTickTellsTheEngineAlexConfirmedItAndHandsBackTheChange() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"c-91","task":{"id":439}}"#, stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_DB": "/tmp/x.db"], woozyctlPath: fakeEngine)
    #expect(try await bridge.complete(id: 439) == "c-91")
    let call = try #require(runner.calls.first)
    #expect(call.arguments == [fakeEngine, "--json", "complete-task", "439", "--confirmed-by-ethan", "--note=Ticked in Woozy Mail's task list."])
    #expect(call.environment?["WOOZY_TODO_ACTOR"] == "woozy-mail")
    try await bridge.undo(changeID: "c-91")
    #expect(runner.calls.last?.arguments == [fakeEngine, "--json", "undo-change", "--", "c-91"])
}

@Test func aTypedTaskGoesInTodayAsOneArgumentAfterTheDashes() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"c-92","task":{"id":77,"title":"--buy milk"}}"#, stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_DB": "/tmp/x.db"], woozyctlPath: fakeEngine)
    #expect(try await bridge.add(title: "--buy milk\nand eggs") == CreatedTask(id: 77, title: "--buy milk", changeID: "c-92"))
    #expect(runner.calls.first?.arguments == [fakeEngine, "--json", "add-task", "--section=today", "--note=Typed in Woozy Mail's task list.", "--", "--buy milk and eggs"])
}

@Test func aRefusalFromTheEngineIsSaidInPlainWords() async {
    let runner = FakeRunner { _ in ShellResult(status: 1, stdout: #"{"ok":false,"refused":"Task #439 has 2 open subtasks: #441 a, #442 b."}"#, stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_DB": "/tmp/x.db"], woozyctlPath: fakeEngine)
    do {
        _ = try await bridge.complete(id: 439)
        Issue.record("it should have refused")
    } catch {
        #expect((error as? MailError)?.message == "Woozy Todo said: Task #439 has 2 open subtasks: #441 a, #442 b.")
    }
}

@Test func stateFileReadsAreCachedUntilFileChangesAndTimeParsesBothFormats() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let file = home.appendingPathComponent("state.json")
    try Data(plan.utf8).write(to: file, options: .atomic)

    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: "{}", stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_HOME": home.path], woozyctlPath: fakeEngine)

    let first = try await bridge.today()
    let second = try await bridge.today()
    let third = try await bridge.today()
    #expect(first == second && second == third)
    #expect(bridge.stateCache.readCount == 1, "unchanged state.json polls should skip re-reading and re-parsing JSON")

    // Atomic rewrite updates inode/mtime/content and invalidates the cache.
    let updatedPlan = #"{"schema_version":3,"generated_at":"2026-11-26T14:10:00.500+11:00","lanes":{"today":[{"kind":"task","id":900,"title":"Fresh task","status":"todo"}]}}"#
    try Data(updatedPlan.utf8).write(to: file, options: .atomic)
    let refreshed = try await bridge.today()
    #expect(refreshed.tasks.map(\.id) == [900])
    #expect(bridge.stateCache.readCount == 2)

    // Removing the file clears cache and reports missing cleanly.
    try FileManager.default.removeItem(at: file)
    await #expect(throws: MailError.self) { _ = try await bridge.today() }

    // Cached ISO8601 parsing parity for whole and fractional timestamps.
    let whole = WoozyTodoBridge.time("2026-11-26T14:05:09+11:00")
    let fractional = WoozyTodoBridge.time("2026-11-26T14:05:09.250+11:00")
    #expect(whole == ISO8601DateFormatter().date(from: "2026-11-26T03:05:09Z"))
    #expect(fractional?.timeIntervalSince(whole!) == 0.25)
    #expect(WoozyTodoBridge.time("not-a-timestamp") == nil)
}
