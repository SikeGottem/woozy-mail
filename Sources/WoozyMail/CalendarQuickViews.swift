// The calendar toolbar's quick-add line, the event form's "which events?" answers for a repeating event, and an event's right-click menu (Duplicate, Delete).
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// The quick-add line in the calendar's toolbar: the one paper box, a plus in its margin. Return opens the new event's form
/// filled in from the words ("lunch with Sam fri 1pm"); nothing is written until Add there.
struct QuickAddField: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @FocusState private var focused: Bool

    static let width: CGFloat = 248
    static let prompt = "Quick add: lunch fri 1pm"

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "plus").icon(IconSize.control).foregroundStyle(ink.secondary).accessibilityHidden(true)
            if isSnapshot {
                Text(calendar.quickAddText.isEmpty ? Self.prompt : calendar.quickAddText)
                    .type(.note)
                    .foregroundStyle(calendar.quickAddText.isEmpty ? ink.secondary : ink.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(text: Binding(get: { calendar.quickAddText }, set: { calendar.quickAddText = $0 }), prompt: Text(Self.prompt).foregroundStyle(ink.secondary)) { Text("Quick add") }
                    .textFieldStyle(.plain)
                    .type(.note)
                    .focused($focused)
                    .onSubmit(submit)
                    // Esc leaves the line, so the calendar's keys work again.
                    .onExitCommand { focused = false }
                    .accessibilityLabel("Quick add an event")
                    .accessibilityHint("Type what and when, then Return to see it in the event form")
            }
        }
        .boxField(focused: focused)
        .frame(width: Self.width)
        // The calendar never opens with the caret here, or J, K and the other keys would type into it. Only this line's own
        // focus is let go, so a form being typed in keeps its caret.
        .onAppear { DispatchQueue.main.async { focused = false } }
        .help("Type what and when, like \"dentist tomorrow 3:30-4:15\", then Return. It opens in the form to check before Add.")
    }

    private func submit() {
        guard model.quickAdd(calendar.quickAddText) else { return }
        calendar.quickAddText = ""
        focused = false
    }
}

/// "Change which events?" or "Delete which events?", in the form's footer's place: one answer per line, the plainest first.
/// For a change, Only this event is the one filled button (Return); for a delete every answer is red words, as Delete is.
/// Under the answers, when a change past this one can't be taken back, one quiet line says so.
struct SeriesAnswers: View {
    var question: CalendarModel.SeriesQuestion
    var answer: (SeriesScope) -> Void
    var cancel: () -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(question.words).type(.body, .semibold).foregroundStyle(ink.primary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(question.scopes, id: \.self) { scope in
                    if !question.deleting && scope == .single {
                        MailButton(title: scope.words, role: .primary, size: .compact, help: Verb.help(scope.words, key: "Return")) { answer(scope) }
                            .padding(.bottom, Space.xs)
                    } else {
                        TextButton(title: scope.words, tone: question.deleting ? .destructive : .accent) { answer(scope) }
                    }
                }
            }
            if let note = question.note {
                Text(note).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextButton(title: Verb.cancel, tone: .quiet, help: Verb.help(Verb.cancel, key: "Esc")) { cancel() }
                .padding(.top, Space.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question.words)
    }
}

extension View {
    /// An event's right-click menu: Duplicate (⌘D), and Delete for one that can be changed here (which asks first for a
    /// repeating one).
    func eventMenu(_ model: AppModel, _ event: CalendarEvent) -> some View {
        contextMenu {
            Button("Duplicate") { model.calendar.duplicate(event) }
            if model.calendar.canChange(event) {
                Button(Verb.delete) { model.calendar.requestDelete(event) }
            }
        }
    }
}
