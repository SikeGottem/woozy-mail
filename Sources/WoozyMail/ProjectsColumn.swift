// The Tasks screen's left column: projects with their icon tiles and where each one is at, a status filter, tasks in no project (each can become a project), and New project; tasks dragged onto a project move into it.
import SwiftUI
import UniformTypeIdentifiers
import WoozyMailCore

struct ProjectsColumn: View {
    var model: ProjectsModel
    @Environment(\.ink) private var ink
    @State private var showAllLoose = false
    @State private var looseTargeted = false

    /// How many loose tasks show before "N more".
    private static let looseLimit = 8

    var body: some View {
        SheetScroll {
            VStack(alignment: .leading, spacing: 0) {
                if case .unavailable(let why) = model.status {
                    unavailable(why)
                }
                // The column's title, as the calendar's month is: a heading, not a group label.
                Text("Projects").type(.title, .bold).foregroundStyle(ink.primary).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .frame(minHeight: Height.regular, alignment: .leading)
                    .padding(.leading, Edge.text)
                    .padding(.top, Space.s)
                filters
                    .padding(.leading, Edge.text)
                    .padding(.bottom, Space.xs)
                projectRows
                newProjectLine
                looseSection
            }
            .padding(.bottom, Space.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: Binding(get: { model.sheet }, set: { model.sheet = $0 })) { target in
            ProjectSheet(model: model, target: target) { model.sheet = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Projects")
    }

    // MARK: Projects

    private var filters: some View {
        TabRow {
            ForEach(ProjectsModel.ProjectFilter.allCases, id: \.self) { filter in
                Tab(title: filter.label, on: model.projectFilter == filter, help: "Show \(filter.label.lowercased()) projects") {
                    model.setFilter(filter)
                }
            }
        }
    }

    @ViewBuilder private var projectRows: some View {
        let rows = model.visibleProjects
        VStack(alignment: .leading, spacing: Space.hair) {
            ForEach(rows) { project in
                ProjectRow(model: model, project: project, selected: model.selectedProjectID == project.id,
                           edit: { model.openSheet(.edit(id: project.id)) })
            }
        }
        .padding(.horizontal, Edge.box)
        if rows.isEmpty, model.status == .ready {
            EmptyState(title: model.projectFilter == .active ? "No active projects." : "Nothing \(model.projectFilter.label.lowercased()).",
                       detail: model.projectFilter == .active ? "A project is a goal with steps, and what each step waits on." : nil,
                       action: model.projectFilter == .active ? EmptyState.Action(title: Verb.newProject) { model.openSheet(.new) } : nil)
                .padding(.leading, Edge.text)
                .padding(.trailing, Space.m)
                .padding(.top, Space.xs)
        } else if rows.isEmpty, model.status == .idle {
            EmptyState(title: "Reading your projects", busy: true)
                .padding(.leading, Edge.text)
                .padding(.top, Space.xs)
        }
    }

    /// "+ New project" under the list, as the prototype's add line: quiet words on a hairline.
    private var newProjectLine: some View {
        NewProjectLine { model.openSheet(.new) }
            // The plus sits in the tile column and the words on the names' edge.
            .padding(.leading, Edge.box + Space.s)
            .padding(.trailing, Edge.box + Space.s)
            .padding(.top, Space.s)
    }

    private func unavailable(_ why: String) -> some View {
        Banner(tone: .amber, text: why, actionTitle: Verb.tryAgain, action: { Task { await model.refresh() } }, inMargin: true)
            .padding(.top, Space.s)
            .padding(.trailing, Edge.box)
    }

    // MARK: Tasks in no project

    @ViewBuilder private var looseSection: some View {
        let tasks = model.loose
        let shown = showAllLoose ? tasks : Array(tasks.prefix(Self.looseLimit))
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Not in a project", count: tasks.isEmpty ? nil : tasks.count)
                .padding(.leading, Edge.text)
                .padding(.trailing, Edge.box)
            ForEach(shown) { task in
                LooseRow(model: model, task: task)
            }
            if tasks.count > Self.looseLimit {
                TextButton(title: showAllLoose ? "Show fewer" : "\(tasks.count - Self.looseLimit) more", tone: .accent) {
                    showAllLoose.toggle()
                }
                .padding(.leading, Edge.text)
            }
            if tasks.isEmpty, model.status == .ready {
                Text("Everything is in a project.").type(.note).foregroundStyle(ink.secondary)
                    .padding(.leading, Edge.text)
                    .frame(minHeight: Height.compact)
            }
        }
        .padding(.horizontal, 0)
        .background {
            // A task dragged here comes out of its project.
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(looseTargeted ? ink.selection : .clear)
                .padding(.horizontal, Edge.box)
        }
        .liveOnly {
            $0.onDrop(of: [.plainText], isTargeted: $looseTargeted) { providers in
                model.receive(providers) { _ in model.drop(onProject: nil) }
            }
        }
        .animation(Moves.hover, value: looseTargeted)
    }
}

// MARK: - A project

/// One project: its tile, name and where it is at. Click opens it; a task dropped on it moves in; the menu changes the whole project.
private struct ProjectRow: View {
    var model: ProjectsModel
    var project: ProjectSummary
    var selected: Bool
    var edit: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        HStack(alignment: .center, spacing: 0) {
            Button { model.select(project.id) } label: {
                HStack(alignment: .center, spacing: Space.s) {
                    ProjectIcon(project: project)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(project.name).type(.body).foregroundStyle(ink.primary).lineLimit(1)
                        // Where it's at in full when it fits; otherwise only what is in progress, never cut mid-phrase.
                        ViewThatFits(in: .horizontal) {
                            Text(TrunkLayout.whereItsAt(project)).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                            Text(TrunkLayout.whereItsAtShort(project)).type(.note).foregroundStyle(ink.secondary).lineLimit(1).fixedSize()
                            Text(TrunkLayout.whereItsAtShort(project)).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: Space.s)
                }
                .padding(.vertical, Space.s)
                .padding(.leading, Space.s)
                .frame(minHeight: Height.regular)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle(radius: Radius.control))
            .accessibilityLabel("\(project.name), \(TrunkLayout.whereItsAt(project))")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            if hovering || selected {
                menu.padding(.trailing, Space.xs).transition(.opacity)
            }
        }
        .background {
            if targeted {
                shape.fill(ink.selection).overlay(shape.strokeBorder(ink.accent, lineWidth: Stroke.focus))
            } else if selected {
                Color.clear.elevation(.object, radius: Radius.control, fill: ink.paper)
            } else {
                shape.fill(hovering ? ink.hover : .clear)
            }
        }
        .onHover { hovering = $0 }
        .liveOnly {
            $0.onDrop(of: [.plainText], isTargeted: $targeted) { providers in
                model.receive(providers) { _ in model.drop(onProject: project.id) }
            }
        }
        .contextMenu { items }
        .animation(Moves.hover, value: hovering)
        .animation(Moves.hover, value: targeted)
    }

    private var menu: some View {
        IconMenu(icon: "ellipsis", label: "\(project.name) options", help: "Rename, change its look or status", size: .compact) { items }
    }

    @ViewBuilder private var items: some View {
        Button("Rename", action: edit)
        Button("Icon and colour", action: edit)
        Menu("Status") {
            ForEach(ProjectStatus.allCases, id: \.self) { status in
                Button { model.setStatus(project: project.id, status) } label: {
                    if project.status == status { Label(ProjectSheet.word(status), systemImage: "checkmark") } else { Text(ProjectSheet.word(status)) }
                }
            }
        }
        Divider()
        Button(Verb.notAProject) { model.notAProject(project.id) }
    }
}

// MARK: - A task in no project

/// A task in no project: its words on the text edge, a drag handle for the whole row, and Verb.makeItAProject on hover.
private struct LooseRow: View {
    var model: ProjectsModel
    var task: ProjectStep
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(task.title).type(.note).foregroundStyle(ink.primary).lineLimit(2).multilineTextAlignment(.leading)
                .padding(.vertical, Space.xs)
                .padding(.leading, Edge.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if hovering {
                TextButton(title: Verb.makeItAProject, tone: .accent, help: "This task becomes the goal of a new project") {
                    model.makeProject(fromTask: task.id)
                }
                .padding(.leading, Space.s)
                .padding(.trailing, Edge.word)
                .transition(.opacity)
            }
        }
        .frame(minHeight: Height.compact)
        .padding(.trailing, Edge.box)
        .background {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(hovering ? ink.hover : .clear)
                .padding(.horizontal, Edge.box)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .liveOnly {
            $0.onDrag {
                model.beginDrag(.loose(task.id))
                return NSItemProvider(object: task.title as NSString)
            }
        }
        .contextMenu {
            Button(Verb.makeItAProject) { model.makeProject(fromTask: task.id) }
        }
        .animation(Moves.hover, value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(task.title)
        .accessibilityAction(named: Verb.makeItAProject) { model.makeProject(fromTask: task.id) }
    }
}

/// The add line under the projects: a plus in the margin, "New project" in secondary, and a hairline under it. Opens the sheet.
private struct NewProjectLine: View {
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: "plus").icon(IconSize.control, .medium).frame(width: Height.compact)
                Text(Verb.newProject).type(.note)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? ink.primary : ink.secondary)
            .frame(height: Height.compact)
            .overlay(alignment: .bottom) {
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.leading, Height.compact + Space.s)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: Radius.compact, scales: false))
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help("Make a project")
        .accessibilityLabel(Verb.newProject)
    }
}
