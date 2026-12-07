// The small card that opens beside a step's card to set its due day: a typed field read by the to-do bar's own date parser, Today, Tomorrow and Next week, a month calendar, and No date.
import SwiftUI
import WoozyMailCore

/// Opens beside the step card (from its Due row, or Pick a date… on the step's menu). One click on a day saves it and closes;
/// typed words ("fri", "tomorrow", "9 dec") show what they mean as they are typed and Return saves them. Every save goes through
/// `ProjectsModel.setDue`, so it is drawn at once and undoable.
struct StepDateCard: View {
    static let width: CGFloat = 264

    var model: ProjectsModel
    var step: ProjectStep
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var text: String
    @FocusState private var focus: Bool?

    init(model: ProjectsModel, step: ProjectStep, typed: String = "") {
        self.model = model
        self.step = step
        _text = State(initialValue: typed)
    }

    /// What the typed words mean, as a day; nil while they mean nothing.
    private var understood: String? { model.dueFromText(text) }

    var body: some View {
        let picks = model.duePicks
        VStack(alignment: .leading, spacing: Space.s) {
            LineField(label: "Due date", text: $text, placeholder: "Type a day: fri, tomorrow, 9 dec", focus: $focus, field: true, style: .note)
                .onSubmit(saveTyped)
            reading
            HStack(spacing: Space.xs) {
                Chip(title: "Today", on: step.dueDate == picks.today) { save(picks.today) }
                Chip(title: "Tomorrow", on: step.dueDate == picks.tomorrow) { save(picks.tomorrow) }
                Chip(title: "Next week", on: step.dueDate == picks.nextWeek) { save(picks.nextWeek) }
            }
            if isSnapshot {
                MonthGrid(model: model, selected: step.dueDate) { save($0) }
            } else {
                DatePicker("Pick a day", selection: pickedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .environment(\.calendar, Sydney.calendar)
                    .environment(\.timeZone, Sydney.timeZone)
                    .tint(ink.accent)
            }
            if step.dueDate != nil {
                TextButton(title: "No date", tone: .accent, help: "Take the date away") { save(nil) }
            }
        }
        .floatingCard(width: Self.width)
        .onAppear { focus = true }
        .onExitCommand { model.closeDatePicker() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Due date for \(step.title)")
    }

    /// What the typed words mean: the day in the card's own words, or a quiet "Not a date yet" once something is typed.
    @ViewBuilder private var reading: some View {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            EmptyView()
        } else if let understood, let words = ProjectStepCard.dueWords(understood) {
            Text(words + "  ·  Return to save").type(.note, .semibold).foregroundStyle(ink.accentText).lineLimit(1)
        } else {
            Text("Not a date yet").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
        }
    }

    /// The calendar's day: a click on one saves it and closes.
    private var pickedDate: Binding<Date> {
        Binding(get: { step.dueDate.flatMap { Sydney.date(fromDay: $0) } ?? model.clock() },
                set: { save(Sydney.dayString($0)) })
    }

    private func saveTyped() {
        if let understood { save(understood) }
    }

    private func save(_ day: String?) {
        model.setDue(task: step.id, day: day)
        model.closeDatePicker()
    }
}

/// A month drawn from plain cells, for the stills (the Mac's own calendar control cannot be drawn there): the month of the due
/// day, or of today, with Monday first and the due day filled in accent.
private struct MonthGrid: View {
    var model: ProjectsModel
    var selected: String?
    var pick: (String) -> Void
    @Environment(\.ink) private var ink

    var body: some View {
        let calendar = Sydney.calendar
        let anchor = selected.flatMap { Sydney.date(fromDay: $0) } ?? model.clock()
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = (calendar.component(.weekday, from: first) + 5) % 7
        let today = model.today
        VStack(spacing: 0) {
            Text(Self.title(first)).type(.note, .semibold).foregroundStyle(ink.primary)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: Height.compact)
            HStack(spacing: 0) {
                ForEach(Array("MTWTFSS".enumerated()), id: \.offset) { _, letter in
                    Text(String(letter)).type(.small).foregroundStyle(ink.secondary).frame(maxWidth: .infinity).frame(height: Space.xl)
                }
            }
            ForEach(0..<((lead + days + 6) / 7), id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let day = week * 7 + column - lead + 1
                        if (1...days).contains(day) {
                            let iso = Sydney.dayString(calendar.date(byAdding: .day, value: day - 1, to: first) ?? first)
                            let on = iso == selected
                            Button { pick(iso) } label: {
                                Text("\(day)").type(.small, on || iso == today ? .semibold : .regular)
                                    .foregroundStyle(on ? ink.onAccent : (iso == today ? ink.accentText : ink.primary))
                                    .frame(width: Space.xl + Space.xs, height: Space.xl + Space.xs)
                                    .background(Circle().fill(on ? ink.accent : .clear))
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: Space.xl + Space.xs)
                        }
                    }
                }
            }
        }
    }

    static func title(_ date: Date) -> String {
        let format = DateFormatter()
        format.calendar = Sydney.calendar
        format.timeZone = Sydney.timeZone
        format.locale = Locale(identifier: "en_AU")
        format.dateFormat = "MMMM yyyy"
        return format.string(from: date)
    }
}
