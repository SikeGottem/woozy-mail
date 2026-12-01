// The floating card for one step on the project tree: its title, where it is, what it waits on and unlocks, its due date, and Done, Add after, Add beside and Remove from project.
import SwiftUI
import WoozyMailCore

/// Opens beside a step on the tree. Every change goes through `ProjectsModel`, so it is drawn at once, confirmed by the engine
/// and undoable. Nothing is deleted: Verb.removeFromProject puts the task back in the plain list.
struct ProjectStepCard: View {
    static let width: CGFloat = 320

    var model: ProjectsModel
    var step: ProjectStep
    @Environment(\.ink) private var ink
    @State private var title: String
    @State private var adding: Adding?
    @State private var newTitle = ""
    @FocusState private var focus: Field?

    enum Field: Hashable { case title, add }

    /// A new step typed in place, in the card, after or beside this one.
    enum Adding {
        case after, beside
        var prompt: String { self == .after ? "A step after this one" : "A step beside this one" }
    }

    /// The label column, wide enough for "Unlocks".
    private let labelWidth: CGFloat = 64

    init(model: ProjectsModel, step: ProjectStep) {
        self.model = model
        self.step = step
        _title = State(initialValue: step.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            LineField(label: "Step title", text: $title, placeholder: "Title", focus: $focus, field: .title,
                      style: .title, weight: .semibold, lines: 1...3)
                .onSubmit(commitTitle)
                .onChange(of: focus) { old, _ in if old == .title { commitTitle() } }
            row("Where") { whereMenu }
            row("After") { afterChips }
            row("Unlocks") { unlocksChips }
            if let due = Self.dueWords(step.dueDate) {
                row("Due") { Text(due).type(.note).foregroundStyle(ink.primary) }
            }
            if let adding { addLine(adding) }
            ViewThatFits(in: .horizontal) {
                footer(roomy: true)
                footer(roomy: false)
            }
            .padding(.top, Space.xs)
        }
        .floatingCard(width: Self.width)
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
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            title = step.title
        } else if clean != step.title {
            model.rename(task: step.id, to: clean)
        }
    }

    // MARK: Where

    private var standing: ProjectsModel.Standing { model.standing(step) }

    private var dotColour: Color {
        switch standing {
        case .doingNow, .canStart: ink.accent
        case .waiting: ink.secondary
        case .done: ink.green
        }
    }

    private var whereMenu: some View {
        MenuWord(title: standing.label, dot: dotColour, label: "Where it is") {
            if step.status != .done || model.canReopen(step.id) {
                item("Doing now", on: step.status == .inProgress) { model.setStatus(task: step.id, .inProgress) }
                item("Not started", on: step.status == .todo) { model.setStatus(task: step.id, .todo) }
            }
            item(Verb.done, on: step.status == .done) { model.setStatus(task: step.id, .done) }
        }
    }

    private func item(_ words: String, on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            if on { Label(words, systemImage: "checkmark") } else { Text(words) }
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

    private var afterChips: some View {
        let options = candidates
        return Flow(spacing: Space.xl, lineSpacing: Space.xs) {
            ForEach(step.after, id: \.self) { id in
                DependencyChip(title: model.title(of: id), done: isDone(id), open: opens(id)) {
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
                Flow(spacing: Space.xl, lineSpacing: Space.xs) {
                    ForEach(list) { next in
                        DependencyChip(title: next.title, done: next.status == .done, open: opens(next.id), remove: nil)
                    }
                }
            }
        }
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

    /// Done is the card's one primary. When the words do not fit on one line, Add beside moves into the menu at the end.
    private func footer(roomy: Bool) -> some View {
        HStack(spacing: roomy ? Space.m : Space.l) {
            if step.status == .done {
                // The engine keeps a done task done; only one finished here this session can be put back.
                if model.canReopen(step.id) {
                    TextButton(title: Verb.undoDone, tone: .accent, help: "Put it back to do") {
                        model.setStatus(task: step.id, .todo)
                        model.closeStep()
                    }
                }
            } else {
                MailButton(title: Verb.done, size: .compact, help: "Mark it done") {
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
        guard let day, let date = Sydney.date(fromDay: day) else { return nil }
        let format = DateFormatter()
        format.calendar = Sydney.calendar
        format.timeZone = Sydney.timeZone
        format.locale = Locale(identifier: "en_AU")
        format.dateFormat = "EEE d MMM"
        return format.string(from: date)
    }
}

/// A step named in the card's After or Unlocks row. Click opens that step's card. A step it waits on shows a mark that turns
/// into an x on hover: click it to stop waiting.
private struct DependencyChip: View {
    var title: String
    var done: Bool
    /// Nil when it is not a step on this tree (a task in another project), which has no card here.
    var open: (() -> Void)?
    /// Nil on Unlocks, which only names.
    var remove: (() -> Void)?
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.compact, style: .continuous)
        HStack(spacing: Space.xs) {
            mark
            Button { open?() } label: {
                Text(title).type(.note).foregroundStyle(ink.primary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 190, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(FaceStyle(radius: Radius.compact, scales: false))
            .disabled(open == nil)
            .opacity(1)
        }
        .padding(.horizontal, Edge.word)
        .frame(minHeight: Height.compact)
        .background(shape.fill(hovering ? ink.hover : .clear))
        .contentShape(shape)
        .padding(.horizontal, -Edge.word)
        .onHover { hovering = $0 }
        .help(title)
    }

    @ViewBuilder private var mark: some View {
        if let remove {
            Button(action: remove) {
                Image(systemName: hovering ? "xmark" : (done ? "checkmark.circle.fill" : "circle"))
                    .icon(IconSize.inline, hovering ? .semibold : .medium)
                    .foregroundStyle(hovering ? ink.secondary : (done ? ink.green : ink.secondary))
                    .frame(width: IconSize.inline + Space.xs, height: Height.compact)
            }
            .buttonStyle(FaceStyle(radius: Radius.compact, scales: false))
            .help("Stop waiting on this")
            .accessibilityLabel("Stop waiting on \(title)")
        } else {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .icon(IconSize.inline)
                .foregroundStyle(done ? ink.green : ink.secondary)
                .accessibilityHidden(true)
        }
    }
}
