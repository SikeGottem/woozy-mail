// The Tasks screen's side of the app model: its keys, its command bar items, opening a project from the bar, the flow's direction entries, and reading Woozy Todo's projects while the screen is on show.
import Foundation
import WoozyMailCore

extension AppModel {
    /// Keys while the Tasks screen is on show. Only what the screen itself answers: the letter keys that act on mail do nothing
    /// here, so an email out of sight is never archived or moved. Esc closes a plus's line, the step card, then the Sort with AI preview.
    func handleTasks(_ key: Key, typing: Bool) -> Bool {
        switch key {
        case .commandK: toggleCommandBar(); return true
        case .commandR: Task { await projects.refresh() }; return true
        case .commandZ:
            // Only while a toast offers an Undo; otherwise text fields keep their own undo.
            guard !typing, canRunToast else { return false }
            runToastAction()
            return true
        case .escape:
            // A field's own Esc (an add line, a rename) belongs to it.
            guard !typing else { return false }
            if projects.addingAfterID != nil { projects.cancelAddAfter(); return true }
            if projects.openStepID != nil { projects.closeStep(); return true }
            if projects.proposal != nil { projects.cancelProposal(); return true }
            return false
        default:
            return false
        }
    }

    /// The command bar's "Show tasks", offered from mail and the calendar while Woozy Todo is there.
    var showTasksItem: CommandItem {
        CommandItem(id: "show-tasks", label: "Show tasks", hint: "⌘3", action: .showTasks, search: "tasks projects todo tree switch")
    }

    /// On the Tasks screen the bar opens a project by name, refreshes, and switches side.
    var tasksCommandItems: [CommandItem] {
        var items: [CommandItem] = projects.projects.filter { $0.status != .archived }.map { project in
            CommandItem(id: "project-\(project.id)", label: project.name, hint: ProjectSheet.word(project.status), action: .openProject(project.id),
                        search: "project open \(ProjectSheet.word(project.status))")
        }
        if projects.selectedProject != nil {
            for axis in FlowAxis.allCases {
                items.append(CommandItem(id: "tree-\(axis.rawValue)", label: axis.commandLabel, hint: projects.direction == axis ? "In use" : "",
                                         action: .treeDirection(axis), search: "tree flow direction layout horizontal vertical across down"))
            }
        }
        items.append(CommandItem(id: "refresh-tasks", label: "Refresh tasks", hint: "⌘R", action: .refresh, search: "sync fetch projects"))
        if showsHome { items.append(showHomeItem) }
        items.append(CommandItem(id: "show-mail", label: "Show mail", hint: "⌘1", action: .showMail, search: "inbox email switch"))
        if calendarIsOn { items.append(showCalendarItem) }
        items.append(CommandItem(id: "keys", label: "Keys", hint: "?", action: .keys, search: "keyboard shortcuts help"))
        let words = commandQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return items }
        return items.filter { "\($0.label) \($0.hint) \($0.search)".lowercased().contains(words) }
    }

    /// Opens a project's tree from the command bar, switching the column's filter to the project's status so it is in sight.
    func openProject(_ id: Int) {
        show(.tasks)
        if let project = projects.project(id), let filter = ProjectsModel.ProjectFilter.allCases.first(where: { $0.status == project.status }) {
            projects.projectFilter = filter
        }
        projects.select(id)
    }

    /// The Tasks screen came forward: the live app reads the projects again every few seconds while it stays; tests and stills
    /// read once.
    func startProjects() {
        guard projects.isOn else { return }
        projects.setAppActive(appActive)
        if watchesProjects {
            guard projectsWatch == nil else { return }
            let projects = projects
            projectsWatch = Task { await projects.run() }
        } else if projects.status == .idle {
            let projects = projects
            Task { await projects.refresh() }
        }
    }

    /// The Tasks screen went: no more reading in the background, and a drag that never landed is forgotten.
    func stopProjects() {
        projectsWatch?.cancel()
        projectsWatch = nil
        if projects.dragging != nil { projects.endDrag() }
    }

    /// Updates foreground state for both task/project pollers so background polling slows and return refreshes immediately.
    func setTasksAppActive(_ active: Bool) {
        tasks.setAppActive(active)
        projects.setAppActive(active)
    }

    /// True when the shared SQLite task database is active and may have a debounced export file to flush on sleep/quit.
    var hasDatabaseTasksExport: Bool {
        projects.hasDatabaseExport || tasks.hasDatabaseExport
    }

    /// Flushes any debounced `DatabaseProjects` export file before sleep or quit.
    func flushTasksExport() async {
        await projects.flushDatabaseExport()
        if !projects.hasDatabaseExport {
            await tasks.flushDatabaseExport()
        }
    }
}

extension FlowAxis {
    /// The words for this way in the View menu and the command bar.
    var commandLabel: String { self == .horizontal ? "Tree: left to right" : "Tree: top to bottom" }
    /// The header switch's glyph and tooltip.
    var glyph: String { self == .horizontal ? "arrow.right" : "arrow.down" }
    var help: String { self == .horizontal ? "Flow left to right" : "Flow top to bottom" }
}
