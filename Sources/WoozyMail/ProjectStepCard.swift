// The floating card for one step on the project tree: its title, what it waits on and unlocks (each with the tree's own mark), its due date, one action that moves it along (Start, then Done, with Pause back; a waiting step offers only a quiet Start anyway), Add after, Add beside and Remove from project.
import SwiftUI
import WoozyMailCore

/// Opens beside a step on the tree. Every change goes through `ProjectsModel`, so it is drawn at once, confirmed by the engine
/// and undoable. Nothing is deleted: Verb.removeFromProject puts the task back in the plain list.
struct ProjectStepCard: View {
    static let width: CGFloat = 320

    var model: ProjectsModel
    var step: ProjectStep
    /// The tree's After line when the step is still waiting on others: "After the leader servos and buying power supplies".
    var waitingOn: String?
    @Environment(\.ink) private var ink
    @State private var title: String
    @State private var titleDirty = false
    @State private var adding: Adding?
    @State private var newTitle = ""
    @State private var editingLabel = false
    @State private var labelHover = false
    @State private var dueHover = false
    @FocusState private var focus: Field?

    enum Field: Hashable { case title, add }

    /// A new step typed in place, in the card, after or beside this one.
    enum Adding {
        case after, beside
        var prompt: String { self == .after ? "A step after this one" : "A step beside this one" }
    }

    /// The label column, wide enough for "Unlocks".
    private let labelWidth: CGFloat = 64

    init(model: ProjectsModel, step: ProjectStep, waitingOn: String? = nil) {
        self.model = model
        self.step = step
        self.waitingOn = waitingOn
        _title = State(initialValue: step.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            LineField(label: "Step title", text: $title, placeholder: "Title", focus: $focus, field: .title,
                      style: .title, weight: .semibold, lines: 1...3)
                .onChange(of: title) { _, newValue in
                    if newValue != step.title { titleDirty = true }
                }
                .onChange(of: step.title) { _, external in
                    if !titleDirty { title = external }
                }
                .onSubmit(commitTitle)
                .onChange(of: focus) { old, _ in if old == .title { commitTitle() } }
            row("After") { afterChips }
            row("Unlocks") { unlocksChips }
            row("Label") { labelValue }
            row("Due") { dueValue }
            if let adding { addLine(adding) }
            if let waitingOn, step.status == .todo {
                // Nothing filled offers to start a step that is still waiting: it says what it waits on instead.
                Text(FlowWords.display(waitingOn)).type(.note).foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                footer(roomy: true)
                footer(roomy: false)
            }
            .padding(.top, Space.xs)
        }
        .floatingCard(width: Self.width)
        // A click on the tree closes the card without taking focus from the title, so a rename in progress is kept here.
        .onDisappear(perform: commitTitle)
        .onExitCommand {
            if adding != nil { adding = nil } else { model.closeStep() }
        }
        .onChange(of: adding) { _, now in if now != nil { focus = .add } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step: \(step.title)")
    }

    private func row<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text(label).type(.note).foregroundStyle(ink.secondary).frame(width: labelWidth, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func commitTitle() {
        guard titleDirty else { return }
        titleDirty = false
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            title = step.title
        } else if clean != step.title {
            model.rename(task: step.id, to: clean)
        }
    }

    // MARK: After and Unlocks

    /// Whether something in this project, or outside it, is done. A task this screen cannot see counts as done, as the tree does.
    private func isDone(_ id: Int) -> Bool {
        let detail = model.detail
        let status = detail?.steps.first { $0.id == id }?.status ?? detail?.external.first { $0.id == id }?.status
        return status == nil || status == .done || status == .skipped
    }

    /// Steps in this project that could be waited on: not this step, not already linked, and nothing that waits on this step,
    /// directly or through others (that would make a loop, which the engine refuses).
    private var candidates: [ProjectStep] {
        guard let steps = model.detail?.steps else { return [] }
        var blocked: Set<Int> = [step.id]
        var grew = true
        while grew {
            grew = false
            for other in steps where !blocked.contains(other.id) && other.after.contains(where: blocked.contains) {
                blocked.insert(other.id)
                grew = true
            }
        }
        return steps.filter { $0.id > 0 && !$0.isIdea && $0.isOpen && !blocked.contains($0.id) && !step.after.contains($0.id) }
            .sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.id < $1.id }
    }

    private func opens(_ id: Int) -> (() -> Void)? {
        guard let other = model.detail?.steps.first(where: { $0.id == id }), other.id > 0, !other.isIdea else { return nil }
        return { model.openStep(id) }
    }

    /// A step's mark as the tree draws it: done, doing now, can start or waiting. A task outside the tree is done or waiting.
    private func state(of id: Int) -> StepState {
        if let node = model.layout?.node(id) { return node.state }
        return isDone(id) ? .done : .waiting
    }

    private var afterChips: some View {
        let options = candidates
        return VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(step.after, id: \.self) { id in
                DependencyChip(title: model.title(of: id), state: state(of: id), open: opens(id)) {
                    model.removeDependency(task: step.id, after: id)
                }
            }
            if step.after.isEmpty {
                Text("Nothing, it can start any time").type(.note).foregroundStyle(ink.secondary)
                    .frame(minHeight: Height.compact)
            }
            if !options.isEmpty {
                ChipMenu(title: "Add") {
                    ForEach(options) { other in
                        Button(other.title) { model.addDependency(task: step.id, after: other.id) }
                    }
                }
            }
        }
    }

    private var unlocksChips: some View {
        let list = model.unlocks(step.id)
        return Group {
            if list.isEmpty {
                Text("Nothing yet").type(.note).foregroundStyle(ink.secondary).frame(minHeight: Height.compact)
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(list) { next in
                        DependencyChip(title: next.title, state: state(of: next.id), open: opens(next.id), remove: nil)
                    }
                }
            }
        }
    }

    // MARK: Label and Due

    /// The name on this step's card (or its stage, which a step in one shares): its words, or a quiet "Add a label". Click edits
    /// it in place: Return saves, Escape cancels, empty takes it away.
    @ViewBuilder private var labelValue: some View {
        let label = model.label(ofStep: step.id)
        if editingLabel {
            LabelEditor(initial: label ?? "", placeholder: "Add a label", commit: { model.setLabel($0, forStep: step.id); editingLabel = false },
                        cancel: { editingLabel = false })
                .frame(minHeight: Height.compact)
        } else {
            quietButton(label ?? "Add a label", filled: label != nil, hovering: $labelHover,
                        help: label == nil ? "Name this step's card, like Visuals or Frontend" : "Rename the label") { editingLabel = true }
        }
    }

    /// The due day in words, or a quiet "Add a date"; either opens the date card beside this one.
    private var dueValue: some View {
        let due = Self.dueWords(step.dueDate)
        return quietButton(due ?? "Add a date", filled: due != nil, hovering: $dueHover,
                           help: due == nil ? "Set a due date" : "Change the due date") {
            if model.datePickerStepID == step.id { model.closeDatePicker() } else { model.pickDate(for: step.id) }
        }
    }

    /// A value drawn as words that opens something: a hover fill, primary ink when set, secondary when it only invites.
    private func quietButton(_ words: String, filled: Bool, hovering: Binding<Bool>, help: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        return Button(action: action) {
            Text(words).type(.note).foregroundStyle(filled ? ink.primary : ink.secondary).lineLimit(1)
                .padding(.horizontal, Edge.word)
                .frame(minHeight: Height.compact, alignment: .leading)
                .background(shape.fill(hovering.wrappedValue ? ink.hover : .clear))
                .contentShape(shape)
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .padding(.horizontal, -Edge.word)
        .onHover { hovering.wrappedValue = $0 }
        .help(help)
    }

    // MARK: Add after, Add beside

    private func addLine(_ kind: Adding) -> some View {
        LineField(label: kind.prompt, text: $newTitle, placeholder: kind.prompt, focus: $focus, field: .add, style: .note)
            .onSubmit {
                let words = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !words.isEmpty else { return }
                if kind == .after { model.addAfter(step.id, title: words) } else { model.addBeside(step.id, title: words) }
                newTitle = ""
                adding = nil
            }
            .onKeyPress(.escape) {
                adding = nil
                return .handled
            }
    }

    // MARK: Footer

    /// One primary moves the step along: Start while it is not started, Done while it is in progress (Pause puts it back to not
    /// started). Done is always its own click. When the words do not fit on one line, Add beside moves into the menu at the end.
    private func footer(roomy: Bool) -> some View {
        HStack(spacing: roomy ? Space.m : Space.l) {
            switch step.status {
            case .done, .skipped:
                // The engine keeps a done task done; only one finished here this session can be put back.
                if model.canReopen(step.id) {
                    TextButton(title: Verb.undoDone, tone: .accent, help: "Put it back to do") {
                        model.setStatus(task: step.id, .todo)
                        model.closeStep()
                    }
                }
            case .inProgress:
                MailButton(title: Verb.done, size: .compact, help: "Mark it done") {
                    model.setStatus(task: step.id, .done)
                    model.closeStep()
                }
                TextButton(title: Verb.pause, tone: .accent, help: "Back to not started") { model.setStatus(task: step.id, .todo) }
            case .todo where waitingOn != nil:
                // Still waiting: no filled button. Done and a quiet Start anyway, for when the wait no longer holds.
                TextButton(title: Verb.done, tone: .accent, help: "Mark it done") {
                    model.setStatus(task: step.id, .done)
                    model.closeStep()
                }
                TextButton(title: Verb.startAnyway, tone: .quiet, help: "Doing it now, though it still waits on other steps") {
                    model.start(step.id)
                }
            case .todo:
                MailButton(title: Verb.start, size: .compact, help: "Doing it now") { model.start(step.id) }
                TextButton(title: Verb.done, tone: .accent, help: "Mark it done") {
                    model.setStatus(task: step.id, .done)
                    model.closeStep()
                }
            }
            TextButton(title: Verb.addAfter, tone: .accent, help: "A new step that waits on this one") { adding = .after }
            if roomy {
                TextButton(title: Verb.addBeside, tone: .accent, help: "A new step that runs alongside this one") { adding = .beside }
            }
            Spacer(minLength: 0)
            IconMenu(icon: "ellipsis", label: "More", help: "More", size: .compact) {
                if !roomy { Button(Verb.addBeside) { adding = .beside } }
                Button(Verb.removeFromProject) {
                    model.removeFromProject(step.id)
                    model.closeStep()
                }
            }
        }
    }

    // MARK: Due

    /// "Wed 9 Dec" for a "YYYY-MM-DD" day.
    static func dueWords(_ day: String?) -> String? {
        guard let day, let date = LocalTime.date(fromDay: day) else { return nil }
        let format = DateFormatter()
        format.calendar = LocalTime.calendar
        format.timeZone = LocalTime.timeZone
        format.locale = Locale(identifier: "en_AU")
        format.dateFormat = "EEE d MMM"
        return format.string(from: date)
    }
}

/// A step named in the card's After or Unlocks row: the tree's mark for it and its whole title, wrapping. Click opens that
/// step's card. A step it waits on shows its mark turning into an x on hover: click it to stop waiting.
private struct DependencyChip: View {
    var title: String
    var state: StepState
    /// Nil when it is not a step on this tree (a task in another project), which has no card here.
    var open: (() -> Void)?
    /// Nil on Unlocks, which only names.
    var remove: (() -> Void)?
    @Environment(\.ink) private var ink
    @State private var hovering = false

    /// The mark's size: the tree's marker, a little smaller beside note words.
    private let markSize: CGFloat = 12

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        HStack(alignment: .top, spacing: Space.s) {
            mark.frame(width: markSize + Space.xs, height: FlowSizes.line(.note, ink.face))
            Button { open?() } label: {
                Text(FlowWords.display(title)).type(.note).foregroundStyle(ink.primary)
                    .lineLimit(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
            .disabled(open == nil)
        }
        .padding(.horizontal, Edge.word)
        .padding(.vertical, Space.xs)
        .background(shape.fill(hovering ? ink.hover : .clear))
        .contentShape(shape)
        .padding(.horizontal, -Edge.word)
        .onHover { hovering = $0 }
        .help(title)
    }

    @ViewBuilder private var mark: some View {
        let face = MarkerFace(shape: ink.mark, state: state, pulses: false).frame(width: markSize, height: markSize)
        if let remove {
            Button(action: remove) {
                ZStack {
                    if hovering {
                        Image(systemName: "xmark").icon(IconSize.inline - 2, .semibold).foregroundStyle(ink.secondary)
                    } else {
                        face
                    }
                }
                .frame(width: markSize + Space.xs, height: FlowSizes.line(.note, ink.face))
                .contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
            .help("Stop waiting on this")
            .accessibilityLabel("Stop waiting on \(title)")
        } else {
            face.accessibilityHidden(true)
        }
    }
}
