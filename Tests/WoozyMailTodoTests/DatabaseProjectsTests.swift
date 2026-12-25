// Tests the shared task database store behind the Tasks screen, Today list and Make task: every protocol method, loop refusal, Undo of each write and its refusal after an outside change, the bar seeing Mail's steps and Mail seeing the bar's tasks. Every database is new in a temp folder.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo
@testable import WoozyTodoCore

/// A new database and app folder in a temp folder. Never the real ones.
struct TempTasks {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("db-projects-\(UUID().uuidString)", isDirectory: true)
    var databaseURL: URL { folder.appendingPathComponent("woozy.db") }
    var home: URL { folder.appendingPathComponent("home", isDirectory: true) }
    var bar: TodoDatabase { TodoDatabase(url: databaseURL, busyTimeoutMilliseconds: 2000) }

    func store(now: @escaping @Sendable () -> Date = { Date() }) -> DatabaseProjects {
        DatabaseProjects(database: databaseURL, home: home, mayCreate: true, now: now)
    }

    func writeOldFile(_ json: String) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: home.appendingPathComponent("tasks.json"))
    }

    func homeFiles() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []).sorted() }

    func count(_ sql: String) throws -> Int {
        let connection = try bar.connect(readOnly: true)
        return Int(try connection.rows(sql) { $0.int(0) }.first ?? -1)
    }

    func texts(_ sql: String) throws -> [String] {
        try bar.connect(readOnly: true).rows(sql) { $0.text(0) ?? "" }
    }
}

func message(_ body: () async throws -> Void) async -> String? {
    do { try await body(); return nil } catch { return (error as? MailError)?.message ?? "\(error)" }
}

@Suite struct DatabaseProjectsTests {
    let temp = TempTasks()
    let store: DatabaseProjects

    init() { store = temp.store() }

    /// Robot arm: Pick the servos, Order parts after it, First reach test after that.
    func robotArm() async throws -> (project: Int, pick: Int, order: Int, reach: Int) {
        let project = try await store.createProject(name: "Robot arm", icon: "cpu", color: "#0070E0", fromTask: nil)
        let pick = try await store.addStep(projectID: project.id, title: "Pick the servos", after: [], idea: false)
        let order = try await store.addStep(projectID: project.id, title: "Order parts", after: [pick.id], idea: false)
        let reach = try await store.addStep(projectID: project.id, title: "First reach test", after: [order.id], idea: false)
        return (project.id, pick.id, order.id, reach.id)
    }

    // MARK: Reading

    @Test func thePileIsWhatHasSatUndatedAndEachWayOutUndoes() async throws {
        let ids = try await robotArm()
        let loose = try await store.addStep(projectID: nil, title: "Renew the library card", after: [], idea: false).id
        let idea = try await store.addStep(projectID: nil, title: "Voice control?", after: [], idea: true).id
        #expect(try await store.today().pile.isEmpty, "new tasks are not a pile")

        let later = Date().addingTimeInterval(10 * 86_400)
        let old = temp.store(now: { later })
        var pile = try await old.today().pile
        #expect(Set(pile.map(\.id)) == [ids.pick, loose], "not the steps waiting on another, nor the idea \(idea)")
        #expect(pile.first { $0.id == ids.pick }?.project == "Robot arm")
        #expect((9...11).contains(pile.first?.untouchedDays ?? 0))

        guard case .dropped(let dropID?) = try await old.drop(id: loose) else { Issue.record("no change to undo"); return }
        #expect(try temp.texts("SELECT status FROM tasks WHERE id = \(loose)") == ["skipped"], "kept, never deleted")
        #expect(try await old.today().pile.map(\.id) == [ids.pick])
        try await old.undo(changeID: dropID)
        pile = try await old.today().pile
        #expect(Set(pile.map(\.id)) == [ids.pick, loose], "Undo puts it back as it was, untouched")

        let ideaChange = try #require(try await old.moveToIdeas(id: loose))
        #expect(try temp.texts("SELECT section FROM tasks WHERE id = \(loose)") == ["someday"])
        #expect(try await old.today().pile.map(\.id) == [ids.pick])
        try await old.undo(changeID: ideaChange)
        #expect(try await old.today().pile.count == 2)
    }

    @Test func aNewDatabaseIsMadeAndReadsEmpty() async throws {
        #expect(try await store.projects(includeArchived: true).isEmpty)
        #expect(try await store.looseTasks().isEmpty)
        #expect(try await store.today().tasks.isEmpty)
        #expect(FileManager.default.fileExists(atPath: temp.databaseURL.path))
    }

    @Test func withoutLeaveToMakeItAMissingDatabaseIsSaidPlainly() async throws {
        let other = DatabaseProjects(database: temp.folder.appendingPathComponent("none.db"), home: temp.home, mayCreate: false)
        let why = await message { _ = try await other.projects(includeArchived: false) }
        #expect(why?.hasPrefix("Your task list isn't there yet") == true)
        #expect(!FileManager.default.fileExists(atPath: temp.folder.appendingPathComponent("none.db").path))
        #expect(await other.isAvailable() == false)
    }

    @Test func aProjectReadsWithItsStepsAndCounts() async throws {
        let arm = try await robotArm()
        let detail = try await store.project(id: arm.project)
        #expect(detail.project.name == "Robot arm" && detail.project.icon == "cpu" && detail.project.color == "#0070E0")
        #expect(detail.steps.map(\.title) == ["Pick the servos", "Order parts", "First reach test"])
        #expect(detail.steps.map(\.after) == [[], [arm.pick], [arm.order]])
        #expect(detail.project.openCount == 3)
        #expect(detail.project.canStartCount == 1)
        #expect(try await store.projects(includeArchived: false).first == detail.project)
    }

    @Test func projectsListActiveFirstAndHideArchived() async throws {
        let tide = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        let arm = try await store.createProject(name: "Robot arm", icon: nil, color: nil, fromTask: nil)
        let shelves = try await store.createProject(name: "Kitchen shelves", icon: nil, color: nil, fromTask: nil)
        _ = try await store.updateProject(id: shelves.id, name: nil, icon: nil, color: nil, status: .onHold)
        _ = try await store.updateProject(id: tide.id, name: nil, icon: nil, color: nil, status: .archived)
        #expect(try await store.projects(includeArchived: false).map(\.name) == ["Robot arm", "Kitchen shelves"])
        #expect(try await store.projects(includeArchived: true).map(\.id) == [arm.id, shelves.id, tide.id])
    }

    @Test func externalStepsAreListed() async throws {
        let arm = try await robotArm()
        let card = try await store.addStep(projectID: nil, title: "Renew the library card", after: [], idea: false)
        _ = try await store.addDependency(task: arm.reach, after: card.id)
        let detail = try await store.project(id: arm.project)
        #expect(detail.external == [ExternalStep(id: card.id, title: "Renew the library card", status: .todo, projectName: nil)])
    }

    // MARK: Projects

    @Test func projectNamesAreUnique() async throws {
        _ = try await store.createProject(name: "Robot arm", icon: nil, color: nil, fromTask: nil)
        let other = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        #expect(await message { _ = try await store.createProject(name: "robot arm", icon: nil, color: nil, fromTask: nil) }
                == "There is already a project called robot arm.")
        #expect(await message { _ = try await store.updateProject(id: other.id, name: "Robot Arm", icon: nil, color: nil, status: nil) }
                == "There is already a project called Robot Arm.")
        #expect(await message { _ = try await store.createProject(name: "  ", icon: nil, color: nil, fromTask: nil) } == "A project needs a name.")
    }

    @Test func createProjectFromATaskTakesItsSubtasksAsSteps() async throws {
        let task = try await store.addStep(projectID: nil, title: "Build a bird box", after: [], idea: false)
        let cut = try await store.addStep(projectID: nil, title: "Cut the panels", after: [], idea: false)
        let bar = temp.bar
        try bar.nest(taskID: Int64(cut.id), under: Int64(task.id))
        let project = try await store.createProject(name: "", icon: nil, color: nil, fromTask: task.id)
        #expect(project.name == "Build a bird box")
        #expect(try await store.looseTasks().isEmpty)
        let steps = try await store.project(id: project.id).steps
        #expect(Set(steps.map(\.id)) == [task.id, cut.id])
        #expect(steps.first { $0.id == task.id }?.after == [cut.id], "the task is the goal: it waits on its subtasks")
        #expect(try temp.count("SELECT COUNT(*) FROM tasks WHERE parent_id IS NOT NULL") == 0)
    }

    @Test func updateProjectChangesOnlyWhatIsGivenAndUndoes() async throws {
        let arm = try await robotArm()
        let change = try #require(try await store.updateProject(id: arm.project, name: "Arm", icon: nil, color: "#8850D0", status: .onHold))
        let project = try await store.project(id: arm.project).project
        #expect(project.name == "Arm" && project.icon == "cpu" && project.color == "#8850D0" && project.status == .onHold)
        #expect(try await store.updateProject(id: arm.project, name: "Arm", icon: nil, color: nil, status: nil) == nil, "nothing changed")
        try await store.undo(changeID: change)
        let back = try await store.project(id: arm.project).project
        #expect(back.name == "Robot arm" && back.color == "#0070E0" && back.status == .active)
    }

    @Test func dissolveSendsOpenStepsBackAndUndoRestores() async throws {
        let arm = try await robotArm()
        _ = try await store.setStatus(task: arm.pick, status: .done)
        let change = try #require(try await store.dissolveProject(id: arm.project))
        #expect(try await store.looseTasks().map(\.id) == [arm.order, arm.reach])
        #expect(try await store.looseTasks().map(\.after) == [[arm.pick], [arm.order]])
        #expect(try await store.projects(includeArchived: false).isEmpty)
        #expect(try await store.project(id: arm.project).steps.map(\.id) == [arm.pick])
        try await store.undo(changeID: change)
        #expect(try await store.looseTasks().isEmpty)
        #expect(try await store.project(id: arm.project).steps.count == 3)
        #expect(try await store.project(id: arm.project).project.status == .active)
    }

    // MARK: Steps

    @Test func addStepAndIdeas() async throws {
        let arm = try await robotArm()
        let idea = try await store.addStep(projectID: arm.project, title: "  Mount a camera ", after: [], idea: true)
        #expect(idea.title == "Mount a camera")
        let detail = try await store.project(id: arm.project)
        #expect(detail.steps.last?.isIdea == true)
        #expect(detail.project.openCount == 3, "ideas are left out of the counts")
        #expect(await message { _ = try await store.addStep(projectID: 99, title: "Lost", after: [], idea: false) }
                == "That project isn't there any more. Refresh and try again.")
        #expect(await message { _ = try await store.addStep(projectID: arm.project, title: " ", after: [], idea: false) } == "A step needs a title.")
        #expect(await message { _ = try await store.addStep(projectID: arm.project, title: "Wire it", after: [999], idea: false) }
                == "That task isn't there any more. Refresh and try again.")
        try await store.undo(changeID: try #require(idea.changeID))
        #expect(try await store.project(id: arm.project).steps.count == 3)
        #expect(try temp.count("SELECT COUNT(*) FROM task_logs WHERE task_id = \(idea.id)") == 0, "a step taken back leaves no stray log rows")
    }

    @Test func setIdeaPlacesAndUnplaces() async throws {
        let arm = try await robotArm()
        let on = try #require(try await store.setIdea(task: arm.reach, idea: true))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.isIdea == true)
        #expect(try temp.texts("SELECT section FROM tasks WHERE id = \(arm.reach)") == ["someday"])
        try await store.undo(changeID: on)
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.isIdea == false)
        #expect(try await store.setIdea(task: arm.reach, idea: false) == nil, "already placed")
    }

    @Test func moveTaskBetweenProjectsAndUndo() async throws {
        let arm = try await robotArm()
        let tide = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        let move = try #require(try await store.moveTask(id: arm.reach, toProject: tide.id))
        #expect(try await store.project(id: tide.id).steps.map(\.id) == [arm.reach])
        #expect(try await store.project(id: tide.id).external.map(\.id) == [arm.order])
        #expect(try await store.project(id: tide.id).external.first?.projectName == "Robot arm")
        let out = try #require(try await store.moveTask(id: arm.order, toProject: nil))
        #expect(try await store.looseTasks().map(\.id) == [arm.order])
        try await store.undo(changeID: out)
        try await store.undo(changeID: move)
        #expect(try await store.project(id: arm.project).steps.count == 3)
    }

    @Test func dependenciesRefuseSelfLinksAndLoops() async throws {
        let arm = try await robotArm()
        #expect(await message { _ = try await store.addDependency(task: arm.pick, after: arm.pick) } == "A step can't wait on itself.")
        #expect(await message { _ = try await store.addDependency(task: arm.pick, after: arm.reach) }
                == "That would make a loop: First reach test already waits on Pick the servos.")
        #expect(await message { _ = try await store.addDependency(task: arm.pick, after: 999) } == "That task isn't there any more. Refresh and try again.")
        #expect(try await store.addDependency(task: arm.order, after: arm.pick) == nil, "already there: nothing to undo")
        let add = try #require(try await store.addDependency(task: arm.reach, after: arm.pick))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.after == [arm.pick, arm.order])
        try await store.undo(changeID: add)
        let remove = try #require(try await store.removeDependency(task: arm.order, after: arm.pick))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.order }?.after == [])
        try await store.undo(changeID: remove)
        #expect(try await store.project(id: arm.project).steps.map(\.after) == [[], [arm.pick], [arm.order]])
        #expect(try await store.removeDependency(task: arm.pick, after: arm.reach) == nil)
    }

    @Test func statusRenameAndReorderUndo() async throws {
        let arm = try await robotArm()
        let doing = try #require(try await store.setStatus(task: arm.pick, status: .inProgress))
        #expect(try await store.project(id: arm.project).project.nowTitle == "Pick the servos")
        let done = try #require(try await store.setStatus(task: arm.pick, status: .done))
        #expect(try await store.project(id: arm.project).project.doneCount == 1)
        #expect(try await store.project(id: arm.project).project.canStartCount == 1)
        #expect(await message { _ = try await store.setStatus(task: arm.pick, status: .skipped) } == "Skipping a step isn't something Woozy Mail does.")
        try await store.undo(changeID: done)
        try await store.undo(changeID: doing)
        #expect(try await store.project(id: arm.project).steps.first?.status == .todo)

        let rename = try #require(try await store.rename(task: arm.reach, title: "First reach"))
        #expect(try await store.project(id: arm.project).steps.last?.title == "First reach")
        try await store.undo(changeID: rename)
        #expect(try await store.project(id: arm.project).steps.last?.title == "First reach test")

        let order = try #require(try await store.reorder(ids: [arm.reach, arm.pick, arm.order]))
        #expect(try await store.project(id: arm.project).steps.map(\.id) == [arm.reach, arm.pick, arm.order])
        try await store.undo(changeID: order)
        #expect(try await store.project(id: arm.project).steps.map(\.id) == [arm.pick, arm.order, arm.reach])
        #expect(try await store.reorder(ids: [arm.pick, arm.order, arm.reach]) == nil, "already in that order")
    }

    @Test func doneGoesThroughTheBarsCompletionWithLogsAndRepeats() async throws {
        let bar = temp.bar
        _ = try await store.today()
        let weekly = try bar.addTask(title: "Water the plants", dueDate: "2026-12-07", recurring: "weekly")
        let change = try #require(try await store.setStatus(task: Int(weekly), status: .done))
        #expect(try temp.texts("SELECT completed_by FROM tasks WHERE id = \(weekly)") == ["woozy-todo"])
        #expect(try temp.texts("SELECT action FROM task_logs WHERE task_id = \(weekly) ORDER BY id") == ["created", "completed", "recurred"])
        #expect(try temp.count("SELECT COUNT(*) FROM tasks WHERE title = 'Water the plants' AND status = 'todo'") == 1, "the next repeat is in place")
        try await store.undo(changeID: change)
        #expect(try temp.texts("SELECT status FROM tasks WHERE title = 'Water the plants' ORDER BY id") == ["todo", "skipped"],
                "the repeat goes the way the bar's own undo sends it")
        #expect(try temp.texts("SELECT action FROM task_logs WHERE task_id = \(weekly) ORDER BY id").last == "change_undone")
    }

    @Test func everyWriteLogsTheTaskItTouched() async throws {
        let arm = try await robotArm()
        _ = try await store.rename(task: arm.pick, title: "Choose the servos")
        _ = try await store.addDependency(task: arm.reach, after: arm.pick)
        _ = try await store.setStatus(task: arm.order, status: .inProgress)
        #expect(try temp.texts("SELECT action FROM task_logs WHERE task_id = \(arm.pick) ORDER BY id") == ["created", "renamed"])
        #expect(try temp.texts("SELECT action FROM task_logs WHERE task_id = \(arm.reach) ORDER BY id") == ["created", "dependency_added"])
        #expect(try temp.texts("SELECT to_status FROM task_logs WHERE task_id = \(arm.order) ORDER BY id") == ["todo", "in_progress"])
        #expect(try temp.texts("SELECT DISTINCT context FROM tasks") == ["woozy-mail"])
    }

    @Test func applyPlanIsOneChange() async throws {
        let arm = try await robotArm()
        let ik = try await store.addStep(projectID: arm.project, title: "Write the inverse kinematics", after: [], idea: false)
        let plan = try #require(try await store.applyPlan(add: [StepLink(task: ik.id, after: arm.pick), StepLink(task: arm.reach, after: ik.id)],
                                                          remove: [StepLink(task: arm.reach, after: arm.order)], order: [arm.pick, ik.id, arm.order, arm.reach]))
        var steps = try await store.project(id: arm.project).steps
        #expect(steps.map(\.id) == [arm.pick, ik.id, arm.order, arm.reach])
        #expect(steps.first { $0.id == arm.reach }?.after == [ik.id])
        try await store.undo(changeID: plan)
        steps = try await store.project(id: arm.project).steps
        #expect(steps.map(\.id) == [arm.pick, arm.order, arm.reach, ik.id])
        #expect(steps.first { $0.id == arm.reach }?.after == [arm.order])
        #expect(steps.first { $0.id == ik.id }?.after == [])
    }

    @Test func applyPlanRefusesALoopAndChangesNothing() async throws {
        let arm2 = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        let a = try await store.addStep(projectID: arm2.id, title: "Sketch the tide map", after: [], idea: false)
        let b = try await store.addStep(projectID: arm2.id, title: "Block out the pool level", after: [a.id], idea: false)
        let logs = try temp.count("SELECT COUNT(*) FROM task_logs")
        let refused = await message { _ = try await store.applyPlan(add: [StepLink(task: a.id, after: b.id)], remove: [], order: [b.id, a.id]) }
        #expect(refused == "That would make a loop: Block out the pool level already waits on Sketch the tide map.")
        #expect(try temp.count("SELECT COUNT(*) FROM task_logs") == logs, "rolled back whole")
        #expect(try await store.project(id: arm2.id).steps.map(\.id) == [a.id, b.id])
        #expect(await message { _ = try await store.applyPlan(add: [StepLink(task: a.id, after: 999)], remove: [], order: []) }
                == "The plan names a step that isn't there.")
    }

    // MARK: Undo

    @Test func undoRefusesTwiceAndAfterALaterChange() async throws {
        let arm = try await robotArm()
        let rename = try #require(try await store.rename(task: arm.pick, title: "Choose the servos"))
        _ = try await store.rename(task: arm.pick, title: "Pick servos")
        #expect(await message { try await store.undo(changeID: rename) } == "That has changed since, so it can't be undone.")
        let done = try #require(try await store.setStatus(task: arm.order, status: .done))
        try await store.undo(changeID: done)
        #expect(await message { try await store.undo(changeID: done) } == "That change can't be undone any more.")
    }

    @Test func undoRefusesAfterTheBarChangedWhatItTouched() async throws {
        let arm = try await robotArm()
        let rename = try #require(try await store.rename(task: arm.pick, title: "Choose the servos"))
        try temp.bar.complete(taskID: Int64(arm.pick))
        #expect(await message { try await store.undo(changeID: rename) } == "That has changed since, so it can't be undone.")
        #expect(try temp.texts("SELECT status FROM tasks WHERE id = \(arm.pick)") == ["done"], "the bar's change stands")
        // A task the bar has used since (a log row of its own) isn't taken back either.
        let errand = try await store.add(title: "Post the parcel")
        try temp.bar.moveOutOfToday(taskID: Int64(errand.id))
        #expect(await message { try await store.undo(changeID: try #require(errand.changeID)) } == "That has changed since, so it can't be undone.")
    }

    @Test func undoStillWorksAfterAnUnrelatedChangeInTheBar() async throws {
        let arm = try await robotArm()
        let rename = try #require(try await store.rename(task: arm.pick, title: "Choose the servos"))
        try temp.bar.complete(taskID: Int64(arm.reach))
        try await store.undo(changeID: rename)
        #expect(try await store.project(id: arm.project).steps.map(\.title) == ["Pick the servos", "Order parts", "First reach test"])
    }

    @Test func undoLogIsBounded() async throws {
        let first = try await store.add(title: "Water the plants")
        for index in 0..<ProjectStore.undoLimit { _ = try await store.rename(task: first.id, title: "Water the plants \(index)") }
        #expect(await message { try await store.undo(changeID: first.changeID!) } == "That change can't be undone any more.")
    }

    // MARK: The Today list

    @Test func todayIsTheBarsTodayLane() async throws {
        _ = try await robotArm()
        let plants = try await store.add(title: "Water the plants")
        let lamp = try await store.add(title: "Return the desk lamp")
        _ = try await store.addStep(projectID: nil, title: "Someday sort the garage", after: [], idea: false)
        var day = try await store.today()
        #expect(day.tasks.map(\.title) == ["Water the plants", "Return the desk lamp"])
        #expect(day.asOf == nil)
        #expect(try temp.bar.loadSnapshot().today.map(\.id) == [Int64(plants.id), Int64(lamp.id)], "the same list the bar shows")
        #expect(await message { _ = try await store.add(title: "water the plants") } == "That task is already open.")
        let done = try #require(try await store.complete(id: plants.id))
        day = try await store.today()
        #expect(day.tasks.map(\.id) == [lamp.id])
        try await store.undo(changeID: done)
        try await store.undo(changeID: try #require(lamp.changeID))
        #expect(try await store.today().tasks.map(\.id) == [plants.id])
    }

    // MARK: Make task from an email

    @Test func anEmailsTaskLandsWithItsDueDateAndLink() async throws {
        let project = try await store.createProject(name: "Fernhill rebrand", icon: nil, color: nil, fromTask: nil)
        let made = try await store.addTask(NewTask(title: " Approve the signage proof ", project: "fernhill REBRAND", priority: .high,
                                                   deadline: BriefDeadline(date: "2026-12-11", time: "17:00", quote: "by Friday 5pm"),
                                                   threadURL: URL(string: "https://mail.example/thread/1"), senderLine: "Maren"))
        #expect(made.title == "Approve the signage proof")
        #expect(made.changeID != nil)
        let step = try #require(try await store.project(id: project.id).steps.first)
        #expect(step.dueDate == "2026-12-11" && step.dueTime == "17:00" && step.priority == "high")
        let description = try temp.texts("SELECT description FROM tasks WHERE id = \(made.id)").first ?? ""
        #expect(description.contains("https://mail.example/thread/1") && description.contains("Maren") && description.contains("by Friday 5pm"))
        #expect(await store.projects() == ["Fernhill rebrand"])
    }

    @Test func aTaskWithNoSuchProjectIsLooseAndCanBeDoneAndUndone() async throws {
        let made = try await store.addTask(NewTask(title: "Pick up dry cleaning", project: "Nowhere"))
        #expect(try await store.looseTasks().map(\.id) == [made.id])
        try await store.completeTask(id: made.id)
        #expect(try await store.looseTasks().isEmpty)
        let again = try await store.addTask(NewTask(title: "Water the plants"))
        try await store.undoChange(id: try #require(again.changeID))
        #expect(try await store.looseTasks().isEmpty)
        #expect(await store.isAvailable())
    }

    @Test func aTaskDueTodayGoesInToday() async throws {
        let fixed = DatabaseProjects(database: temp.databaseURL, home: temp.home, mayCreate: true, now: { LocalTime.date("2026-12-11") ?? Date() })
        let made = try await fixed.addTask(NewTask(title: "Send the invoice", deadline: BriefDeadline(date: "2026-12-11", quote: "today")))
        #expect(try temp.texts("SELECT section FROM tasks WHERE id = \(made.id)") == ["today"])
    }

    // MARK: One list with the bar

    @Test func aStepThatWaitsStaysOffTheBarUntilWhatItWaitsOnIsDone() async throws {
        let arm = try await robotArm()
        let bar = temp.bar
        let fingerprint = bar.fingerprint()
        let solder = try await store.addStep(projectID: arm.project, title: "Solder the wiring harness", after: [arm.order], idea: false)
        #expect(bar.fingerprint() != fingerprint, "the bar's change check sees Mail's write on its next refresh")
        var snapshot = try bar.loadSnapshot()
        let listed = { (snapshot: PanelSnapshot) in Set((snapshot.today + snapshot.later + snapshot.waiting).map(\.id)) }
        #expect(listed(snapshot).contains(Int64(arm.pick)), "a step that waits on nothing is on the bar")
        #expect(!listed(snapshot).contains(Int64(solder.id)), "it waits on an open step, so it stays off")
        #expect(!listed(snapshot).contains(Int64(arm.reach)))
        try bar.complete(taskID: Int64(arm.order))
        snapshot = try bar.loadSnapshot()
        #expect(listed(snapshot).contains(Int64(solder.id)), "what it waited on is done, so it shows")
        #expect(snapshot.later.contains { $0.id == Int64(solder.id) && $0.projectName == "Robot arm" })
    }

    @Test func whatTheBarAddsOrTicksShowsInMail() async throws {
        _ = try await store.projects(includeArchived: false)
        let bar = temp.bar
        let milk = try bar.addTask(title: "Buy milk", toToday: true)
        let ink = try bar.addTask(title: "Buy printer ink")
        #expect(try await store.today().tasks.map(\.id) == [Int(milk)])
        #expect(Set(try await store.looseTasks().map(\.id)) == [Int(milk), Int(ink)])
        try bar.complete(taskID: milk)
        #expect(try await store.today().tasks.isEmpty)
        #expect(try await store.looseTasks().map(\.id) == [Int(ink)])
    }

    // MARK: Fingerprint caching & debounced exports

    @Test func fingerprintCacheServesAllProjectReadsFromOneSQLiteSnapshotAndInvalidatesOnWrite() async throws {
        let arm = try await robotArm()
        let tide = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        _ = try await store.addStep(projectID: tide.id, title: "Sketch map", after: [], idea: false)
        let loose = try await store.addStep(projectID: nil, title: "Buy batteries", after: [], idea: false)
        _ = try await store.add(title: "Water the plants")

        let before = await store.stats()
        let projects = try await store.projects(includeArchived: false)
        let looseList = try await store.looseTasks()
        let d1 = try await store.project(id: arm.project)
        let d2 = try await store.project(id: tide.id)
        let snap = try await store.projectsSnapshot(includeArchived: false)
        let activeNames = await store.projects()

        #expect(projects.count == 2)
        #expect(looseList.map(\.id).contains(loose.id))
        #expect(d1.steps.count == 3)
        #expect(d2.steps.count == 1)
        #expect(snap.projects == projects)
        #expect(snap.details[arm.project] == d1)
        #expect(snap.details[tide.id] == d2)
        #expect(activeNames == ["Robot arm", "Tidepool game"])

        let afterReads = await store.stats()
        #expect(afterReads.snapshotReads == before.snapshotReads + 1, "2 + N project reads should share a single SQLite snapshot read")
        #expect(afterReads.projectFallbackReads == before.projectFallbackReads)

        // Repeated today() polls with unchanged DB hit SQLite once.
        let day1 = try await store.today()
        let day2 = try await store.today()
        #expect(day1 == day2)
        let afterToday = await store.stats()
        #expect(afterToday.todayReads == before.todayReads + 1)

        // A write invalidates both caches immediately.
        _ = try await store.rename(task: arm.pick, title: "Pick metal-gear servos")
        let refreshed = try await store.project(id: arm.project)
        #expect(refreshed.steps.first?.title == "Pick metal-gear servos")
        let afterWrite = await store.stats()
        #expect(afterWrite.snapshotReads == afterReads.snapshotReads + 1)
    }

    @Test func debouncedExportCoalescesRapidWritesAndFlushExportPersistsImmediately() async throws {
        let debounced = DatabaseProjects(
            database: temp.databaseURL,
            home: temp.home,
            mayCreate: true,
            exportDebounce: .milliseconds(500)
        )
        try await debounced.start()
        let launchStats = await debounced.stats()
        #expect(launchStats.exportWrites == 1, "launch writes the initial export once")

        let p = try await debounced.createProject(name: "Bench", icon: nil, color: nil, fromTask: nil)
        let s1 = try await debounced.addStep(projectID: p.id, title: "Cut timber", after: [], idea: false)
        let s2 = try await debounced.addStep(projectID: p.id, title: "Sand legs", after: [s1.id], idea: false)
        let immediatelyAfterWrites = await debounced.stats()
        #expect(immediatelyAfterWrites.exportWrites == 1, "interactive writes return before the debounced export runs")

        // Waiting past debounce triggers a single coalesced export containing all three mutations.
        let deadline = Date().addingTimeInterval(2.5)
        while (await debounced.stats()).exportWrites < 2 && Date() < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        let afterDebounce = await debounced.stats()
        #expect(afterDebounce.exportWrites == 2, "rapid mutations coalesce into one export write")
        let exported = try TasksFile.decode(Data(contentsOf: debounced.exportFile))
        #expect(exported.projects[p.id]?.name == "Bench")
        #expect(exported.items[s2.id]?.after == [s1.id])

        // Another write followed by explicit flushExport() writes immediately without waiting for debounce.
        let s3 = try await debounced.addStep(projectID: p.id, title: "Oil finish", after: [s2.id], idea: false)
        #expect((await debounced.stats()).exportWrites == 2)
        await debounced.flushExport()
        #expect((await debounced.stats()).exportWrites == 3)
        let flushed = try TasksFile.decode(Data(contentsOf: debounced.exportFile))
        #expect(flushed.items[s3.id]?.title == "Oil finish")
    }
}

extension LocalTime {
    static func date(_ day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Australia/Sydney")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: day + " 09:00")
    }
}
