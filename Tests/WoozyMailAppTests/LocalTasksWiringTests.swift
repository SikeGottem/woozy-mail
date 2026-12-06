// Tests the choice between Woozy Todo and the built-in tasks.json store, and that with the store the Tasks screen, the command bar and the Today list all work: projects made, ticked, added and undone.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore
import WoozyMailTodo

@MainActor
@Suite struct LocalTasksWiringTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("local-wiring-\(UUID().uuidString)", isDirectory: true)

    /// A temp app folder, and an engine folder that has no woozyctl unless asked. Never the real ones.
    func environment(withWoozyctl: Bool = false) throws -> [String: String] {
        let engine = root.appendingPathComponent("engine", isDirectory: true)
        if withWoozyctl {
            try FileManager.default.createDirectory(at: engine, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: engine.appendingPathComponent("woozyctl").path, contents: Data())
        }
        return ["WOOZY_MAIL_HOME": root.appendingPathComponent("home").path, "WOOZY_TODO_ENGINE": engine.path]
    }

    func waitFor(_ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(3))
        while clock.now < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test func withoutWoozyctlTheBuiltInStoreIsUsedForBoth() throws {
        let env = try environment()
        let projects = TasksBackend.projectSource(environment: env)
        let list = TasksBackend.taskList(environment: env)
        let store = try #require(projects as? LocalProjects)
        #expect(store === (list as? LocalProjects), "one store per file, so writes and Undo never cross")
        #expect(store.file == root.appendingPathComponent("home").appendingPathComponent("tasks.json"))
        #expect(makeProjects(arguments: [], environment: env).isOn)
        #expect(makeTasks(arguments: [], environment: env).isOn)
    }

    @Test func withWoozyctlTheBridgeIsUsedAsBefore() throws {
        let env = try environment(withWoozyctl: true)
        // Only the type is checked: nothing here runs the fake woozyctl.
        #expect(TasksBackend.projectSource(environment: env) is WoozyTodoBridge)
        #expect(TasksBackend.taskList(environment: env) is WoozyTodoBridge)
    }

    @Test func theTasksScreenWorksOnTheStore() async throws {
        let store = LocalProjects(home: root)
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

    @Test func theTodayListWorksOnTheStore() async throws {
        let store = LocalProjects(home: root)
        let tasks = TasksModel(source: store, clock: { snapshotNow })
        #expect(tasks.isOn)
        tasks.draft = "Water the plants"
        tasks.add()
        #expect(await waitFor { tasks.items.map(\.title) == ["Water the plants"] && tasks.pending.isEmpty })
        #expect(tasks.staleSince == nil, "the file is always current")
        var undo: (() -> Void)?
        tasks.toast = { _, action, _, run in if action == "Undo" { undo = run } }
        tasks.tick(tasks.items[0])
        #expect(await waitFor { tasks.items.isEmpty && undo != nil })
        undo?()
        #expect(await waitFor { tasks.items.map(\.title) == ["Water the plants"] })
    }
}
