// The month on the white sheet: six weeks of days under their weekday names, its lines drawn once, each day with up to three of its events and a count of the rest; a day's number opens that day.
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// Six rows of seven days, its lines drawn once over the whole grid. All-day events lead as small filled bars, then timed ones
/// as a dot and a title, with the time in the tooltip. A click on a day's number or its "+2 more" shows that day on its own; a
/// click on an event opens its card.
struct MonthSheet: View {
    @Bindable var model: AppModel
    /// The grid's days and the month they are for. Handed in, not read from the model: a month fading out after a change of view
    /// is still alive, and reading the model it would shrink to the new view's days while it leaves.
    var days: [Date]
    var periodStart: Date
    var slide: AnyTransition
    @Environment(\.ink) private var ink

    /// How far a day's number, and the weekday name over it, sit in from the day's leading line.
    static let inset: CGFloat = Space.s

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(calendar.preferences.weekStart.columnNames.enumerated()), id: \.offset) { _, name in
                    // On the day numbers' edge.
                    Text(name).font(ink.words(15)).foregroundStyle(ink.secondary)
                        .fixedSize()
                        .padding(.leading, Self.inset + Space.hair)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 36)
            .accessibilityHidden(true)
            // Cards sit below the weekday names.
            .background { Color.clear.anchorPreference(key: EventAnchorKey.self, value: .bounds) { [CardLayer.headerKey: $0] } }
            if calendar.statusLine == .empty {
                EmptyState(title: CalendarModel.emptyWords(.month), detail: calendar.hiddenNote,
                           action: calendar.hiddenNote == nil ? .init(title: Verb.newEvent) { calendar.openNew() } : .init(title: Verb.show) { calendar.showHiddenOnShow() })
                    .padding(.leading, Space.m + Self.inset)
                    .padding(.bottom, Space.s)
            }
            GeometryReader { geometry in
                let rowHeight = geometry.size.height / 6
                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(days[min(days.count, row * 7)..<min(days.count, row * 7 + 7)], id: \.self) { day in
                                MonthCell(model: model, day: day, inMonth: CalendarPeriod.contains(day, start: periodStart, span: .month), height: rowHeight)
                                    .frame(width: geometry.size.width / 7, height: rowHeight, alignment: .top)
                            }
                        }
                    }
                }
                .id(periodStart)
                .transition(slide)
            }
            .clipped()
            .overlay { MonthLines().allowsHitTesting(false) }
        }
    }
}

/// The month's lines, each drawn once: one across the top and between the weeks, one between the days. None at the outer
/// sides or the bottom, so no corner is drawn twice.
private struct MonthLines: View {
    @Environment(\.ink) private var ink

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            Path { path in
                for row in 0..<6 {
                    let y = (CGFloat(row) * height / 6).rounded()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: width, y: y))
                }
                for column in 1..<7 {
                    let x = (CGFloat(column) * width / 7).rounded()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: height))
                }
            }
            .stroke(ink.rule, lineWidth: ink.hairline)
        }
    }
}

/// One day of the month grid. A day outside the month has a secondary number, and nothing else changes.
private struct MonthCell: View {
    @Bindable var model: AppModel
    var day: Date
    var inMonth: Bool
    var height: CGFloat
    @Environment(\.ink) private var ink
    @State private var hovering = false

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        let today = LocalTime.calendar.startOfDay(for: calendar.now)
        let isToday = day == today
        let focused = day == calendar.focusDay
        let items = calendar.agenda(on: day)
        // Room for the number and a "+N more" line; the rest holds event lines, at most three.
        let room = max(1, min(3, Int((height - 32 - 18) / 19)))
        let shown = Array(items.prefix(room))
        let more = items.count - shown.count
        VStack(alignment: .leading, spacing: Space.hair) {
            Button { calendar.showDay(day) } label: {
                Text("\(LocalTime.calendar.component(.day, from: day))").font(ink.words(15, inMonth ? .semibold : .regular)).monospacedDigit()
                    .foregroundStyle(inMonth || hovering ? ink.primary : ink.secondary)
                    .underline(focused && !isToday, color: ink.primary)
                    .frame(minWidth: DayNumber.size, minHeight: DayNumber.size, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle(radius: DayNumber.size / 2))
            .onHover { hovering = $0 }
            .help("Show this day")
            .accessibilityLabel("\(Words.weekday(day, long: true)) \(Words.dayMonth(day, now: calendar.now))\(isToday ? ", today" : ""), \(items.count == 1 ? "1 event" : "\(items.count) events")")
            .padding(.top, Space.xs)
            .padding(.leading, MonthSheet.inset)
            ForEach(shown) { event in
                MonthLine(model: model, event: event, day: day)
            }
            if more > 0 {
                Button { calendar.showDay(day) } label: {
                    Text("+\(more) more").type(.small).foregroundStyle(ink.secondary).padding(.leading, 6).contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.compact))
                .help("Show this day")
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Space.hair)
        // Today is the tinted day, as in the week.
        .background { if isToday { OpenBand() } }
        .contentShape(Rectangle())
        .onTapGesture { calendar.clickEmpty(day: day, at: nil) }
    }
}

/// An event's line in a month cell: a small filled bar for an all-day one; a dot and the title for a timed one, with its time
/// in the tooltip.
private struct MonthLine: View {
    @Bindable var model: AppModel
    var event: CalendarEvent
    var day: Date
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let calendar = model.calendar
        let look = EventLook.of(event, dark: ink.isDark, past: event.end <= calendar.now)
        // Printed in a theme's inks (Riso): an all-day bar as its block, a timed one's dot in its ink.
        let printed = ink.eventBlock(calendar.color(of: event), share: look.fill / EventLook.tint(dark: ink.isDark))
        let color = event.isAllDay ? (printed?.mark ?? calendar.color(of: event)) : ink.calendarMark(calendar.color(of: event))
        let open = calendar.selected?.id == event.id
        let needsAnchor = open || calendar.editingID == event.id
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Button { calendar.open(event) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if !event.isAllDay {
                    ink.mark.fill(look.dashed ? .clear : ink.style.loud == nil ? color : ink.loudFill(color))
                        .overlay(ink.mark.strokeBorder(ink.style.loud == nil ? color : ink.eventEdge(color), lineWidth: Stroke.outline)).frame(width: 7, height: 7)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                }
                Text(event.title).type(.small, .medium).foregroundStyle(event.isAllDay ? (printed?.words ?? ink.primary) : ink.primary)
                    .strikethrough(look.struck).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .loudWords(ink, on: event.isAllDay)
            .background(shape.fill(event.isAllDay ? ink.eventTint(color, look.fill * (hovering ? 1.3 : 1)) : (hovering ? ink.hover : .clear)))
            .background { if event.isAllDay, let printed { shape.fill(printed.colour).overlay(shape.strokeBorder(printed.edge, lineWidth: Stroke.outline)) } }
            .blockOutline(ink, shape: shape, on: event.isAllDay && ink.style.loud != nil)
            .overlay(shape.strokeBorder(open ? ink.eventEdge(color) : .clear, lineWidth: Stroke.focus))
            .contentShape(shape)
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .onHover { hovering = $0 }
        .background {
            if needsAnchor {
                Color.clear.anchorPreference(key: EventAnchorKey.self, value: .bounds) { [event.id: $0] }
            }
        }
        .help("\(event.title), \(eventTimeWords(event, now: calendar.now))")
        .eventMenu(model, event)
        .accessibilityLabel("\(event.title), \(event.isAllDay ? "all day" : clockTime(event.start))\(look.spoken.map { ", \($0)" } ?? "")")
    }
}
