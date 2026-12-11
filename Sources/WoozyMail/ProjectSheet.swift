// The sheet for a new project or an existing one's look and status: name, icon, colour, status, and Verb.planWithAI steps to review before Create.
import SwiftUI
import WoozyMailCore

/// What the sheet is for. `focusIcon` opens an existing project at its icon picker.
enum ProjectSheetTarget: Identifiable, Hashable {
    case new
    case edit(id: Int)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let id): "edit-\(id)"
        }
    }
}

struct ProjectSheet: View {
    var model: ProjectsModel
    var target: ProjectSheetTarget
    var close: () -> Void

    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    @State private var name = ""
    @State private var goal = ""
    @State private var icon: String?
    /// True once an icon is picked by hand, so a suggestion from the name stops overriding it.
    @State private var iconPicked = false
    @State private var colourIndex = 0
    @State private var ready = false

    enum Field: Hashable {
        case name, goal
        case step(Int)
    }

    private var editingID: Int? {
        if case .edit(let id) = target { return id }
        return nil
    }

    /// The project being edited, as the model draws it now (so a click shows at once).
    private var project: ProjectSummary? { editingID.flatMap { model.project($0) } }
    private var isNew: Bool { editingID == nil }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var shownIcon: String? { isNew ? (iconPicked ? icon : (icon ?? ProjectGlyphs.suggestion(forName: name))) : (project?.icon ?? icon) }

    var body: some View {
        // Hugs its natural height instead of inflating to 640pt; scrolls only when AI steps overflow.
        AdaptiveCardBody(maxHeight: 640, inset: 0) {
            VStack(alignment: .leading, spacing: Space.l) {
                header
                look
                if let project { statusRow(project) }
                if isNew, model.canPlan { planBlock }
                if isNew, !model.proposedSteps.isEmpty {
                    stepsBlock
                        .transition(Moves.view(reduce: reduceMotion))
                }
                footer
            }
            .padding(.horizontal, Edge.gutter)
            .padding(.vertical, Space.xl)
            .animation(Moves.snappy(reduce: reduceMotion), value: model.proposedSteps.count)
        }
        .frame(width: 480, alignment: .top)
        .background(ink.paper)
        .inked()
        .onAppear(perform: start)
        .onDisappear(perform: finish)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isNew ? Verb.newProject : "Edit project")
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center, spacing: Space.m) {
            ProjectIcon(icon: shownIcon, name: trimmedName, colour: ink.paletteColour(colourIndex))
            LineField(label: "Project name", text: $name, placeholder: "Project name", focus: $focus, field: Field.name, width: nil,
                      style: .title, weight: .semibold)
                .onSubmit { if isNew { create() } else { commitName() } }
        }
    }

    private var look: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            FactRow(label: "Icon", alignment: .top) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Height.compact, maximum: Height.compact), spacing: Space.xs)],
                          alignment: .leading, spacing: Space.xs) {
                    ForEach(ProjectGlyphs.all, id: \.symbol) { glyph in iconCell(glyph) }
                }
            }
            FactRow(label: "Colour", alignment: .top) {
                HStack(spacing: Space.xs) {
                    ForEach(0..<ProjectPalette.hexes.count, id: \.self) { index in colourCell(index) }
                }
            }
        }
    }

    private func iconCell(_ glyph: ProjectGlyphs.Glyph) -> some View {
        let on = shownIcon == glyph.symbol
        return PickCell(on: on, help: glyph.label, label: glyph.label) {
            icon = glyph.symbol
            iconPicked = true
            if let editingID { model.setLook(project: editingID, icon: glyph.symbol, color: nil) }
        } face: {
            Image(systemName: glyph.symbol).icon(IconSize.control, on ? .semibold : .medium)
                .foregroundStyle(on ? ink.paletteColour(colourIndex) : ink.secondary)
        }
    }

    private func colourCell(_ index: Int) -> some View {
        let on = colourIndex == index
        let label = ProjectPalette.names[index]
        return PickCell(on: on, help: label, label: label) {
            colourIndex = index
            if let editingID { model.setLook(project: editingID, icon: nil, color: ProjectPalette.hex(index)) }
        } face: {
            Dot(color: ink.paletteColour(index), size: 14)
        }
    }

    private func statusRow(_ project: ProjectSummary) -> some View {
        FactRow(label: "Status") {
            Flow(spacing: Space.xl, lineSpacing: Space.xs) {
                ForEach(ProjectStatus.allCases, id: \.self) { status in
                    Chip(kind: .choice, title: Self.word(status), on: project.status == status) {
                        model.setStatus(project: project.id, status)
                    }
                }
            }
        }
    }

    private var planBlock: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            FactRow(label: "Goal") {
                LineField(label: "Goal", text: $goal, placeholder: "What is it for? One sentence", focus: $focus, field: Field.goal, width: nil)
                    .onSubmit(plan)
            }
            HStack(spacing: Space.s) {
                TextButton(title: model.aiBusy ? "Planning…" : Verb.planWithAI, tone: .accent, busy: model.aiBusy,
                           help: "Suggest steps to review. Nothing is made until Create", action: plan)
                    .disabled(trimmedName.isEmpty)
                if model.proposedSteps.isEmpty, !model.aiBusy {
                    Text("Steps it suggests are shown here to review first.").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                }
            }
        }
    }

    private var stepsBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Steps", count: model.proposedSteps.count) {
                TextButton(title: "Clear", tone: .quiet, help: "Drop the suggested steps") { model.clearProposedSteps() }
            }
            .padding(.top, 0)
            ForEach(Array(model.proposedSteps.enumerated()), id: \.offset) { index, step in
                stepRow(index, step)
            }
            Text("They are added with the project when you click Create.").type(.note).foregroundStyle(ink.secondary)
                .padding(.top, Space.s)
        }
    }

    private func stepRow(_ index: Int, _ step: ProposedStep) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Text("\(index + 1)").type(.note).foregroundStyle(ink.secondary).monospacedDigit()
                .frame(width: 20, height: Height.compact, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                LineField(label: "Step \(index + 1)", text: Binding(get: { model.proposedSteps.indices.contains(index) ? model.proposedSteps[index].title : "" },
                                                                  set: { model.renameProposedStep(at: index, to: $0) }),
                          placeholder: "Step", focus: $focus, field: Field.step(index), width: nil, style: .note)
                if let words = afterWords(step) {
                    Text(words).type(.tiny).foregroundStyle(ink.secondary).lineLimit(1).padding(.top, Space.hair)
                }
            }
            IconButton(icon: "xmark", label: "Remove step \(index + 1)", help: "Leave this step out") { model.removeProposedStep(at: index) }
        }
    }

    private var footer: some View {
        HStack(spacing: Space.l) {
            if isNew {
                MailButton(title: "Create", help: "Create the project, Return", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
                TextButton(title: "Cancel", tone: .quiet, help: "Close without making it, Esc") { close() }
                    .keyboardShortcut(.cancelAction)
            } else {
                MailButton(title: "Done", help: "Close, Return") { commitName(); close() }
                    .keyboardShortcut(.defaultAction)
                if let id = editingID {
                    Spacer(minLength: Space.l)
                    TextButton(title: Verb.notAProject, tone: .destructive,
                               help: "Its open steps go back to the plain list and the project is archived") {
                        close()
                        model.notAProject(id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.s)
    }

    // MARK: Actions

    private func start() {
        if let project {
            name = project.name
            colourIndex = ProjectPalette.index(of: project.color) ?? (projectDotIndex(project.name) ?? 0)
            icon = project.icon
            iconPicked = project.icon != nil
        } else {
            // Steps already planned (a still staged before the sheet opened) come with the name and goal they were planned for;
            // otherwise `openSheet(.new)` has cleared them.
            if !model.proposedSteps.isEmpty, let planned = model.plannedFor {
                name = planned.name
                goal = planned.goal
            }
            colourIndex = ProjectPalette.firstUnused(by: model.projects)
        }
        ready = true
        focus = .name
    }

    private func finish() {
        // A name typed but not confirmed still counts when the sheet is closed any other way; a plan nobody created is dropped.
        if !isNew { commitName() } else { model.clearProposedSteps() }
    }

    private func commitName() {
        guard let editingID, ready, !trimmedName.isEmpty, project?.name != trimmedName else { return }
        model.renameProject(editingID, to: trimmedName)
    }

    private func create() {
        guard !trimmedName.isEmpty else { return }
        let steps = model.proposedSteps
        model.createProject(name: trimmedName, icon: shownIcon, color: ProjectPalette.hex(colourIndex), steps: steps)
        close()
    }

    private func plan() {
        guard !trimmedName.isEmpty else { return }
        model.planSteps(name: trimmedName, goal: goal)
    }

    /// "After the CAD and the wiring", from a proposed step's links to earlier proposed steps.
    private func afterWords(_ step: ProposedStep) -> String? {
        let shorts = step.after.compactMap { model.proposedSteps.indices.contains($0) ? StepWords.shortTitle(model.proposedSteps[$0].title) : nil }
        return shorts.isEmpty ? nil : StepWords.afterText(shorts)
    }

    static func word(_ status: ProjectStatus) -> String {
        switch status {
        case .active: "Active"
        case .onHold: "On hold"
        case .done: "Done"
        case .archived: "Archived"
        }
    }
}

/// One cell of a picker: 28 square at the compact radius, the `selection` fill when picked, the hover fill under the pointer.
private struct PickCell<Face: View>: View {
    var on: Bool
    var help: String
    var label: String
    var action: () -> Void
    @ViewBuilder var face: Face
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Button(action: action) {
            face
                .frame(width: Height.compact, height: Height.compact)
                .background(shape.fill(on ? ink.selection : (hovering ? ink.hover : .clear)))
                .overlay { if ink.increaseContrast && !on { shape.strokeBorder(ink.rule, lineWidth: Stroke.outline) } }
                .contentShape(shape)
                .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact))
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
