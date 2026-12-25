// Tests the choice between Woozy Todo's engine and the task database shared with the to-do bar, and that with the database the Tasks screen, the command bar and the Today list all work: projects made, ticked, added and undone. Every database is new in a temp folder.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailTodo
import WoozyTodoCore

@MainActor
@Suite struct LocalTasksWiringTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("local-wiring-\(UUID().uuidString)", isDirectory: true)

    /// A temp app folder, a temp database and an engine folder that has no woozyctl unless asked. Never the real ones.
    func environment(withWoozyctl: Bool = false) throws -> [String: String] {
        let engine = root.appendingPathComponent("engine", isDirectory: true)
        if withWoozyctl {
            try FileManager.default.createDirectory(at: engine, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: engine.appendingPathComponent("woozyctl").path, contents: Data())
        }
        let database = root.appendingPathComponent("db").appendingPathComponent("woozy.db")
        try TodoDatabase(url: database).createIfMissing()
        return ["WOOZY_MAIL_HOME": root.appendingPathComponent("home").path, "WOOZY_TODO_ENGINE": engine.path,
                "WOOZY_TODO_DB": database.path, "WOOZY_TODO_HOME": root.appendingPathComponent("todo-home").path]
    }

    func store() -> DatabaseProjects {
        DatabaseProjects(database: root.appendingPathComponent("woozy.db"), home: root, mayCreate: true)
    }

    /// Counts turns on the main actor, not seconds: with the whole suite running, one turn can take most of a second.
    func waitFor(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func withoutWoozyctlTheSharedDatabaseIsUsedForAllThree() throws {
        let env = try environment()
        let projects = TasksBackend.projectSource(environment: env)
        let store = try #require(projects as? DatabaseProjects)
        #expect(store === (TasksBackend.taskList(environment: env) as? DatabaseProjects), "one store per database, so Undo never crosses")
        #expect(store === (TasksBackend.todoBridge(environment: env) as? DatabaseProjects))
        #expect(store.databaseURL == TodoDatabase.defaultURL(environment: env), "the same path function the bar uses")
        #expect(store.databaseURL.path == env["WOOZY_TODO_DB"])
        #expect(store.home.standardizedFileURL.path == root.appendingPathComponent("home").standardizedFileURL.path)
        #expect(makeProjects(arguments: [], environment: env).isOn)
        #expect(makeTasks(arguments: [], environment: env).isOn)
    }

    @Test func withWoozyctlTheBridgeIsUsedAsBefore() throws {
        let env = try environment(withWoozyctl: true)
        // Only the type is checked: nothing here runs the fake woozyctl.
        #expect(TasksBackend.projectSource(environment: env) is WoozyTodoBridge)
        #expect(TasksBackend.taskList(environment: env) is WoozyTodoBridge)
        #expect(TasksBackend.todoBridge(environment: env) is WoozyTodoBridge)
    }

    @Test func theDefaultPathIsTheBarsOwn() {
        #expect(TodoDatabase.defaultURL(environment: [:], homeDirectory: "/Users/alex").path == "/Users/alex/.openclaw/workspace/woozy.db")
        #expect(TodoDatabase.defaultURL(environment: ["WOOZY_TODO_DB": "/tmp/x/woozy.db"], homeDirectory: "/Users/alex").path == "/tmp/x/woozy.db")
    }

    @Test func theTasksScreenWorksOnTheDatabase() async throws {
        let store = store()
        let projects = ProjectsModel(source: store, planner: SampleProjectPlanner(), clock: { snapshotNow })
        let model = AppModel(service: SampleMailService(now: snapshotNow, draftDelay: .zero), projects: projects, clock: { snapshotNow })
        #expect(model.projects.isOn)
        #expect(model.commandItems.contains { $0.action == .showTasks })
        model.show(.tasks)
        #expect(model.mode == .tasks)
        await model.projects.refresh()
        #expect(model.projects.status == .ready)
        #expect(model.projects.projects.isEmpty)

        await model.projects.createProject(name: "Robot arm", icon: "cpu", color: "#0070E0").value
        await model.projects.refresh()
        let arm = try #require(model.projects.projects.first)
        #expect(arm.name == "Robot arm")
        #expect(model.projects.selectedProjectID == arm.id)
        await model.projects.addStep("Pick the servos", project: arm.id).value
        await model.projects.refresh()
        #expect(model.projects.detail?.steps.map(\.title) == ["Pick the servos"])
        #expect(try await store.project(id: arm.id).steps.map(\.title) == ["Pick the servos"])
        model.commandQuery = "robot"
        #expect(model.commandItems.first?.action == .openProject(arm.id))
    }

    @Test func theTodayListWorksOnTheDatabase() async throws {
        let store = store()
        let tasks = TasksModel(source: store, clock: { snapshotNow })
        #expect(tasks.isOn)
        tasks.draft = "Water the plants"
        tasks.add()
        #expect(await waitFor { tasks.items.map(\.title) == ["Water the plants"] && tasks.pending.isEmpty })
        #expect(tasks.staleSince == nil, "the database is always current")
        var undo: (() -> Void)?
        tasks.toast = { _, action, _, run in if action == "Undo" { undo = run } }
        tasks.tick(try #require(tasks.items.first))
        #expect(await waitFor { tasks.items.isEmpty && undo != nil })
        undo?()
        #expect(await waitFor { tasks.items.map(\.title) == ["Water the plants"] })
    }
}
