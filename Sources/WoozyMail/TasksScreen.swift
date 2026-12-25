// The Tasks screen's sheet: the toolbar (the open project's tile and name, the Tree, Table and Board switch, Add step) over the chosen view, the New project and edit sheet, and a scroll view that stills can draw.
import SwiftUI
import WoozyMailCore

/// The white sheet of the Tasks screen. The projects column sits on the window's ground beside it; in a narrow window the column
/// is hidden and the title becomes a menu of projects.
struct TasksSheet: View {
    @Bindable var model: AppModel
    var compact = false
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var adding = false

    private var projects: ProjectsModel { model.projects }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            if adding, canAdd { addLine }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: projects.selectedProjectID) { _, _ in adding = false }
        // Here rather than on the projects column, which a narrow window hides: New project has to open from either width.
        .sheet(item: Binding(get: { projects.sheet }, set: { projects.sheet = $0 })) { target in
            ProjectSheet(model: projects, target: target) { projects.sheet = nil }
        }
    }

    @ViewBuilder private var content: some View {
        if !projects.isOn {
            EmptyState(title: "Woozy Todo isn't on this Mac.", detail: "Projects and their steps come from Woozy Todo. Once it is installed they show here.")
                .padding(.horizontal, leading)
                .padding(.top, Space.xl)
            Spacer(minLength: 0)
        } else {
            switch projects.screen {
            case .tree: ProjectTreeView(model: projects)
            case .table: ProjectTableView(model: projects)
            case .board: ProjectBoardView(model: projects)
            }
        }
    }

    /// The title sits on the text edge of what is below it: the tree's margin, or the table and board's gutter.
    private var leading: CGFloat {
        if compact { return Edge.gutterCompact }
        return projects.screen == .tree ? FlowSizes.margin : Edge.gutter
    }

    // MARK: Toolbar

    /// One row like the calendar's header: the title as the headline, then the view switch and Add step as words. Short of room the
    /// title goes first, then Add step's word.
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(title: true, word: true)
            toolbarRow(title: false, word: true)
            toolbarRow(title: false, word: false)
        }
    }

    private func toolbarRow(title: Bool, word: Bool) -> some View {
        HStack(spacing: Space.m) {
            if title || compact { heading }
            Spacer(minLength: 0)
            if projects.isOn {
                HStack(spacing: 20) {
                    ForEach(ProjectsModel.Screen.allCases, id: \.self) { screen in
                        BarWord(title: screen.label, on: projects.screen == screen, help: "Show as a \(screen.label.lowercased())") { projects.screen = screen }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Show the tasks as")
                BarWord(title: word ? Verb.addStep : Verb.add, on: adding, help: addHelp) { adding.toggle() }
                    .accessibilityLabel(Verb.addStep)
                    .disabled(!canAdd)
                    .opacity(canAdd ? 1 : 0.45)
                    .padding(.leading, Space.xl)
            }
        }
        .frame(height: compact ? Height.regular : CalendarHeader.height - Space.m * 2)
        .padding(.leading, leading)
        .padding(.trailing, columns.trailing)
        .padding(.vertical, Space.m)
        // A click on the toolbar's empty space closes the open step's card.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { projects.closeStep() })
    }

    /// What the sheet is showing: the open project on the tree, or the table and board's scope.
    private var titleProject: ProjectSummary? {
        switch projects.screen {
        case .tree: return projects.selectedProject
        case .table, .board:
            if case .project(let id) = projects.table.scope { return projects.project(id) }
            return nil
        }
    }

    private var titleWords: String {
        if let project = titleProject { return project.name }
        switch projects.screen {
        case .tree: return Verb.tasks
        case .table, .board: return projects.table.scope == .loose ? "Not in a project" : "All tasks"
        }
    }

    @ViewBuilder private var heading: some View {
        let face = HStack(spacing: Space.s) {
            if let project = titleProject { ProjectIcon(project: project, size: .column) }
            Text(titleWords).font(ink.headline(compact ? 20 : 26, .semibold)).roleCase(.display).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            if compact && !isSnapshot {
                Image(systemName: "chevron.down").icon(IconSize.control, .semibold).foregroundStyle(ink.secondary).accessibilityHidden(true)
            }
        }
        if compact && !isSnapshot {
            // The column is hidden in a narrow window: its projects are behind the title.
            Menu {
                ForEach(projects.projects.filter { $0.status != .archived }) { project in
                    Button(project.name) { model.openProject(project.id) }
                }
            } label: { face }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Open another project")
        } else {
            face
        }
    }

    // MARK: Add step

    /// Where a new step goes: the open project on the tree; on the table and board the project in scope, or none.
    private var addProjectID: Int? {
        switch projects.screen {
        case .tree: return projects.selectedProjectID
        case .table, .board:
            if case .project(let id) = projects.table.scope { return id }
            return projects.table.scope == .loose ? nil : projects.selectedProjectID
        }
    }

    private var canAdd: Bool {
        guard projects.isOn, projects.status == .ready else { return false }
        return projects.screen != .tree || projects.selectedProjectID != nil
    }

    private var addHelp: String {
        if let id = addProjectID, let project = projects.project(id) { return "Add a step to \(project.name)" }
        return "Add a task in no project"
    }

    private var addLine: some View {
        let placeholder = addProjectID.flatMap { projects.project($0)?.name }.map { "New step in \($0)" } ?? "New task"
        return StepAddLine(placeholder: placeholder, close: { adding = false }) { title in
            projects.addStep(title, project: addProjectID)
        }
        .padding(.leading, leading)
        .padding(.trailing, compact ? Space.m : Space.l)
        .padding(.bottom, Space.s)
    }
}

/// The toolbar's add line. Return adds the step and keeps the line open for the next; Esc, or Return on an empty line, closes it.
private struct StepAddLine: View {
    enum Field: Hashable { case line }
    var placeholder: String
    var close: () -> Void
    var add: (String) -> Void
    @State private var text = ""
    @FocusState private var focus: Field?

    var body: some View {
        LineField(label: placeholder, text: $text, placeholder: placeholder, focus: $focus, field: .line, style: .body)
            .onSubmit {
                let title = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { close(); return }
                add(title)
                text = ""
                focus = .line
            }
            .onKeyPress(.escape) {
                close()
                return .handled
            }
            .onAppear { focus = .line }
    }
}

/// A scroll view in the live window, and the content laid out top down and cut at the bottom in a still, because ImageRenderer
/// draws a scroll view as an empty box.
struct SheetScroll<Content: View>: View {
    var axes: Axis.Set = .vertical
    @ViewBuilder var content: Content
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            content
                .fixedSize(horizontal: axes.contains(.horizontal), vertical: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        } else {
            ScrollView(axes) { content }
        }
    }
}

/// Applies drag and drop (or anything else ImageRenderer can't draw) only in the live window; a still draws the view without it.
private struct LiveOnly<Base: View, Live: View>: View {
    var base: Base
    var live: (Base) -> Live
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot { base } else { live(base) }
    }
}

extension View {
    func liveOnly<Live: View>(_ live: @escaping (Self) -> Live) -> some View { LiveOnly(base: self, live: live) }
}
