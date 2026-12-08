// Tests the Tasks page's three choices in Settings: which screen Tasks opens on, which way a tree runs for a project never turned, and the table's starting sort.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func make(defaults: UserDefaults? = nil) async -> (ProjectsModel, Preferences) {
    let projects = ProjectsModel(source: SampleProjects(now: snapshotNow), planner: SampleProjectPlanner(), clock: { snapshotNow })
    let prefs = Preferences()
    projects.preferences = prefs
    projects.useDefaults(defaults)
    await projects.refresh()
    return (projects, prefs)
}

private func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "woozy-tasks-prefs-\(UUID().uuidString)")! }

@MainActor
@Suite struct TasksPreferencesTests {
    @Test func tasksAreWiredNow() {
        for key in [Preferences.Key.tasksOpenOn, .treeDirection, .tableSort] { #expect(Preferences.isWired(key)) }
    }

    @Test func defaultsBehaveAsBefore() async {
        let (projects, _) = await make()
        projects.tasksShown()
        #expect(projects.screen == .tree)
        #expect(projects.table.sort == .treeOrder)
        #expect(projects.direction(for: 1) == .horizontal)
    }

    @Test(arguments: [(TasksOpenOn.tree, ProjectsModel.Screen.tree), (.table, .table), (.board, .board)])
    func aFixedScreenIsWornTheFirstTimeTasksShows(choice: TasksOpenOn, screen: ProjectsModel.Screen) async {
        let (projects, prefs) = await make()
        prefs.tasksOpenOn = choice
        projects.tasksShown()
        #expect(projects.screen == screen)
        // Switching by hand afterwards works, and showing Tasks again doesn't undo it.
        projects.screen = screen == .board ? .table : .board
        projects.tasksShown()
        #expect(projects.screen == (screen == .board ? .table : .board))
    }

    @Test func lastUsedRemembersTheLastScreenInTheDefaults() async {
        let defaults = freshDefaults()
        let (first, prefs) = await make(defaults: defaults)
        prefs.tasksOpenOn = .lastUsed
        first.tasksShown()
        #expect(first.screen == .tree, "nothing kept yet")
        first.screen = .board
        let (second, prefs2) = await make(defaults: defaults)
        prefs2.tasksOpenOn = .lastUsed
        second.tasksShown()
        #expect(second.screen == .board)
    }

    @Test func nilDefaultsKeepNoScreen() async {
        let (first, prefs) = await make()
        prefs.tasksOpenOn = .lastUsed
        first.screen = .table
        let (second, prefs2) = await make()
        prefs2.tasksOpenOn = .lastUsed
        second.tasksShown()
        #expect(second.screen == .tree)
    }

    @Test func aFixedDirectionFillsProjectsNeverTurned() async {
        let (projects, prefs) = await make()
        prefs.treeDirection = .vertical
        #expect(projects.direction(for: 1) == .vertical)
        projects.select(1)
        projects.setDirection(.horizontal)
        #expect(projects.direction(for: 1) == .horizontal, "a project turned by hand keeps its own")
        #expect(projects.direction(for: 2) == .vertical, "and the fixed way still fills the rest")
        prefs.treeDirection = .lastUsed
        #expect(projects.direction(for: 2) == .horizontal, "last used: the last way picked")
    }

    @Test func lastUsedDirectionIsTheOldBehaviour() async {
        let (projects, _) = await make()
        projects.select(1)
        projects.setDirection(.vertical)
        #expect(projects.direction(for: 2) == .vertical)
    }

    @Test func nilDefaultsKeepNoDirection() async {
        let (first, _) = await make()
        first.select(1)
        first.setDirection(.vertical)
        let (second, _) = await make()
        #expect(second.direction(for: 1) == .horizontal)
    }

    @Test(arguments: ProjectsModel.TableSort.allCases)
    func theTableStartsSortedAsPicked(sort: ProjectsModel.TableSort) async {
        let (projects, prefs) = await make()
        prefs.tableSort = sort
        projects.tasksShown()
        #expect(projects.table.sort == sort)
        projects.table.sort = .title
        projects.tasksShown()
        #expect(projects.table.sort == .title, "sorting by hand afterwards works")
    }

    @Test func aNewSortPickedInSettingsIsWornAtOnce() async {
        let (projects, prefs) = await make()
        projects.tasksShown()
        prefs.tableSort = .due
        #expect(projects.table.sort == .due)
        prefs.tableSort = .treeOrder
        #expect(projects.table.sort == .treeOrder)
    }
}
