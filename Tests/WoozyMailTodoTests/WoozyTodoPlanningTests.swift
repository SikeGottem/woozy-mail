// Checks the exact engine calls behind the catch-up pass (update-task with a day, a section or no date) and a task dropped on the calendar (block-time), the plain words for a busy slot, and the database store's one-change move; all with a fake runner or a temp database.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo
@testable import WoozyTodoCore

private let fakeEngine: String = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-todo-planning-tests-woozyctl")
    FileManager.default.createFile(atPath: url.path, contents: Data())
    return url.path
}()

@Test func aMoveToADayGivesItsSourceAndNeverAStatus() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"c-7"}"#, stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, environment: ["WOOZY_TODO_DB": "/tmp/x.db"], woozyctlPath: fakeEngine)
    #expect(try await bridge.reschedule(id: 12, day: "2026-11-27", section: "this_week", clearsTime: false) == "c-7")
    let call = try #require(runner.calls.first)
    #expect(call.arguments == [fakeEngine, "--json", "update-task", "12", "--due-date=2026-11-27", "--due-source=Picked in Woozy Mail's catch-up.",
                               "--section=this_week", "--note=Moved in Woozy Mail's catch-up."])
    #expect(!call.arguments.contains { $0.hasPrefix("--status") || $0 == "complete-task" })
}

@Test func noDateClearsTheDayAndItsTimeAndTodayCanDropAGoneTime() {
    #expect(WoozyTodoBridge.rescheduleArguments(id: 3, day: nil, section: nil)
        == ["update-task", "3", "--due-date=", "--due-time=", "--note=Moved in Woozy Mail's catch-up."])
    #expect(WoozyTodoBridge.rescheduleArguments(id: 3, day: "2026-11-26", section: nil, clearsTime: true)
        == ["update-task", "3", "--due-date=2026-11-26", "--due-source=Picked in Woozy Mail's catch-up.", "--due-time=", "--note=Moved in Woozy Mail's catch-up."])
}

@Test func aDropBlocksTheTaskWithSydneyTimesAndNoOverlap() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"b-1"}"#, stderr: "") }
    let bridge = WoozyTodoBridge(runner: runner, woozyctlPath: fakeEngine)
    let start = try #require(ISO8601DateFormatter().date(from: "2026-11-27T03:00:00Z"))
    #expect(bridge.canBlockTime)
    #expect(try await bridge.blockTime(id: 904, start: start, end: start.addingTimeInterval(2700)) == "b-1")
    let call = try #require(runner.calls.first)
    #expect(call.arguments == [fakeEngine, "--json", "block-time", "--start=2026-11-27T14:00:00+11:00", "--end=2026-11-27T14:45:00+11:00",
                               "--task-id=904", "--note=Dragged onto the calendar in Woozy Mail."])
    #expect(!call.arguments.contains("--allow-overlap"))
}

@Test func aBusySlotIsSaidPlainlyAndNothingToUndoIsAnError() async throws {
    let busy = FakeRunner { _ in
        ShellResult(status: 0, stdout: #"{"ok":false,"refused":"That slot overlaps busy events. Pass allow_overlap only if Ethan wants it anyway."}"#, stderr: "")
    }
    let start = Date(timeIntervalSince1970: 1_900_000_000)
    let said = await message { _ = try await WoozyTodoBridge(runner: busy, woozyctlPath: fakeEngine).blockTime(id: 1, start: start, end: start + 1800) }
    #expect(said == "That time is already taken. Drop it somewhere free.")
    let silent = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true}"#, stderr: "") }
    #expect(await message { _ = try await WoozyTodoBridge(runner: silent, woozyctlPath: fakeEngine).blockTime(id: 1, start: start, end: start + 1800) } != nil)
}

@Test func thePileComesFromLaterWithoutAnythingHeldUpOrAlreadyAskedAbout() throws {
    func row(_ id: Int, _ title: String, _ more: String = "", days: Int = 23) -> String {
        #"{"kind":"task","id":\#(id),"title":"\#(title)","status":"todo","section":"this_week","due_date":null,"untouched_days":\#(days)\#(more)}"#
    }
    let later = [row(1, "Loose", #","waits_on":null,"parent_id":null,"blocked_reason":null"#), row(2, "Waits", #","waits_on":"Loose""#), row(3, "Subtask", #","parent_id":1"#), row(4, "Has steps", #","subtasks":[{"id":3}]"#),
                 row(5, "Repeats", #","recurring":"weekly""#), row(6, "Asked"), row(7, "Oldest", days: 30), row(8, "Stuck", #","blocked_reason":"No key""#)]
    let plan = """
    {"lanes":{"today":[],"later":[\(later.joined(separator: ","))]},
     "pending_confirmations":[{"id":"cfm_1","tool":"cancel_task","summary":"Cancel task “Asked”. Agent’s reason: Dropped"},
                              {"id":"cfm_2","tool":"complete_task","summary":"Mark task “Loose” as done. Agent’s note: x"}]}
    """
    let pile = try WoozyTodoBridge.readDay(Data(plan.utf8)).pile
    #expect(pile.map(\.id) == [7, 1])
    #expect(pile.first { $0.id == 1 }?.untouchedDays == 23)
}

@Test func droppingAsksTheEngineAsThisAppAndAParkedAnswerIsNotAFailure() async throws {
    let parked = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":false,"needs_ethan":true,"confirmation_id":"cfm_1"}"#, stderr: "") }
    #expect(try await WoozyTodoBridge(runner: parked, woozyctlPath: fakeEngine).drop(id: 12) == .waitsForYes)
    let call = try #require(parked.calls.first)
    #expect(call.arguments == [fakeEngine, "--json", "cancel-task", "12", "--confirmed-by-ethan", "--reason=Dropped in Woozy Mail's Clear the pile."])
    #expect(call.environment?["WOOZY_TODO_ACTOR"] == "woozy-mail", "never the panel's name, which would skip the yes")

    let done = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"c-9"}"#, stderr: "") }
    #expect(try await WoozyTodoBridge(runner: done, woozyctlPath: fakeEngine).drop(id: 12) == .dropped(changeID: "c-9"))
    let refused = FakeRunner { _ in ShellResult(status: 1, stdout: #"{"ok":false,"refused":"Task 12 is not open."}"#, stderr: "") }
    #expect(await message { _ = try await WoozyTodoBridge(runner: refused, woozyctlPath: fakeEngine).drop(id: 12) } == "Woozy Todo said: Task 12 is not open.")
}

@Test func ideasGoThroughTheEnginesOwnIdeaCommand() async throws {
    let runner = FakeRunner { _ in ShellResult(status: 0, stdout: #"{"ok":true,"change_id":"c-3"}"#, stderr: "") }
    #expect(try await WoozyTodoBridge(runner: runner, woozyctlPath: fakeEngine).moveToIdeas(id: 4) == "c-3")
    #expect(runner.calls.first?.arguments == [fakeEngine, "--json", "set-idea", "--id=4", "--on"])
}

@Test func theLaneCarriesSectionAndEstimate() throws {
    let plan = #"{"lanes":{"today":[{"kind":"task","id":5,"title":"Proof","due_date":"2026-11-24","section":"today","estimated_minutes":45},{"kind":"task","id":6,"title":"No size","estimated_minutes":0}]}}"#
    let day = try WoozyTodoBridge.readDay(Data(plan.utf8))
    #expect(day.tasks[0].section == "today")
    #expect(day.tasks[0].estimatedMinutes == 45)
    #expect(day.tasks[1].estimatedMinutes == nil, "a zero estimate is no estimate")
}

@Suite struct DatabaseCatchUpTests {
    let temp = TempTasks()

    @Test func aMoveSetsDaySectionAndTimeInOneChangeAndUndoPutsAllBack() async throws {
        let store = temp.store()
        try await store.start()
        let made = try await store.add(title: "Book the dentist")
        let connection = try temp.bar.connect(readOnly: false)
        try connection.run("UPDATE tasks SET due_date = '2026-11-20', due_time = '09:00', section = 'today' WHERE id = ?", [.int(Int64(made.id))])
        let change = try #require(try await store.reschedule(id: made.id, day: "2026-12-03", section: "this_week", clearsTime: true))
        #expect(try temp.texts("SELECT due_date || '|' || COALESCE(due_time, '-') || '|' || section || '|' || status FROM tasks WHERE id = \(made.id)")
            == ["2026-12-03|-|this_week|todo"])
        try await store.undo(changeID: change)
        #expect(try temp.texts("SELECT due_date || '|' || due_time || '|' || section FROM tasks WHERE id = \(made.id)") == ["2026-11-20|09:00|today"])
        #expect(await message { _ = try await store.reschedule(id: made.id, day: nil, section: "nowhere", clearsTime: false) } != nil)
        #expect(!store.canBlockTime, "the database alone has no calendar")
    }
}
