// Checks the project half of the Woozy Todo bridge: exact woozyctl arguments, stdin for apply-plan, defensive parsing and refusals.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo

private final class StdinRunner: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(arguments: [String], stdin: String?)] = []
    private let reply: @Sendable ([String]) -> ShellResult
    init(_ reply: @escaping @Sendable ([String]) -> ShellResult) { self.reply = reply }
    var calls: [(arguments: [String], stdin: String?)] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append((arguments, stdin)) }
        return reply(arguments)
    }
}

private let ctl: String = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-projects-tests-woozyctl")
    FileManager.default.createFile(atPath: url.path, contents: Data())
    return url.path
}()

private func ok(_ json: String) -> StdinRunner { StdinRunner { _ in ShellResult(status: 0, stdout: json, stderr: "") } }
private func bridge(_ runner: StdinRunner) -> WoozyTodoBridge { WoozyTodoBridge(runner: runner, woozyctlPath: ctl) }
private func args(_ rest: [String]) -> [String] { [ctl, "--json"] + rest }

@Test func listProjectsParsesRowsAndSkipsBrokenOnes() async throws {
    let runner = ok(#"""
    {"projects":[{"id":1,"name":"Robot arm","icon":"gearshape","color":"#336699","status":"on_hold","open_count":4,"done_count":2,"now_title":"Wire motors","can_start_count":1},
    {"id":"2","name":"Plain"},{"name":"No id"},{"id":3,"name":"  "}]}
    """#)
    let list = try await bridge(runner).projects(includeArchived: true)
    #expect(runner.calls.first?.arguments == args(["list-projects", "--include-archived"]))
    #expect(list == [
        ProjectSummary(id: 1, name: "Robot arm", icon: "gearshape", color: "#336699", status: .onHold, openCount: 4, doneCount: 2, nowTitle: "Wire motors", canStartCount: 1),
        ProjectSummary(id: 2, name: "Plain"),
    ])
    let plain = ok(#"{"projects":[]}"#)
    _ = try await bridge(plain).projects(includeArchived: false)
    #expect(plain.calls.first?.arguments == args(["list-projects"]))
}

@Test func getProjectParsesStepsAndExternal() async throws {
    let runner = ok(#"""
    {"project":{"id":5,"name":"Fernhill rebrand","status":"active"},
     "steps":[{"id":10,"title":"Logo","status":"in_progress","priority":"high","due_date":"2026-12-05","due_time":null,"sort_order":0,"after":[9,"8"],"is_idea":false,"project_id":5},
              {"id":11,"title":"Ideas pile","status":"todo","is_idea":true,"project_id":5},{"id":12}],
     "external":[{"id":9,"title":"Brief","status":"done","project_name":null},{"id":8,"title":"Kickoff","status":"todo","project_name":"Studio"}]}
    """#)
    let detail = try await bridge(runner).project(id: 5)
    #expect(runner.calls.first?.arguments == args(["get-project", "--id=5"]))
    #expect(detail.project.name == "Fernhill rebrand")
    #expect(detail.steps.count == 2)
    #expect(detail.steps[0] == ProjectStep(id: 10, title: "Logo", status: .inProgress, priority: "high", dueDate: "2026-12-05", dueTime: nil, sortOrder: 0, after: [9, 8], isIdea: false, projectID: 5))
    #expect(detail.steps[1].isIdea && detail.steps[1].status == .todo && detail.steps[1].priority == "medium")
    #expect(detail.external == [ExternalStep(id: 9, title: "Brief", status: .done, projectName: nil),
                                ExternalStep(id: 8, title: "Kickoff", status: .todo, projectName: "Studio")])
}

@Test func getProjectWithoutProjectIsAnError() async {
    await #expect(throws: MailError.self) { _ = try await bridge(ok(#"{"steps":[]}"#)).project(id: 1) }
}

@Test func looseTasksReadsList() async throws {
    let runner = ok(#"{"steps":[{"id":3,"title":"Buy stamps","status":"todo","after":[]}]}"#)
    let steps = try await bridge(runner).looseTasks()
    #expect(runner.calls.first?.arguments == args(["list-loose"]))
    #expect(steps.map(\.title) == ["Buy stamps"] && steps[0].projectID == nil)
}

@Test func createProjectArgumentsAndResult() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c1","project":{"id":9,"name":"Tidepool game","status":"active"}}"#)
    let project = try await bridge(runner).createProject(name: "Tidepool game", icon: "pawprint", color: "#aabbcc", fromTask: nil)
    #expect(runner.calls.first?.arguments == args(["create-project", "--name=Tidepool game", "--icon=pawprint", "--color=#aabbcc"]))
    #expect(project.id == 9)
    let from = ok(#"{"ok":true,"project":{"id":10,"name":"Taxes"}}"#)
    _ = try await bridge(from).createProject(name: "", icon: nil, color: nil, fromTask: 44)
    #expect(from.calls.first?.arguments == args(["create-project", "--from-task=44"]))
}

@Test func updateProjectSendsOnlyGivenFields() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c2"}"#)
    let id = try await bridge(runner).updateProject(id: 3, name: nil, icon: nil, color: nil, status: .onHold)
    #expect(id == "c2")
    #expect(runner.calls.first?.arguments == args(["update-project", "--id=3", "--status=on_hold"]))
    _ = try await bridge(runner).updateProject(id: 3, name: "New", icon: "star", color: "#112233", status: .archived)
    #expect(runner.calls.last?.arguments == args(["update-project", "--id=3", "--name=New", "--icon=star", "--color=#112233", "--status=archived"]))
}

@Test func dissolveAndMoveArguments() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c3"}"#)
    #expect(try await bridge(runner).dissolveProject(id: 7) == "c3")
    _ = try await bridge(runner).moveTask(id: 5, toProject: 2)
    _ = try await bridge(runner).moveTask(id: 5, toProject: nil)
    #expect(runner.calls.map(\.arguments) == [args(["dissolve-project", "--id=7"]), args(["move-task", "--id=5", "--project-id=2"]), args(["move-task", "--id=5", "--no-project"])])
}

@Test func addStepSendsTheTitleAndEachAfterAsOneWordEach() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c4","task":{"id":77,"title":"--wire it"}}"#)
    let created = try await bridge(runner).addStep(projectID: 2, title: "--wire it\nup", after: [4, 6], idea: true)
    #expect(created == CreatedTask(id: 77, title: "--wire it", changeID: "c4"))
    #expect(runner.calls.first?.arguments == args(["add-step", "--project-id=2", "--idea", "--after=4", "--after=6", "--title=--wire it up"]))
    let bare = ok(#"{"ok":true,"task":{"id":1,"title":"x"}}"#)
    _ = try await bridge(bare).addStep(projectID: nil, title: "x", after: [], idea: false)
    #expect(bare.calls.first?.arguments == args(["add-step", "--title=x"]))
}

@Test func dependencyStatusIdeaRenameReorderArguments() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c5"}"#)
    let b = bridge(runner)
    _ = try await b.addDependency(task: 2, after: 1)
    _ = try await b.removeDependency(task: 2, after: 1)
    _ = try await b.setStatus(task: 2, status: .inProgress)
    _ = try await b.setStatus(task: 2, status: .todo)
    _ = try await b.setStatus(task: 2, status: .done)
    _ = try await b.setIdea(task: 2, idea: true)
    _ = try await b.setIdea(task: 2, idea: false)
    _ = try await b.rename(task: 2, title: "New name")
    _ = try await b.reorder(ids: [4, 1, 7])
    #expect(runner.calls.map(\.arguments) == [
        args(["add-dependency", "--task=2", "--after=1"]),
        args(["remove-dependency", "--task=2", "--after=1"]),
        args(["update-task", "2", "--status=in_progress"]),
        args(["update-task", "2", "--status=todo"]),
        args(["complete-task", "2", "--confirmed-by-ethan", "--note=Marked done in Woozy Mail's Tasks screen."]),
        args(["set-idea", "--id=2", "--on"]),
        args(["set-idea", "--id=2", "--off"]),
        args(["update-task", "2", "--title=New name"]),
        args(["reorder", "--ids=4,1,7"]),
    ])
}

@Test func skippedStatusIsRefusedWithoutRunningAnything() async {
    let runner = ok("{}")
    await #expect(throws: MailError.self) { _ = try await bridge(runner).setStatus(task: 1, status: .skipped) }
    #expect(runner.calls.isEmpty)
}

@Test func applyPlanSendsJSONOnStdin() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c6"}"#)
    let id = try await bridge(runner).applyPlan(add: [StepLink(task: 3, after: 1)], remove: [StepLink(task: 4, after: 2)], order: [1, 3, 4])
    #expect(id == "c6")
    let call = try #require(runner.calls.first)
    #expect(call.arguments == args(["apply-plan", "--json-input", "-"]))
    let sent = try #require(call.stdin?.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])
    #expect(sent["add"] as? [[Int]] == [[3, 1]])
    #expect(sent["remove"] as? [[Int]] == [[4, 2]])
    #expect(sent["order"] as? [Int] == [1, 3, 4])
}

@Test func refusalsBecomeTheEnginesSentence() async {
    let runner = StdinRunner { _ in ShellResult(status: 1, stdout: #"{"ok":false,"error":"That would make a loop: 1 already waits on 2."}"#, stderr: "") }
    do {
        _ = try await bridge(runner).addDependency(task: 2, after: 1)
        Issue.record("expected a refusal")
    } catch let error as MailError {
        #expect(error.message.contains("That would make a loop: 1 already waits on 2."))
    } catch { Issue.record("wrong error \(error)") }
}

@Test func undoUsesUndoChange() async throws {
    let runner = ok(#"{"ok":true}"#)
    try await bridge(runner).undo(changeID: "c9")
    #expect(runner.calls.first?.arguments == args(["undo-change", "--", "c9"]))
}

@Test func cancelledReadsAsSkippedAndUnknownStatusesAreDropped() async throws {
    let runner = ok(#"""
    {"project":{"id":5,"name":"Fernhill rebrand","status":"active"},
     "steps":[{"id":10,"title":"Logo","status":"cancelled","after":[9]},{"id":11,"title":"Odd","status":"exploded"},{"id":12,"title":"No status"}],
     "external":[{"id":9,"title":"Brief","status":"cancelled"},{"id":8,"title":"Odd","status":"exploded"}]}
    """#)
    let detail = try await bridge(runner).project(id: 5)
    #expect(detail.steps.map(\.id) == [10, 12])
    #expect(detail.steps[0].status == .skipped && !detail.steps[0].isOpen)
    #expect(detail.steps[1].status == .todo)
    #expect(detail.external == [ExternalStep(id: 9, title: "Brief", status: .skipped)])
}

@Test func theEnginesRefusedKeyIsReadToo() async {
    let runner = StdinRunner { _ in ShellResult(status: 2, stdout: #"{"ok":false,"refused":"Task #1 is done, not open."}"#, stderr: "") }
    do {
        _ = try await bridge(runner).setStatus(task: 1, status: .todo)
        Issue.record("expected a refusal")
    } catch let error as MailError {
        #expect(error.message == "Woozy Todo said: Task #1 is done, not open.")
    } catch { Issue.record("wrong error \(error)") }
}

@Test func anOlderEngineWithoutProjectCommandsSaysSo() async {
    let runner = StdinRunner { _ in
        ShellResult(status: 2, stdout: "", stderr: "usage: woozyctl ...\nwoozyctl: error: argument command: invalid choice: 'list-projects' (choose from 'get-state', 'replan')")
    }
    do {
        _ = try await bridge(runner).projects(includeArchived: false)
        Issue.record("expected an error")
    } catch let error as MailError {
        #expect(error.message.contains("older than Woozy Mail"))
    } catch { Issue.record("wrong error \(error)") }
}

@Test func settingADueDaySendsItsSourceAndClearingSendsEmptyDayAndTime() async throws {
    let runner = ok(#"{"ok":true,"change_id":"c9"}"#)
    let b = bridge(runner)
    #expect(try await b.setDue(task: 7, day: "2026-12-11") == "c9")
    _ = try await b.setDue(task: 7, day: nil)
    #expect(runner.calls.map(\.arguments) == [
        args(["update-task", "7", "--due-date=2026-12-11", "--due-source=Set in Woozy Mail's Tasks screen."]),
        args(["update-task", "7", "--due-date=", "--due-time="]),
    ])
}

@Test func aRepeatingTasksRefusalToLoseItsDateComesBackInTheEnginesWords() async {
    let words = "A repeating task needs a due date. Pass due_date for the next one, or stop the repeat first (recurring set to an empty string)."
    let runner = StdinRunner { _ in ShellResult(status: 2, stdout: "{\"ok\":false,\"refused\":\"\(words)\"}", stderr: "") }
    do {
        _ = try await bridge(runner).setDue(task: 7, day: nil)
        Issue.record("expected a refusal")
    } catch let error as MailError {
        #expect(error.message == "Woozy Todo said: \(words)")
    } catch { Issue.record("wrong error \(error)") }
}
