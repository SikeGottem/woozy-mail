// The calendar's header as Unfold draws it: today at the left, when you are free as the headline, then Back, Today, Next and how much to show, over an ordinary week; and the calendars, small month and lists behind one word in the top bar.
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// The header over the week: the same three parts as an open email's.
struct CalendarHeader: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns

    static let height: CGFloat = 80

    private var calendar: CalendarModel { model.calendar }
    /// With today on show the headline says when you are free; any other period says which it is.
    private var atToday: Bool { calendar.showsToday && calendar.isAligned }

    private var headline: String {
        if calendar.span != .month, atToday, calendar.statusLine != .fetching {
            return FreeWords.today(events: calendar.visible, now: calendar.now)
        }
        return calendar.span == .month ? calendar.monthTitle
            : CalendarPeriod.title(start: calendar.periodStart, span: calendar.span, now: model.now, short: columns.stacked, weekends: calendar.preferences.showsWeekends)
    }

    var body: some View {
        Group {
            if columns.stacked {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(Words.weekday(calendar.now, long: true)).font(ink.words(15, .semibold)).foregroundStyle(ink.primary)
                        Text(day).font(ink.words(15)).foregroundStyle(ink.secondary)
                    }
                    title
                    HStack(spacing: Space.l) { steps; Spacer(minLength: Space.s); spans }
                }
                .padding(.vertical, Space.m)
            } else {
                HStack(spacing: columns.gap) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Words.weekday(calendar.now, long: true)).font(ink.words(15, .semibold)).foregroundStyle(ink.primary)
                        Text(day).font(ink.words(15)).foregroundStyle(ink.secondary)
                    }
                    .lineLimit(1)
                    .frame(width: columns.left, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 20) {
                        steps
                        Color.clear.frame(width: 0, height: 1)
                        spans
                    }
                    .fixedSize()
                }
                .frame(minHeight: Self.height)
            }
        }
        .padding(.leading, columns.leading).padding(.trailing, columns.trailing)
        // A click on the header's empty space closes the open event.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { calendar.clickAway() })
        .overlay(alignment: .bottom) { BandRule() }
        .accessibilityElement(children: .contain)
    }

    /// "26 November".
    private var day: String {
        let parts = LocalTime.calendar.dateComponents([.month, .day], from: calendar.now)
        return "\(parts.day ?? 1) \(LocalTime.calendar.monthSymbols[(parts.month ?? 1) - 1])"
    }

    private var title: some View {
        HStack(spacing: Space.m) {
            Text(headline)
                .font(ink.headline(columns.stacked ? 22 : 26, .semibold))
                .roleCase(.display)
                .foregroundStyle(ink.primary)
                .lineLimit(columns.stacked ? 2 : 1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
                .help(atToday ? "Between 8 am and 6 pm today, from the calendars on show" : headline)
            if calendar.statusLine == .fetching { ProgressDot().accessibilityLabel("Fetching your calendar") }
        }
    }

    private var steps: some View {
        HStack(spacing: 20) {
            BarWord(title: "Back", help: "Previous \(calendar.span.noun), K") { calendar.step(-1) }
                .accessibilityLabel("Previous \(calendar.span.noun)")
            BarWord(title: Verb.today, on: atToday, help: Verb.help(calendar.span == .day ? Verb.today : "This \(calendar.span.noun)", key: "T")) { calendar.showToday() }
            BarWord(title: "Next", help: "Next \(calendar.span.noun), J") { calendar.step(1) }
                .accessibilityLabel("Next \(calendar.span.noun)")
        }
    }

    private var spans: some View {
        let middle: CalendarSpan = calendar.narrow ? .threeDays : .week
        return HStack(spacing: 20) {
            ForEach([(CalendarSpan.day, "D"), (middle, "W"), (.month, "M")], id: \.0) { span, key in
                BarWord(title: span.label, on: calendar.span == span, help: "\(span.label), \(key)") { calendar.setSpan(span) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("How much to show")
    }
}

/// "Calendars" in the top bar: opens the small month, the calendars to switch on and off, today's tasks and the dates found in
/// mail.
struct CalendarsMenu: View {
    @Bindable var model: AppModel
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        let hidden = !model.calendar.hidden.isEmpty
        Button { open.toggle() } label: { BarWordFace(title: "Calendars", chevron: true, on: hidden || open, hovering: hovering) }
            .buttonStyle(FaceStyle(radius: 5, scales: false))
            .onHover { hovering = $0 }
            .help("Jump to a day, show or hide a calendar, and see dates from your mail")
            .accessibilityLabel("Calendars")
            .accessibilityValue(hidden ? "Some are hidden" : "")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                CalendarColumn(model: model)
                    .padding(.top, Space.s)
                    .frame(width: 290, height: 640)
                    .background(SheetFill().ignoresSafeArea())
                    .inked()
            }
            // Opening an email or another place from it closes it.
            .onChange(of: model.mode) { _, _ in open = false }
    }
}

/// "4 tasks to do" under today's name: opens the list, where they can be ticked off or dragged onto the day.
struct TasksToDo: View {
    @Bindable var model: AppModel
    /// What is on today, or with nothing on it the pile there is to clear. Nil when there is neither.
    private var words: String? {
        let count = model.tasks.openCount
        if count > 0 { return count == 1 ? "1 task to do" : "\(count) tasks to do" }
        let pile = model.tasks.pile.count
        return pile > 0 && model.tasks.status == .ready ? ClearPile.lineWords(pile) : nil
    }
    @Environment(\.ink) private var ink
    @State private var open = false
    @State private var tall: CGFloat = 240
    @State private var hovering = false

    var body: some View {
        if model.tasks.isOn, let words = words ?? (open ? "No tasks to do" : nil) {
            Button { open.toggle() } label: {
                Text(words)
                    .font(ink.words(13)).foregroundStyle(ink.primary).lineLimit(1)
                    .underline(hovering, color: ink.secondary)
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FaceStyle(radius: 5, scales: false))
            .onHover { hovering = $0 }
            .help("See today's tasks")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                ScrollView(.vertical) {
                    TasksList(model: model, style: .note)
                        .padding(.horizontal, Space.m)
                        .padding(.bottom, Space.l)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                // As tall as its tasks, up to a point.
                .frame(width: 310, height: min(max(tall, 120), 420))
                    .background(SheetFill().ignoresSafeArea())
                    .inked()
            }
        }
    }
}

extension View {
    /// The panel an event opens in: the same tint as an open email, over the week it belongs to.
    func openCard(width: CGFloat) -> some View { modifier(OpenCard(width: width)) }
}

private struct OpenCard: ViewModifier {
    var width: CGFloat
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        content
            .padding(18)
            .frame(width: width, alignment: .leading)
            .background { OpenBand().clipShape(RoundedRectangle(cornerRadius: ink.radius.box, style: .continuous)) }
            .elevation(.floating, radius: ink.radius.box)
    }
}
