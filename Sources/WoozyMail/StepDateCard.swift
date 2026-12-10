// The small card that opens beside a step's card to set its due day: a typed field read by the to-do bar's own date parser, Today, Tomorrow and Next week, a month calendar drawn by the app, and No date.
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
            HStack(spacing: 0) {
                Chip(title: "Today", on: step.dueDate == picks.today) { save(picks.today) }
                Spacer(minLength: Space.xs)
                Chip(title: "Tomorrow", on: step.dueDate == picks.tomorrow) { save(picks.tomorrow) }
                Spacer(minLength: Space.xs)
                Chip(title: "Next week", on: step.dueDate == picks.nextWeek) { save(picks.nextWeek) }
            }
            MonthView(model: model, selected: step.dueDate) { save($0) }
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

    private func saveTyped() {
        if let understood { save(understood) }
    }

    private func save(_ day: String?) {
        model.setDue(task: step.id, day: day)
        model.closeDatePicker()
    }
}

/// The calendar, drawn here: month and year with chevrons, the week's initials from its first day (Monday unless Settings says otherwise), and cells that fill the card's width (28 tall,
/// the smallest comfortable target). Today is in accent words, the due day a filled accent circle, the days of the months either
/// side quiet. One click on a day saves it. The months are `MonthGrid`'s, in Sydney days.
private struct MonthView: View {
    var model: ProjectsModel
    var selected: String?
    var pick: (String) -> Void
    @State private var shown: Date
    @Environment(\.ink) private var ink

    init(model: ProjectsModel, selected: String?, pick: @escaping (String) -> Void) {
        self.model = model
        self.selected = selected
        self.pick = pick
        _shown = State(initialValue: selected.flatMap { LocalTime.date(fromDay: $0) } ?? model.clock())
    }

    var body: some View {
        let weekStart = model.preferences.weekStart
        let weeks = MonthGrid.weeks(containing: shown, firstWeekday: weekStart.firstWeekday)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(Self.title(shown)).type(.note, .semibold).foregroundStyle(ink.primary)
                Spacer(minLength: 0)
                step("chevron.left", "Previous month", by: -1)
                step("chevron.right", "Next month", by: 1)
            }
            .frame(height: Height.compact)
            HStack(spacing: 0) {
                ForEach(Array(weekStart.columnInitials.enumerated()), id: \.offset) { _, letter in
                    Text(letter).type(.small).foregroundStyle(ink.secondary).frame(maxWidth: .infinity).frame(height: Space.xl)
                }
            }
            .accessibilityHidden(true)
            ForEach(weeks.indices, id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(weeks[week], id: \.day) { cell in
                        DayCell(cell: cell, on: cell.day == selected, today: cell.day == model.today) { pick(cell.day) }
                    }
                }
            }
        }
    }

    private func step(_ icon: String, _ label: String, by months: Int) -> some View {
        Button { shown = MonthGrid.month(months, from: shown) } label: {
            Image(systemName: icon).icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary)
                .frame(width: Height.compact, height: Height.compact).contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: ink.radius.compact, scales: false))
        .help(label)
        .accessibilityLabel(label)
    }

    static func title(_ date: Date) -> String {
        let format = DateFormatter()
        format.calendar = LocalTime.calendar
        format.timeZone = LocalTime.timeZone
        format.locale = Locale(identifier: "en_AU")
        format.dateFormat = "MMMM yyyy"
        return format.string(from: date)
    }

    /// "Thursday 10 December", for VoiceOver.
    static func spoken(_ day: String) -> String {
        guard let date = LocalTime.date(fromDay: day) else { return day }
        let format = DateFormatter()
        format.calendar = LocalTime.calendar
        format.timeZone = LocalTime.timeZone
        format.locale = Locale(identifier: "en_AU")
        format.dateFormat = "EEEE d MMMM"
        return format.string(from: date)
    }
}

private struct DayCell: View {
    var cell: MonthDay
    var on: Bool
    var today: Bool
    var pick: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            Text("\(cell.number)").type(.small, on || today ? .semibold : .regular)
                .foregroundStyle(on ? ink.onAccent : (today ? ink.accentText : (cell.inMonth ? ink.primary : ink.secondary.opacity(0.5))))
                .frame(width: Height.compact, height: Height.compact)
                .background(ink.mark.fill(on ? ink.accent : (hovering ? ink.hover : .clear)))
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(FaceStyle(radius: Height.compact / 2, scales: false))
        .onHover { hovering = $0 }
        .accessibilityLabel(MonthView.spoken(cell.day))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
