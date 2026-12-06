// Tests the built-in tasks.json store: every ProjectSource and Today-list method, loop refusal, Undo of each write, edits made to the file outside the app, a broken file left alone, and the file's round trip.
import Foundation
import Testing
@testable import WoozyMailCore

@Suite struct LocalProjectsTests {
    let folder: URL
    let store: LocalProjects

    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("local-projects-\(UUID().uuidString)", isDirectory: true)
        store = LocalProjects(home: folder)
    }

    var file: URL { folder.appendingPathComponent("tasks.json") }

    func text() throws -> String { try String(contentsOf: file, encoding: .utf8) }

    /// Writes the file as an editor would, with a modification date that can't tie with the last one read.
    func handEdit(_ json: String, offset: TimeInterval = 10) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(offset)], ofItemAtPath: file.path)
    }

    func message(_ body: () async throws -> Void) async -> String? {
        do { try await body(); return nil } catch { return (error as? MailError)?.message ?? "\(error)" }
    }

    /// Robot arm: 1 Pick the servos, 2 Order parts after 1, 3 First reach test after 2.
    func robotArm() async throws -> (project: Int, pick: Int, order: Int, reach: Int) {
        let project = try await store.createProject(name: "Robot arm", icon: "cpu", color: "#0070E0", fromTask: nil)
        let pick = try await store.addStep(projectID: project.id, title: "Pick the servos", after: [], idea: false)
        let order = try await store.addStep(projectID: project.id, title: "Order parts", after: [pick.id], idea: false)
        let reach = try await store.addStep(projectID: project.id, title: "First reach test", after: [order.id], idea: false)
        return (project.id, pick.id, order.id, reach.id)
    }

    // MARK: Reading

    @Test func noFileReadsEmptyAndWritesNothing() async throws {
        #expect(try await store.projects(includeArchived: true).isEmpty)
        #expect(try await store.looseTasks().isEmpty)
        #expect(try await store.today().tasks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func createsTheFileOnTheFirstWrite() async throws {
        let arm = try await robotArm()
        let detail = try await store.project(id: arm.project)
        #expect(detail.project.name == "Robot arm")
        #expect(detail.project.icon == "cpu")
        #expect(detail.steps.map(\.title) == ["Pick the servos", "Order parts", "First reach test"])
        #expect(detail.steps.map(\.after) == [[], [arm.pick], [arm.order]])
        #expect(detail.project.openCount == 3)
        #expect(detail.project.canStartCount == 1)
        let written = try text()
        #expect(written.contains("\"version\" : 1"))
        #expect(written.contains("\"name\" : \"Robot arm\""))
        #expect(written.hasSuffix("\n"))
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
        let card = try await store.add(title: "Renew the library card")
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

    @Test func createProjectFromATask() async throws {
        let task = try await store.add(title: "Build a bird box")
        let project = try await store.createProject(name: "", icon: nil, color: nil, fromTask: task.id)
        #expect(project.name == "Build a bird box")
        #expect(try await store.looseTasks().isEmpty)
        #expect(try await store.project(id: project.id).steps.map(\.id) == [task.id])
    }

    @Test func updateProjectChangesOnlyWhatIsGiven() async throws {
        let arm = try await robotArm()
        let change = try await store.updateProject(id: arm.project, name: "Arm", icon: nil, color: "#8850D0", status: .onHold)
        #expect(change != nil)
        let project = try await store.project(id: arm.project).project
        #expect(project.name == "Arm" && project.icon == "cpu" && project.color == "#8850D0" && project.status == .onHold)
        try await store.undo(changeID: change!)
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
        #expect(idea.changeID != nil)
        let detail = try await store.project(id: arm.project)
        #expect(detail.steps.last?.isIdea == true)
        #expect(detail.project.openCount == 3)
        #expect(await message { _ = try await store.addStep(projectID: 99, title: "Lost", after: [], idea: false) }
                == "That project isn't there any more. Refresh and try again.")
        #expect(await message { _ = try await store.addStep(projectID: arm.project, title: " ", after: [], idea: false) } == "A step needs a title.")
        try await store.undo(changeID: idea.changeID!)
        #expect(try await store.project(id: arm.project).steps.count == 3)
    }

    @Test func setIdeaPlacesAndUnplaces() async throws {
        let arm = try await robotArm()
        let on = try #require(try await store.setIdea(task: arm.reach, idea: true))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.isIdea == true)
        try await store.undo(changeID: on)
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.isIdea == false)
    }

    @Test func moveTaskBetweenProjectsAndUndo() async throws {
        let arm = try await robotArm()
        let tide = try await store.createProject(name: "Tidepool game", icon: nil, color: nil, fromTask: nil)
        let move = try #require(try await store.moveTask(id: arm.reach, toProject: tide.id))
        #expect(try await store.project(id: tide.id).steps.map(\.id) == [arm.reach])
        // Its link to a step left behind is kept, and shows as an entry stub.
        #expect(try await store.project(id: tide.id).external.map(\.id) == [arm.order])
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
        // Already there: nothing changes and there is nothing to undo.
        #expect(try await store.addDependency(task: arm.order, after: arm.pick) == nil)
        let add = try #require(try await store.addDependency(task: arm.reach, after: arm.pick))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.reach }?.after == [arm.pick, arm.order])
        try await store.undo(changeID: add)
        let remove = try #require(try await store.removeDependency(task: arm.order, after: arm.pick))
        #expect(try await store.project(id: arm.project).steps.first { $0.id == arm.order }?.after == [])
        try await store.undo(changeID: remove)
        #expect(try await store.project(id: arm.project).steps.map(\.after) == [[], [arm.pick], [arm.order]])
    }

    @Test func statusRenameAndReorderUndo() async throws {
        let arm = try await robotArm()
        let doing = try #require(try await store.setStatus(task: arm.pick, status: .inProgress))
        #expect(try await store.project(id: arm.project).project.nowTitle == "Pick the servos")
        let done = try #require(try await store.setStatus(task: arm.pick, status: .done))
        #expect(try await store.project(id: arm.project).project.doneCount == 1)
        #expect(await message { _ = try await store.setStatus(task: arm.pick, status: .skipped) } != nil)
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
        let arm = try await robotArm()
        let before = try text()
        let why = await message { _ = try await store.applyPlan(add: [StepLink(task: arm.pick, after: arm.reach)], remove: [], order: [arm.reach]) }
        #expect(why == "That would make a loop: First reach test already waits on Pick the servos.")
        #expect(try text() == before)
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

    @Test func undoLogIsBounded() async throws {
        let first = try await store.add(title: "Water the plants")
        for index in 0..<LocalProjects.undoLimit { _ = try await store.rename(task: first.id, title: "Water the plants \(index)") }
        #expect(await message { try await store.undo(changeID: first.changeID!) } == "That change can't be undone any more.")
    }

    // MARK: The Today list

    @Test func todayIsTheOpenLooseTasks() async throws {
        _ = try await robotArm()
        let plants = try await store.add(title: "Water the plants")
        let lamp = try await store.add(title: "Return the desk lamp")
        var day = try await store.today()
        #expect(day.tasks.map(\.title) == ["Water the plants", "Return the desk lamp"])
        #expect(day.asOf == nil)
        let done = try #require(try await store.complete(id: plants.id))
        day = try await store.today()
        #expect(day.tasks.map(\.id) == [lamp.id])
        try await store.undo(changeID: done)
        try await store.undo(changeID: lamp.changeID!)
        #expect(try await store.today().tasks.map(\.id) == [plants.id])
    }

    // MARK: The file

    @Test func handEditsArePickedUp() async throws {
        let arm = try await robotArm()
        var json = try text()
        json = json.replacingOccurrences(of: "\"title\" : \"Order parts\"", with: "\"title\" : \"Order the parts\"")
        try handEdit(json)
        #expect(try await store.project(id: arm.project).steps.map(\.title) == ["Pick the servos", "Order the parts", "First reach test"])
    }

    @Test func anAgentCanAddAStepAndMarkOneDone() async throws {
        try handEdit("""
        {
          "version": 1,
          "projects": [
            {"id": 3, "name": "Tidepool game", "steps": [
              {"id": 7, "title": "Sketch the tide map", "status": "done"},
              {"id": 10, "title": "Block out the pool level", "after": [7], "notes": "use the grey box kit"}
            ]}
          ],
          "tasks": [{"id": 9, "title": "Water the plants"}],
          "owner_note": "kept"
        }
        """)
        let detail = try await store.project(id: 3)
        #expect(detail.steps.map(\.id) == [7, 10])
        #expect(detail.steps.map(\.status) == [.done, .todo])
        #expect(detail.project.status == .active && detail.project.canStartCount == 1)
        // A write keeps the keys the app doesn't know.
        _ = try await store.setStatus(task: 10, status: .inProgress)
        let json = try text()
        #expect(json.contains("\"notes\" : \"use the grey box kit\""))
        #expect(json.contains("\"owner_note\" : \"kept\""))
        #expect(json.contains("\"id\" : 10"))
    }

    @Test func undoStillWorksAfterAnUnrelatedEdit() async throws {
        let arm = try await robotArm()
        let rename = try #require(try await store.rename(task: arm.pick, title: "Choose the servos"))
        let json = try text().replacingOccurrences(of: "\"title\" : \"First reach test\"", with: "\"title\" : \"First reach\"")
        try handEdit(json)
        try await store.undo(changeID: rename)
        #expect(try await store.project(id: arm.project).steps.map(\.title) == ["Pick the servos", "Order parts", "First reach"])
    }

    @Test func undoRefusesWhenTheFileChangedWhatItTouched() async throws {
        let arm = try await robotArm()
        let rename = try #require(try await store.rename(task: arm.pick, title: "Choose the servos"))
        try handEdit(try text().replacingOccurrences(of: "Choose the servos", with: "Pick two servos"))
        #expect(await message { try await store.undo(changeID: rename) } == "That has changed since, so it can't be undone.")
    }

    @Test func aBrokenFileIsLeftAloneAndSaysWhy() async throws {
        _ = try await robotArm()
        let broken = try text().replacingOccurrences(of: "\"projects\" : [", with: "\"projects\" : [,")
        try handEdit(broken)
        let read = await message { _ = try await store.projects(includeArchived: false) }
        #expect(read?.hasPrefix("Your tasks file can't be read, so it was left as it is. It isn't valid JSON") == true)
        let write = await message { _ = try await store.add(title: "Water the plants") }
        #expect(write == read)
        #expect(try text() == broken)
        // Fixed by hand: read again at once.
        try handEdit(#"{"version": 1, "projects": [], "tasks": [{"id": 4, "title": "Water the plants"}]}"#, offset: 20)
        #expect(try await store.looseTasks().map(\.id) == [4])
    }

    @Test func guessesThatWouldChangeDataAreRefused() async throws {
        try handEdit(#"{"projects": [{"id": 1, "name": "Robot arm", "steps": [{"id": 2, "title": "Order parts", "status": "finished"}]}]}"#)
        #expect(await message { _ = try await store.looseTasks() }?.contains("Task 2 has the status \"finished\"; use todo, in_progress, done or skipped.") == true)
        try handEdit(#"{"projects": [], "tasks": [{"id": 2, "title": "A"}, {"id": 2, "title": "B"}]}"#, offset: 20)
        #expect(await message { _ = try await store.looseTasks() }?.contains("Two tasks share the id 2.") == true)
        try handEdit(#"{"version": 2, "projects": []}"#, offset: 30)
        #expect(await message { _ = try await store.looseTasks() }?.contains("newer Woozy Mail") == true)
        try handEdit(#"{"version": 1, "projects": [{"id": 1, "name": "Robot arm", "steps": [{"id": 2, "title": "Order parts", "after": "1"}]}]}"#, offset: 40)
        #expect(await message { _ = try await store.looseTasks() }?.contains("\"after\" must be a list") == true)
    }

    @Test func aMissingIdIsRefusedNotGuessed() async throws {
        let json = #"{"version": 1, "projects": [{"id": 3, "name": "Tidepool game", "steps": [{"title": "Block out the pool level"}]}]}"#
        try handEdit(json)
        #expect(await message { _ = try await store.project(id: 3) }?
            .contains("The task Block out the pool level has no id. Give it the highest task id in the file + 1.") == true)
        #expect(await message { _ = try await store.add(title: "Water the plants") } != nil)
        #expect(try text() == json)
        try handEdit(#"{"projects": [{"name": "Robot arm"}]}"#, offset: 20)
        #expect(await message { _ = try await store.looseTasks() }?.contains("The project Robot arm has no id.") == true)
    }

    @Test func roundTripIsExact() throws {
        var world = TasksWorld()
        world.projects[1] = .init(id: 1, name: "Robot arm", icon: "cpu", color: "#0070E0", status: .onHold, extra: ["notes": .string("desk")])
        world.items[1] = .init(id: 1, title: "Pick the servos", status: .done, sortOrder: 0, projectID: 1)
        world.items[2] = .init(id: 2, title: "Order parts", status: .inProgress, priority: "high", dueDate: "2026-12-09", dueTime: "17:00",
                               sortOrder: 1, projectID: 1, after: [1])
        world.items[3] = .init(id: 3, title: "Mount a camera", sortOrder: 2, isIdea: true, projectID: 1, after: [1, 2],
                               extra: ["link": .object(["url": .string("https://example.com/a")]), "weight": .double(1.5), "tags": .array([.bool(true), .null])])
        world.items[4] = .init(id: 4, title: "Water the plants", status: .skipped)
        world.extra = ["owner_note": .string("hello")]
        let data = try TasksFile.encode(world)
        #expect(try TasksFile.decode(data) == world)
        #expect(try TasksFile.encode(TasksFile.decode(data)) == data)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("https://example.com/a"))
        #expect(text.contains("\"priority\" : \"high\""))
        #expect(!text.contains("\"priority\" : \"medium\""))
    }

    @Test func aWriteThatChangesNothingLeavesTheFileAlone() async throws {
        let arm = try await robotArm()
        let stamp = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(try await store.reorder(ids: [arm.pick, arm.order, arm.reach]) == nil)
        #expect(try await store.removeDependency(task: arm.pick, after: arm.reach) == nil)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == stamp)
    }

    @Test func theDocumentedExampleReads() throws {
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/TASKS-FILE.md")
        let text = try String(contentsOf: doc, encoding: .utf8)
        let start = try #require(text.range(of: "```json\n"))
        let end = try #require(text.range(of: "\n```", range: start.upperBound..<text.endIndex))
        let world = try TasksFile.decode(Data(text[start.upperBound..<end.lowerBound].utf8))
        #expect(world.projects[1]?.name == "Robot arm")
        #expect(world.items.count == 5)
        #expect(world.items[3]?.after == [2] && world.items[4]?.isIdea == true && world.items[5]?.projectID == nil)
    }
}

@Suite struct LocalMakeTaskTests {
    private func store() -> (LocalProjects, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-maketask-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(LocalProjects.fileName)
        return (LocalProjects(file: file), file)
    }

    @Test func anEmailsTaskLandsInTheFileWithItsDueDateAndLink() async throws {
        let (store, file) = store()
        let project = try await store.createProject(name: "Fernhill rebrand", icon: nil, color: nil, fromTask: nil)
        let made = try await store.addTask(NewTask(title: " Approve the signage proof ", project: "fernhill REBRAND", priority: .high,
                                                   deadline: BriefDeadline(date: "2026-12-11", time: "17:00", quote: "by Friday 5pm"),
                                                   threadURL: URL(string: "https://mail.example/thread/1"), senderLine: "Maren"))
        #expect(made.title == "Approve the signage proof")
        #expect(made.changeID != nil)
        let step = try #require(try await store.project(id: project.id).steps.first)
        #expect(step.dueDate == "2026-12-11" && step.dueTime == "17:00" && step.priority == "high")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("https:") && text.contains("Maren"))
        #expect(await store.projects() == ["Fernhill rebrand"])
    }

    @Test func aTaskWithNoSuchProjectIsLooseAndCanBeDoneAndUndone() async throws {
        let (store, _) = store()
        let made = try await store.addTask(NewTask(title: "Pick up dry cleaning", project: "Nowhere"))
        #expect(try await store.looseTasks().map(\.id) == [made.id])
        try await store.completeTask(id: made.id)
        #expect(try await store.looseTasks().isEmpty)
        let again = try await store.addTask(NewTask(title: "Water the plants"))
        try await store.undoChange(id: try #require(again.changeID))
        #expect(try await store.today().tasks.isEmpty)
        #expect(await store.isAvailable())
    }
}
