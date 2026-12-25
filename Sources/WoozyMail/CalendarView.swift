// The calendar's two panes in the mail's own language: on the window's ground a month, the calendars and events waiting in your mail; on the white sheet a day, three days or a week as a time grid (or a month, in MonthSheet), with an event's details beside it and the event form beside the slot it makes.
import AppKit
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// Home, Mail, Calendar or Tasks: words in one capsule, in the title bar beside the window buttons. An event left half made on the
/// calendar side puts an accent dot on Calendar; one click goes back to it.
struct ModeSwitch: View {
    @Bindable var model: AppModel

    var body: some View {
        let failed = model.mode != .calendar && model.calendar.writeFailed
        let kept = model.mode != .calendar && model.calendar.formKept
        let changing = model.calendar.editingID != nil
        Segmented(selection: model.mode,
                  options: (model.showsHome ? [.init(value: .home, title: "Home", help: "Home, ⌘0")] : []) +
                           [.init(value: .mail, title: "Mail", help: "Mail, ⌘1")] +
                           (model.calendarIsOn ? [.init(value: .calendar, title: "Calendar",
                                  help: failed ? "Event not saved, ⌘2" : kept ? (changing ? "Go back to the event you were changing, ⌘2" : "Go back to the event you were adding, ⌘2") : "Calendar, ⌘2",
                                  dot: failed ? "event not saved" : kept ? (changing ? "event change in progress" : "new event in progress") : nil,
                                  dotFailed: failed)] : []) + (model.tasksIsOn ? [.init(value: .tasks, title: "Tasks", help: "Tasks, ⌘3")] : []),
                  size: .compact, label: model.showsHome ? "Home, mail, calendar or tasks" : "Mail, calendar or tasks") { model.show($0) }
    }
}

// MARK: - Left column

/// The calendar's left column, on the window's ground: the month, a small month grid to jump with, the calendars to switch on
/// and off as one run of words under it, then today's tasks, who needs you and the events your mail mentions that are not in
/// the calendar yet. It keeps the mail list's one text edge.
struct CalendarColumn: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.hair) {
                Text(calendar.monthTitle).type(.title, .bold).foregroundStyle(ink.primary).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(icon: "chevron.left", label: "Previous month", help: "Previous month") { calendar.stepMonth(-1) }
                IconButton(icon: "chevron.right", label: "Next month", help: "Next month") { calendar.stepMonth(1) }
                if calendar.status == .loading && !isSnapshot {
                    ProgressDot().frame(width: Height.compact, height: Height.compact).accessibilityLabel("Fetching your calendar")
                } else {
                    IconButton(icon: "arrow.clockwise", label: "Refresh", help: "Fetch your calendar again, ⌘R") { Task { await calendar.refresh() } }
                }
            }
            .padding(.leading, Edge.text)
            .padding(.trailing, Edge.box + Space.xs)
            .padding(.top, Space.s)

            MiniMonth(calendar: calendar)
                .padding(.horizontal, Edge.text - 9)
                .padding(.top, Space.m)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { calendar.miniMonthArea = $0 }
                // Hidden in a narrow window: a swipe there must not step the month.
                .onDisappear { calendar.miniMonthArea = .zero }

            calendarWords
                .padding(.leading, Edge.text)
                .padding(.trailing, Edge.box + Space.xs)
                .padding(.top, Space.s)

            if !isSnapshot, !calendar.calendars.isEmpty {
                CalendarSetsBar(model: model)
                    .padding(.leading, Edge.text)
                    .padding(.trailing, Edge.box + Space.xs)
                    .padding(.top, Space.xs)
            }

            if isSnapshot {
                lists.frame(maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { lists }
            }
            // Pinned under the column, as the mail list's is: the one line is always in sight.
            footerLine
        }
        // While a form with changes is open, a click here does nothing but shake the form. An untouched form lets the click
        // through, and whatever it does closes the form.
        .overlay { if calendar.formDirty { FormCatcher(calendar: calendar) } }
    }

    /// The calendars as one run of words, each its dot and name: a click hides or shows it. A hidden one's dot is hollow and
    /// its name grey; a view-only one says so in its tooltip.
    private var calendarWords: some View {
        Flow(spacing: Space.m, lineSpacing: Space.xs) {
            ForEach(calendar.calendars) { info in
                let off = calendar.isHidden(info)
                CalendarWord(title: info.title, color: ink.calendarMark(Color(hex: info.colorHex)), off: off,
                             help: "\(off ? "Show this calendar" : "Hide this calendar")\(info.canEdit ? "" : ". View only")") {
                    calendar.toggle(info)
                }
                .accessibilityLabel("\(info.title), \(off ? "hidden" : "shown")\(info.canEdit ? "" : ", view only")")
            }
        }
    }

    /// Who is waiting on you in mail, while the calendar is in use: a click opens that email beside the week.
    @ViewBuilder private var needsYou: some View {
        let waiting = model.oneScreen ? model.needsYouBeside : []
        if !waiting.isEmpty {
            heading("Needs you")
            VStack(alignment: .leading, spacing: Space.hair) {
                ForEach(waiting.prefix(4)) { row in
                    let open = model.emailBesideShown && model.openKey == row.id
                    let ask = freshBrief(row)?.ask ?? row.thread.subject
                    // The name alone: the ask would be cut in this column, so it is the tooltip.
                    SidebarRow(title: row.senderName, subtitle: nil, unread: row.thread.isUnread, selected: open, help: ask) {
                        if row.thread.isUnread { Dot(color: ink.accent, size: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 } }
                    } action: {
                        model.showEmail(row.id)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.senderName)\(row.thread.isUnread ? ", unread" : ""). \(ask)")
                    .accessibilityAddTraits(open ? [.isButton, .isSelected] : .isButton)
                }
            }
            if waiting.count > 4 {
                TextButton(title: "\(waiting.count - 4) more in mail", tone: .accent) { model.show(.mail) }
                    .padding(.leading, Edge.text - Edge.box)
            }
        }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Today's tasks from Woozy Todo, first: they are what the time on the grid is for.
            if model.tasks.isOn { TasksList(model: model, style: .note) }
            needsYou

            let waiting = model.calendarSuggestions
            if !waiting.isEmpty {
                heading("In your mail")
                VStack(alignment: .leading, spacing: Space.hair) {
                    ForEach(waiting, id: \.row.id) { item in
                        let adding = model.addingEvent.contains(item.row.id)
                        SidebarRow(title: item.event.title,
                                   subtitle: "\(deadlineLabel(day: item.event.date, time: item.event.time, now: model.now)?.full ?? item.event.date), from \(item.row.senderName)",
                                   subtitleLines: 2, help: "Open the email") {
                            EmptyView()
                        } trailing: {
                            TextButton(title: adding ? Verb.adding : Verb.add, tone: .accent, busy: adding,
                                       help: "Add this to your calendar. Option-click to change it first") {
                                Task { await model.addToCalendarClick(item.row.id) }
                            }
                            .disabled(model.emailFormOpen(item.row.id))
                            .accessibilityLabel("Add \(item.event.title) to your calendar")
                            .padding(.leading, Space.s)
                        } action: {
                            model.showEmail(item.row.id)
                        }
                    }
                }
            }

        }
        .padding(.horizontal, Edge.box)
        .padding(.bottom, Space.l)
    }

    /// One line: where the events come from and how fresh they are. A failed fetch is said once, at the top of the sheet.
    @ViewBuilder private var footerLine: some View {
        if let footer = footerWords {
            Text(footer).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                .padding(.leading, Edge.text)
                .padding(.trailing, Edge.box + Space.m)
                .padding(.top, Space.s)
                .padding(.bottom, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GroundFill(patch: true))
        }
    }

    private var footerWords: String? {
        let source = model.service is SampleMailService ? "Sample data" : "Google Calendar"
        guard let at = calendar.fetchedAt else { return model.service is SampleMailService ? source : nil }
        return "\(source), as of \(fullTime(at, now: model.now))"
    }

    private func heading(_ text: String) -> some View {
        SectionHeader(title: text).padding(.leading, Edge.text - Edge.box)
    }
}

/// A calendar in the left column's run of words: its 10 pt dot (hollow when hidden) and its name, grey when hidden. Words at
/// rest; the hover fill hangs past them, as a text button's does.
private struct CalendarWord: View {
    var title: String
    var color: Color
    var off: Bool
    var help: String
    var action: () -> Void
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Button(action: action) {
            HStack(spacing: 6) {
                // Squares where the theme's marks are squares.
                let mark = RoundedRectangle(cornerRadius: ink.style.dots == .ink || ink.style.loud?.squareMarks == true ? 0 : 5)
                mark
                    .fill(off ? .clear : ink.loudFill(color))
                    .overlay(mark.strokeBorder(ink.style.loud == nil ? color : ink.eventEdge(color), lineWidth: Stroke.focus))
                    .frame(width: 10, height: 10)
                Text(title).type(.note).foregroundStyle(off ? ink.secondary : ink.primary).lineLimit(1)
            }
            .padding(.horizontal, Edge.word)
            .frame(minHeight: Height.compact)
            .background(shape.fill(hovering ? ink.hover : .clear))
            .contentShape(shape)
            .animation(Moves.hover, value: hovering)
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .onHover { hovering = $0 }
        .help(help)
        .padding(.horizontal, -Edge.word)
    }
}

/// A day's number in a 26 pt circle: the one look for it in the mini month, the week's day names and the month sheet. Today is
/// the accent fill with its number in `onAccent`; the day the keys act on (or a day on show) is a wash circle; a day outside
/// the month has a secondary number, fainter still in the mini month. Never a ring.
struct DayNumber: View {
    var day: Date
    var isToday: Bool
    var washed = false
    var outside = false
    /// The mini month: a day outside the month fades further, so the month reads as the month.
    var faded = false
    var hovering = false
    var style: TypeStyle = .note
    @Environment(\.ink) private var ink

    static let size: CGFloat = 26

    var body: some View {
        Text("\(LocalTime.calendar.component(.day, from: day))")
            .type(style, isToday ? .semibold : .regular)
            .monospacedDigit()
            .foregroundStyle(isToday ? ink.onAccent : (outside ? (faded ? ink.secondary.opacity(0.55) : ink.secondary) : ink.primary))
            .frame(width: Self.size, height: Self.size)
            .background(ink.mark.fill(isToday ? ink.accent : (washed ? ink.wash : (hovering ? ink.hover : .clear))))
            .loudMarkEdge(ink, on: isToday)
            .animation(Moves.hover, value: hovering)
    }
}

/// Six weeks of the month. Today is the one filled circle; the week on show is a band (in Day and 3 days, the days on show are
/// washed); a click jumps there.
private struct MiniMonth: View {
    var calendar: CalendarModel
    @Environment(\.ink) private var ink

    var body: some View {
        let grid = calendar.monthGrid
        let month = LocalTime.calendar.component(.month, from: calendar.monthAnchor)
        let today = LocalTime.calendar.startOfDay(for: calendar.now)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(calendar.preferences.weekStart.columnInitials.enumerated()), id: \.offset) { _, letter in
                    Text(letter).type(.tiny, .medium).foregroundStyle(ink.secondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(0..<6, id: \.self) { week in
                let days = Array(grid[(week * 7)..<(week * 7 + 7)])
                // A week scrolled off its first day marks its days one by one instead of a whole row.
                let shown = calendar.span == .week && calendar.isAligned && days.first == calendar.periodStart
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        let onShow = calendar.span != .month && !(calendar.span == .week && calendar.isAligned) && calendar.contains(day)
                        Button { calendar.show(day) } label: {
                            DayNumber(day: day, isToday: day == today, washed: onShow,
                                      outside: LocalTime.calendar.component(.month, from: day) != month, faded: true, style: .small)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle(radius: DayNumber.size / 2))
                        .accessibilityLabel("\(Words.weekday(day, long: true)) \(Words.dayMonth(day, now: calendar.now))")
                    }
                }
                .background(RoundedRectangle(cornerRadius: ink.radius.control, style: .continuous).fill(shown ? ink.wash : .clear))
            }
        }
    }
}

// MARK: - The period on the sheet

/// Day, Week or Month (Day, 3 days, Month in a narrow window): three words in one capsule, built like the Mail or Calendar switch.
struct SpanPicker: View {
    var calendar: CalendarModel
    @Environment(\.ink) private var ink

    var body: some View {
        let middle: CalendarSpan = calendar.narrow ? .threeDays : .week
        Segmented(selection: calendar.span,
                  options: [.init(value: .day, title: CalendarSpan.day.label, help: "\(CalendarSpan.day.label), D"),
                            .init(value: middle, title: middle.label, help: "\(middle.label), W"),
                            .init(value: .month, title: CalendarSpan.month.label, help: "\(CalendarSpan.month.label), M")],
                  size: .regular, label: "How much to show") { calendar.setSpan($0) }
    }
}

/// The period on the white sheet: a toolbar, a line when something is wrong, then a day, three days or a week as a time grid
/// (days, all-day events, hours that scroll), or a month as a grid of days. The open event's card sits beside it.
struct WeekSheet: View {
    @Bindable var model: AppModel
    var compact = false
    /// The sheet is sharing the window with an open email: short words, and no Refresh, which the left column still has.
    var shared = false
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .top)
    /// False until the grid has taken its opening scroll, so the first report (the top, before it) is not kept as where it was.
    @State private var settled = false

    static let hourHeight: CGFloat = 50
    static let gutter: CGFloat = 54
    static let secondGutter: CGFloat = 46
    /// The toolbar row and its padding: 36 plus 12 above and below, rounded up to the grid's own space.
    static let toolbarHeight: CGFloat = 60

    private var activeSecondZone: TimeZone? {
        let day = calendar.days.first ?? calendar.now
        return model.preferences.secondTimeZone.activeTimeZone(differingFrom: LocalTime.timeZone, on: day)
    }

    private var gutterWidth: CGFloat {
        activeSecondZone == nil ? Self.gutter : Self.gutter + Self.secondGutter
    }

    private var calendar: CalendarModel { model.calendar }

    /// The days slide in from the side time moves towards; under Reduce Motion they fade.
    private var slide: AnyTransition {
        reduceMotion ? .opacity : .push(from: calendar.slideDirection > 0 ? .trailing : .leading)
    }

    private func dayStrip<Cell: View>(@ViewBuilder cell: @escaping (Date) -> Cell) -> some View {
        DayStrip(calendar: calendar, days: calendar.stripDays, shown: calendar.days.count, serial: calendar.jumpSerial, slide: slide, cell: cell)
    }

    var body: some View {
        let _ = Redraws.note("WeekSheet")
        VStack(spacing: 0) {
            toolbar
            failure
            // Never faded while it fetches: what was loaded stays at full strength, and a dot beside the title says more is coming.
            Group {
                if calendar.span == .month {
                    MonthSheet(model: model, days: calendar.days, periodStart: calendar.periodStart, slide: slide)
                } else {
                    timeGrid
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { calendar.swipeArea = $0 }
        }
        .onDisappear { calendar.swipeArea = .zero }
        .overlayPreferenceValue(EventAnchorKey.self) { anchors in CardLayer(model: model, anchors: anchors) }
        .animation(Moves.snappy(reduce: reduceMotion), value: calendar.selected?.id)
        .animation(Moves.snappy(reduce: reduceMotion), value: calendar.jumpSerial)
        .animation(Moves.snappy(reduce: reduceMotion), value: calendar.span)
    }

    // MARK: Toolbar

    /// The toolbar in one row, every control 36 tall. The period is a short label ('23 – 29 Nov'); in Month it is left out,
    /// since the left column's title already names the month, except in a narrow window, where that column is hidden and the
    /// label is the screen's title. Today is a quiet word drawn only while another period is on show; its room is kept, so the
    /// arrows never move. Short of room New event keeps its word longest; the title goes first (the day names and the month
    /// beside it say the same), then New event's word, then the view switch (D, W and M still work).
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            // The quick-add line goes first when room runs short, after the title.
            toolbarRow(title: true, picker: true, word: true, quick: true)
            toolbarRow(title: false, picker: true, word: true, quick: true)
            toolbarRow(title: true, picker: true, word: true)
            toolbarRow(title: false, picker: true, word: true)
            toolbarRow(title: false, picker: true, word: false)
            // Closer together before the view switch is let go: it is the one control here with no other way to see it.
            toolbarRow(title: false, picker: true, word: false, gap: Space.s)
            // Last before it goes: the arrows at 28 wide, still in the 36 row.
            toolbarRow(title: false, picker: true, word: false, gap: Space.s, arrows: .compact)
            toolbarRow(title: false, picker: false, word: false)
        }
    }

    private func toolbarRow(title: Bool, picker: Bool, word: Bool, quick: Bool = false, gap: CGFloat = Space.m, arrows: IconButton.Size = .regular) -> some View {
        let tight = compact || shared
        return HStack(spacing: gap) {
            HStack(spacing: Space.s) {
                if title && (compact || calendar.span != .month) {
                    Text(CalendarPeriod.title(start: calendar.periodStart, span: calendar.span, now: model.now, short: true,
                                               weekends: calendar.preferences.showsWeekends))
                        // In a narrow window the left column is hidden, so this is the screen's one title.
                        .type(compact ? .title : .body, compact ? .bold : .semibold, role: .display)
                        .foregroundStyle(ink.primary).lineLimit(1).fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                if calendar.statusLine == .fetching {
                    ProgressDot().accessibilityLabel("Fetching your calendar")
                }
            }
            Spacer(minLength: 0)
            if quick { QuickAddField(model: model) }
            let atToday = calendar.showsToday && calendar.isAligned
            TextButton(title: Verb.today, tone: .quiet, size: .regular, help: Verb.help(calendar.span == .day ? Verb.today : "This \(calendar.span.noun)", key: "T")) { calendar.showToday() }
                // Drawn only while another period is on show; its room is kept, so the arrows never move.
                .opacity(atToday ? 0 : 1)
                .allowsHitTesting(!atToday)
                .accessibilityHidden(atToday)
                .disabled(atToday)
            HStack(spacing: 0) {
                IconButton(icon: "chevron.left", label: "Previous \(calendar.span.noun)", help: "Previous \(calendar.span.noun), K", size: arrows) { calendar.step(-1) }
                IconButton(icon: "chevron.right", label: "Next \(calendar.span.noun)", help: "Next \(calendar.span.noun), J", size: arrows) { calendar.step(1) }
            }
            if picker { SpanPicker(calendar: calendar) }
            if compact {
                // The left column, which has its own, is hidden in a narrow window.
                IconButton(icon: "arrow.clockwise", label: "Refresh", help: "Fetch your calendar again, ⌘R", size: .regular) { Task { await calendar.refresh() } }
            }
            MailButton(title: Verb.newEvent, icon: "plus", role: .primary, iconOnly: !word, help: Verb.help(Verb.newEvent, key: "N")) { calendar.openNew() }
        }
        .frame(height: Height.regular)
        .padding(.leading, tight ? Edge.gutterCompact : Edge.gutter)
        .padding(.trailing, tight ? Space.m : Space.l)
        .padding(.vertical, Space.m)
        // A click on the toolbar's empty space closes the open event.
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { calendar.clickAway() })
    }

    /// A failed fetch, said once, at the top of the sheet, with its Try again.
    @ViewBuilder private var failure: some View {
        if case .failed(let reason, let savedAt) = calendar.statusLine {
            Banner(tone: .red, text: CalendarModel.failureWords(reason: reason, savedAt: savedAt, now: model.now), actionTitle: Verb.tryAgain) {
                Task { await calendar.refresh() }
            }
            .padding(.leading, (compact || shared ? Edge.gutterCompact : Edge.gutter) + Edge.hang)
            .padding(.trailing, Space.l + Edge.hang)
            .padding(.bottom, Space.s)
        }
    }

    /// Nothing in the days on show: said at the top, on the day names' text edge, with the next move.
    @ViewBuilder private var emptyNote: some View {
        if calendar.statusLine == .empty {
            EmptyState(title: CalendarModel.emptyWords(calendar.span), detail: calendar.hiddenNote,
                       action: calendar.hiddenNote == nil ? .init(title: Verb.newEvent) { calendar.openNew() } : .init(title: Verb.show) { calendar.showHiddenOnShow() })
                .padding(.leading, Self.gutter + Space.s)
                .padding(.vertical, Space.s)
        }
    }

    // MARK: The time grid

    private var timeGrid: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                dayHeader
                Rectangle().fill(ink.rule).frame(height: ink.hairline)
            }
            // Cards sit below this: they never cover the day names or the all-day row.
            .background { Color.clear.anchorPreference(key: EventAnchorKey.self, value: .bounds) { [CardLayer.headerKey: $0] } }
            emptyNote
            if isSnapshot {
                grid.frame(height: 9 * Self.hourHeight, alignment: .top).offset(y: -6 * Self.hourHeight).clipped()
            } else {
                ScrollView(.vertical) { grid }
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                        guard settled else { return }
                        calendar.scrollHour = max(0, Double((rect.minY - 8) / Self.hourHeight))
                        calendar.visibleHours = Double(rect.height / Self.hourHeight)
                    }
                    .onAppear {
                        // Once now and once after the first layout, which a scroll asked for too early can miss.
                        let hour = calendar.takeOpeningHour()
                        scroll(to: hour, animated: false)
                        Task {
                            try? await Task.sleep(for: .milliseconds(30))
                            scroll(to: hour, animated: false)
                            settled = true
                            calendar.scrollHour = hour
                        }
                    }
                    // A grid built again (back from Month) starts unsettled, so its first report at the top is not kept.
                    .onDisappear { settled = false }
                    .onChange(of: calendar.scrollTarget) { _, target in
                        guard let target else { return }
                        scroll(to: target.hour, animated: true)
                        calendar.scrolled()
                    }
            }
        }
    }

    private func scroll(to hour: Double, animated: Bool) {
        let y = 8 + CGFloat(hour) * Self.hourHeight
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { position.scrollTo(y: y) }
        } else {
            position.scrollTo(y: y)
        }
    }

    /// Weekday names and day numbers, each a button to that day alone, with all-day events under them in each day's own column.
    /// The words start 8 points into the column, where an event block's words do. The all-day row takes room only when a day
    /// on show has an all-day event.
    private var dayHeader: some View {
        let today = LocalTime.calendar.startOfDay(for: calendar.now)
        let days = calendar.days
        let daySet = Set(days)
        // The day after the ones on show is drawn too, off the edge, for a sideways scroll; its all-day events take room only
        // once a scroll brings it in, or when a day on show has some anyway.
        let shownHaveAllDay = days.contains { !calendar.allDay(on: $0).isEmpty } || calendar.allDaySlot != nil
        let secondZone = activeSecondZone
        let totalGutter = secondZone == nil ? Self.gutter : Self.gutter + Self.secondGutter
        let refDay = days.first ?? calendar.now
        return HStack(alignment: .top, spacing: 0) {
            if let secondZone {
                HStack(spacing: 0) {
                    Text(SecondTimeZone.shortLabel(for: secondZone, at: refDay))
                        .type(.small, .semibold)
                        .foregroundStyle(ink.secondary)
                        .frame(width: Self.secondGutter - 6, alignment: .trailing)
                    Spacer(minLength: 6)
                    Text(SecondTimeZone.shortLabel(for: LocalTime.timeZone, at: refDay))
                        .type(.small, .semibold)
                        .foregroundStyle(ink.secondary)
                        .frame(width: Self.gutter - 8, alignment: .trailing)
                    Spacer(minLength: 8)
                }
                .frame(width: totalGutter, height: Height.compact, alignment: .center)
            } else {
                Color.clear.frame(width: Self.gutter, height: 1)
            }
            dayStrip { day in
                let isShown = daySet.contains(day)
                VStack(alignment: .leading, spacing: Space.xs) {
                    DayName(calendar: calendar, day: day, isToday: day == today, focused: day == calendar.focusDay)
                    if shownHaveAllDay || calendar.isHorizontallyScrolling || isShown {
                        AllDayStack(model: model, day: day).padding(.horizontal, 2)
                    }
                    // Always there under a day on show: a click makes an all-day event on that day.
                    if isShown { AllDayAdd(calendar: calendar, day: day).padding(.horizontal, 2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // The row's name, in the hour gutter beside the place a click makes one.
        .overlay(alignment: .bottomLeading) {
            Text("all-day").type(.small).foregroundStyle(ink.secondary)
                .frame(width: totalGutter - 8, height: AllDayAdd.height, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .clipped()
        .padding(.bottom, Space.s)
        .padding(.trailing, 6)
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { calendar.clickAway() })
    }

    private var grid: some View {
        let secondZone = activeSecondZone
        let totalGutter = secondZone == nil ? Self.gutter : Self.gutter + Self.secondGutter
        let refDay = calendar.days.first ?? calendar.now
        return HStack(alignment: .top, spacing: 0) {
            if let secondZone {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(hour == 0 ? "" : SecondTimeZone.hourLabel(forLocalHour: hour, on: refDay, secondZone: secondZone))
                            .type(.small)
                            .foregroundStyle(ink.secondary.opacity(0.8))
                            .monospacedDigit()
                            .frame(width: Self.secondGutter - 6, height: Self.hourHeight, alignment: .topTrailing)
                            .offset(y: -7)
                    }
                }
                .frame(width: Self.secondGutter, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { calendar.clickAway() }
                .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(hour == 0 ? "" : readableTime(String(format: "%02d:00", hour)) ?? "")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .monospacedDigit()
                        .frame(width: Self.gutter - 8, height: Self.hourHeight, alignment: .topTrailing)
                        .offset(y: -7)
                        .id("hour-\(hour)")
                }
            }
            .frame(width: Self.gutter, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { calendar.clickAway() }
            .accessibilityHidden(true)
            dayStrip { day in
                DayColumn(model: model, day: day, wide: calendar.span == .day)
            }
            // Noted for the drags that work in points. The columns take their width from the layout, so this draws nothing again.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { calendar.stripWidth = $0 }
        }
        .padding(.top, 8)
        .padding(.trailing, 6)
        .background(alignment: .top) {
            // One hairline per hour, under every day.
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle().fill(ink.rule.opacity(0.7)).frame(height: ink.hairline).frame(height: Self.hourHeight, alignment: .top)
                }
            }
            .padding(.leading, totalGutter)
            .padding(.top, 8)
        }
    }
}

/// What floats over the sheet: the form beside the slot it makes or changes, or the open event's card beside its event. While
/// the form is open, a clear layer under it takes every click on the sheet. Its own view, so a card that changes size redraws
/// only this layer.
struct CardLayer: View {
    @Bindable var model: AppModel
    var anchors: [String: Anchor<CGRect>]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cardSize = CGSize(width: EventCardFrame.width, height: 220)
    @State private var formCardSize = CGSize(width: EventCardFrame.width, height: 250)

    /// The anchor on the day names and all-day row (or the month's weekday names): cards sit below it.
    static let headerKey = "grid-header"

    var body: some View {
        let calendar = model.calendar
        GeometryReader { proxy in
            let top = anchors[Self.headerKey].map { proxy[$0].maxY } ?? WeekSheet.toolbarHeight
            let container = CGRect(x: 0, y: top, width: proxy.size.width, height: max(0, proxy.size.height - top))
            if calendar.formOpen {
                // Once something in the form was changed, a click outside it only shakes it. Until then the sheet under it
                // works as usual: a click on another event opens that one, a click on nothing closes the form.
                if calendar.formDirty {
                    FormCatcher(calendar: calendar).frame(width: proxy.size.width, height: proxy.size.height)
                }
                // The form sits beside its ghost on the grid. Month view draws no ghost, so it goes to the sheet's top right.
                let rect = formRect(proxy) ?? CGRect(x: container.maxX, y: container.minY, width: 0, height: 0)
                let placed = CardPlacement.layout(event: rect, container: container, card: formCardSize)
                let point = clear(placed.origin, of: container)
                EventFormCard(model: model, maxHeight: placed.maxHeight)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                        if abs(newSize.width - formCardSize.width) > 0.5 || abs(newSize.height - formCardSize.height) > 0.5 {
                            formCardSize = newSize
                        }
                    }
                    .offset(x: point.x, y: point.y)
                    .animation(Moves.snappy(reduce: reduceMotion), value: point)
                    .transition(Moves.popover(reduce: reduceMotion, from: placed.edge))
            } else if let event = calendar.selected {
                let rect = anchors[event.id].map { proxy[$0] } ?? CGRect(x: container.maxX, y: container.minY, width: 0, height: 0)
                let placed = CardPlacement.layout(event: rect, container: container, card: cardSize)
                let point = clear(placed.origin, of: container)
                EventCard(model: model, event: event, maxHeight: placed.maxHeight)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                        if abs(newSize.width - cardSize.width) > 0.5 || abs(newSize.height - cardSize.height) > 0.5 {
                            cardSize = newSize
                        }
                    }
                    .offset(x: point.x, y: point.y)
                    .animation(Moves.snappy(reduce: reduceMotion), value: point)
                    .transition(Moves.popover(reduce: reduceMotion, from: placed.edge))
                    .id(event.id)
            }
        }
        .animation(Moves.snappy(reduce: reduceMotion), value: calendar.formOpen)
        .animation(Moves.snappy(reduce: reduceMotion), value: calendar.selected?.id)
    }

    /// An all-day event sits in the header row, so a card placed under or beside it is nudged down below that row.
    private func clear(_ point: CGPoint, of container: CGRect) -> CGPoint {
        CGPoint(x: point.x, y: max(point.y, container.minY + 12))
    }

    /// The form's ghost on the grid, or the run of all-day chips it makes under the day names, as one rectangle.
    private func formRect(_ proxy: GeometryProxy) -> CGRect? {
        if let timed = anchors["form"] { return proxy[timed] }
        let days = anchors.filter { $0.key.hasPrefix("form-day-") }.map { proxy[$0.value] }
        if let first = days.first { return days.dropFirst().reduce(first) { $0.union($1) } }
        // Month view draws no ghost: a change sits beside the event's own line.
        return model.calendar.editingID.flatMap { anchors[$0] }.map { proxy[$0] }
    }
}

/// A clear layer that takes clicks while a form with changes is open: the form shakes and stays. Drags are swallowed, so
/// nothing is drawn or moved behind the form.
struct FormCatcher: View {
    var calendar: CalendarModel

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { calendar.closeFormIfUnchanged() }
            .gesture(DragGesture(minimumDistance: 4).onChanged { _ in }.onEnded { _ in })
            .accessibilityHidden(true)
    }
}

/// The day columns in a row: the days on show and the next one, moved left by however far a sideways scroll has gone. It is
/// its own view so a scroll redraws only this row, not the whole sheet.
private struct DayStrip<Cell: View>: View {
    var calendar: CalendarModel
    /// Handed in, not read from the model: a grid fading out after a change of view is still alive, and reading the model it
    /// would build the new view's days (all 42 for Month) while it leaves.
    var days: [Date]
    var shown: Int
    var serial: Int
    var slide: AnyTransition
    @ViewBuilder var cell: (Date) -> Cell

    var body: some View {
        DayStripLayout(shown: shown, moved: calendar.scrollFraction) {
            ForEach(days, id: \.self) { day in cell(day) }
        }
        .id(serial)
        .transition(slide)
        // Takes the width it is given, however wide the columns inside are, and cuts off what runs past it.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .clipped()
    }
}

/// Days side by side, each an even share of the width: `shown` of them fill it and any more run past the trailing edge, all
/// moved left by `moved` days. The width comes straight from the layout, so the columns are right on the first pass; measuring
/// the grid and drawing it again with the answer laid every event out twice at each step of a window resize.
struct DayStripLayout: Layout {
    var shown: Int
    var moved: Double

    var animatableData: Double {
        get { moved }
        set { moved = newValue }
    }

    static func column(_ width: CGFloat, shown: Int) -> CGFloat { max(0, width) / CGFloat(max(shown, 1)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 0, height: 0)).width
        let cell = ProposedViewSize(width: Self.column(width, shown: shown), height: proposal.height)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(cell).height }.max() ?? 0)
    }

    /// Nothing outside lines up with a guide in here. The default asks every view inside for its guides at each layout.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = Self.column(bounds.width, shown: shown)
        let cell = ProposedViewSize(width: column, height: proposal.height)
        for (index, day) in subviews.enumerated() {
            day.place(at: CGPoint(x: bounds.minX + (CGFloat(index) - CGFloat(moved)) * column, y: bounds.minY), anchor: .topLeading, proposal: cell)
        }
    }
}

/// A day's name and number at the top of its column, the name's words 8 points into the column: a button to that day alone.
/// Today's number is the accent circle; the day the keys act on is a wash circle.
private struct DayName: View {
    var calendar: CalendarModel
    var day: Date
    var isToday: Bool
    var focused: Bool
    @Environment(\.ink) private var ink
    @State private var hovering = false

    var body: some View {
        Button { calendar.showDay(day) } label: {
            HStack(spacing: Space.xs) {
                Text(Words.weekday(day)).type(.note, isToday ? .semibold : .regular).foregroundStyle(isToday ? ink.primary : ink.secondary)
                DayNumber(day: day, isToday: isToday, washed: focused && !isToday)
            }
            .padding(.leading, Edge.word)
            .padding(.trailing, Space.hair)
            .frame(minHeight: Height.compact)
            .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(hovering ? ink.hover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous))
        }
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        .onHover { hovering = $0 }
        .help("Show this day")
        .accessibilityLabel("\(Words.weekday(day, long: true)) \(Words.dayMonth(day, now: calendar.now))\(isToday ? ", today" : "")")
        .accessibilityHint("Shows this day on its own")
    }
}

/// One day of the grid: the empty time under it, its events placed by time, the ghosts of an event being drawn or filled in,
/// and the line for now. It reads neither the drawing nor the form, so a drag, a hover or typing in the form does not
/// rebuild the week's columns.
private struct DayColumn: View {
    @Bindable var model: AppModel
    var day: Date
    /// Day view: one column the width of the sheet, so every block shows its time and place.
    var wide = false
    @Environment(\.ink) private var ink
    /// How many lanes the column's width has room for: with the events themselves, all that decides which blocks lie over others.
    @State private var lanes: Int

    init(model: AppModel, day: Date, wide: Bool = false) {
        self.model = model
        self.day = day
        self.wide = wide
        _lanes = State(initialValue: Lanes.fitting(in: model.calendar.dayWidth))
    }

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        let _ = Redraws.note("DayColumn")
        let now = calendar.now
        let today = LocalTime.calendar.startOfDay(for: now)
        let isToday = day == today
        let hour = WeekSheet.hourHeight
        // Read here once and handed down as plain answers, so opening an event or a minute passing draws the one or two blocks
        // it changes and not the whole week.
        let openID = calendar.selected?.id
        let editingID = calendar.editingID
        let movingID = calendar.movingEventID
        // Laid out with room kept for a new event the form is filling in; its ghost is drawn in that room.
        let laidOut = calendar.laidOut(on: day)
        let slots = Lanes.slots(for: laidOut, in: Lanes.width(fitting: lanes))
        let spots = laidOut.map { DayEventsLayout.Spot(placed: $0, day: day, hour: hour) }
        ZStack(alignment: .topLeading) {
            EmptyTime(calendar: calendar, day: day, isToday: isToday)
            // A stack of their own, so a later event lies over the one it overlaps but never over the ghosts or the now line.
            DayEventsLayout(placed: laidOut, spots: spots) {
                ForEach(Array(zip(laidOut, spots)).filter { $0.0.id != CalendarModel.formSlotID }, id: \.0.id) { placed, spot in
                    let slot = slots[placed.id]
                    // Faded while it is being dragged, or while the form changes it (its ghost shows the new times on top).
                    let faded = movingID == placed.id || editingID == placed.id
                    EventBlock(model: model, event: placed.event, color: calendar.color(of: placed.event), height: spot.height, wide: wide,
                               cascaded: slot?.liesOver ?? false, open: openID == placed.id, past: placed.event.end < now,
                               today: today, changeable: calendar.canChange(placed.event))
                        .opacity(faded ? 0.35 : 1)
                        .layoutValue(key: DayEventsLayout.EventID.self, value: placed.id)
                        // A later event in a cascade lies over the one it overlaps.
                        .zIndex(slot?.layer ?? 0)
                }
                // Where the open event's card or the form sits beside. One marker for the column: a preference on every block
                // was gathered again from all of them at each step of a resize.
                if let id = laidOut.first(where: { $0.id == openID || $0.id == editingID })?.id {
                    Color.clear
                        .anchorPreference(key: EventAnchorKey.self, value: .bounds) { [id: $0] }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .layoutValue(key: DayEventsLayout.EventID.self, value: id)
                }
            }
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    SketchGhost(calendar: calendar, day: day, columnWidth: geometry.size.width)
                    FormGhost(calendar: calendar, day: day, columnWidth: geometry.size.width)
                    SuggestedSlot(model: model, day: day, columnWidth: geometry.size.width)
                    TaskDropGhost(tasks: model.tasks, day: day, columnWidth: geometry.size.width, hourHeight: hour, color: calendar.homeColor)
                    MoveGhost(calendar: calendar, day: day, columnWidth: geometry.size.width)
                }
            }
            if isToday {
                let y = CGFloat(CalendarModel.wallHours(of: now, on: day)) * hour
                HStack(spacing: 0) {
                    ink.mark.fill(ink.red).frame(width: 7, height: 7)
                    Rectangle().fill(ink.red).frame(height: 1.5)
                }
                .offset(x: -3, y: y - 3.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 24 * hour)
        // A task dragged out of the Today list lands here as a block (TasksPlanningViews.swift).
        .onDrop(of: TaskDropDelegate.types, delegate: TaskDropDelegate(tasks: model.tasks, day: day, hourHeight: hour))
        .onGeometryChange(for: Int.self) { Lanes.fitting(in: $0.size.width) } action: { lanes = $0 }
        .overlay(alignment: .leading) { Rectangle().fill(ink.rule.opacity(0.7)).frame(width: ink.hairline) }
    }
}

/// Places a day's events by time down the column and by lane across it. The lanes are worked out from the width while laying
/// out, so a new width moves the blocks without building the column again, as reading the width in the body did.
struct DayEventsLayout: Layout {
    struct EventID: LayoutValueKey { static let defaultValue = "" }

    /// Where an event sits down the column. Fixed by its times, so the calendar maths is done once and not at every width.
    struct Spot: Equatable {
        var top: CGFloat
        var height: CGFloat

        init(placed: CalendarModel.Placed, day: Date, hour: CGFloat) {
            let start = CalendarModel.wallHours(of: placed.start, on: day)
            top = CGFloat(start) * hour
            height = max(CGFloat(CalendarModel.wallHours(of: placed.end, on: day) - start) * hour - 2, 18)
        }
    }

    var placed: [CalendarModel.Placed]
    var spots: [Spot]

    /// Each event's frame in a column `width` wide, by id.
    static func frames(_ placed: [CalendarModel.Placed], spots: [Spot], in width: CGFloat) -> [String: CGRect] {
        let slots = Lanes.slots(for: placed, in: width)
        var out: [String: CGRect] = [:]
        for (event, spot) in zip(placed, spots) {
            guard let slot = slots[event.id] else { continue }
            out[event.id] = CGRect(x: slot.x, y: spot.top, width: slot.width, height: spot.height)
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    /// Nothing outside lines up with a guide in here. The default asks every view inside for its guides at each layout.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = Self.frames(placed, spots: spots, in: bounds.width)
        for view in subviews {
            guard let frame = frames[view[EventID.self]] else { continue }
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// A ghost's height for the part of `start` to `end` that falls on `day`.
private func ghostHeight(_ start: Date, _ end: Date, on day: Date) -> CGFloat {
    let hours = CalendarModel.wallHours(of: end, on: day) - CalendarModel.wallHours(of: start, on: day)
    return max(CGFloat(hours) * WeekSheet.hourHeight - 2, 18)
}

/// A day's empty time: today's tint, a hover line for where a click would land, and the clicks and drags that start a new
/// event. The hover is kept here, so moving the pointer redraws only this.
private struct EmptyTime: View {
    var calendar: CalendarModel
    var day: Date
    var isToday: Bool
    @Environment(\.ink) private var ink
    @State private var hoverMinutes: Int?

    var body: some View {
        let hour = WeekSheet.hourHeight
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(isToday ? ink.accent.opacity((ink.isDark ? 0.07 : 0.035) * ink.eventFill) : .clear)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    // One click: to the nearest half hour above it. A card or form already open only closes.
                    let half = Int((Double(point.y) / Double(hour) * 2).rounded(.down)) * 30
                    calendar.clickEmpty(day: day, at: CalendarModel.wallTime(minutes: min(half, 23 * 60 + 30), on: day))
                }
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        if hoverMinutes != nil { hoverMinutes = nil }
                        calendar.sketchChanged(day: day, fromY: value.startLocation.y, toY: value.location.y, hourHeight: hour)
                    }
                    .onEnded { _ in calendar.sketchEnded() })
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        let minutes = min(24 * 60 - 15, max(0, Int((Double(point.y / hour) * 4).rounded(.down)) * 15))
                        if hoverMinutes != minutes { hoverMinutes = minutes }
                    case .ended: hoverMinutes = nil
                    }
                }
                .help("Click or drag to add an event")
            if let minutes = hoverMinutes, !calendar.isDragging {
                HoverLine(minutes: minutes, day: day).offset(y: CGFloat(minutes) / 60 * hour)
            }
        }
        .frame(height: 24 * hour)
    }
}

/// The block being drawn by a drag on empty time.
private struct SketchGhost: View {
    var calendar: CalendarModel
    var day: Date
    var columnWidth: CGFloat

    var body: some View {
        if let sketch = calendar.sketch, sketch.day == day {
            let slot = newSlot(calendar, day: day, start: sketch.start, end: sketch.end, replacing: nil, columnWidth: columnWidth)
            Ghost(title: nil, range: shortRange(sketch.start, sketch.end), color: calendar.homeColor,
                  height: ghostHeight(sketch.start, sketch.end, on: day))
                .frame(width: slot.width)
                .offset(x: slot.x, y: CGFloat(CalendarModel.wallHours(of: sketch.start, on: day)) * WeekSheet.hourHeight)
        }
    }
}

/// Where a dragged or resized event would land, kept in its own view so dragging never rebuilds the day columns.
private struct MoveGhost: View {
    var calendar: CalendarModel
    var day: Date
    var columnWidth: CGFloat

    var body: some View {
        if let move = calendar.moving, LocalTime.calendar.isDate(move.start, inSameDayAs: day) {
            Ghost(title: move.event.title, range: shortRange(move.start, move.end), color: calendar.color(of: move.event),
                  height: ghostHeight(move.start, move.end, on: day))
                .frame(width: columnWidth - 4)
                .offset(x: 2, y: CGFloat(CalendarModel.wallHours(of: move.start, on: day)) * WeekSheet.hourHeight)
        }
    }
}

/// The event the form is making or changing, drawn where it will go, in its calendar's colour, with its title as it is typed.
/// The drawn slot turns into this on the same frame, so it never disappears; the form's card sits beside it.
private struct FormGhost: View {
    var calendar: CalendarModel
    var day: Date
    var columnWidth: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        if let form = calendar.form, !form.isAllDay, LocalTime.calendar.isDate(form.start, inSameDayAs: day) {
            let title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let slot = form.editing == nil ? keptSlot(on: day)
                : newSlot(calendar, day: day, start: form.start, end: form.end, replacing: form.editing?.id, columnWidth: columnWidth)
            Ghost(title: title.isEmpty ? nil : form.title, range: shortRange(form.start, form.end),
                  color: Color(hex: calendar.calendars.first { $0.id == form.calendarID }?.colorHex ?? "#888888"),
                  height: ghostHeight(form.start, form.end, on: day))
                // A change covers the event it changes, so the old words under it do not show through.
                .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(form.editing == nil ? .clear : ink.paper))
                .frame(width: slot.width)
                .anchorPreference(key: EventAnchorKey.self, value: .bounds) { ["form": $0] }
                .offset(x: slot.x, y: CGFloat(CalendarModel.wallHours(of: form.start, on: day)) * WeekSheet.hourHeight)
        }
    }

    /// The room the day column keeps for the new event, so the ghost sits exactly where the block will.
    private func keptSlot(on day: Date) -> (x: CGFloat, width: CGFloat) {
        let laidOut = calendar.laidOut(on: day)
        guard let placed = laidOut.first(where: { $0.id == CalendarModel.formSlotID }) else { return (2, columnWidth - 4) }
        let slot = Lanes.slot(placed, among: laidOut, in: columnWidth)
        return (slot.x, slot.width)
    }
}

/// Where an event from `start` to `end` will be drawn on `day` once it is there: beside the events it overlaps, as the grid
/// lays them out. The drawn slot, the form's ghost and the added block all use it, so each lands where the last one was.
@MainActor private func newSlot(_ calendar: CalendarModel, day: Date, start: Date, end: Date, replacing id: String?, columnWidth: CGFloat) -> (x: CGFloat, width: CGFloat) {
    let next = LocalTime.calendar.date(byAdding: .day, value: 1, to: day) ?? day
    let others = calendar.timed(on: day).map(\.event).filter { $0.id != id }
    let me = CalendarEvent(id: "new-slot", eventID: "new-slot", calendarID: "", accountEmail: "", title: "", start: start,
                           end: max(end, start.addingTimeInterval(15 * 60)), isAllDay: false)
    let all = CalendarModel.place(others + [me], from: day, to: next)
    guard let placed = all.first(where: { $0.event.id == me.id }) else {
        return (2, columnWidth - 4)
    }
    let slot = Lanes.slot(placed, among: all, in: columnWidth)
    return (slot.x, slot.width)
}

/// Where side-by-side events sit in a day column: an even share of the column while each gets at least 56 points. Past that,
/// a run of overlapping events whose starts are all at least 30 minutes apart cascades: the first keeps the whole column and
/// each later one lies over the ones it overlaps, 16 points further in for each, the later start always on top, so every
/// title shows. A run with any two events starting closer than that keeps them side by side, each 56 wide, spread over the
/// room. The whole run cascades or none of it does, so no block lies over one that is already squeezed. The block, the drawn
/// slot, the form's ghost and the day strip all use it, so each lands where the last one was.
enum Lanes {
    static let minimum: CGFloat = 56
    /// How far in each later event of a cascade lies.
    static let step: CGFloat = 16
    /// How far apart two overlapping events must start to cascade rather than sit side by side.
    static let cascadeGap: TimeInterval = 30 * 60

    /// Where one event's block goes, and whether it lies over another, and how high it stacks.
    struct Slot: Equatable {
        var x: CGFloat
        var width: CGFloat
        /// A later event lying over an earlier one, so its block takes a paper edge to read as lying on top.
        var liesOver: Bool
        /// The block's place in the stack: in a cascade the later start is higher.
        var layer: Double
    }

    /// Computes slots for every placed event on a day in one pass (O(K log K)), evaluating overlap runs, cascade eligibility
    /// and cascade depths once per run instead of per event.
    static func slots(for placed: [CalendarModel.Placed], in width: CGFloat, inset: CGFloat = 2) -> [String: Slot] {
        guard !placed.isEmpty else { return [:] }
        let sorted = placed.sorted(by: earlier)
        var result: [String: Slot] = [:]
        result.reserveCapacity(sorted.count)
        let room = max(width - 2 * inset, 0)
        let deepest = max(Int((room - minimum - 2) / step), 0)

        func finishRun(_ run: [CalendarModel.Placed]) {
            guard !run.isEmpty else { return }
            let runCascades = cascadesSorted(run)
            guard runCascades else {
                for event in run {
                    let lane = frame(column: event.column, of: event.columns, in: width, inset: inset)
                    result[event.id] = Slot(x: lane.x, width: lane.width, liesOver: false, layer: Double(event.column))
                }
                return
            }
            var depths = Array(repeating: 0, count: run.count)
            var active: [(start: Date, end: Date, depth: Int)] = []
            for i in run.indices {
                let event = run[i]
                active.removeAll { $0.end <= event.start }
                var d = 0
                for prev in active where prev.start < event.end {
                    if prev.depth + 1 > d { d = prev.depth + 1 }
                }
                depths[i] = d
                active.append((event.start, event.end, d))
            }
            for (rank, event) in run.enumerated() {
                if squeezed(event.columns, in: width, inset: inset) {
                    let depth = min(depths[rank], deepest)
                    let lane = frame(column: depth, of: event.columns, in: width, inset: inset, cascade: true)
                    result[event.id] = Slot(x: lane.x, width: lane.width, liesOver: depths[rank] > 0, layer: Double(rank))
                } else {
                    let lane = frame(column: event.column, of: event.columns, in: width, inset: inset)
                    result[event.id] = Slot(x: lane.x, width: lane.width, liesOver: false, layer: Double(event.column))
                }
            }
        }

        var currentRun: [CalendarModel.Placed] = []
        var runMaxEnd = Date.distantPast
        for event in sorted {
            if !currentRun.isEmpty, event.start >= runMaxEnd {
                finishRun(currentRun)
                currentRun.removeAll(keepingCapacity: true)
                runMaxEnd = Date.distantPast
            }
            currentRun.append(event)
            if event.end > runMaxEnd { runMaxEnd = event.end }
        }
        finishRun(currentRun)
        return result
    }

    private static func cascadesSorted(_ sortedRun: [CalendarModel.Placed]) -> Bool {
        for i in sortedRun.indices {
            let one = sortedRun[i]
            var j = i + 1
            while j < sortedRun.count {
                let other = sortedRun[j]
                if other.start >= one.end { break }
                if other.start.timeIntervalSince(one.start) >= cascadeGap { break }
                if overlap(one, other) { return false }
                j += 1
            }
        }
        return true
    }

    /// Where `placed` goes among the events of its day, in a column `width` wide.
    static func slot(_ placed: CalendarModel.Placed, among all: [CalendarModel.Placed], in width: CGFloat, inset: CGFloat = 2) -> Slot {
        let run = self.run(of: placed, in: all)
        guard cascades(run), squeezed(placed.columns, in: width, inset: inset) else {
            let lane = frame(column: placed.column, of: placed.columns, in: width, inset: inset)
            return Slot(x: lane.x, width: lane.width, liesOver: false, layer: Double(placed.column))
        }
        let order = run.sorted(by: earlier)
        var depths: [String: Int] = [:]
        for event in order {
            let under = order.filter { $0.id != event.id && earlier($0, event) && overlap($0, event) }
            depths[event.id] = under.map { (depths[$0.id] ?? 0) + 1 }.max() ?? 0
        }
        // However deep the stack, the top block keeps at least 56 points.
        let room = max(width - 2 * inset, 0)
        let deepest = max(Int((room - minimum - 2) / step), 0)
        let depth = min(depths[placed.id] ?? 0, deepest)
        let lane = frame(column: depth, of: placed.columns, in: width, inset: inset, cascade: true)
        let rank = order.firstIndex { $0.id == placed.id } ?? 0
        return Slot(x: lane.x, width: lane.width, liesOver: (depths[placed.id] ?? 0) > 0, layer: Double(rank))
    }

    /// The frame of a side-by-side `column`, or, with `cascade`, of a block that lies `column` steps deep in a cascade.
    static func frame(column: Int, of columns: Int, in width: CGFloat, inset: CGFloat = 2, cascade: Bool = false) -> (x: CGFloat, width: CGFloat) {
        let room = max(width - 2 * inset, 0)
        let share = room / CGFloat(max(columns, 1))
        if !squeezed(columns, in: width, inset: inset) {
            return (inset + CGFloat(column) * share, max(share - 2, 12))
        }
        if cascade {
            return (inset + CGFloat(column) * step, max(room - CGFloat(column) * step - 2, 12))
        }
        let each = min(minimum + 2, room)
        let spread = (room - each) / CGFloat(columns - 1)
        return (inset + CGFloat(column) * spread, max(each - 2, 12))
    }

    /// How many events fit side by side at 56 points each. Two widths with the same answer squeeze the same runs, so which
    /// blocks lie over others changes only when this does.
    static func fitting(in width: CGFloat, inset: CGFloat = 2) -> Int { Int(max(width - 2 * inset, 0) / (minimum + 2)) }

    /// A width with room for exactly `count` lanes.
    static func width(fitting count: Int, inset: CGFloat = 2) -> CGFloat { 2 * inset + (CGFloat(count) + 0.5) * (minimum + 2) }

    /// Whether an even share of the column would leave each event under 56 points.
    private static func squeezed(_ columns: Int, in width: CGFloat, inset: CGFloat) -> Bool {
        let room = max(width - 2 * inset, 0)
        return columns > 1 && room / CGFloat(columns) - 2 < minimum
    }

    /// Whether the run of overlapping events `placed` belongs to cascades: every two of them that overlap start at least
    /// 30 minutes apart.
    static func cascades(_ placed: CalendarModel.Placed, among all: [CalendarModel.Placed]) -> Bool {
        cascades(run(of: placed, in: all))
    }

    private static func cascades(_ run: [CalendarModel.Placed]) -> Bool {
        for (index, one) in run.enumerated() {
            for other in run[(index + 1)...] where overlap(one, other) {
                if abs(other.start.timeIntervalSince(one.start)) < cascadeGap { return false }
            }
        }
        return true
    }

    /// The events joined to `placed` by a chain of overlaps, itself included: the run that shares its columns.
    private static func run(of placed: CalendarModel.Placed, in all: [CalendarModel.Placed]) -> [CalendarModel.Placed] {
        var run = [placed]
        var rest = all.filter { $0.id != placed.id }
        var grew = true
        while grew {
            grew = false
            for (index, other) in rest.enumerated().reversed() where run.contains(where: { overlap($0, other) }) {
                run.append(other)
                rest.remove(at: index)
                grew = true
            }
        }
        return run
    }

    private static func overlap(_ a: CalendarModel.Placed, _ b: CalendarModel.Placed) -> Bool {
        a.start < b.end && b.start < a.end
    }

    /// The order a run stacks in: the earlier start first, then the longer, as the columns are filled.
    private static func earlier(_ a: CalendarModel.Placed, _ b: CalendarModel.Placed) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end > b.end }
        return a.id < b.id
    }
}

/// The empty end of a day's all-day row: a click makes an all-day event on that day. A faint fill and a plus on hover.
private struct AllDayAdd: View {
    var calendar: CalendarModel
    var day: Date
    @Environment(\.ink) private var ink
    @State private var hovering = false
    static let height: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        Button { calendar.clickAllDay(day: day) } label: {
            shape.fill(hovering ? ink.hover : .clear)
                .overlay(alignment: .leading) {
                    Image(systemName: "plus").icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary)
                        .padding(.leading, 6).opacity(hovering ? 1 : 0)
                }
                .frame(maxWidth: .infinity).frame(height: Self.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .help("New all-day event")
        .accessibilityLabel("New all-day event, \(Words.weekday(day, long: true)) \(Words.dayMonth(day, now: calendar.now))")
    }
}

/// A day's all-day events, in the order every day uses, with the one the form is filling in at its place among them. An event
/// over several days keeps one row, so its pieces join into one bar.
private struct AllDayStack: View {
    @Bindable var model: AppModel
    var day: Date

    var body: some View {
        let calendar = model.calendar
        let events = calendar.allDay(on: day)
        let row = calendar.allDayFormRow(on: day).map { min($0, events.count) }
        ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
            if index == row { FormAllDayGhost(calendar: calendar, day: day) }
            EventChip(model: model, event: event, day: day)
        }
        if row == events.count { FormAllDayGhost(calendar: calendar, day: day) }
    }
}

/// Which ends of an all-day event's piece on `day` carry on into the next or last day, so the pieces draw as one bar.
@MainActor private func runEnds(start: Date, end: Date, day: Date, firstShown: Date?) -> (leading: Bool, trailing: Bool, titled: Bool) {
    let next = LocalTime.calendar.date(byAdding: .day, value: 1, to: day) ?? day
    let leading = start < day
    let trailing = end > next
    return (leading, trailing, !leading || day == firstShown)
}

/// An all-day piece: rounded where the event starts or ends, square where it carries on. Each piece hangs 2 points past its
/// day's inset on the sides that carry on, so the pieces meet.
private struct RunShape: Shape {
    var openLeading: Bool
    var openTrailing: Bool
    var radius: CGFloat = RadiusScale.classic.compact

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: openLeading ? 0 : radius, bottomLeading: openLeading ? 0 : radius,
                                                                   bottomTrailing: openTrailing ? 0 : radius, topTrailing: openTrailing ? 0 : radius),
             style: .continuous)
    }
}

/// The outline of a piece, left open on the sides that carry on, so no line is drawn where two days' pieces meet.
private struct RunOutline: Shape {
    var openLeading: Bool
    var openTrailing: Bool
    var lineWidth: CGFloat
    var radius: CGFloat = RadiusScale.classic.compact

    func path(in rect: CGRect) -> Path {
        let inset = lineWidth / 2
        let top = rect.minY + inset, bottom = rect.maxY - inset
        let minX = openLeading ? rect.minX : rect.minX + inset
        let maxX = openTrailing ? rect.maxX : rect.maxX - inset
        let r = max(0, min(radius - inset, (bottom - top) / 2))
        var path = Path()
        path.move(to: CGPoint(x: openLeading ? minX : minX + r, y: top))
        if openTrailing {
            path.addLine(to: CGPoint(x: maxX, y: top))
            path.move(to: CGPoint(x: maxX, y: bottom))
        } else {
            path.addLine(to: CGPoint(x: maxX - r, y: top))
            path.addArc(tangent1End: CGPoint(x: maxX, y: top), tangent2End: CGPoint(x: maxX, y: bottom), radius: r)
            path.addArc(tangent1End: CGPoint(x: maxX, y: bottom), tangent2End: CGPoint(x: minX, y: bottom), radius: r)
        }
        if openLeading {
            path.addLine(to: CGPoint(x: minX, y: bottom))
        } else {
            path.addLine(to: CGPoint(x: minX + r, y: bottom))
            path.addArc(tangent1End: CGPoint(x: minX, y: bottom), tangent2End: CGPoint(x: minX, y: top), radius: r)
            path.addArc(tangent1End: CGPoint(x: minX, y: top), tangent2End: CGPoint(x: minX + r, y: top), radius: r)
        }
        return path
    }
}

/// An all-day event the form is making or changing, as one bar across its days under their names, at the row it will take.
/// The card sits beside the whole bar.
private struct FormAllDayGhost: View {
    var calendar: CalendarModel
    var day: Date
    @Environment(\.ink) private var ink

    var body: some View {
        if let form = calendar.form, form.isAllDay {
            let first = LocalTime.calendar.startOfDay(for: form.start)
            let last = LocalTime.calendar.startOfDay(for: max(form.end, form.start))
            let after = LocalTime.calendar.date(byAdding: .day, value: 1, to: last) ?? last
            if day >= first, day <= last {
                let color = Color(hex: calendar.calendars.first { $0.id == form.calendarID }?.colorHex ?? "#888888")
                let title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let ends = runEnds(start: first, end: after, day: day, firstShown: calendar.days.first)
                Text(title.isEmpty ? "New event" : form.title)
                    .type(.small, .medium)
                    .foregroundStyle(title.isEmpty ? ink.secondary : ink.primary)
                    .lineLimit(1)
                    .opacity(ends.titled ? 1 : 0)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .loudWords(ink)
                    .background(RunShape(openLeading: ends.leading, openTrailing: ends.trailing, radius: ink.radius.compact).fill(ink.style.loud == nil ? color.opacity(EventLook.tint(dark: ink.isDark) * ink.liftedFill) : ink.loudFill(color)))
                    .overlay(RunOutline(openLeading: ends.leading, openTrailing: ends.trailing, lineWidth: Stroke.focus, radius: ink.radius.compact).stroke(ink.eventEdge(color), lineWidth: Stroke.focus))
                    .padding(.leading, ends.leading ? -2 : 0)
                    .padding(.trailing, ends.trailing ? -2 : 0)
                    // Every day's piece is named, so the card can sit clear of the whole bar.
                    .anchorPreference(key: EventAnchorKey.self, value: .bounds) { ["form-day-\(day.timeIntervalSinceReferenceDate)": $0] }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Where a click would land: a thin line across the column with the time at its leading edge.
private struct HoverLine: View {
    var minutes: Int
    var day: Date
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 4) {
            Text(clockTime(hour: minutes / 60, minute: minutes % 60))
                .type(.tiny, .medium)
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(ink.secondary)
                .padding(.horizontal, 4)
                .background(Capsule().fill(ink.paper))
            Rectangle().fill(ink.secondary.opacity(0.45)).frame(height: ink.hairline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .offset(y: -7)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// An event that is not there yet: a block being drawn on empty time, or where a dragged event would land, with its time.
struct Ghost: View {
    var title: String?
    var range: String
    var color: Color
    var height: CGFloat
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let title { Text(title).type(.small, .medium).foregroundStyle(ink.primary).lineLimit(1) }
            Text(range).type(.tiny, title == nil ? .semibold : .regular).foregroundStyle(title == nil ? ink.primary : ink.secondary)
                .monospacedDigit().lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, height > 26 ? 4 : 1)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .topLeading)
        .loudWords(ink)
        .background(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).fill(ink.style.loud == nil ? color.opacity(EventLook.tint(dark: ink.isDark) * ink.liftedFill) : ink.loudFill(color)))
        .overlay(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous).strokeBorder(ink.eventEdge(color), lineWidth: Stroke.focus))
        // Lifted off the grid: it is not there yet.
        .elevation(.floating, radius: ink.radius.compact, fill: ink.paper)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How an event's answer and busyness are drawn. Every event fill is its calendar's colour at one tint for the appearance,
/// times a share for its look: not answered or maybe is lighter with a dashed edge, declined is lighter and struck through,
/// free time is lighter, and a past event keeps half. Only the fill fades; the words never do.
struct EventLook {
    var fill: Double
    var dashed: Bool
    var struck: Bool
    /// For VoiceOver: "not answered", "maybe", "declined", "free", or nil.
    var spoken: String?

    /// The one event tint per appearance: blocks, all-day chips, month bars, the day strip, the ghosts and the suggested slot.
    static func tint(dark: Bool) -> Double { dark ? 0.36 : 0.2 }
    /// The dash of an invite not answered yet.
    static let dash: [CGFloat] = [4, 3]
    /// How much of its fill a past event keeps.
    static let pastShare = 0.5

    static func of(_ event: CalendarEvent, dark: Bool, past: Bool = false) -> EventLook {
        let base = tint(dark: dark) * (past ? pastShare : 1)
        switch event.myResponse {
        case "needsAction": return EventLook(fill: base * 0.45, dashed: true, struck: false, spoken: "not answered")
        case "tentative": return EventLook(fill: base * 0.45, dashed: true, struck: false, spoken: "maybe")
        case "declined": return EventLook(fill: base * 0.35, dashed: false, struck: true, spoken: "declined")
        default:
            if event.isFree { return EventLook(fill: base * 0.5, dashed: false, struck: false, spoken: "free") }
            return EventLook(fill: base, dashed: false, struck: false, spoken: nil)
        }
    }
}

/// The one face of a timed event in a time grid, the week's and the day strip's: its calendar's tint over paper at the compact
/// radius, the title in small medium, the time in tiny under it. The title's lines get the room first; then the time goes (where
/// the block sits already says it). The place shows only in Day, after the time; elsewhere it is in the card and the tooltip.
struct EventBlockFace: View {
    var event: CalendarEvent
    var color: Color
    var height: CGFloat
    var past = false
    var open = false
    var hovering = false
    /// Day view: the time and place share one line.
    var wide = false
    /// A later event lying over an earlier one in a cascade: a paper edge sets it apart from the block under it.
    var cascaded = false
    @Environment(\.ink) private var pageInk

    var body: some View {
        let baseLook = EventLook.of(event, dark: pageInk.isDark, past: past)
        let printed = pageInk.eventBlock(color, share: baseLook.fill / EventLook.tint(dark: pageInk.isDark))
        let ink = pageInk.printing(printed)
        let look = ink.isDark == pageInk.isDark ? baseLook : EventLook.of(event, dark: ink.isDark, past: past)
        let shape = RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous)
        let range = shortRange(event.start, event.end)
        let mark = printed?.mark ?? color
        let dashed = look.dashed && !open
        EventWordsLayout {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                if event.meetingURL != nil {
                    Image(systemName: "video.fill").icon(IconSize.inline - 2).foregroundStyle(ink.secondary).accessibilityHidden(true)
                }
                Text(event.title).type(.small, .medium).foregroundStyle(ink.primary).strikethrough(look.struck).lineLimit(3)
            }
            Text(wide ? [range, event.location].compactMap { $0 }.joined(separator: ", ") : range)
                .type(.tiny).monospacedDigit().foregroundStyle(ink.secondary).lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, height > 26 ? Space.xs : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .loudWords(ink)
        .background(shape.fill(ink.eventTint(color, look.fill * (hovering ? 1.3 : 1))).background(shape.fill(ink.paper)))
        .eventRules(color, dashed: dashed)
        // A loud style dashes the block's own outline instead (`eventRules`).
        .overlay {
            shape.strokeBorder(dashed ? (ink.style.loud == nil ? mark : .clear)
                                   : open ? ink.eventEdge(mark) : (printed?.edge ?? color.opacity(ink.increaseContrast && !event.isFree && ink.style.loud == nil ? 0.9 : 0)),
                               style: StrokeStyle(lineWidth: open ? ink.eventRingWidth : Stroke.outline, dash: dashed ? EventLook.dash : []))
        }
        .overlay { if cascaded { shape.strokeBorder(ink.style.loud == nil ? pageInk.paper : ink.eventEdge(pageInk.paper), lineWidth: 1) } }
        .clipShape(shape)
        .hardShadow(ink, shape: shape, on: ink.eventStands(look.fill))
    }
}

/// An event block's words: the title in up to three lines with the time under it, else the title alone, else the title on one
/// line. One set of words measured against the room, where a `ViewThatFits` kept three copies of them alive in every block.
struct EventWordsLayout: Layout {
    static let gap: CGFloat = 1

    enum Fit: Equatable { case titleAndDetail, title, oneLine }

    static func fit(title: CGFloat, detail: CGFloat, room: CGFloat?) -> Fit {
        guard let room else { return .titleAndDetail }
        if title + gap + detail <= room { return .titleAndDetail }
        return title <= room ? .title : .oneLine
    }

    private func measure(_ subviews: Subviews, width: CGFloat?, room: CGFloat?) -> (fit: Fit, title: CGSize, detail: CGSize) {
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let detail = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let fit = Self.fit(title: title.height, detail: detail.height, room: room)
        // No height at all still gives a line of text its one line.
        return (fit, fit == .oneLine ? subviews[0].sizeThatFits(ProposedViewSize(width: width, height: 0)) : title, detail)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let words = measure(subviews, width: proposal.width, room: proposal.height)
        guard words.fit == .titleAndDetail else { return words.title }
        return CGSize(width: max(words.title.width, words.detail.width), height: words.title.height + Self.gap + words.detail.height)
    }

    /// Nothing outside lines up with a guide in here. The default asks every view inside for its guides at each layout.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let words = measure(subviews, width: proposal.width, room: proposal.height)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: proposal.width, height: words.fit == .oneLine ? 0 : nil))
        // With no room for it the time is left below the block, which clips it.
        let below = words.fit == .titleAndDetail ? words.title.height + Self.gap : 10_000
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + below), anchor: .topLeading, proposal: ProposedViewSize(width: proposal.width, height: nil))
    }
}

/// A timed event in the grid: its block face, a click opens it. One that can be changed here can be dragged to a new time, or
/// by its bottom edge to a new length.
private struct EventBlock: View {
    @Environment(\.ink) private var ink
    /// For what a click or a drag does. Nothing in the body reads it: all that decides how the block looks comes in below, so a
    /// block whose answers are the same is not drawn again.
    let model: AppModel
    var event: CalendarEvent
    var color: Color
    var height: CGFloat
    var wide = false
    var cascaded = false
    var open = false
    var past = false
    /// The start of today, for the words of the day in the tooltip.
    var today: Date
    var changeable = false
    @State private var hovering = false

    var body: some View {
        let _ = Redraws.note("EventBlock")
        let calendar = model.calendar
        let look = EventLook.of(event, dark: false)
        EventBlockFace(event: event, color: color, height: height, past: past, open: open, hovering: hovering, wide: wide, cascaded: cascaded)
            .overlay(alignment: .bottom) {
                if changeable {
                    // The bottom edge: drag it to change the length.
                    Color.clear
                        .frame(height: 6)
                        .contentShape(Rectangle())
                        .pointerStyle(.frameResize(position: .bottom))
                        .gesture(drag(.resize))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: ink.radius.compact, style: .continuous))
            .onHover { hovering = $0 }
            .onTapGesture { calendar.open(event) }
            .gesture(drag(.move), isEnabled: changeable)
            .help("\(event.title), \(eventTimeWords(event, now: today))\(event.location.map { ", \($0)" } ?? "")")
            .eventMenu(model, event)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(event.title), \(clockTime(event.start)) to \(clockTime(event.end))\(event.location.map { ", \($0)" } ?? "")\(event.meetingURL == nil ? "" : ", video call")\(look.spoken.map { ", \($0)" } ?? "")")
            .accessibilityAction { calendar.open(event) }
    }

    /// The drag is a thin shell: the model works out the time and writes it on release.
    private func drag(_ kind: CalendarModel.MoveKind) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                model.calendar.moveChanged(event, translation: value.translation, columnWidth: model.calendar.dayWidth, hourHeight: WeekSheet.hourHeight, kind: kind)
            }
            .onEnded { _ in Task { await model.calendar.moveEnded() } }
    }
}

/// An all-day event under its day's name.
private struct EventChip: View {
    @Bindable var model: AppModel
    var event: CalendarEvent
    var day: Date
    @Environment(\.ink) private var pageInk
    @State private var hovering = false

    var body: some View {
        let calendar = model.calendar
        let eventColor = calendar.color(of: event)
        let eventNow = calendar.now
        let baseLook = EventLook.of(event, dark: pageInk.isDark, past: event.end <= eventNow)
        let printed = pageInk.eventBlock(eventColor, share: baseLook.fill / EventLook.tint(dark: pageInk.isDark))
        let ink = pageInk.printing(printed)
        let color = printed?.mark ?? eventColor
        let open = calendar.selected?.id == event.id
        let editing = calendar.editingID == event.id
        let needsAnchor = open || editing
        let look = ink.isDark == pageInk.isDark ? baseLook : EventLook.of(event, dark: ink.isDark, past: event.end <= eventNow)
        // An event over several days is one bar: square and unlined where it carries on, titled on its first day on show.
        let ends = runEnds(start: event.start, end: event.end, day: day, firstShown: calendar.days.first)
        let shape = RunShape(openLeading: ends.leading, openTrailing: ends.trailing, radius: ink.radius.compact)
        Button { calendar.open(event) } label: {
            Text(event.title)
                .type(.small, .medium)
                .foregroundStyle(ink.primary)
                .strikethrough(look.struck)
                .lineLimit(1)
                .opacity(ends.titled ? 1 : 0)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .loudWords(ink)
                .background(shape.fill(ink.eventTint(color, look.fill * (hovering ? 1.3 : 1))))
                .background { if let printed { shape.fill(printed.colour).overlay(shape.stroke(printed.edge, lineWidth: Stroke.outline)) } }
                .eventRules(color, dashed: look.dashed && !open)
                .overlay {
                    if look.dashed && !open {
                        if ink.style.loud == nil {
                            RunOutline(openLeading: ends.leading, openTrailing: ends.trailing, lineWidth: Stroke.outline, radius: ink.radius.compact)
                                .stroke(color, style: StrokeStyle(lineWidth: Stroke.outline, dash: EventLook.dash))
                        }
                    } else if open {
                        RunOutline(openLeading: ends.leading, openTrailing: ends.trailing, lineWidth: ink.eventRingWidth, radius: ink.radius.compact)
                            .stroke(ink.eventEdge(color), lineWidth: ink.eventRingWidth)
                    }
                }
                .hardShadow(ink, shape: shape, on: ink.eventStands(look.fill))
                .contentShape(Rectangle())
        }
        .padding(.leading, ends.leading ? -2 : 0)
        .padding(.trailing, ends.trailing ? -2 : 0)
        .buttonStyle(RowPressStyle(radius: ink.radius.compact))
        // Faded while the form changes it: the form's ghost chip shows it as it will be.
        .opacity(editing ? 0.35 : 1)
        .onHover { hovering = $0 }
        .background {
            if needsAnchor {
                Color.clear.anchorPreference(key: EventAnchorKey.self, value: .bounds) { [event.id: $0] }
            }
        }
        .help("\(event.title), \(eventTimeWords(event, now: eventNow))")
        .eventMenu(model, event)
        .accessibilityLabel("\(event.title), all day\(look.spoken.map { ", \($0)" } ?? "")")
    }
}

/// Each drawn event's bounds by id, so the open event's card can sit beside it.
struct EventAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}

/// Where an event's card goes: to the event's right when it fits, else to its left, top level with the event. With room on
/// neither side (Day view, the middle of three days) it goes under the event, centred on it, else above it. Always kept 12
/// points inside the container, so an event scrolled out of sight leaves its card at the edge rather than hanging off it.
enum CardPlacement {
    static func layout(event: CGRect, container: CGRect, card: CGSize, gap: CGFloat = 8) -> PopoverPlacement.Result {
        PopoverPlacement.beside(target: event, container: container, size: card, gap: gap, margin: 12)
    }

    static func place(event: CGRect, container: CGRect, card: CGSize, gap: CGFloat = 8) -> CGPoint {
        layout(event: event, container: container, card: card, gap: gap).origin
    }
}

// MARK: - One event

/// A time range short enough for a narrow block: "7 – 8 am", "10 am – 12 pm", "6:30 – 9 pm"; "07:00 – 08:00" on a 24-hour clock.
func shortRange(_ start: Date, _ end: Date) -> String { shortRange(start, end, style: ClockWords.style) }

func shortRange(_ start: Date, _ end: Date, style: ClockStyle) -> String {
    if style == .twentyFourHour { return "\(clockTime(start, style: style)) – \(clockTime(end, style: style))" }
    func bits(_ date: Date) -> (clock: String, half: String) {
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        return (minute == 0 ? "\(twelve)" : String(format: "%d:%02d", twelve, minute), hour < 12 ? "am" : "pm")
    }
    let a = bits(start), b = bits(end)
    return a.half == b.half ? "\(a.clock) – \(b.clock) \(b.half)" : "\(a.clock) \(a.half) – \(b.clock) \(b.half)"
}

/// When an event is, in words: "Wednesday 2 Dec, 10:30 am to 11:30 am", "Friday 27 Nov, all day".
func eventTimeWords(_ event: CalendarEvent, now: Date) -> String {
    let calendar = LocalTime.calendar
    func day(_ date: Date) -> String { "\(Words.weekday(date, long: true)) \(Words.dayMonth(date, now: now))" }
    if event.isAllDay {
        let last = calendar.date(byAdding: .day, value: -1, to: event.end) ?? event.start
        return last > event.start ? "\(day(event.start)) to \(day(last))" : "\(day(event.start)), all day"
    }
    if calendar.isDate(event.start, inSameDayAs: event.end) || event.end == calendar.startOfDay(for: event.end) {
        return "\(day(event.start)), \(clockTime(event.start)) to \(clockTime(event.end))"
    }
    return "\(day(event.start)), \(clockTime(event.start)) to \(day(event.end)), \(clockTime(event.end))"
}

/// The event card's one frame, for the form and the read-only card alike: a floating card 344 wide with 16 padding. 344, not
/// 320: the form's four detail chips and its day with two times in wells need 312 inside to sit on one line each.
private enum EventCardFrame {
    static let width: CGFloat = 344
    /// The label column of an optional row: "At", "Notes", "Repeats", "Alert".
    static let labelWidth: CGFloat = 52
}

/// One row of an event card, 28 tall: a label in the 52 pt column when it has one, then its value.
private struct CardRow<Value: View>: View {
    var label: String?
    @ViewBuilder var value: Value
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if let label {
                // One line always: "Repeats" may run a point or two into the gap, so every value keeps one edge.
                Text(label).type(.note).foregroundStyle(ink.secondary).fixedSize()
                    .frame(width: EventCardFrame.labelWidth, alignment: .leading)
                    .accessibilityHidden(true)
            }
            value
        }
        .frame(minHeight: Height.compact)
    }
}

/// The ways out of an event card, as links in one row: the call, Google Calendar, and the email the event came from (which
/// stays in the app, so it has no arrow, and is cut in the middle on its own line when its subject is long).
private struct EventLinks: View {
    @Bindable var model: AppModel
    var event: CalendarEvent
    /// False when the card's footer has Join as its primary: one control per job.
    var join = true
    /// The Google Calendar link's words, when they say why it is the way to change the event. Nil reads 'Open in Google Calendar'.
    var title: String?
    /// The Google Calendar link's tooltip: why it can't be changed here.
    var help: String?

    var body: some View {
        let meeting = join ? event.meetingURL : nil
        let email = model.emailKey(for: event).flatMap { key in model.row(key).map { (key: key, subject: $0.thread.subject) } }
        if meeting != nil || event.webURL != nil || email != nil {
            VStack(alignment: .leading, spacing: 0) {
                if meeting != nil || event.webURL != nil {
                    Flow(spacing: Space.s, lineSpacing: 0) {
                        if let meeting {
                            // Opens the call in the default browser, only on this click.
                            TextButton(title: Verb.joinCall, tone: .accent, leaves: true, help: "Join the call: \(meeting.host ?? "video call")") { model.openURL(meeting) }
                        }
                        if let url = event.webURL {
                            TextButton(title: title ?? Verb.openInGoogleCalendar, tone: .accent, leaves: true, help: help) { model.openURL(url) }
                        }
                    }
                }
                if let email {
                    TextButton(title: "From an email: \(email.subject)", tone: .accent, cuts: true) { model.showEmail(email.key) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// An event that cannot be changed here (it has guests, or its calendar is view only), in the form's own frame: the same
/// title with a close button on its line, the rows as plain text, its links, and Join as the one primary when it has a call.
/// Why it cannot be changed is the Google Calendar link's own words and tooltip, or a quiet line when there is no link. One
/// that can be changed opens as its form instead.
private struct EventCard: View {
    @Bindable var model: AppModel
    var event: CalendarEvent
    var maxHeight: CGFloat? = nil
    @Environment(\.ink) private var ink

    var body: some View {
        let calendar = model.calendar
        let info = calendar.calendar(of: event)
        let cardBody = VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.s) {
                Text(event.title).type(.title, .semibold).foregroundStyle(ink.primary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(icon: "xmark", label: Verb.close, help: Verb.help(Verb.close, key: "Esc")) { calendar.selected = nil }
                    .padding(.trailing, -Space.xs)
            }
            VStack(alignment: .leading, spacing: 0) {
                CardRow {
                    Text(eventTimeWords(event, now: model.now)).type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                }
                if let info {
                    CardRow {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Dot(color: ink.calendarMark(Color(hex: info.colorHex)), size: 8)
                            Text(calendarWords(info.title)).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let place = event.location, !place.isEmpty {
                    CardRow(label: "At") { Text(place).type(.note).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true) }
                }
                if let notes = event.notes, !notes.isEmpty {
                    CardRow(label: "Notes") {
                        Text(notes).type(.note).foregroundStyle(ink.primary).lineLimit(8).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
            // Accept, Maybe and Decline while an answer is owed (InviteViews.swift).
            EventAnswerRow(model: model, event: event)
            let fixed = !calendar.canChange(event)
            let guests = fixed && event.guestCount > 0
            EventLinks(model: model, event: event, join: false,
                       title: guests ? Verb.changeInGoogleCalendar : nil,
                       help: guests ? "It has guests, so change it there: they may be emailed about a change."
                           : fixed ? "This calendar is view only" : nil)
            // With no link to carry the reason, it is said once in a quiet line, so a card that takes no change says why.
            if fixed && event.webURL == nil {
                Text(guests ? "It has guests, so change it in Google Calendar." : "This calendar is view only.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let meeting = event.meetingURL {
                HStack(spacing: Space.s) {
                    // Opens the call in the default browser, only on this click.
                    MailButton(title: Verb.join, icon: "video.fill", role: .primary, size: .compact, help: "Join the call: \(meeting.host ?? "video call")") {
                        model.openURL(meeting)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, Space.l - Space.m)
            }
        }
        AdaptiveCardBody(maxHeight: maxHeight) {
            cardBody
        }
        .floatingCard(width: EventCardFrame.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Event details")
    }

    /// "Freelance, 2 guests, repeats".
    private func calendarWords(_ name: String) -> String {
        var words = [name]
        if event.guestCount > 0 { words.append(event.guestCount == 1 ? "1 guest" : "\(event.guestCount) guests") }
        if event.isRecurring { words.append("repeats") }
        return words.joined(separator: ", ")
    }
}

/// The new-event and change-event form, beside the slot it makes or changes, in the event card's frame. Three groups, `Space.s`
/// between rows inside one and `Space.l` between them: the title, large; then when it is (the day and times in filled wells,
/// the length switch for a new event) and which calendar it goes in (a dropdown); then, under a hairline, the extras (each
/// added detail, one row of chips to add another, and the switches). Then the links and a footer that never wraps. Times are
/// typed ("3pm", "15:30", "noon") or set by the length switch; the length stays when the start moves.
struct EventFormCard: View {
    @Bindable var model: AppModel
    var maxHeight: CGFloat? = nil
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: Field?
    @State private var startText = ""
    @State private var endText = ""
    @State private var shakes = 0
    /// Which day has its month open, if any.
    @State private var picking: DayField?
    /// The optional lines added this time, so an added line stays while it is still empty.
    @State private var added: Set<Detail> = []
    @State private var hoveredLine: Detail?

    enum Field: Hashable { case title, start, end, place, notes }
    enum DayField: Hashable { case day, lastDay }
    enum Detail: Hashable { case place, notes, repeatRule, alert }

    private var calendar: CalendarModel { model.calendar }

    var body: some View {
        if let current = calendar.form {
            let details = shownDetails(current)
            let problem = current.error ?? (timeUnreadable ? "Type a time like 3pm, 15:30 or noon" : nil)
            let formContent = VStack(alignment: .leading, spacing: 0) {
                titleField(current)
                VStack(alignment: .leading, spacing: Space.s) {
                    when(current)
                    // An opened event's times already say its length; All day is one of its switches instead.
                    if current.editing == nil { lengths(current) }
                    calendarLine(current)
                }
                .padding(.top, Space.m)
                Rectangle().fill(ink.rule).frame(height: ink.hairline)
                    .padding(.vertical, Space.l)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(details, id: \.self) { detail in
                        detailLine(detail, current)
                            .transition(Moves.view(reduce: reduceMotion))
                    }
                    addLine(current)
                    switches(current)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Details")
                if let event = current.editing { EventLinks(model: model, event: event).padding(.top, Space.m) }
                if let problem {
                    Text(problem).type(.note).foregroundStyle(ink.red).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.m)
                        .transition(Moves.view(reduce: reduceMotion))
                }
                Group {
                    if let question = current.asking {
                        SeriesAnswers(question: question, answer: { scope in commitTimes(); Task { await calendar.answer(scope) } },
                                      cancel: { calendar.cancelQuestion() })
                            .transition(Moves.view(reduce: reduceMotion))
                    } else {
                        footer(current)
                            .transition(.opacity)
                    }
                }
                .padding(.top, Space.l)
            }
            .animation(Moves.snappy(reduce: reduceMotion), value: details)
            .animation(Moves.snappy(reduce: reduceMotion), value: current.isAllDay)
            .animation(Moves.snappy(reduce: reduceMotion), value: current.asking != nil)
            .animation(Moves.snappy(reduce: reduceMotion), value: problem != nil)

            AdaptiveCardBody(maxHeight: maxHeight) {
                formContent
            }
            .floatingCard(width: EventCardFrame.width)
            .modifier(Shake(travel: shakes))
            // Every date in the form is a Sydney date, whatever the Mac is set to.
            .environment(\.timeZone, LocalTime.timeZone)
            .environment(\.calendar, LocalTime.calendar)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(current.editing == nil ? "New event" : "Change event")
            // A new event takes typing in its title at once; a change waits for a click.
            .defaultFocus($focus, current.editing == nil ? Field.title : nil)
            .onAppear {
                startText = Words.clock(current.start)
                endText = Words.clock(current.end)
                if current.editing == nil { focus = .title }
            }
            .onChange(of: current.start) { _, new in if focus != .start { startText = Words.clock(new) } }
            .onChange(of: current.end) { _, new in if focus != .end { endText = Words.clock(new) } }
            // A time that reads is used as it is typed, so Command-Return saves what the field shows.
            .onChange(of: startText) { _, _ in if focus == .start { applyStart() } }
            .onChange(of: endText) { _, _ in if focus == .end { applyEnd() } }
            .onChange(of: focus) { old, _ in
                if old == .start { commitStart() }
                if old == .end { commitEnd() }
            }
            .onChange(of: current.error) { _, new in if new == CalendarModel.titleMissingWords { focus = .title } }
            // A click outside or a key that would throw typing away: the card shakes to say it stayed.
            .onChange(of: calendar.refusedSerial) { _, _ in
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 0.3)) { shakes += 1 }
            }
        }
    }

    /// A binding into the open form. Once the form is closed a write is dropped, so a field still holding the keyboard as the
    /// form goes cannot open it again.
    private func bind<Value>(_ path: WritableKeyPath<CalendarModel.Form, Value>, _ current: CalendarModel.Form) -> Binding<Value> {
        Binding(get: { calendar.form?[keyPath: path] ?? current[keyPath: path] },
                set: { value in if calendar.form != nil { calendar.form?[keyPath: path] = value } })
    }

    /// The title as one line that wraps: a new line (a paste, Option-Return) is dropped; Return saves through onSubmit. The write is dropped once the form is
    /// closed, as every field's is.
    private func titleBinding(_ current: CalendarModel.Form) -> Binding<String> {
        Binding(get: { calendar.form?.title ?? current.title },
                set: { value in
                    guard calendar.form != nil else { return }
                    // A new line (a paste, or Option-Return) is dropped, never a save: Return saves through onSubmit, Add through its button.
                    calendar.form?.title = value.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                })
    }

    private func save() {
        commitTimes()
        guard !timeUnreadable else { return }
        Task { await calendar.save() }
    }

    // MARK: Title, when, length

    /// The title, the largest thing in the card. Empty, it says "New event" in regular `secondary` words, lighter than typed
    /// words, so it never reads as a title already given. No line at rest: the accent line shows only while it has the
    /// keyboard, a hairline under the pointer. It wraps to three lines and is never cut. Missing on Save, its placeholder and
    /// line turn red.
    private func titleField(_ current: CalendarModel.Form) -> some View {
        let missing = current.error == CalendarModel.titleMissingWords && current.title.isEmpty
        return LineField(label: "Title", text: titleBinding(current), placeholder: Verb.newEvent, focus: $focus, field: .title, width: nil,
                         style: .title, weight: .semibold, bad: missing, lines: 1...3, restLine: false, placeholderWeight: .regular)
            .onSubmit { save() }
    }

    /// One row of filled wells: the day, then the start and end as typed times with an arrow between; or, all day, the first and
    /// last day. The first day keeps its place and the row its height when All day flips, so the card does not jump.
    @ViewBuilder private func when(_ current: CalendarModel.Form) -> some View {
        HStack(spacing: Space.s) {
            dayWord(current.isAllDay ? "First day" : "Day", field: .day, date: current.start, from: nil) { calendar.setFormDay($0) }
            if current.isAllDay {
                arrow
                dayWord("Last day", field: .lastDay, date: current.end, from: current.start, fills: true) { calendar.setFormEnd($0) }
            } else {
                FilledField(label: "Starts", text: $startText, placeholder: "Start", focus: $focus, field: .start, digits: true,
                            bad: unreadable(startText))
                    .onSubmit { commitStart(); focus = .end }
                arrow
                FilledField(label: "Ends", text: $endText, placeholder: "End", focus: $focus, field: .end, digits: true,
                            bad: unreadable(endText))
                    .onSubmit { commitEnd(); save() }
                if !isSnapshot {
                    quickTimeMenu(current)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("When")
    }

    /// Quiet 1-click time menu beside Ends: nudge by 15 min or jump to any half-hour slot while keeping the event's length.
    private func quickTimeMenu(_ current: CalendarModel.Form) -> some View {
        let dayStart = LocalTime.calendar.startOfDay(for: current.start)
        let currentStart = current.start
        return IconMenu(icon: "clock", label: "Pick a time", help: "Pick a start time or nudge by 15 minutes", size: .compact) {
            Button("15 min earlier") {
                calendar.setFormStart(currentStart.addingTimeInterval(-15 * 60))
            }
            Button("15 min later") {
                calendar.setFormStart(currentStart.addingTimeInterval(15 * 60))
            }
            Divider()
            ForEach(Array(stride(from: 7 * 60, through: 21 * 60, by: 30)), id: \.self) { minutes in
                if let slot = LocalTime.calendar.date(byAdding: .minute, value: minutes, to: dayStart) {
                    Button {
                        calendar.setFormStart(slot)
                    } label: {
                        if abs(slot.timeIntervalSince(currentStart)) < 60 {
                            Label(Words.clock(slot), systemImage: "checkmark")
                        } else {
                            Text(Words.clock(slot))
                        }
                    }
                }
            }
        }
    }

    /// "to", as a glyph between two wells.
    private var arrow: some View {
        Image(systemName: "arrow.right").icon(IconSize.inline).foregroundStyle(ink.secondary).accessibilityHidden(true)
    }

    /// A day in a filled well: "Thu 26 Nov", or "8 Jan 2027" in another year, where the year takes the weekday's room so the
    /// times still fit beside it. A click opens a month to pick from.
    private func dayWord(_ label: String, field: DayField, date: Date, from earliest: Date?, fills: Bool = false,
                         set: @escaping (Date) -> Void) -> some View {
        let otherYear = LocalTime.calendar.component(.year, from: date) != LocalTime.calendar.component(.year, from: model.now)
        let words = otherYear ? Words.dayMonth(date, now: model.now) : "\(Words.weekday(date)) \(Words.dayMonth(date, now: model.now))"
        return FilledWord(title: words, on: picking == field, fills: fills) {
            picking = picking == field ? nil : field
        }
        .help("Pick the day")
        .accessibilityLabel("\(label), \(Words.weekday(date, long: true)) \(Words.dayMonth(date, now: model.now))")
        .popover(isPresented: Binding(get: { picking == field }, set: { if !$0 { picking = nil } }), arrowEdge: .bottom) {
            let cal = LocalTime.calendar
            let today = cal.startOfDay(for: model.now)
            let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today
            let nextWeek = cal.date(byAdding: .day, value: 7, to: today) ?? today
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.xs) {
                    ForEach([(label: "Today", day: today), (label: "Tomorrow", day: tomorrow), (label: "+1 week", day: nextWeek)], id: \.label) { jump in
                        if earliest == nil || jump.day >= earliest! {
                            Chip(kind: .detail, title: jump.label, on: cal.isDate(date, inSameDayAs: jump.day)) {
                                set(jump.day)
                                picking = nil
                            }
                        }
                    }
                }
                Group {
                    if let earliest {
                        DatePicker(label, selection: Binding(get: { date }, set: { set($0); picking = nil }), in: earliest..., displayedComponents: .date)
                    } else {
                        DatePicker(label, selection: Binding(get: { date }, set: { set($0); picking = nil }), displayedComponents: .date)
                    }
                }
                .labelsHidden()
                .datePickerStyle(.graphical)
                .environment(\.timeZone, LocalTime.timeZone)
            }
            .padding(Space.m)
        }
    }

    /// A new event's length, as the app's one switch of a few (the same control as Day | Week | Month): 30 min, 1 h, 2 h, All
    /// day. A length no preset says (a slot drawn from 5 to 6:30) picks none, and is said in words at the row's end instead.
    /// The row is the same in both modes, so the card keeps its height when All day flips. An opened event has no such row: its
    /// typed times say its length, and All day is one of its switches.
    private func lengths(_ current: CalendarModel.Form) -> some View {
        let options = CalendarModel.Form.presetLengths.map { preset in
            Segmented<CalendarModel.Form.Length>.Option(value: preset.length, title: preset.words, help: "\(preset.words) long")
        } + [Segmented<CalendarModel.Form.Length>.Option(value: .allDay, title: "All day", help: "All day")]
        return HStack(spacing: Space.s) {
            Segmented(selection: current.length, options: options, label: "Length") { picked in
                guard calendar.form != nil else { return }
                if picked == .allDay {
                    calendar.setFormAllDay(true)
                } else if let preset = CalendarModel.Form.presetLengths.first(where: { $0.length == picked }) {
                    if calendar.form?.isAllDay == true { calendar.setFormAllDay(false) }
                    calendar.setFormLength(preset.seconds)
                }
            }
            Spacer(minLength: 0)
            if let words = current.lengthWords {
                // Said only when no preset says it; dropped rather than cut if a very long one cannot fit.
                ViewThatFits(in: .horizontal) {
                    Text(words).type(.note).foregroundStyle(ink.secondary).monospacedDigit().lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .accessibilityLabel("Length, \(words)")
            }
        }
    }

    // MARK: Calendar, details, add

    /// "● Personal, just you": which calendar, and that nobody is invited. A dropdown the card's width when there is a choice;
    /// plain words, the same height, when there is not (an opened event, or one calendar to write to), so nothing looks like a
    /// control that opens nothing.
    private func calendarLine(_ current: CalendarModel.Form) -> some View {
        let info = calendar.calendars.first { $0.id == current.calendarID }
        let colour = ink.calendarMark(Color(hex: info?.colorHex ?? "#888888"))
        let name = info?.title ?? "Calendar"
        let tail = ", just you" + (current.editing.map(repeatWords) ?? "")
        return Group {
            if current.editing == nil, calendar.editable.count > 1 {
                Dropdown(title: name, dot: colour, tail: tail, label: "Calendar") {
                    ForEach(calendar.editable) { choice in
                        // A hidden calendar is marked: adding to it turns it back on.
                        let name = calendar.isHidden(choice) ? "\(choice.title), hidden" : choice.title
                        Button { if calendar.form != nil { calendar.form?.calendarID = choice.id } } label: {
                            if choice.id == current.calendarID { Label(name, systemImage: "checkmark") } else { Text(name) }
                        }
                    }
                }
            } else {
                HStack(spacing: Space.s) {
                    Dot(color: colour)
                    Text("\(Text(name).foregroundStyle(ink.primary))\(Text(tail).foregroundStyle(ink.secondary))")
                        .type(.body).fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: Height.compact)
                .accessibilityElement(children: .combine)
            }
        }
        .help("Nobody is invited. Add guests in Google Calendar.")
    }

    /// ", repeats" when Save will ask which of its events to change; ", this time only" when only this one can be.
    private func repeatWords(_ event: CalendarEvent) -> String {
        guard event.isRecurring else { return "" }
        return calendar.seriesQuestion(for: event, deleting: false) == nil ? ", this time only" : ", repeats"
    }

    /// The optional lines that have a value or were just added, in a fixed order.
    private func shownDetails(_ current: CalendarModel.Form) -> [Detail] {
        var lines: [Detail] = []
        if !current.location.isEmpty || added.contains(.place) { lines.append(.place) }
        if !current.notes.isEmpty || added.contains(.notes) { lines.append(.notes) }
        if current.offersRepeat, current.repeatRule != nil { lines.append(.repeatRule) }
        if current.reminder != nil { lines.append(.alert) }
        return lines
    }

    /// An added detail as its own row, its label in the label column and a cross at its end on hover or while it has the keyboard.
    private func detailLine(_ detail: Detail, _ current: CalendarModel.Form) -> some View {
        CardRow(label: label(of: detail)) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                switch detail {
                case .place:
                    LineField(label: "Place", text: bind(\.location, current), placeholder: "Place", focus: $focus, field: .place, width: nil, style: .note)
                        .onSubmit { save() }
                case .notes:
                    LineField(label: "Notes", text: bind(\.notes, current), placeholder: "Anything to remember", focus: $focus, field: .notes,
                              width: nil, style: .note, lines: 1...6)
                case .repeatRule:
                    MenuWord(title: current.repeatRule?.words ?? "", style: .note, label: "Repeat") {
                        ForEach(RepeatRule.allCases, id: \.self) { rule in
                            Button { if calendar.form != nil { calendar.form?.repeatRule = rule } } label: {
                                if rule == current.repeatRule { Label(rule.words, systemImage: "checkmark") } else { Text(rule.words) }
                            }
                        }
                        Divider()
                        Button("Doesn't repeat") { remove(.repeatRule) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .alert:
                    MenuWord(title: current.reminder?.words ?? "", style: .note, label: "Alert") {
                        ForEach(Reminder.allCases, id: \.self) { reminder in
                            Button { if calendar.form != nil { calendar.form?.reminder = reminder } } label: {
                                if reminder == current.reminder { Label(reminder.words, systemImage: "checkmark") } else { Text(reminder.words) }
                            }
                        }
                        Divider()
                        // On a change nothing is sent unless an alert is picked, so the event keeps its own.
                        Button(current.editing == nil ? "Calendar's own alert" : "Keep its alert") { remove(.alert) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                removeButton(detail, visible: hoveredLine == detail || (detail == .place && focus == .place) || (detail == .notes && focus == .notes))
            }
        }
        .onHover { inside in
            if inside { hoveredLine = detail } else if hoveredLine == detail { hoveredLine = nil }
        }
    }

    private func label(of detail: Detail) -> String {
        switch detail {
        case .place: "At"
        case .notes: "Notes"
        case .repeatRule: "Repeats"
        case .alert: "Alert"
        }
    }

    /// A small cross at the line's end, shown on hover or while the line has the keyboard. Its room is always kept, so nothing
    /// shifts when it shows.
    private func removeButton(_ detail: Detail, visible: Bool) -> some View {
        IconButton(icon: "xmark", label: "Remove \(label(of: detail).lowercased())", help: "Remove") { remove(detail) }
            .opacity(visible ? 1 : 0)
            .animation(Moves.hover, value: visible)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
    }

    private func remove(_ detail: Detail) {
        guard calendar.form != nil else { return }
        switch detail {
        case .place:
            calendar.form?.location = ""
            if focus == .place { focus = nil }
        case .notes:
            calendar.form?.notes = ""
            if focus == .notes { focus = nil }
        case .repeatRule: calendar.form?.repeatRule = nil
        case .alert: calendar.form?.reminder = nil
        }
        added.remove(detail)
    }

    /// One row of filled chips, each a glyph and a word, for the details not shown yet: Place, Notes, Repeat (a new event only)
    /// and Alert. A chip leaves the row once its detail is added; with none left the row goes.
    @ViewBuilder private func addLine(_ current: CalendarModel.Form) -> some View {
        let shown = Set(shownDetails(current))
        let repeatLeft = current.offersRepeat && !shown.contains(.repeatRule)
        if !shown.contains(.place) || !shown.contains(.notes) || repeatLeft || !shown.contains(.alert) {
            Flow(spacing: Space.s, lineSpacing: Space.xs) {
                if !shown.contains(.place) {
                    Chip(kind: .detail, title: "Place", icon: "mappin") { add(.place, focusing: .place) }
                }
                if !shown.contains(.notes) {
                    Chip(kind: .detail, title: "Notes", icon: "text.alignleft") { add(.notes, focusing: .notes) }
                }
                if repeatLeft {
                    ChipMenu(title: "Repeat", kind: .detail, icon: "repeat") {
                        ForEach(RepeatRule.allCases, id: \.self) { rule in
                            Button(rule.words) { if calendar.form != nil { calendar.form?.repeatRule = rule } }
                        }
                    }
                }
                if !shown.contains(.alert) {
                    ChipMenu(title: "Alert", kind: .detail, icon: "bell") {
                        ForEach(Reminder.allCases, id: \.self) { reminder in
                            Button(reminder.words) { if calendar.form != nil { calendar.form?.reminder = reminder } }
                        }
                    }
                }
            }
        }
    }

    /// The details that are only on or off, as switches on their own line: Meet link and Show as free for a new event; All day
    /// and Show as free for an opened one, which keeps its call as it is.
    private func switches(_ current: CalendarModel.Form) -> some View {
        Flow(spacing: Space.xl, lineSpacing: Space.xs) {
            if current.editing != nil {
                SwitchToggle(title: "All day", on: current.isAllDay) { calendar.setFormAllDay(!current.isAllDay) }
            }
            if current.offersMeet {
                SwitchToggle(title: "Meet link", on: current.withMeet, help: "Add a Google Meet link") {
                    if calendar.form != nil { calendar.form?.withMeet.toggle() }
                }
            }
            SwitchToggle(title: "Show as free", on: current.showAsFree, help: "Others see this time as free") {
                if calendar.form != nil { calendar.form?.showAsFree.toggle() }
            }
        }
    }

    private func add(_ detail: Detail, focusing field: Field) {
        added.insert(detail)
        // The field is drawn on the next pass; focus it once it is there.
        Task { @MainActor in focus = field }
    }

    // MARK: Footer

    /// One line, never wrapped: the primary (Add for a new event; Done for an opened event with nothing changed, Save once
    /// something has), the quiet way out (Cancel while nothing typed would be lost, Discard once it would), then Delete at the
    /// trailing end. Done shows alone: it is already the way out.
    private func footer(_ current: CalendarModel.Form) -> some View {
        HStack(spacing: Space.s) {
            if current.editing != nil, !current.isDirty {
                MailButton(title: Verb.done, role: .primary, size: .compact, help: Verb.help(Verb.close, key: "Esc")) { calendar.closeForm() }
            } else {
                MailButton(title: current.editing == nil ? Verb.add : Verb.save, role: .primary, size: .compact,
                           help: Verb.help(current.editing == nil ? Verb.add : Verb.save, key: "⌘Return")) { save() }
                    .disabled(timeUnreadable)
                TextButton(title: current.isDirty ? Verb.discard : Verb.cancel, tone: .quiet, help: Verb.help(Verb.close, key: "Esc")) { calendar.discardForm() }
                    .padding(.leading, Space.xs)
            }
            Spacer(minLength: Space.s)
            if let event = current.editing {
                // Never a filled button. A repeating event asks which of its events; one that can only lose this day says so.
                let asks = calendar.seriesQuestion(for: event, deleting: true) != nil
                TextButton(title: event.isRecurring && !asks ? Verb.deleteThisOne : Verb.delete, tone: .destructive, help: "Delete, with Undo, ⌫") {
                    calendar.requestDelete(event)
                }
            }
        }
    }

    // MARK: Typed times

    private var timeUnreadable: Bool {
        guard calendar.form?.isAllDay == false else { return false }
        return unreadable(startText) || unreadable(endText)
    }

    private func unreadable(_ text: String) -> Bool {
        let near = calendar.form?.start ?? model.now
        return !text.trimmingCharacters(in: .whitespaces).isEmpty && Words.parseClock(text, near: near) == nil
    }

    /// Reads the start field. A bare hour reads as daytime ("9" is 9 am, "3" is 3 pm). Text that is not a time keeps the old start.
    private func commitStart() {
        applyStart()
        if let form = calendar.form, !unreadable(startText) { startText = Words.clock(form.start) }
    }

    private func applyStart() {
        guard let form = calendar.form else { return }
        let day = LocalTime.calendar.startOfDay(for: form.start)
        let morning = LocalTime.calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day) ?? day
        if let parts = Words.parseClock(startText, near: morning),
           let date = LocalTime.calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day), date != form.start {
            calendar.setFormStart(date)
        }
    }

    /// Reads the end field. A bare hour reads as the first one after the start ("4" after a 3 pm start is 4 pm).
    private func commitEnd() {
        applyEnd()
        if let form = calendar.form, !unreadable(endText) { endText = Words.clock(form.end) }
    }

    private func applyEnd() {
        guard let form = calendar.form else { return }
        guard let parts = Words.parseClock(endText, near: form.start),
              let date = CalendarModel.formEnd(hour: parts.hour ?? 0, minute: parts.minute ?? 0, start: form.start, current: form.end) else { return }
        if date != form.end { calendar.setFormEnd(date) }
    }

    /// Save straight from a time field still reads what was typed into it.
    private func commitTimes() {
        if focus == .start { commitStart() }
        if focus == .end { commitEnd() }
    }
}

/// One quick shake from side to side, 3 points each way: the form saying it stayed open.
private struct Shake: GeometryEffect {
    var travel: Int
    var animatableData: CGFloat

    init(travel: Int) {
        self.travel = travel
        animatableData = CGFloat(travel)
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 3 * sin(animatableData * .pi * 4), y: 0))
    }
}
