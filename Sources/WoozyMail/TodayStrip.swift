// The calendar while mail is in use: one day in a narrow strip beside the open email, with what is on, the now line, and a block with Add where an event the email states would go. A click opens the calendar.
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

struct TodayStrip: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)

    static let hourHeight: CGFloat = 44
    static let gutter: CGFloat = 44

    private var calendar: CalendarModel { model.calendar }

    /// Changes only when the strip switches to another day or email suggestion, never on wall-clock drift.
    private struct StripScrollKey: Equatable {
        var day: Date
        var suggestionStart: Date?
    }

    var body: some View {
        let day = model.stripDay
        let scrollKey = StripScrollKey(day: day, suggestionStart: model.suggestionSpan?.start)
        VStack(alignment: .leading, spacing: 0) {
            header(day)
            allDay(day)
            Rectangle().fill(ink.rule).frame(height: ink.hairline)
            if isSnapshot {
                // Up to twelve hours, less when the tasks under it need the room.
                Color.clear.frame(maxHeight: 12 * Self.hourHeight)
                    .overlay(alignment: .top) { grid(day).frame(height: 24 * Self.hourHeight, alignment: .top).offset(y: -CGFloat(openingHour(day)) * Self.hourHeight) }
                    .clipped()
            } else {
                ScrollView(.vertical) { grid(day) }
                    .scrollIndicators(.hidden)
                    .scrollPosition($position)
                    .onAppear { scroll(to: openingHour(day), animated: false) }
                    .onChange(of: scrollKey) { _, _ in scroll(to: openingHour(day), animated: true) }
            }
            if model.tasks.isOn { tasks }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your calendar")
    }

    /// Today's tasks from Woozy Todo, pinned under the day: the circles in the hour gutter, the words on the events' edge. A
    /// long list scrolls inside its own room and never pushes the day out.
    private var tasks: some View {
        // No times: the grid above holds the day's hours, and a time would cut the title. The tooltip keeps it.
        let list = TasksList(model: model, margin: Self.gutter, headingInset: Space.m + Space.hair, style: .note, showsTime: false).padding(.bottom, Space.m)
        return VStack(spacing: 0) {
            Rectangle().fill(ink.rule).frame(height: ink.hairline)
            if isSnapshot {
                list
            } else {
                ViewThatFits(in: .vertical) {
                    list
                    ScrollView(.vertical) { list }.scrollIndicators(.hidden)
                }
            }
        }
        .frame(maxHeight: 300, alignment: .top)
        .background(SheetFill())
    }

    private func scroll(to hour: Double, animated: Bool) {
        let y = CGFloat(hour) * Self.hourHeight
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(y: y) }
        } else {
            position.scrollTo(y: y)
        }
    }

    /// The hour at the top: an hour before the stated event, else a little before now on today, else before the day's first event.
    private func openingHour(_ day: Date) -> Double {
        if let span = model.suggestionSpan { return max(0, CalendarModel.wallHours(of: span.start, on: day) - 1.5) }
        if LocalTime.calendar.isDate(day, inSameDayAs: calendar.now) { return model.stripOpeningHourToday }
        let first = calendar.timed(on: day).map(\.start).min()
        return first.map { max(0, CalendarModel.wallHours(of: $0, on: day) - 1) } ?? 8
    }

    private func isToday(_ day: Date) -> Bool { LocalTime.calendar.isDate(day, inSameDayAs: calendar.now) }

    /// The day as a title and one line about it, with the control that opens the calendar on that day. A click on the words
    /// does the same.
    private func header(_ day: Date) -> some View {
        let now = calendar.now
        return HStack(alignment: .top, spacing: Space.s) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(isToday(day) ? "Today" : "\(Words.weekday(day)) \(Words.dayMonth(day, now: now))")
                    .type(.title, .bold).foregroundStyle(ink.primary).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                // Left out when it would only name what the grid below already shows.
                if !model.stripLine.isEmpty {
                    Text(model.stripLine).type(.note).foregroundStyle(ink.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if calendar.isStale(day) {
                    // Older events are on show: say so, and when they were loaded.
                    Text(calendar.fetchedAt.map { "Couldn't refresh, showing \(fullTime($0, now: now))" } ?? "Couldn't refresh")
                        .type(.note).foregroundStyle(ink.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                if calendar.isNotLoaded(day) {
                    TextButton(title: Verb.tryAgain, tone: .accent, help: "Fetch your calendar again") { Task { await calendar.refresh() } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { model.openCalendar(on: day) }
            IconButton(icon: "arrow.up.left.and.arrow.down.right", label: "Open your calendar", help: "Open your calendar, ⌘2") {
                model.openCalendar(on: day)
            }
        }
        .padding(.leading, Space.m + Space.hair)
        .padding(.trailing, Space.s)
        .padding(.top, Space.l)
        .padding(.bottom, Space.s)
    }

    /// All-day events as small chips, and the stated event too when it names no time.
    @ViewBuilder private func allDay(_ day: Date) -> some View {
        let events = calendar.allDay(on: day)
        let adding = model.openKey.map(model.addingEvent.contains) ?? false
        let stated = model.suggestionSpan == nil ? model.openSuggestion : nil
        if !events.isEmpty || stated != nil {
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(events) { event in
                    let look = EventLook.of(event, dark: ink.isDark, past: event.end <= calendar.now)
                    let printed = ink.eventBlock(calendar.color(of: event), share: look.fill / EventLook.tint(dark: ink.isDark))
                    Text(event.title).type(.small, .medium).foregroundStyle(printed?.words ?? ink.primary).strikethrough(look.struck).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .loudWords(ink)
                        .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(ink.eventTint(calendar.color(of: event), look.fill)))
                        .background {
                            if let printed {
                                let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
                                shape.fill(printed.colour).overlay(shape.strokeBorder(printed.edge, lineWidth: Stroke.outline))
                            }
                        }
                        .eventRules(calendar.color(of: event))
                        .hardShadow(ink, shape: RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous), on: ink.eventStands(look.fill))
                }
                if let stated, !model.emailFormOpen {
                    SlotButton(title: stated.title, time: nil, busy: adding, inline: true) { Task { await model.addToCalendarClick() } }
                }
            }
            .padding(.horizontal, Space.s + Space.hair)
            .padding(.bottom, Space.s)
        }
    }

    /// The day's hours with its events laid on them, the now line on today, and the stated event's dashed block.
    private func grid(_ day: Date) -> some View {
        let hour = Self.hourHeight
        return GeometryReader { geometry in
            let lane = max(geometry.size.width - Self.gutter - 8, 20)
            ZStack(alignment: .topLeading) {
                // A click on empty time opens the calendar on this day.
                Color.clear.contentShape(Rectangle()).onTapGesture { model.openCalendar(on: day) }
                ForEach(0..<24, id: \.self) { h in
                    Rectangle().fill(ink.rule.opacity(0.7)).frame(height: ink.hairline)
                        .padding(.leading, Self.gutter)
                        .offset(y: CGFloat(h) * hour)
                    if h > 0 {
                        Text(readableTime(String(format: "%02d:00", h)) ?? "")
                            .type(.small).monospacedDigit().foregroundStyle(ink.secondary)
                            // One line at any text size: a larger Look shrinks "10 pm" to fit the gutter rather than wrap it.
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: Self.gutter - 6, alignment: .trailing)
                            .offset(y: CGFloat(h) * hour - 7)
                            .accessibilityHidden(true)
                    }
                }
                let timed = calendar.timed(on: day)
                let slots = Lanes.slots(for: timed, in: lane, inset: 0)
                // A stack of their own, so a later event lies over the one it overlaps but never over the stated block or now.
                ZStack(alignment: .topLeading) {
                    ForEach(timed) { placed in
                        let frame = slots[placed.id] ?? Lanes.slot(placed, among: timed, in: lane, inset: 0)
                        let top = CGFloat(CalendarModel.wallHours(of: placed.start, on: day)) * hour
                        let height = max(CGFloat(CalendarModel.wallHours(of: placed.end, on: day) - CalendarModel.wallHours(of: placed.start, on: day)) * hour - 2, 16)
                        block(placed.event, height: height,
                              cascaded: frame.liesOver)
                            .frame(width: frame.width, height: height, alignment: .topLeading)
                            .offset(x: Self.gutter + frame.x, y: top)
                            .zIndex(frame.layer)
                    }
                }
                if let span = model.suggestionSpan, let stated = model.openSuggestion, !model.emailFormOpen {
                    let top = CGFloat(CalendarModel.wallHours(of: span.start, on: day)) * hour
                    let height = max(CGFloat(CalendarModel.wallHours(of: span.end, on: day) - CalendarModel.wallHours(of: span.start, on: day)) * hour - 2, 30)
                    SuggestedBlock(model: model, stated: stated, span: span, height: height)
                        .frame(width: lane - 2, height: height, alignment: .topLeading)
                        .offset(x: Self.gutter, y: top)
                }
                if isToday(day) {
                    let y = CGFloat(CalendarModel.wallHours(of: calendar.now, on: day)) * hour
                    HStack(spacing: 0) {
                        ink.mark.fill(ink.red).frame(width: 6, height: 6)
                        Rectangle().fill(ink.red).frame(height: 1.5)
                    }
                    .padding(.leading, Self.gutter - 3)
                    .padding(.trailing, 8)
                    .offset(y: y - 3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 24 * hour)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// One event, in the week's own block face. A click opens it in the calendar.
    private func block(_ event: CalendarEvent, height: CGFloat, cascaded: Bool) -> some View {
        Button { model.openCalendar(showing: event) } label: {
            EventBlockFace(event: event, color: calendar.color(of: event), height: height, past: event.end < calendar.now, cascaded: cascaded)
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .help("\(event.title), \(Words.span(event.start, event.end))\(event.location.map { ", \($0)" } ?? "")")
        .accessibilityLabel("\(event.title), \(Words.span(event.start, event.end))")
    }
}

/// Where the event the open email states would go: an accent block with its title and time and a compact Add.
struct SuggestedBlock: View {
    @Bindable var model: AppModel
    var stated: BriefEvent
    var span: (start: Date, end: Date)
    var height: CGFloat

    var body: some View {
        let adding = model.openKey.map(model.addingEvent.contains) ?? false
        // While the form filled in from this email is open, the form is the one place to add it: the block steps aside.
        if !model.emailFormOpen {
            SlotButton(title: stated.title, time: shortRange(span.start, span.end), busy: adding, titleLines: height > 46 ? 2 : 1) {
                Task { await model.addToCalendarClick() }
            }
            // Option-click on Add, or a right click on the block, opens the real form, filled in, to change before it is added.
            .contextMenu { Button(Verb.changeFirst) { Task { await model.changeBeforeAdding() } }.disabled(adding || !model.calendarIsOn) }
            .accessibilityLabel("\(stated.title), \(Words.span(span.start, span.end)), not in your calendar yet")
        }
    }
}

/// The same block on the week's own grid, in its day's column, while the email that states it is open beside the week.
struct SuggestedSlot: View {
    @Bindable var model: AppModel
    var day: Date
    var columnWidth: CGFloat

    var body: some View {
        if model.emailBesideShown, !model.emailFormOpen, let span = model.suggestionSpan, let stated = model.openSuggestion,
           LocalTime.calendar.isDate(span.start, inSameDayAs: day) {
            let hour = WeekSheet.hourHeight
            let top = CGFloat(CalendarModel.wallHours(of: span.start, on: day)) * hour
            let height = max(CGFloat(CalendarModel.wallHours(of: span.end, on: day) - CalendarModel.wallHours(of: span.start, on: day)) * hour - 2, 30)
            SuggestedBlock(model: model, stated: stated, span: span, height: height)
                .frame(width: max(columnWidth - 4, 20), height: height, alignment: .topLeading)
                .offset(x: 2, y: top)
        }
    }
}
