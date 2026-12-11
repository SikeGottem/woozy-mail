// Tests moving an old tasks.json into the shared task database once: everything kept with new ids, the file renamed and never deleted, a second run doing nothing, a broken file left alone, adding beside what the bar already holds, and the read-only export.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailTodo
@testable import WoozyTodoCore

@Suite struct TasksImportTests {
    let temp = TempTasks()
    static let day = "2026-12-07"
    var fixedNow: @Sendable () -> Date { { LocalTime.date(Self.day) ?? Date() } }

    static let oldFile = """
    {
      "version": 1,
      "projects": [
        {"id": 1, "name": "Robot arm", "icon": "cpu", "color": "#0070E0", "status": "active", "shelf": "garage", "steps": [
          {"id": 1, "title": "Pick the servos", "status": "done", "sort_order": 0},
          {"id": 2, "title": "Order parts", "status": "in_progress", "after": [1], "sort_order": 1, "priority": "high"},
          {"id": 3, "title": "First reach test", "after": [2, 44], "sort_order": 2, "due_date": "2026-12-18", "due_time": "17:00"},
          {"id": 4, "title": "Mount a camera", "idea": true, "sort_order": 3}
        ]},
        {"id": 2, "name": "Tidepool game", "status": "on_hold", "steps": [
          {"id": 6, "title": "Sketch the tide map", "after": [7]},
          {"id": 7, "title": "Block out the pool level", "after": [6]}
        ]}
      ],
      "tasks": [
        {"id": 5, "title": "Approve the signage proof", "link": "https://mail.example/thread/1", "from": "Maren", "notes": "ask Kofi first"},
        {"id": 8, "title": "Water the plants", "status": "done"}
      ],
      "owner_note": "kept"
    }
    """

    func importedName() -> String { "tasks.imported-\(Self.day).json" }

    @Test func everythingComesInWithNewIdsAndTheFileIsRenamed() async throws {
        try temp.writeOldFile(Self.oldFile)
        let original = try Data(contentsOf: temp.home.appendingPathComponent("tasks.json"))
        let store = temp.store(now: fixedNow)
        try await store.start()
        #expect(await store.takeNotice() == "Your tasks from tasks.json are now in the task list you share with the to-do bar.")
        #expect(await store.takeNotice() == nil, "said once")
        #expect(temp.homeFiles() == ["tasks-export.json", importedName()], "renamed, never deleted")
        #expect(try Data(contentsOf: temp.home.appendingPathComponent(importedName())) == original, "the old file is kept exactly")

        let projects = try await store.projects(includeArchived: true)
        #expect(projects.map(\.name) == ["Robot arm", "Tidepool game"])
        #expect(projects.map(\.status) == [.active, .onHold])
        let arm = try await store.project(id: try #require(projects.first?.id))
        #expect(arm.project.icon == "cpu" && arm.project.color == "#0070E0")
        #expect(arm.steps.map(\.title) == ["Pick the servos", "Order parts", "First reach test", "Mount a camera"])
        #expect(arm.steps.map(\.status) == [.done, .inProgress, .todo, .todo])
        #expect(arm.steps.map(\.isIdea) == [false, false, false, true])
        #expect(arm.steps.map(\.sortOrder) == [0, 1, 2, 3])
        let ids = arm.steps.map(\.id)
        #expect(arm.steps.map(\.after) == [[], [ids[0]], [ids[1]], []])
        #expect(arm.steps[1].priority == "high")
        #expect(arm.steps[2].dueDate == "2026-12-18" && arm.steps[2].dueTime == "17:00")
        #expect(try temp.texts("SELECT description FROM tasks WHERE id = \(ids[2])").first?.contains("task 44 in tasks.json, which wasn't in the file") == true)
        #expect(try temp.texts("SELECT notes FROM projects WHERE id = \(arm.project.id)") == ["Kept from tasks.json:\nshelf: garage"])

        // The loose task keeps the email's link and sender, and is in Today as it was in the Today list.
        let loose = try await store.looseTasks()
        #expect(loose.map(\.title) == ["Approve the signage proof"])
        #expect(try await store.today().tasks.map(\.title) == ["Approve the signage proof"])
        let kept = try temp.texts("SELECT description FROM tasks WHERE id = \(loose[0].id)").first ?? ""
        #expect(kept == "Kept from tasks.json:\nfrom: Maren\nlink: https://mail.example/thread/1\nnotes: ask Kofi first")
        // A done task keeps no completion time, so the bar doesn't count it as done today.
        #expect(try temp.count("SELECT COUNT(*) FROM tasks WHERE title = 'Water the plants' AND status = 'done' AND completed_at IS NULL") == 1)
        #expect(try temp.bar.loadSnapshot().doneToday == 0)

        // A loop in the file is broken at one link, said in the task, so neither task is held off the bar for ever.
        let tide = try await store.project(id: projects[1].id)
        #expect(tide.steps.map(\.after).filter { !$0.isEmpty }.count == 1)
        #expect(try temp.count("SELECT COUNT(*) FROM tasks WHERE description LIKE '%that made a loop%'") == 1)

        // One record, with the id map, in the same database.
        let record = try #require(try store.store.importRecord())
        let json = try #require(try JSONSerialization.jsonObject(with: Data(record.utf8)) as? [String: Any])
        #expect(json["moved_to"] as? String == importedName())
        #expect((json["tasks"] as? [String: Any])?.count == 8)
        #expect((json["projects"] as? [String: Any])?.count == 2)
        #expect((json["kept"] as? String)?.contains("owner_note") == true)
        #expect(try temp.count("SELECT COUNT(*) FROM task_logs WHERE action = 'created' AND note LIKE 'Moved in from%'") == 8)
    }

    @Test func runningTwiceAddsNothingTheSecondTime() async throws {
        try temp.writeOldFile(Self.oldFile)
        let first = temp.store(now: fixedNow)
        try await first.start()
        try await first.start()
        let tasks = try temp.count("SELECT COUNT(*) FROM tasks")
        #expect(tasks == 8)
        // The old file put back by hand, and the app opened again: it is not read twice, and is left where it is.
        try temp.writeOldFile(Self.oldFile)
        let second = temp.store(now: fixedNow)
        try await second.start()
        #expect(try temp.count("SELECT COUNT(*) FROM tasks") == tasks)
        #expect(await second.takeNotice() == "Your old tasks.json was already moved into the shared task list, so it isn't read again.")
        #expect(temp.homeFiles().contains("tasks.json"))
        // And the core refuses a second import by itself, whoever asks.
        let again = try second.store.importTasks(projects: [], tasks: [ImportedTask(fileID: 1, title: "Water the plants")], topLevel: nil, movedTo: "x")
        #expect(again.alreadyImported)
        #expect(try temp.count("SELECT COUNT(*) FROM tasks") == tasks)
    }

    @Test func aBrokenFileIsLeftAloneAndTheAppStillWorks() async throws {
        let broken = Self.oldFile.replacingOccurrences(of: "\"projects\": [", with: "\"projects\": [,")
        try temp.writeOldFile(broken)
        let store = temp.store(now: fixedNow)
        try await store.start()
        let notice = try #require(await store.takeNotice())
        #expect(notice.hasPrefix("Your old tasks.json couldn't be read, so it was left as it is and nothing was moved from it. It isn't valid JSON"))
        #expect(try String(contentsOf: temp.home.appendingPathComponent("tasks.json"), encoding: .utf8) == broken)
        #expect(try store.store.importRecord() == nil, "not marked, so a fixed file still comes in on a later launch")
        #expect(try await store.projects(includeArchived: true).isEmpty)
        _ = try await store.add(title: "Water the plants")
        #expect(try await store.today().tasks.map(\.title) == ["Water the plants"])
    }

    @Test func whatTheBarHoldsAlreadyStaysAndTheFileIsAdded() async throws {
        try TodoDatabase(url: temp.databaseURL).createIfMissing()
        let bar = temp.bar
        let milk = try bar.addTask(title: "Buy milk", toToday: true)
        let existing = ProjectStore(database: bar)
        let arm = try existing.createProject(name: "robot ARM", icon: nil, color: "#336699", fromTask: nil)
        try temp.writeOldFile(Self.oldFile)
        let store = temp.store(now: fixedNow)
        try await store.start()
        let names = try await store.projects(includeArchived: true).map(\.name)
        #expect(names == ["robot ARM", "Robot arm (from tasks.json)", "Tidepool game"])
        #expect(try temp.texts("SELECT color FROM projects WHERE id = \(arm.value.id)") == ["#336699"], "untouched")
        #expect(try temp.texts("SELECT title FROM tasks WHERE id = \(milk)") == ["Buy milk"])
        #expect(try temp.count("SELECT COUNT(*) FROM tasks") == 9)
        #expect(Set(try await store.today().tasks.map(\.title)) == ["Buy milk", "Approve the signage proof"])
        let record = try #require(try store.store.importRecord())
        #expect(record.contains("Robot arm (from tasks.json)"))
    }

    @Test func aTakenNameForTheOldFileGetsANumber() async throws {
        try temp.writeOldFile(Self.oldFile)
        try Data("older".utf8).write(to: temp.home.appendingPathComponent(importedName()))
        let store = temp.store(now: fixedNow)
        try await store.start()
        #expect(temp.homeFiles() == ["tasks-export.json", "tasks.imported-\(Self.day)-2.json", importedName()])
        #expect(try String(contentsOf: temp.home.appendingPathComponent(importedName()), encoding: .utf8) == "older")
    }

    @Test func noOldFileMeansNoImportAndNoNotice() async throws {
        let store = temp.store()
        try await store.start()
        #expect(await store.takeNotice() == nil)
        #expect(try store.store.importRecord() == nil)
    }

    // MARK: The export

    @Test func theExportIsWrittenOnLaunchAndAfterEachChange() async throws {
        let store = temp.store()
        try await store.start()
        let file = temp.home.appendingPathComponent("tasks-export.json")
        var world = try TasksFile.decode(Data(contentsOf: file))
        #expect(world.extra["read_only"] == .bool(true))
        #expect(world.extra["note"] == .string(DatabaseProjects.exportNote))
        #expect(world.items.isEmpty)
        let project = try await store.createProject(name: "Robot arm", icon: "cpu", color: nil, fromTask: nil)
        let pick = try await store.addStep(projectID: project.id, title: "Pick the servos", after: [], idea: false)
        let order = try await store.addStep(projectID: project.id, title: "Order parts", after: [pick.id], idea: false)
        _ = try await store.addTask(NewTask(title: "Approve the signage proof", threadURL: URL(string: "https://mail.example/thread/1"), senderLine: "Maren"))
        await store.flushExport()
        world = try TasksFile.decode(Data(contentsOf: file))
        #expect(world.projects[project.id]?.name == "Robot arm")
        #expect(world.items[order.id]?.after == [pick.id] && world.items[order.id]?.projectID == project.id)
        #expect(world.items.values.contains { $0.projectID == nil && $0.extra["description"]?.description.contains("mail.example") == true })
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("\"read_only\" : true") && text.contains("\"version\" : 1"))
        // An edit to the export is not read back.
        try Data(text.replacingOccurrences(of: "Order parts", with: "Order the parts").utf8).write(to: file)
        #expect(try await store.project(id: project.id).steps.map(\.title) == ["Pick the servos", "Order parts"])
        _ = try await store.undo(changeID: try #require(order.changeID))
        await store.flushExport()
        #expect(try TasksFile.decode(Data(contentsOf: file)).items[order.id] == nil, "Undo writes it again too")
    }
}

extension JSONValue {
    var description: String {
        if case .string(let text) = self { return text }
        return "\(self)"
    }
}
