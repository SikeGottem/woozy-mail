// The Tasks screen's table view: every task in every project (and the loose ones) as one row each, grouped and sorted by choice, with status and project editable in the row and rows draggable onto a group.
import SwiftUI
import WoozyMailCore
import WoozyTodoCore

// MARK: - Shared by the table and the board

extension ProjectsModel.Standing {
    /// The dot that stands for this standing in a menu word.
    func colour(_ ink: MailInk) -> Color {
        switch self {
        case .doingNow: ink.accent
        case .canStart: ink.choiceMark
        // The prototype's waiting dot is the rule colour: quiet, so what can be picked stands out.
        case .waiting: ink.rule
        case .done: ink.doneMark
        }
    }
}

/// A project's mark in a row: its icon tile, or an empty ring for a task in no project.
struct TaskProjectMark: View {
    var project: ProjectSummary?
    @Environment(\.ink) private var ink

    var body: some View {
        if let project {
            ProjectIcon(project: project, size: .row)
        } else {
            Circle().strokeBorder(ink.secondary, lineWidth: Stroke.outline).frame(width: 9, height: 9)
                .frame(width: 20, height: 20).accessibilityHidden(true)
        }
    }
}

/// A menu item with a checkmark when it is the current choice.
@ViewBuilder func taskMenuItem(_ title: String, on: Bool, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// "Wed 9 Dec" for a "YYYY-MM-DD" day, and whether it has passed.
enum TaskDue {
    static func words(_ day: String?) -> String? {
        guard let day, let date = LocalTime.date(fromDay: day) else { return nil }
        return Formatters.date("EEE d MMM", locale: "en_AU", timeZone: LocalTime.timeZone).string(from: date)
    }

    /// `today` is the model's (`ProjectsModel.today`), so stills read late the same way on any day.
    static func isLate(_ row: ProjectsModel.TaskRow, today: String) -> Bool {
        guard let day = row.step.dueDate, row.standing != .done else { return false }
        return day < today
    }
}

/// Scope, status, grouping, sort and Hide done, as one wrapping line: the Mac's own pop-up menus and a plain checkbox. The board leaves out grouping and status.
struct TaskFilterBar: View {
    var model: ProjectsModel
    var showsGroup = true
    var showsStatus = true
    @Environment(\.ink) private var ink

    var body: some View {
        Flow(spacing: Space.xl, lineSpacing: Space.xs) {
            SystemMenu(title: scopeTitle, label: "Which tasks", bezel: true) {
                taskMenuItem("All tasks", on: model.table.scope == .all) { model.table.scope = .all }
                taskMenuItem("Not in a project", on: model.table.scope == .loose) { model.table.scope = .loose }
                Divider()
                ForEach(model.projects.filter { $0.status != .archived }) { project in
                    taskMenuItem(project.name, on: model.table.scope == .project(project.id)) { model.table.scope = .project(project.id) }
                }
            }
            if showsStatus {
                SystemMenu(title: model.table.standing?.label ?? "Any status", label: "Status", bezel: true) {
                    taskMenuItem("Any status", on: model.table.standing == nil) { model.table.standing = nil }
                    Divider()
                    ForEach(ProjectsModel.Standing.allCases, id: \.self) { standing in
                        taskMenuItem(standing.label, on: model.table.standing == standing) { model.table.standing = standing }
                    }
                }
            }
            if showsGroup {
                labelled("Group by") {
                    SystemMenu(title: model.table.group.label.lowercased(), label: "Group by", bezel: true) {
                        ForEach(ProjectsModel.TableGroup.allCases, id: \.self) { group in
                            taskMenuItem(group.label, on: model.table.group == group) { model.table.group = group }
                        }
                    }
                }
            }
            labelled("Sort by") {
                SystemMenu(title: model.table.sort.label.lowercased(), label: "Sort by", bezel: true) {
                    ForEach(ProjectsModel.TableSort.allCases, id: \.self) { sort in
                        taskMenuItem(sort.label, on: model.table.sort == sort) { model.table.sort = sort }
                    }
                }
            }
            CheckWord(title: "Hide done", on: Binding(get: { model.table.hideDone }, set: { model.table.hideDone = $0 }))
        }
        .padding(.top, Space.l)
    }

    private var scopeTitle: String {
        switch model.table.scope {
        case .all: "All tasks"
        case .loose: "Not in a project"
        case .project(let id): ProjectsModel.short(model.project(id)?.name ?? "A project", 24)
        }
    }

    private func labelled<Content: View>(_ words: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: Space.xs) {
            Text(words).type(.note).foregroundStyle(ink.secondary)
            content()
        }
        .fixedSize()
    }
}

// MARK: - Table

struct ProjectTableView: View {
    var model: ProjectsModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    private let statusWidth: CGFloat = 130
    private let projectWidth: CGFloat = 170
    private let dueWidth: CGFloat = 90
    private let afterWidth: CGFloat = 220
    /// Under this the After column goes, so the title keeps room.
    private let wideWidth: CGFloat = 1000

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= wideWidth
            let activeProjects = model.projects.filter { $0.status != .archived }
            SheetScroll {
                VStack(alignment: .leading, spacing: 0) {
                    TaskFilterBar(model: model)
                    let sections = model.tableSections
                    if sections.isEmpty {
                        EmptyState(title: "No tasks here", detail: "Change the filters, or show what is done.",
                                   action: model.table.hideDone ? .init(title: "Show done") { model.table.hideDone = false } : nil)
                            .padding(.top, Space.xl)
                    } else {
                        header(wide: wide)
                        if isSnapshot {
                            sectionRows(sections: sections, wide: wide, projects: activeProjects)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                sectionRows(sections: sections, wide: wide, projects: activeProjects)
                            }
                        }
                    }
                }
                .padding(.horizontal, Edge.gutter)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func sectionRows(sections: [ProjectsModel.TaskSection], wide: Bool, projects: [ProjectSummary]) -> some View {
        ForEach(sections) { section in
            TableSectionHeader(model: model, section: section)
            ForEach(section.rows) { row in
                TableRowView(model: model, row: row, wide: wide, showsProject: showsProject, projects: projects,
                             widths: (statusWidth, projectWidth, dueWidth, afterWidth))
            }
        }
    }

    /// Grouped by project, each group's heading already names it: the column would only repeat it.
    private var showsProject: Bool { model.table.group != .project }

    private func header(wide: Bool) -> some View {
        HStack(spacing: Space.l) {
            Text("Task").frame(maxWidth: .infinity, alignment: .leading)
            Text("Where").frame(width: statusWidth, alignment: .leading)
            if showsProject { Text("Project").frame(width: projectWidth, alignment: .leading) }
            Text("Due").frame(width: dueWidth, alignment: .leading)
            if wide { Text("After").frame(width: afterWidth, alignment: .leading) }
        }
        .type(.note, .semibold, role: .label)
        .foregroundStyle(ink.secondary)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.s)
        .overlay(alignment: .bottom) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
    }
}

/// A group's heading. It takes a dropped row: onto a project it moves the task there, onto a status it sets that status.
private struct TableSectionHeader: View {
    var model: ProjectsModel
    var section: ProjectsModel.TaskSection

    /// The group's count, as the tree counts: steps only, with any ideas said apart ("16 steps, 3 ideas").
    static func count(_ section: ProjectsModel.TaskSection) -> String {
        let ideas = section.rows.count { $0.step.isIdea }
        let steps = section.rows.count - ideas
        guard ideas > 0, steps > 0 else { return "\(section.rows.count)" }
        return "\(steps) \(steps == 1 ? "step" : "steps"), \(ideas) \(ideas == 1 ? "idea" : "ideas")"
    }
    @Environment(\.ink) private var ink
    @State private var targeted = false

    var body: some View {
        if section.title.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: Space.s) {
                if section.standing == nil { TaskProjectMark(project: section.project) }
                else if let standing = section.standing { Dot(color: standing.colour(ink), size: 9) }
                Text(section.title).type(.note, .semibold, role: .label).foregroundStyle(ink.secondary)
                Text(Self.count(section)).type(.note).foregroundStyle(ink.secondary).monospacedDigit()
                Spacer(minLength: 0)
            }
            .frame(minHeight: Height.compact)
            .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(targeted ? ink.hover : .clear).padding(.horizontal, -Edge.word))
            .padding(.top, Space.xl)
            .padding(.bottom, Space.xs)
            .liveOnly {
                $0.onDrop(of: [.plainText], isTargeted: $targeted) { providers in
                    guard section.acceptsDrops else { return false }
                    return model.receive(providers) { item in
                        if let standing = section.standing { model.drop(task: item.taskID, on: standing) }
                        else { model.drop(onProject: section.project?.id) }
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

private struct TableRowView: View {
    var model: ProjectsModel
    var row: ProjectsModel.TaskRow
    var wide: Bool
    var showsProject = true
    var projects: [ProjectSummary]
    var widths: (status: CGFloat, project: CGFloat, due: CGFloat, after: CGFloat)
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let step = row.step
        HStack(alignment: .firstTextBaseline, spacing: Space.l) {
            Text(step.title)
                .type(.body)
                .foregroundStyle(row.standing == .done ? ink.secondary : ink.primary)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            statusMenu.frame(width: widths.status, alignment: .leading)
            if showsProject { projectMenu.frame(width: widths.project, alignment: .leading) }
            due.frame(width: widths.due, alignment: .leading)
            if wide { after.frame(width: widths.after, alignment: .leading) }
        }
        .frame(minHeight: Height.regular)
        .padding(.vertical, Space.xs)
        .background(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous).fill(hovering ? ink.hover : .clear).padding(.horizontal, -Space.s))
        .overlay(alignment: .bottom) { Rectangle().fill(ink.rule).frame(height: ink.hairline) }
        .onHover { hovering = $0 }
        .liveOnly {
            $0.onDrag {
                model.beginDrag(step.isIdea ? .idea(step.id) : (step.projectID == nil ? .loose(step.id) : .step(step.id)))
                return NSItemProvider(object: step.title as NSString)
            }
        }
        .help(step.title)
    }

    /// An idea is in the project but not on the tree yet: it says so rather than "Can start".
    private var statusMenu: some View {
        SystemMenu(title: row.step.isIdea ? "Idea" : row.standing.label,
                   dot: row.step.isIdea ? ink.rule : row.standing.colour(ink), label: "Where it is") {
            // The engine keeps a done task done; only one finished here this session can be put back.
            if row.standing != .done || model.canReopen(row.step.id) {
                taskMenuItem("Doing now", on: row.standing == .doingNow) { _ = model.start(row.step.id) }
                taskMenuItem(Verb.notStarted, on: row.standing == .canStart || row.standing == .waiting) { _ = model.setStatus(task: row.step.id, .todo) }
            }
            taskMenuItem("Done", on: row.standing == .done) { _ = model.setStatus(task: row.step.id, .done) }
        }
    }

    private var projectMenu: some View {
        SystemMenu(title: ProjectsModel.short(row.project?.name ?? "Not in a project", 20),
                   dot: row.project.map { ink.projectColour($0) }, colour: row.project == nil ? ink.secondary : ink.primary, label: "Project") {
            ForEach(projects) { project in
                taskMenuItem(project.name, on: row.project?.id == project.id) { _ = model.move(row.step.id, toProject: project.id) }
            }
            Divider()
            taskMenuItem("Not in a project", on: row.project == nil) { _ = model.move(row.step.id, toProject: nil) }
        }
    }

    @ViewBuilder private var due: some View {
        if let words = TaskDue.words(row.step.dueDate) {
            Text(words).type(.note).foregroundStyle(TaskDue.isLate(row, today: model.today) ? ink.red : ink.secondary).lineLimit(1)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var after: some View {
        if row.waitingOnNames.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            Text(row.waitingOnNames.joined(separator: ", ")).type(.note).foregroundStyle(ink.secondary).lineLimit(1).truncationMode(.tail)
        }
    }
}
