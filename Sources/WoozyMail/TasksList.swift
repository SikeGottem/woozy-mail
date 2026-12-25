// Today's tasks from Woozy Todo, drawn in the mail app: a heading with the count, a circle to tick each one, and a line to type a new one. The same view sits in the calendar's column, under the day strip beside mail, and behind the title bar's word in a narrow window.
import SwiftUI
import WoozyMailCore

/// The Today lane as rows. The circles sit in a margin `margin` wide and the words start after it, so the list takes the
/// text edge of whatever it is put in. A tick strikes the row at once; the list drops it when Woozy Todo has.
struct TasksList: View {
    @Bindable var model: AppModel
    /// The margin the circles sit in. The words start on its far side.
    var margin: CGFloat = Edge.text - Edge.box
    /// Where the heading's words start. Nil puts them on the rows' text edge.
    var headingInset: CGFloat?
    var style: TypeStyle = .body
    /// Off where a heading above already says what this is.
    var showsHeading = true
    /// Off in the day strip, where a time would cut the title: the due words go to the row's tooltip instead.
    var showsTime = true
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?

    enum Field: Hashable { case add }

    private var tasks: TasksModel { model.tasks }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsHeading {
                SectionHeader(title: "Tasks", count: tasks.openCount == 0 ? nil : tasks.openCount) {
                    // An old list never passes for a current one.
                    if let since = tasks.staleSince {
                        Text("As of \(fullTime(since, now: model.now))").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                    }
                }
                .padding(.leading, headingInset ?? margin)
                .padding(.trailing, Space.m)
            }
            if case .unavailable(let why) = tasks.status {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(why).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    TextButton(title: Verb.tryAgain, tone: .accent, help: "Read the list again") { Task { await tasks.refresh() } }
                }
                .padding(.leading, margin)
                .padding(.trailing, Space.m)
                .padding(.bottom, Space.s)
            }
            CatchUpLine(tasks: tasks, margin: margin, style: style, now: model.now)
            PileLine(tasks: tasks, margin: margin, style: style, now: model.now)
            ForEach(tasks.items) { item in
                row(item)
                    .draggableTask(item, tasks: tasks)
                    .transition(Moves.view(reduce: reduceMotion))
            }
            ForEach(tasks.pending) { stand in
                pendingRow(stand)
                    .transition(Moves.view(reduce: reduceMotion))
            }
            if tasks.status == .ready, tasks.items.isEmpty, tasks.pending.isEmpty {
                Text("Nothing left for today.").type(.note).foregroundStyle(ink.secondary)
                    .padding(.leading, margin)
                    .frame(minHeight: Height.compact)
                    .transition(.opacity)
            }
            addRow
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: tasks.items.map(\.id))
        .animation(Moves.snappy(reduce: reduceMotion), value: tasks.pending.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today's tasks")
    }

    /// In a margin too narrow to leave air round a tick, the marks sit a little left of centre so they clear the words.
    private var markNudge: CGFloat { margin < 26 ? -2 : 0 }

    private var lineInset: CGFloat { style == .body ? Space.xs : Space.xs + 1 }

    private func row(_ item: TodoItem) -> some View {
        let done = tasks.isTicked(item)
        let square = ink.style.printedMarks
        return HStack(alignment: .top, spacing: 0) {
            ZStack {
                IconButton(icon: square ? (done ? "checkmark.square.fill" : (item.inProgress ? "square.dashed" : "square"))
                                        : (done ? "checkmark.circle.fill" : (item.inProgress ? "circle.dotted" : "circle")),
                           label: done ? "Done" : "Tick off \(item.title)", help: done ? "Done" : "Tick it off", on: done, onColour: ink.tickDone, tick: true) {
                    tasks.tick(item)
                }
                .disabled(done)
            }
            .frame(width: margin)
            .offset(x: markNudge)
            Text(item.title).type(style).foregroundStyle(done ? ink.secondary : ink.primary).strikethrough(done)
                .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, lineInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsTime, !done, let due = dueWords(item) {
                Text(due.words).type(.note).foregroundStyle(due.late ? ink.red : ink.secondary).monospacedDigit().lineLimit(1).fixedSize()
                    .padding(.vertical, Space.xs)
                    .padding(.leading, Space.s)
            }
        }
        .padding(.trailing, Space.m)
        .frame(minHeight: Height.compact)
        .modifier(OptionalHelp(help: showsTime || done ? nil : dueWords(item).map { $0.late ? "Late" : ($0.words.hasPrefix("From ") ? $0.words : "Due \($0.words)") }))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title)\(dueWords(item).map { ", \($0.words)" } ?? "")\(done ? ", done" : "")")
    }

    /// A task typed here that Woozy Todo has not answered for yet.
    private func pendingRow(_ stand: TasksModel.Pending) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack { ProgressDot() }.frame(width: margin, height: Height.compact).accessibilityLabel("Adding")
            Text(stand.title).type(style).foregroundStyle(ink.secondary).lineLimit(2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, lineInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.trailing, Space.m)
        .frame(minHeight: Height.compact)
    }

    /// Return adds what is typed to Today, as typed.
    private var addRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Image(systemName: "plus").icon(IconSize.inline).foregroundStyle(ink.secondary).frame(width: margin).offset(x: markNudge).accessibilityHidden(true)
            LineField(label: "Add a task", text: Binding(get: { tasks.draft }, set: { tasks.draft = $0 }), placeholder: "Add a task",
                      focus: $focus, field: .add, width: nil, style: style)
                .onSubmit { tasks.add() }
                .help("Add it to today, Return")
        }
        .padding(.trailing, Space.m)
        .padding(.top, Space.xs)
        .frame(minHeight: Height.compact)
    }

    /// "5 pm" for a time today, "late" once the list counts it late today, and a quiet "From Tue" for a day that has gone by.
    private func dueWords(_ item: TodoItem) -> (words: String, late: Bool)? {
        if let late = item.minutesLate, late > 0 { return ("late", true) }
        if let from = CatchUp.fromWords(item.dueDate, now: model.now) { return (from, false) }
        guard let time = item.dueTime, item.dueDate == LocalTime.dayString(model.now) else { return nil }
        return readableTime(String(time.prefix(5))).map { ($0, false) }
    }
}

/// Today's tasks behind one quiet word in the title bar, for a window too narrow to show the list anywhere else.
struct TasksButton: View {
    @Bindable var model: AppModel
    @State private var open = false

    var body: some View {
        let count = model.tasks.openCount
        TextButton(title: count == 0 ? "Tasks" : (count == 1 ? "1 task" : "\(count) tasks"), tone: .quiet, help: "Today's tasks") {
            open.toggle()
        }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            AdaptiveCardBody(maxHeight: 420, inset: 0) {
                TasksList(model: model, margin: Height.compact + Space.xs)
                    .padding(.leading, Space.xs)
                    .padding(.bottom, Space.l)
            }
            .frame(width: 320, alignment: .top)
            .inked()
        }
    }
}
