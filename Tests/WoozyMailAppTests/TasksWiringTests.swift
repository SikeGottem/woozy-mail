// Tests the Tasks screen's place in the app: its keys never act on mail out of sight, ⌘Z runs its Undo, the command bar opens projects, the side is remembered, and the made-up projects refuse loops and undo exactly what a write changed.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private let nadia = "\(SampleMailService.freelance.id)/nadia"

@MainActor
private func makeModel(projects: Bool = true, defaults: UserDefaults? = nil) async -> (AppModel, SpyService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let source = projects ? ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow }) : nil
    let model = AppModel(service: spy, calendar: calendar, projects: source, clock: { snapshotNow }, defaults: defaults)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    if projects { await model.projects.refresh() }
    return (model, spy)
}

@MainActor
private func waitFor(_ timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: timeout)
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private func freshDefaults() -> UserDefaults {
    let name = "woozy-mail-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.set(name, forKey: "tests.suiteName")
    return defaults
}

private func forget(_ defaults: UserDefaults) {
    guard let name = defaults.string(forKey: "tests.suiteName") else { return }
    defaults.removePersistentDomain(forName: name)
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(name).plist")
    try? FileManager.default.removeItem(at: file)
}

@MainActor
@Suite struct TasksScreenWiring {
    @Test func mailLettersDoNothingOnTheTasksScreen() async {
        let (model, spy) = await makeModel()
        model.open(nadia)
        model.show(.tasks)
        #expect(model.keyContext == .tasks)
        for key in [AppModel.Key.e, .j, .k, .s, .u, .r, .f, .b, .t, .n, .returnKey, .delete, .commandReturn] {
            #expect(!model.handle(key, typing: false), "\(key) must not act on mail out of sight")
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spy.count("archive") == 0)
        #expect(model.openKey == nadia, "the email stays as it was left")
        #expect(model.pane == .none)
    }

    @Test func commandZRunsTheProjectsUndo() async {
        let (model, _) = await makeModel()
        model.show(.tasks)
        await model.projects.setStatus(project: 1, .onHold).value
        #expect(model.projects.project(1)?.status == .onHold)
        #expect(model.toasts.contains { $0.text == "Robot arm on hold" && $0.action != nil })
        #expect(model.handle(.commandZ, typing: false))
        #expect(await waitFor { model.projects.project(1)?.status == .active }, "Undo puts the whole project back")
    }

    @Test func escClosesTheStepCardThenThePreview() async {
        let (model, _) = await makeModel()
        model.show(.tasks)
        await model.projects.select(1).value
        await model.projects.sortWithAI().value
        #expect(model.projects.proposal != nil)
        model.projects.openStep(4)
        #expect(model.handle(.escape, typing: false))
        #expect(model.projects.openStepID == nil)
        #expect(model.projects.proposal != nil, "one thing at a time")
        #expect(model.handle(.escape, typing: false))
        #expect(model.projects.proposal == nil, "Cancel writes nothing")
        #expect(!model.handle(.escape, typing: false), "nothing left, so a view's own Esc may have it")
        #expect(!model.handle(.escape, typing: true), "a field's Esc is the field's")
    }

    @Test func theCommandBarOpensProjectsAndOffersTasksElsewhere() async {
        let (model, _) = await makeModel()
        #expect(model.commandItems.contains { $0.action == .showTasks })
        model.show(.calendar)
        #expect(model.commandItems.contains { $0.action == .showTasks })
        model.show(.tasks)
        #expect(!model.commandItems.contains { if case .open = $0.action { true } else { false } }, "no emails to open from here")
        model.commandQuery = "kitchen"
        let items = model.commandItems
        #expect(items.first?.action == .openProject(5))
        await model.run(items[0])
        #expect(model.mode == .tasks)
        #expect(model.projects.projectFilter == .onHold, "the column shows where the project is")
        #expect(model.projects.selectedProjectID == 5)
    }

    @Test func noWoozyTodoMeansNoTasksOffered() async {
        let (model, _) = await makeModel(projects: false)
        #expect(!model.projects.isOn)
        #expect(!model.commandItems.contains { $0.action == .showTasks })
    }

    /// Saved, but a launch opens on Home whatever was on show.
    @Test func theTasksSideIsSavedButALaunchOpensOnHome() async {
        let defaults = freshDefaults()
        defer { forget(defaults) }
        let (first, _) = await makeModel(defaults: defaults)
        first.show(.tasks)
        #expect(AppState.load(from: defaults)?.mode == "tasks")
        let (second, _) = await makeModel(defaults: defaults)
        second.restoreState()
        #expect(second.mode == .mail, "restoring leaves the side alone")
        second.startOnLaunch(arguments: ["WoozyMail"])
        #expect(second.mode == .home)
    }

    @Test func stillsAndTestsReadOnceInsteadOfWatching() async {
        let (model, _) = await makeModel()
        model.show(.tasks)
        #expect(model.projectsWatch == nil)
        model.watchesProjects = true
        model.show(.mail)
        model.show(.tasks)
        #expect(model.projectsWatch != nil)
        model.show(.mail)
        #expect(model.projectsWatch == nil, "leaving the screen stops the reading")
    }
}

@Suite struct SampleProjectsBehave {
    @Test func theRobotArmIsThePrototypes() async throws {
        let source = SampleProjects(now: snapshotNow)
        let detail = try await source.project(id: 1)
        #expect(detail.project.canStartCount == 2, "the step in progress is not one that can start")
        #expect(detail.project.nowTitle == "Wire the servo driver to the Pi")
        let layout = FlowLayout(detail: detail)
        #expect(layout.whereItsAt == "Wiring the servo driver, 2 more can start")
        #expect(layout.node(5)?.column == 1 && layout.node(9)?.column == 0 && layout.goalID == 10)
        #expect(detail.steps.filter(\.isIdea).count == 3)
    }

    @Test func aLoopIsRefusedAndNothingChanges() async throws {
        let source = SampleProjects(now: snapshotNow)
        await #expect(throws: MailError.self) { try await source.addDependency(task: 1, after: 10) }
        #expect(try await source.project(id: 1).steps.first { $0.id == 1 }?.after == [])
        await #expect(throws: MailError.self) {
            try await source.applyPlan(add: [StepLink(task: 9, after: 8)], remove: [], order: [])
        }
        #expect(try await source.project(id: 1).steps.first { $0.id == 9 }?.after == [])
    }

    @Test func undoPutsBackOnlyThatChangeAndRefusesOnceItHasMoved() async throws {
        let source = SampleProjects(now: snapshotNow)
        let first = try await source.addDependency(task: 9, after: 5)
        let second = try await source.updateProject(id: 2, name: nil, icon: nil, color: nil, status: .onHold)
        #expect(first != nil && second != nil)
        try await source.undo(changeID: first!)
        #expect(try await source.project(id: 1).steps.first { $0.id == 9 }?.after == [])
        #expect(try await source.project(id: 2).project.status == .onHold, "a newer change is left alone")
        let rename = try await source.rename(task: 22, title: "Script the eel chase")
        _ = try await source.rename(task: 22, title: "Script the shark chase")
        await #expect(throws: MailError.self) { try await source.undo(changeID: rename!) }
        #expect(try await source.updateProject(id: 2, name: "Tidepool game", icon: nil, color: nil, status: nil) == nil, "a write that changes nothing has no change id")
    }

    @Test func notAProjectSendsOpenStepsBackToTheList() async throws {
        let source = SampleProjects(now: snapshotNow)
        let change = try await source.dissolveProject(id: 3)
        let loose = try await source.looseTasks().map(\.id)
        #expect(loose.contains(33) && loose.contains(32) && !loose.contains(30), "done steps stay where they were")
        #expect(try await source.projects(includeArchived: false).allSatisfy { $0.id != 3 })
        try await source.undo(changeID: change!)
        #expect(try await source.projects(includeArchived: false).contains { $0.id == 3 && $0.status == .active })
    }
}
