// The calendar's state: the period on show (a day, three days, a week or a month) and the focused day, the calendars and events loaded from Google Calendar (cached for an instant start), which calendars are hidden, drags that make, move and resize events, the event form, and create, change, move and delete with Undo.
import AppKit
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

@MainActor
@Observable
final class CalendarModel {
    /// Settings' choices: the app's one store, handed in by AppModel (a store of its own, kept nowhere, when made alone). Read a
    /// preference where it is acted on; never copy it at init. See Preferences.swift for the rule.
    ///
    /// `init` runs before the store arrives, so a store set afterwards is the launch: the week is anchored to its first day and
    /// the calendar opens on its "Opens on" span. Both do nothing when they change nothing.
    @ObservationIgnored var preferences = Preferences() {
        didSet { if preferences !== oldValue { applyLaunchPreferences() } }
    }

    /// The new-event and change-event form.
    struct Form: Equatable {
        /// The event being changed, or nil for a new one.
        var editing: CalendarEvent?
        var title = ""
        var start: Date
        var end: Date
        var isAllDay = false
        var calendarID: String
        var location = ""
        var notes = ""
        /// How a new event repeats; nil for once.
        var repeatRule: RepeatRule?
        /// When its alert shows; nil for the calendar's default (or, on a change, the event's own).
        var reminder: Reminder?
        /// A Google Meet link, for a new event.
        var withMeet = false
        var showAsFree = false
        var error: String?
        /// What the form held when it opened, so a click outside it only closes it when nothing was changed.
        var opened: Values?
        /// Asked on Save or Delete of one occurrence of a repeating event: which of its events. Nil while not asking.
        var asking: SeriesQuestion?

        struct Values: Equatable {
            var title: String, start: Date, end: Date, isAllDay: Bool, calendarID: String, location: String, notes: String
            var repeatRule: RepeatRule?, reminder: Reminder?, withMeet: Bool, showAsFree: Bool
        }

        var values: Values {
            Values(title: title, start: start, end: end, isAllDay: isAllDay, calendarID: calendarID, location: location, notes: notes,
                   repeatRule: repeatRule, reminder: reminder, withMeet: withMeet, showAsFree: showAsFree)
        }

        /// Repeat and the Meet link are offered for new events only: a change goes to one occurrence of a repeating event, where a
        /// rule set would misbehave.
        var offersRepeat: Bool { editing == nil }
        var offersMeet: Bool { editing == nil }

        /// True once anything but the error line differs from how the form opened.
        var isDirty: Bool { opened.map { $0 != values } ?? false }

        /// The lengths the form offers in one click, in order, with their words.
        static let presetLengths: [(length: Length, seconds: TimeInterval, words: String)] =
            [(.halfHour, 1800, "30 min"), (.hour, 3600, "1 h"), (.twoHours, 7200, "2 h")]

        /// Which of the form's lengths it is: a preset, all day, or `.other` for a length no preset says (a slot drawn from 5
        /// to 6:30), which picks none of them.
        enum Length: Hashable { case halfHour, hour, twoHours, allDay, other }

        var length: Length {
            if isAllDay { return .allDay }
            let seconds = end.timeIntervalSince(start)
            return Self.presetLengths.first { abs($0.seconds - seconds) < 1 }?.length ?? .other
        }

        /// The length in words beside the length switch, only when no preset says it ("15 min", "1 h 30 min"), so the form
        /// says it once. Nil for a preset or all day, where the switch and the two days already say it.
        var lengthWords: String? {
            length == .other ? Words.length(from: start, to: end) : nil
        }

        init(editing: CalendarEvent? = nil, title: String = "", start: Date, end: Date, isAllDay: Bool = false, calendarID: String,
             location: String = "", notes: String = "", showAsFree: Bool = false, error: String? = nil) {
            self.editing = editing; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
            self.calendarID = calendarID; self.location = location; self.notes = notes; self.showAsFree = showAsFree; self.error = error
            self.opened = values
        }
    }

    enum Status: Equatable {
        case idle
        case loading
        case failed(String)
    }

    /// The one thin line under the toolbar: still fetching, a failed fetch, or nothing in the period.
    enum StatusLine: Equatable {
        case fetching
        /// The fetch failed. `savedAt` is when the events on show were fetched, if any were.
        case failed(reason: String, savedAt: Date?)
        case empty
    }

    /// One timed event placed in a day column: which of the side-by-side columns it takes, out of how many.
    /// The times of the event the form is making, without its words.
    struct FormSlot: Equatable {
        var start: Date
        var end: Date
    }

    /// The id the form's new event goes by while it is laid out with the others, before it has one of its own.
    static let formSlotID = "form-slot"

    struct Placed: Identifiable, Equatable {
        var event: CalendarEvent
        var column: Int
        var columns: Int
        /// The part of the event that falls on this day.
        var start: Date
        var end: Date
        var id: String { event.id }
    }

    /// A new event being drawn by a drag on empty time. Nothing is written until the form's Save.
    struct Sketch: Equatable {
        var day: Date
        var start: Date
        var end: Date
    }

    enum MoveKind: Equatable { case move, resize }

    /// An event being dragged to a new time (move) or a new length (resize), with the time it would get.
    struct Move: Equatable {
        var event: CalendarEvent
        var start: Date
        var end: Date
        var kind: MoveKind
    }

    /// Where the time grid should scroll to next: an hour from the top. The serial makes the same hour asked twice count twice.
    struct ScrollTarget: Equatable {
        var hour: Double
        var serial: Int
    }

    // MARK: State

    /// 00:00, Sydney time, of the first day of the period on show (for a month, the 1st).
    private(set) var periodStart: Date
    /// What was picked: Day, Week or Month. Kept between launches.
    private(set) var chosenSpan: CalendarSpan
    /// True in a narrow window, where Week is shown as three days so the columns are not crushed.
    private(set) var narrow = false
    /// The day the keys act on: arrows move it, N makes an event on it.
    private(set) var focusDay: Date
    /// Which way the last step went, for the slide: 1 later in time, -1 earlier.
    private(set) var slideDirection = 1
    /// Goes up on every jump (a step, Today, a picked day), so the days slide in. A sideways scroll leaves it alone.
    private(set) var jumpSerial = 0
    /// How far a sideways scroll has pushed the first day off the leading edge, in day widths: 0 up to 1.
    private(set) var scrollFraction: Double = 0 {
        didSet {
            let active = scrollFraction != 0
            if active != isHorizontallyScrolling { isHorizontallyScrolling = active }
        }
    }
    /// Coarse scroll flag that only toggles when a horizontal swipe starts or settles, so views like `WeekSheet.dayHeader`
    /// don't invalidate at 60–120 Hz on every trackpad frame.
    private(set) var isHorizontallyScrolling = false
    /// True when the period sits where a jump would put it: not scrolled part of a day, and a week starting on its first day.
    private(set) var isAligned = true
    private(set) var calendars: [CalendarInfo] = [] {
        didSet {
            calendarsByID = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }
    private(set) var events: [CalendarEvent] = [] {
        didSet {
            invalidateDayIndex()
            refreshUpcomingIfCovered()
        }
    }
    private(set) var status: Status = .idle
    private(set) var fetchedAt: Date?
    /// Calendar ids the user switched off here. Kept between launches.
    private(set) var hidden: Set<String> {
        didSet { invalidateDayIndex() }
    }
    /// The event whose details are open.
    var selected: CalendarEvent?
    /// The open form. Views other than the form card and the ghosts it draws on the grid read `formOpen` and `editingID`
    /// instead, so typing in the form redraws only those.
    var form: Form? {
        didSet {
            let open = form != nil
            if formOpen != open { formOpen = open }
            let id = form?.editing?.id
            if editingID != id { editingID = id }
            if form == nil, writeFailed { writeFailed = false }
            let dirty = form?.isDirty ?? false
            if formDirty != dirty { formDirty = dirty }
            // Only a new timed event takes room on the grid; a change sits over the event it changes.
            let slot = form.flatMap { $0.editing == nil && !$0.isAllDay ? FormSlot(start: $0.start, end: $0.end) : nil }
            if formSlot != slot { formSlot = slot }
            let run = form.flatMap { $0.isAllDay ? FormSlot(start: $0.start, end: $0.end) : nil }
            if allDaySlot != run { allDaySlot = run }
        }
    }
    /// What is typed in the toolbar's quick-add line (CalendarQuickViews.swift).
    var quickAddText = ""
    /// True while `save()` runs, so two quick saves cannot both write.
    @ObservationIgnored private var saving = false
    /// Where a new timed event being filled in will sit. Changes only when its times do, not as its title is typed, so the
    /// day columns can lay their events out around it without redrawing on every key.
    private(set) var formSlot: FormSlot?
    /// The days an all-day event being made or changed covers. Changes only when its days do.
    private(set) var allDaySlot: FormSlot?
    /// True while the form is open. Changes only when it opens or closes.
    private(set) var formOpen = false
    /// True once something in the open form differs from how it opened. Until then the form is only a look at the event: a
    /// click, a key or a scroll anywhere else is free to close it.
    private(set) var formDirty = false
    /// A form worth coming back to from the mail side: a new event, or a change with something typed in it.
    var formKept: Bool { formOpen && (formDirty || editingID == nil) }
    /// The id of the event the open form changes, if it changes one. Changes only when the form opens or closes.
    private(set) var editingID: String?
    /// Goes up each time a click or a key is refused because the form holds typing, so the card can shake.
    private(set) var refusedSerial = 0
    private(set) var sketch: Sketch? {
        didSet { updateDragging() }
    }
    private(set) var moving: Move? {
        didSet {
            let id = moving?.event.id
            if movingEventID != id { movingEventID = id }
            updateDragging()
        }
    }
    /// The id of the event currently being dragged or resized, if any. Changes only when a drag starts or ends.
    private(set) var movingEventID: String?
    /// True while a sketch, move or resize drag is active. Changes only when a drag starts or ends.
    private(set) var isDragging = false

    private func updateDragging() {
        let dragging = sketch != nil || moving != nil
        if isDragging != dragging { isDragging = dragging }
    }
    /// Bumped once a minute, so everything drawn from `now` (the now line, today's circle) redraws.
    private(set) var minute = 0
    private(set) var scrollTarget: ScrollTarget?
    /// The last length saved or picked, else an hour: what a new event starts with unless Settings fixes the length.
    private(set) var defaultLength: TimeInterval

    /// The grid's and the little month's frames in the window, top-left origin, for the swipe monitor. Not observed: they
    /// change on every layout and nothing draws from them.
    @ObservationIgnored var swipeArea: CGRect = .zero
    @ObservationIgnored var miniMonthArea: CGRect = .zero
    /// The width all the day columns share on the time grid.
    @ObservationIgnored var stripWidth: CGFloat = 0
    /// One day column's width, for turning a scroll or a drag in points into days. Worked out from the days on show, so it is
    /// right the moment they change and not one layout later.
    var dayWidth: CGFloat {
        get { stripWidth / CGFloat(max(days.count, 1)) }
        set { stripWidth = newValue * CGFloat(max(days.count, 1)) }
    }
    @ObservationIgnored private var loadingAhead = false
    /// The hour at the top of the time grid, and how many hours it shows, kept as it scrolls.
    @ObservationIgnored var scrollHour: Double?
    @ObservationIgnored var visibleHours: Double = 10

    /// True when a write failed and its form came back with the reason: the mode switch shows a red dot until the form closes.
    private(set) var writeFailed = false
    /// Whether the calendar is the side on show. The app says so; a write that fails while mail is on show always toasts.
    @ObservationIgnored var isShowing: () -> Bool = { true }
    /// Brings the calendar side forward (the toast's button after a failed write).
    @ObservationIgnored var showCalendar: () -> Void = {}
    /// How long after a failed fetch the one retry waits.
    @ObservationIgnored var retryDelay: Duration = .seconds(30)
    @ObservationIgnored private var retried = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var followingUp = false

    /// Shows a toast through the app's one toast: text, button word, how long, what the button does.
    var toast: (String, String?, Duration, (() -> Void)?) -> Void = { _, _, _, _ in }

    private let clock: () -> Date
    let sourceMaker: () async -> (any CalendarSource)?
    var source: (any CalendarSource)?
    private let cache: CalendarCacheFile?
    @ObservationIgnored private let cacheWriter: CalendarCacheWriter?
    @ObservationIgnored private var pendingCacheSnapshot: CalendarSnapshot?
    @ObservationIgnored private var cacheSaveTask: Task<Void, Never>?
    private let defaults: UserDefaults?
    /// The days the loaded events cover.
    private var loaded: (from: Date, to: Date)?
    @ObservationIgnored private var refreshGeneration = 0
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var sourceTask: Task<(any CalendarSource)?, Never>?
    /// Cached calendar lookup by id and per-day event index, invalidated only when calendars, events, hidden or timezone change.
    @ObservationIgnored private var calendarsByID: [String: CalendarInfo] = [:]
    @ObservationIgnored private var dayIndex: [Date: DayBucket]?
    @ObservationIgnored private var visibleCache: [CalendarEvent]?
    @ObservationIgnored private var dayIndexTimeZone = ""
    /// Rolling 48-hour event cache so UpcomingAlerts stays accurate while viewing another month.
    @ObservationIgnored private var upcomingEvents: [CalendarEvent] = []
    @ObservationIgnored private var upcomingRange: (from: Date, to: Date)?
    /// Deletes waiting out their Undo time, by event id.
    private var pendingDeletes: [String: Task<Void, Never>] = [:]
    /// Moves and changes made here, by event id, laid over every fetch until their write and Undo time are over, so a fetch
    /// that started before the write never snaps an event back.
    private var pendingWrites: [String: CalendarEvent] = [:]
    /// Which hold of each pending write is the latest, so an older timer never lets go of a newer one.
    private var writeSerials: [String: Int] = [:]
    private var writeSerial = 0
    /// The drag that Esc called off, so the rest of that drag does nothing.
    @ObservationIgnored private var cancelledDrag: String?
    private var scrollSerial = 0
    private var lastToday: Date
    /// How long a delete waits before it reaches Google, so Undo can take it back. Zero deletes at once (tests).
    var deleteGrace: Duration = .seconds(5)
    /// How long a move or change offers Undo, and keeps its new times over fetches.
    var writeGrace: Duration = .seconds(6)

    /// Reading `minute` first ties every view that asks for the time to the minute tick.
    var now: Date {
        _ = minute
        return clock()
    }

    /// `source` nil gives an empty calendar that never loads (tests of the mail side). `cache` and `defaults` are nil for sample data.
    init(source: (any CalendarSource)? = nil, sourceMaker: (() async -> (any CalendarSource)?)? = nil, cache: CalendarCacheFile? = nil,
         defaults: UserDefaults? = nil, clock: @escaping () -> Date = { Date() }) {
        self.clock = clock
        self.cache = cache
        self.cacheWriter = cache.map(CalendarCacheWriter.init(cache:))
        self.defaults = defaults
        self.source = source
        self.sourceMaker = sourceMaker ?? { source }
        let saved = defaults?.string(forKey: Self.spanKey).flatMap(CalendarSpan.init(rawValue:)) ?? .week
        let chosen: CalendarSpan = saved == .threeDays ? .week : saved
        self.chosenSpan = chosen
        let today = LocalTime.calendar.startOfDay(for: clock())
        self.focusDay = today
        self.lastToday = today
        // A week starts on Monday here; the store AppModel hands in after init re-anchors it (see `preferences`).
        self.periodStart = CalendarPeriod.start(of: chosen, containing: today)
        self.hidden = Set(defaults?.stringArray(forKey: Self.hiddenKey) ?? [])
        let length = defaults?.double(forKey: Self.lengthKey) ?? 0
        self.defaultLength = length >= 15 * 60 ? length : 3600
        self.lastCalendarID = defaults?.string(forKey: Self.lastCalendarKey)
    }

    /// What Settings says at launch: a fixed "Opens on" span (kept span, `calendar.span`, is left as it was, so "Where you left
    /// off" still has it), and the period anchored to the week's first day. Nothing is drawn yet, so nothing slides.
    private func applyLaunchPreferences() {
        if let opening = preferences.calendarOpensOn.span, opening != chosenSpan { chosenSpan = opening }
        anchorPeriod()
    }

    /// "Week starts on" changed: the week on show begins on the new first day, keeping the day the keys act on in view.
    func weekStartChanged() {
        // Only a week begins on the first day. Day and 3 days start where they are, and a month's grid is drawn from the setting.
        guard span == .week else { noteAlignment(); return }
        let anchor = contains(focusDay) ? focusDay : periodStart
        setPeriod(CalendarPeriod.start(of: .week, containing: anchor, weekStart: preferences.weekStart), focus: anchor)
    }

    /// Puts `periodStart` where a jump to the day it holds would put it, when it isn't there.
    private func anchorPeriod() {
        let start = CalendarPeriod.start(of: span, containing: focusDay, weekStart: preferences.weekStart)
        if start != periodStart { periodStart = start }
        noteAlignment()
    }

    private static let hiddenKey = "calendar.hidden"
    private static let spanKey = "calendar.span"
    private static let lengthKey = "calendar.lastLength"

    // MARK: The period on show

    /// The Monday of the week holding `date`. The week on show begins on Settings' choice instead (`WeekStart.firstDay(of:)`);
    /// this is for what is laid out from a Monday whatever that choice is (the sample calendar's days).
    nonisolated static func monday(of date: Date) -> Date { WeekStart.monday.firstDay(of: date) }

    /// Day, 3 days, Week or Month: Week becomes three days in a narrow window.
    var span: CalendarSpan { narrow && chosenSpan == .week ? .threeDays : chosenSpan }

    /// The days drawn, each at 00:00: 1, 3 or 7 columns (5 for a week without weekends), or the 42 days of the month grid.
    var days: [Date] { CalendarPeriod.days(start: periodStart, span: span, weekStart: preferences.weekStart, weekends: preferences.showsWeekends) }

    /// The week on show is Monday to Friday: Settings' "Show weekends" is off. A day, three days (the narrow window's week) and
    /// the month are never cut short.
    var hidesWeekends: Bool { span == .week && !preferences.showsWeekends }

    /// A sideways scroll moves the days a fraction at a time over the day, 3 days and week grids. A week of weekdays only steps by
    /// whole weeks instead, since the days a scroll would pass over are not there.
    var scrollsSideways: Bool { span != .month && !hidesWeekends }

    /// The time grid's columns: the days on show and the one after, which a sideways scroll brings in from the trailing edge.
    var stripDays: [Date] {
        guard span != .month, !hidesWeekends else { return days }
        return days + [periodEnd]
    }

    /// Sets `isAligned` only when it flips, so a scroll does not redraw what reads it on every small move.
    private func noteAlignment() {
        let aligned = scrollFraction == 0 && periodStart == CalendarPeriod.start(of: span, containing: periodStart, weekStart: preferences.weekStart)
        if aligned != isAligned { isAligned = aligned }
    }

    /// True when the day has a column on the time grid, the part-shown one a scroll brought in included.
    func isDrawn(_ day: Date) -> Bool {
        if hidesWeekends { return contains(day) && !CalendarPeriod.isWeekend(day) }
        return contains(day) || (scrollFraction > 0 && span != .month && day == periodEnd)
    }

    /// The first day of the week on show, by Settings' "Week starts on" (in Month, of the grid's first row).
    var weekStart: Date { preferences.weekStart.firstDay(of: periodStart) }

    var periodEnd: Date { CalendarPeriod.end(start: periodStart, span: span) }

    /// "Thursday 26 November 2026", "23 – 29 November 2026", "30 Nov – 6 Dec 2026" or "November 2026".
    var title: String { CalendarPeriod.title(start: periodStart, span: span, now: now, weekends: preferences.showsWeekends) }

    /// The title, under the name the week view first had.
    var weekTitle: String { title }

    nonisolated static let monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// The month the little month grid shows: the one most of the period falls in.
    var monthAnchor: Date {
        let calendar = LocalTime.calendar
        switch span {
        case .week: return calendar.date(byAdding: .day, value: 3, to: periodStart) ?? periodStart
        case .threeDays: return calendar.date(byAdding: .day, value: 1, to: periodStart) ?? periodStart
        case .day, .month: return periodStart
        }
    }

    var monthTitle: String {
        let parts = LocalTime.calendar.dateComponents([.month, .year], from: monthAnchor)
        return "\(Self.monthLong[(parts.month ?? 1) - 1]) \(parts.year ?? 0)"
    }

    /// Six weeks of days covering the anchor's month, from the week's first day on.
    var monthGrid: [Date] { CalendarPeriod.days(start: CalendarPeriod.start(of: .month, containing: monthAnchor), span: .month, weekStart: preferences.weekStart) }

    /// True when the period on show holds today.
    var showsToday: Bool { CalendarPeriod.contains(now, start: periodStart, span: span) }

    /// The same as `showsToday`, under the name the week view first had.
    var showsThisWeek: Bool { showsToday }

    func contains(_ date: Date) -> Bool { CalendarPeriod.contains(date, start: periodStart, span: span) }

    /// Moves to the period starting at `start`. The focus goes to `focus` when it is in that period, else stays where it was if it
    /// still is, else goes to the period's first day.
    private func setPeriod(_ start: Date, focus: Date? = nil) {
        if start != periodStart {
            slideDirection = start > periodStart ? 1 : -1
            jumpSerial += 1
        } else if scrollFraction != 0 {
            slideDirection = -1
            jumpSerial += 1
        }
        scrollFraction = 0
        periodStart = start
        noteAlignment()
        let calendar = LocalTime.calendar
        if let focus, contains(focus) {
            focusDay = calendar.startOfDay(for: focus)
        } else if !contains(focusDay) {
            focusDay = start
        }
        settleFocus()
        selected = nil
        Task { await loadIfNeeded() }
    }

    /// A week without weekends has no column for a Saturday or a Sunday: the keys act on the nearest day that is drawn instead
    /// (the Friday before, or the Monday after in a week that starts on Sunday).
    private func settleFocus() {
        guard hidesWeekends, CalendarPeriod.isWeekend(focusDay) else { return }
        let drawn = days
        guard let nearest = drawn.min(by: { abs($0.timeIntervalSince(focusDay)) < abs($1.timeIntervalSince(focusDay)) }) else { return }
        focusDay = nearest
    }

    /// "Show weekends" changed: the week on show is drawn again with five or seven days, keeping the day the keys act on in view
    /// (a weekend day it can no longer be on moves to the nearest weekday).
    func weekendsChanged() {
        guard chosenSpan == .week else { return }
        let anchor = contains(focusDay) ? focusDay : periodStart
        setPeriod(CalendarPeriod.start(of: span, containing: anchor, weekStart: preferences.weekStart), focus: anchor)
    }

    /// Jumps to the period holding `date` and focuses that day: the little month, an event from mail, a saved event.
    func show(_ date: Date) {
        dropIdleForm()
        jump(to: date)
    }

    private func jump(to date: Date) {
        // A weekend day has no column in a week without weekends: asked for by name (an event, a date), it is shown as a day.
        if hidesWeekends, CalendarPeriod.isWeekend(date) {
            chosenSpan = .day
            defaults?.set(CalendarSpan.day.rawValue, forKey: Self.spanKey)
        }
        setPeriod(CalendarPeriod.start(of: span, containing: date, weekStart: preferences.weekStart), focus: date)
        scroll(toHour: jumpHour(for: date))
    }

    /// Where a jump to `date` scrolls the grid: an hour before a time it names, else near now on today, else an hour before
    /// that day's first event. Nil leaves the scroll as it is.
    private func jumpHour(for date: Date) -> Double? {
        let day = LocalTime.calendar.startOfDay(for: date)
        if date != day { return max(0, Self.wallHours(of: date, on: day) - 1) }
        if LocalTime.calendar.isDate(day, inSameDayAs: now) { return Self.initialScrollHour(now: now) }
        return timed(on: day).map(\.start).min().map { max(0, Self.wallHours(of: $0, on: day) - 1) }
    }

    /// A sideways scroll over the time grid: the days move by `amount` day widths (later in time when positive) and stay
    /// wherever they are left. Nothing snaps to a week. The grid keeps its up-and-down scroll.
    func scroll(days amount: Double) {
        guard scrollsSideways, amount != 0, amount.isFinite, sketch == nil, moving == nil, dropIdleForm() else { return }
        let position = scrollFraction + max(-30, min(30, amount))
        let whole = position.rounded(.down)
        scrollFraction = position - whole
        if selected != nil { selected = nil }
        guard whole != 0 else {
            noteAlignment()
            return
        }
        let calendar = LocalTime.calendar
        periodStart = calendar.date(byAdding: .day, value: Int(whole), to: periodStart) ?? periodStart
        noteAlignment()
        // The day the keys act on stays on the sheet.
        if focusDay < periodStart {
            focusDay = periodStart
        } else if focusDay >= periodEnd {
            focusDay = days.last ?? periodStart
        }
        loadAhead()
    }

    /// Fetches again before a scroll reaches the edge of what is loaded, so the days it brings in already have their events.
    private func loadAhead() {
        guard !loadingAhead, status != .loading else { return }
        let calendar = LocalTime.calendar
        if let loaded, status == .idle, let first = days.first, let last = days.last {
            // Within two periods of the loaded edge: fetch before the grid gets there.
            let reach = 2 * Self.periodDays(span)
            let before = calendar.date(byAdding: .day, value: -reach, to: first) ?? first
            let after = calendar.date(byAdding: .day, value: reach + 1, to: last) ?? last
            guard before < loaded.from || after > loaded.to else { return }
        } else if periodIsLoaded {
            return
        }
        loadingAhead = true
        Task {
            await refresh()
            loadingAhead = false
        }
    }

    /// The next or previous period: J and K, the chevrons, a swipe in Month. The focused day moves with it, so Thursday stays Thursday.
    /// The grid keeps its scroll.
    func step(_ n: Int) {
        dropIdleForm()
        let start = CalendarPeriod.step(periodStart, span: span, by: n)
        setPeriod(start, focus: CalendarPeriod.step(focusDay, span: span, by: n))
    }

    /// Steps by whole periods; in week view that is by weeks. Kept for the tests written for the week view.
    func step(weeks: Int) { step(weeks) }

    /// The little month's arrows: the month before or after the one it shows.
    func stepMonth(_ months: Int) {
        dropIdleForm()
        let calendar = LocalTime.calendar
        let parts = calendar.dateComponents([.year, .month], from: monthAnchor)
        let first = calendar.date(from: DateComponents(year: parts.year, month: (parts.month ?? 1) + months, day: 1)) ?? monthAnchor
        switch span {
        case .month:
            setPeriod(first, focus: first)
        case .week:
            // The first week that is mostly in that month.
            let start = preferences.weekStart.firstDay(of: calendar.date(byAdding: .day, value: 3, to: first) ?? first)
            setPeriod(start, focus: max(first, start))
        case .day, .threeDays:
            // The same day of the month, or the month's last day when it is shorter.
            let wanted = calendar.component(.day, from: focusDay)
            let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
            let day = calendar.date(byAdding: .day, value: min(wanted, count) - 1, to: first) ?? first
            setPeriod(CalendarPeriod.start(of: span, containing: day, weekStart: preferences.weekStart), focus: day)
        }
    }

    func showToday() {
        dropIdleForm()
        let today = LocalTime.calendar.startOfDay(for: now)
        setPeriod(CalendarPeriod.start(of: span, containing: today, weekStart: preferences.weekStart), focus: today)
        focusDay = today
        settleFocus()
        scroll(toHour: Self.initialScrollHour(now: now))
    }

    /// Day, Week or Month (3 days counts as Week). The focused day stays in view.
    func setSpan(_ new: CalendarSpan) {
        dropIdleForm()
        let chosen: CalendarSpan = new == .threeDays ? .week : new
        let anchor = contains(focusDay) ? focusDay : periodStart
        chosenSpan = chosen
        defaults?.set(chosen.rawValue, forKey: Self.spanKey)
        setPeriod(CalendarPeriod.start(of: span, containing: anchor, weekStart: preferences.weekStart), focus: anchor)
    }

    /// The window crossed 760 points: narrow shows Week as three days from the focused day, wide brings the week back.
    func setNarrow(_ on: Bool) {
        guard narrow != on else { return }
        let anchor = contains(focusDay) ? focusDay : periodStart
        narrow = on
        setPeriod(CalendarPeriod.start(of: span, containing: anchor, weekStart: preferences.weekStart), focus: anchor)
    }

    /// A click on an empty part of a day: the keys act on it from now on.
    func focus(_ day: Date) {
        dropIdleForm()
        let start = LocalTime.calendar.startOfDay(for: day)
        if isDrawn(start) { focusDay = start } else { setPeriod(CalendarPeriod.start(of: span, containing: start, weekStart: preferences.weekStart), focus: start) }
    }

    /// A click on a day's name or number: that day on its own.
    func showDay(_ day: Date) {
        focusDay = LocalTime.calendar.startOfDay(for: day)
        setSpan(.day)
    }

    /// Left and Right (and Up and Down in Month): the focus moves by days, and the period steps when it leaves the edge.
    func moveFocus(days n: Int) {
        dropIdleForm()
        let calendar = LocalTime.calendar
        var target = calendar.date(byAdding: .day, value: n, to: focusDay) ?? focusDay
        // Over a week without weekends, Right from Friday lands on Monday, and Left from Monday on Friday.
        while hidesWeekends, CalendarPeriod.isWeekend(target), n != 0 {
            target = calendar.date(byAdding: .day, value: n > 0 ? 1 : -1, to: target) ?? target
        }
        var start = periodStart
        var guardCount = 0
        while !CalendarPeriod.contains(target, start: start, span: span), guardCount < 60 {
            start = CalendarPeriod.step(start, span: span, by: n > 0 ? 1 : -1)
            guardCount += 1
        }
        if start != periodStart { setPeriod(start, focus: target) }
        focusDay = target
    }

    /// Everything on a day in the order the keys walk it: all-day first, then timed by start.
    func agenda(on day: Date) -> [CalendarEvent] {
        let order: (CalendarEvent, CalendarEvent) -> Bool = { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
        return allDay(on: day).sorted(by: order) + timedEvents(on: day).sorted(by: order)
    }

    /// Up and Down in the time grid: the previous or next event of the focused day. Stops at the ends.
    func selectAdjacent(_ direction: Int) {
        let items = agenda(on: focusDay)
        guard !items.isEmpty else { return }
        let next: Int
        if let current = form?.editing ?? selected, let index = items.firstIndex(where: { $0.id == current.id }) {
            next = index + direction
            guard items.indices.contains(next) else { return }
        } else {
            next = direction > 0 ? 0 : items.count - 1
        }
        open(items[next])
        if !items[next].isAllDay {
            let hour = Self.wallHours(of: items[next].start, on: focusDay)
            // Only when it is out of sight, so walking a visible day does not jolt the grid.
            if let top = scrollHour, hour >= top, hour + 0.5 <= top + visibleHours { return }
            scroll(toHour: max(0, hour - 1))
        }
    }

    /// Where the grid opens on a day holding now: two hours before it, so the morning is in reach and now is in view.
    nonisolated static func initialScrollHour(now: Date) -> Double {
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: now)
        return max(0, Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 - 2)
    }

    /// The hour the grid should open on when it first appears: near now on a period holding today, else where it was, else Settings'
    /// "Days start at" (7 am).
    var appearHour: Double { showsToday ? Self.initialScrollHour(now: now) : (scrollHour ?? Double(preferences.dayStartsHour)) }

    /// The hour a grid that is just appearing opens on: a scroll asked for before it was there (an event shown from mail), else
    /// `appearHour`. Takes the asked-for scroll, so it is not done twice.
    func takeOpeningHour() -> Double {
        if let target = scrollTarget {
            scrollTarget = nil
            return target.hour
        }
        return appearHour
    }

    /// Asks the grid to scroll so `hour` is at its top. Nil asks nothing.
    private func scroll(toHour hour: Double?) {
        guard let target = hour else { return }
        scrollSerial += 1
        scrollTarget = ScrollTarget(hour: target, serial: scrollSerial)
    }

    /// The grid took the scroll it was asked for.
    func scrolled() { scrollTarget = nil }

    /// Hours from `day`'s midnight to `date` by the clock on the wall, so a daylight saving day still lines up with its hour rows.
    nonisolated static func wallHours(of date: Date, on day: Date) -> Double {
        let calendar = LocalTime.calendar
        if date <= day { return 0 }
        guard let next = calendar.date(byAdding: .day, value: 1, to: day), date < next else { return 24 }
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 + Double(parts.second ?? 0) / 3600
    }

    /// The moment `minutes` after `day`'s midnight by the wall clock; 1440 is the next midnight.
    nonisolated static func wallTime(minutes: Int, on day: Date) -> Date {
        let calendar = LocalTime.calendar
        if minutes >= 24 * 60 { return calendar.date(byAdding: .day, value: 1, to: day) ?? day }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    // MARK: The clock

    /// Once a minute: redraws what reads the time, and when the day turns, a focus that was on today moves to the new today.
    func tick() {
        minute += 1
        let today = LocalTime.calendar.startOfDay(for: clock())
        guard today != lastToday else { return }
        // The period stays put, so Today lights up when the new day is in another week.
        if focusDay == lastToday, contains(today) { focusDay = today }
        lastToday = today
    }

    /// The Mac's time zone changed: re-anchors the period and focus to local midnight, invalidates cached ranges, and fetches again.
    @discardableResult
    func timeZoneChanged() -> Task<Void, Never> {
        let cal = LocalTime.calendar
        let today = cal.startOfDay(for: clock())
        let wasToday = focusDay == lastToday
        lastToday = today
        focusDay = wasToday ? today : cal.startOfDay(for: focusDay)
        scrollFraction = 0
        periodStart = CalendarPeriod.start(of: span, containing: focusDay, weekStart: preferences.weekStart)
        settleFocus()
        noteAlignment()
        loaded = nil
        upcomingRange = nil
        upcomingEvents = []
        invalidateDayIndex()
        minute += 1
        return Task { @MainActor [weak self] in
            await self?.refresh()
        }
    }

    /// The app came back to the front: fetch again when it was away more than five minutes.
    @discardableResult
    func returned(awaySince: Date?) -> Bool {
        guard let awaySince, now.timeIntervalSince(awaySince) > 5 * 60 else { return false }
        Task { await refresh() }
        return true
    }

    // MARK: Events on show

    func isHidden(_ calendar: CalendarInfo) -> Bool { hidden.contains(calendar.id) }

    func toggle(_ calendar: CalendarInfo) {
        if hidden.contains(calendar.id) { hidden.remove(calendar.id) } else { hidden.insert(calendar.id) }
        defaults?.set(Array(hidden).sorted(), forKey: Self.hiddenKey)
        if let selected, hidden.contains(selected.calendarID) { self.selected = nil }
        if let editing = form?.editing, hidden.contains(editing.calendarID) { dropIdleForm() }
    }

    /// Replaces which calendars are hidden (used by Calendar Sets and Show all calendars).
    func applyHidden(_ next: Set<String>) {
        guard hidden != next else { return }
        hidden = next
        defaults?.set(Array(hidden).sorted(), forKey: Self.hiddenKey)
        if let selected, hidden.contains(selected.calendarID) { self.selected = nil }
        if let editing = form?.editing, hidden.contains(editing.calendarID) { dropIdleForm() }
    }

    /// Shows every loaded calendar.
    func showAllCalendars() {
        applyHidden([])
    }

    enum FreeTimesOutcome: Equatable {
        case ready(String)
        case notLoaded
        case noneOpen
    }

    /// Computes formatted availability across all visible calendars for `range`. Never claims you're free if the calendar
    /// has not loaded those days yet.
    func freeTimes(range: FreeTimes.RangeChoice, clock: ClockStyle = ClockWords.style) -> FreeTimesOutcome {
        let cal = LocalTime.calendar
        let targetDays = FreeTimes.days(
            for: range,
            now: now,
            weekStart: preferences.weekStart,
            includeWeekends: preferences.showsWeekends,
            calendar: cal
        )
        guard let firstDay = targetDays.first,
              let lastDay = targetDays.last,
              let lastEnd = cal.date(byAdding: .day, value: 1, to: lastDay)
        else { return .noneOpen }
        // Honest staleness: never tell someone you're free if those days haven't been loaded from the calendar.
        guard let loaded, loaded.from <= firstDay, loaded.to >= lastEnd else {
            return .notLoaded
        }
        let slots = FreeTimes.compute(events: visible, days: targetDays, now: now, calendar: cal)
        let localZone = LocalTime.timeZone
        let second = preferences.secondTimeZone.activeTimeZone(differingFrom: localZone, on: firstDay)
        guard let text = FreeTimes.format(slots, now: now, localZone: localZone, secondZone: second, clock: clock) else {
            return .noneOpen
        }
        return .ready(text)
    }

    private struct DayBucket {
        var allDay: [CalendarEvent] = []
        var timed: [CalendarEvent] = []
    }

    private func invalidateDayIndex() {
        dayIndex = nil
        visibleCache = nil
    }

    private func ensureDayIndex() -> [Date: DayBucket] {
        _ = events
        _ = hidden
        let tz = LocalTime.timeZone.identifier
        if let dayIndex, dayIndexTimeZone == tz { return dayIndex }
        let cal = LocalTime.calendar
        let vis = events.filter { !hidden.contains($0.calendarID) }
        visibleCache = vis
        var buckets: [Date: DayBucket] = [:]
        for event in vis {
            let firstDay = cal.startOfDay(for: event.start)
            if event.isAllDay {
                var d = firstDay
                var guardDays = 0
                while d < event.end && guardDays < 400 {
                    buckets[d, default: DayBucket()].allDay.append(event)
                    guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
                    d = next
                    guardDays += 1
                }
            } else {
                var d = firstDay
                var guardDays = 0
                while guardDays < 400 {
                    guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
                    if event.start < next && event.end > d {
                        buckets[d, default: DayBucket()].timed.append(event)
                    }
                    if event.end <= next { break }
                    d = next
                    guardDays += 1
                }
            }
        }
        for key in buckets.keys {
            buckets[key]?.allDay.sort(by: Self.allDayOrder)
        }
        dayIndex = buckets
        dayIndexTimeZone = tz
        return buckets
    }

    var visible: [CalendarEvent] {
        _ = events
        _ = hidden
        let tz = LocalTime.timeZone.identifier
        if let visibleCache, dayIndexTimeZone == tz { return visibleCache }
        _ = ensureDayIndex()
        return visibleCache ?? []
    }

    /// The days on show as a range: [first, day after the last), or the month's grid.
    private var shownRange: (from: Date, to: Date)? {
        guard let first = days.first, let last = days.last, let end = LocalTime.calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        return span == .month ? (periodStart, periodEnd) : (first, end)
    }

    /// Calendars switched off that have events in the days on show: an empty week says so, with Show.
    var hiddenWithEventsOnShow: [CalendarInfo] {
        guard !hidden.isEmpty, let range = shownRange else { return [] }
        let ids = Set(events.filter { hidden.contains($0.calendarID) && $0.start < range.to && $0.end > range.from }.map(\.calendarID))
        return calendars.filter { ids.contains($0.id) }
    }

    /// "Freelance has events here, but is hidden." for an empty period whose events are all in switched-off calendars.
    var hiddenNote: String? {
        let names = hiddenWithEventsOnShow.map(\.title)
        guard let first = names.first else { return nil }
        let who = names.count == 1 ? first : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return "\(who) \(names.count == 1 ? "has" : "have") events here, but \(names.count == 1 ? "is" : "are") hidden."
    }

    /// Show on an empty week: switches those calendars back on.
    func showHiddenOnShow() { for info in hiddenWithEventsOnShow { toggle(info) } }

    func calendar(of event: CalendarEvent) -> CalendarInfo? {
        _ = calendars
        return calendarsByID[event.calendarID]
    }

    func color(of event: CalendarEvent) -> Color { Color(hex: calendar(of: event)?.colorHex ?? "#888888") }

    /// The main calendar's colour, for an event being drawn before it has a calendar.
    var homeColor: Color { Color(hex: (editable.first(where: \.isPrimary) ?? editable.first)?.colorHex ?? "#888888") }

    /// All-day events that cover `day`: the one that started first on top, the longer first when two start together, so an
    /// event over several days keeps the same row on each of them.
    func allDay(on day: Date) -> [CalendarEvent] {
        let cal = LocalTime.calendar
        let start = cal.startOfDay(for: day)
        if start == day {
            return ensureDayIndex()[start]?.allDay ?? []
        }
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        return visible.filter { $0.isAllDay && $0.start < next && $0.end > day }.sorted(by: Self.allDayOrder)
    }

    private func timedEvents(on day: Date) -> [CalendarEvent] {
        let cal = LocalTime.calendar
        let start = cal.startOfDay(for: day)
        if start == day {
            return ensureDayIndex()[start]?.timed ?? []
        }
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        return visible.filter { !$0.isAllDay && $0.start < next && $0.end > day }
    }

    static func allDayOrder(_ a: CalendarEvent, _ b: CalendarEvent) -> Bool {
        if a.start != b.start { return a.start < b.start }
        if a.end != b.end { return a.end > b.end }
        return a.title < b.title
    }

    /// Where among `day`'s all-day events the one being filled in goes, by the same order; nil when it does not cover `day`.
    func allDayFormRow(on day: Date) -> Int? {
        guard let run = allDaySlot else { return nil }
        let first = LocalTime.calendar.startOfDay(for: run.start)
        let last = LocalTime.calendar.startOfDay(for: max(run.end, run.start))
        guard day >= first, day <= last else { return nil }
        // Stored all-day ends are the day after; the form's is the last day itself.
        let end = LocalTime.calendar.date(byAdding: .day, value: 1, to: last) ?? last
        let me = CalendarEvent(id: Self.formSlotID, eventID: Self.formSlotID, calendarID: "", accountEmail: "", title: "", start: first, end: end, isAllDay: true)
        return allDay(on: day).filter { $0.id != editingID }.filter { Self.allDayOrder($0, me) }.count
    }

    /// Timed events on `day` laid out with room kept for a new event the form is filling in, so the block that event becomes
    /// lands where its ghost already is and nothing beside it moves on Add. The kept room goes by `formSlotID`.
    func laidOut(on day: Date) -> [Placed] {
        let next = LocalTime.calendar.date(byAdding: .day, value: 1, to: day) ?? day
        var todays = timedEvents(on: day)
        if let slot = formSlot, slot.start < next, slot.end > day {
            todays.append(CalendarEvent(id: Self.formSlotID, eventID: Self.formSlotID, calendarID: "", accountEmail: "", title: "",
                                        start: slot.start, end: max(slot.end, slot.start.addingTimeInterval(15 * 60)), isAllDay: false))
        }
        return Self.place(todays, from: day, to: next)
    }

    /// Timed events on `day`, placed side by side where they overlap.
    func timed(on day: Date) -> [Placed] {
        let next = LocalTime.calendar.date(byAdding: .day, value: 1, to: day) ?? day
        return Self.place(timedEvents(on: day), from: day, to: next)
    }

    /// Side-by-side columns for overlapping events: each run of events that touch one another is split into as many columns as
    /// the run needs, and each event takes the first column that is free when it starts.
    static func place(_ events: [CalendarEvent], from dayStart: Date, to dayEnd: Date) -> [Placed] {
        let sorted = events.sorted { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end }
        var out: [Placed] = []
        var run: [Placed] = []
        var columnEnds: [Date] = []
        var runEnd = Date.distantPast
        func close() {
            let count = max(columnEnds.count, 1)
            out += run.map { var placed = $0; placed.columns = count; return placed }
            run = []
            columnEnds = []
        }
        for event in sorted {
            let start = max(event.start, dayStart)
            // A very short event still needs room for its title.
            let end = max(min(event.end, dayEnd), start.addingTimeInterval(20 * 60))
            if start >= runEnd { close() }
            let column = columnEnds.firstIndex { $0 <= start } ?? columnEnds.count
            if column == columnEnds.count { columnEnds.append(end) } else { columnEnds[column] = end }
            run.append(Placed(event: event, column: column, columns: 1, start: start, end: end))
            runEnd = max(runEnd, end)
        }
        close()
        return out
    }

    /// What is still to come today, soonest first, for the line in the mail list.
    func comingToday() -> [CalendarEvent] {
        let calendar = LocalTime.calendar
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return timedEvents(on: start).filter {
            $0.end > now && $0.start < end && $0.myResponse?.lowercased() != "declined"
        }.sorted { $0.start < $1.start }
    }

    /// Visible events covering the next 48 hours for UpcomingAlerts, preserving the rolling 48h cache while browsing distant months.
    func upcomingVisible(now: Date) -> [CalendarEvent]? {
        let today = LocalTime.calendar.startOfDay(for: now)
        let cutoff = now.addingTimeInterval(UpcomingAlerts.window)
        if let loaded, loaded.from <= today, loaded.to >= cutoff {
            return visible
        }
        _ = hidden
        if let range = upcomingRange, range.from <= today, range.to >= cutoff {
            return upcomingEvents.filter { !hidden.contains($0.calendarID) }
        }
        return nil
    }

    private func captureUpcoming(from: Date, to: Date) {
        let current = clock()
        let today = LocalTime.calendar.startOfDay(for: current)
        let cutoff = current.addingTimeInterval(UpcomingAlerts.window)
        guard from <= today, to >= cutoff else { return }
        upcomingEvents = events.filter { $0.end > today && $0.start <= cutoff }
        upcomingRange = (today, cutoff)
    }

    private func refreshUpcomingIfCovered() {
        guard let loaded else { return }
        captureUpcoming(from: loaded.from, to: loaded.to)
    }

    // MARK: Loading

    /// Shows the cached calendar at once, then fetches. Calling it again does nothing.
    @discardableResult
    func start() -> Bool {
        guard status == .idle, fetchedAt == nil else { return false }
        if let kept = cache?.load(), !(kept.calendars.isEmpty && kept.events.isEmpty && kept.from == .distantPast) {
            calendars = kept.calendars
            events = kept.events
            loaded = (kept.from, kept.to)
            fetchedAt = kept.fetchedAt
            captureUpcoming(from: kept.from, to: kept.to)
        }
        Task { await refresh() }
        return true
    }

    private func scheduleCacheSave(_ snapshot: CalendarSnapshot) {
        guard let cacheWriter else { return }
        pendingCacheSnapshot = snapshot
        guard cacheSaveTask == nil else { return }
        cacheSaveTask = Task { @MainActor [weak self] in
            while let self, let next = self.pendingCacheSnapshot {
                self.pendingCacheSnapshot = nil
                await cacheWriter.save(next)
            }
            self?.cacheSaveTask = nil
        }
    }

    private func clearCache() {
        scheduleCacheSave(CalendarSnapshot(calendars: [], events: [], from: .distantPast, to: .distantPast, fetchedAt: .distantPast))
    }

    /// Coming back to the calendar: what was loaded stays drawn, and anything older than two minutes is fetched again.
    func refreshIfStale(after seconds: TimeInterval = 120) {
        guard status != .loading, let fetchedAt, now.timeIntervalSince(fetchedAt) > seconds else { return }
        Task { await refresh() }
    }

    /// The network came back: fetch again unless a fetch is already on its way.
    func networkCameBack() {
        guard status != .loading, source != nil || cache != nil else { return }
        Task { await refresh() }
    }

    /// True when the loaded events cover this day.
    func isLoaded(_ day: Date) -> Bool {
        guard let loaded else { return false }
        let start = LocalTime.calendar.startOfDay(for: day)
        return start >= loaded.from && start < loaded.to
    }

    /// True after a fetch failed, or when nothing loaded covers `day` and no fetch is on its way.
    func isNotLoaded(_ day: Date) -> Bool {
        if case .failed = status { return true }
        return !isLoaded(day) && status != .loading
    }

    /// True when the last fetch failed but `day` is still covered by what was loaded earlier, so its events are on show.
    func isStale(_ day: Date) -> Bool {
        if case .failed = status { return isLoaded(day) }
        return false
    }

    /// How many days a step moves: what a period is for the two-periods-ahead rule.
    nonisolated static func periodDays(_ span: CalendarSpan) -> Int {
        switch span {
        case .day: 1
        case .threeDays: 3
        case .week: 7
        case .month: 28
        }
    }

    /// The days the loaded events cover, if any are loaded.
    var loadedRange: (from: Date, to: Date)? { loaded }

    /// True when the loaded events cover every day drawn.
    var periodIsLoaded: Bool {
        guard let loaded, let first = days.first, let last = days.last else { return false }
        let end = LocalTime.calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return first >= loaded.from && end <= loaded.to
    }

    /// Coalesces concurrent `sourceMaker()` calls behind one in-flight task so startup never spawns duplicate account discovery.
    func resolveSource() async -> (any CalendarSource)? {
        if let source { return source }
        if let existing = sourceTask {
            return await existing.value
        }
        let maker = sourceMaker
        let task = Task { @MainActor in await maker() }
        sourceTask = task
        let resolved = await task.value
        if sourceTask == task { sourceTask = nil }
        if source == nil { source = resolved }
        return source
    }

    /// The accounts changed in Mail Accounts: the source is made again before replacing the live one, so in-flight writes keep
    /// working during discovery. Removing all Google accounts clears cached events and the local calendar cache file.
    func accountsChanged() async {
        let maker = sourceMaker
        let task = Task { @MainActor in await maker() }
        sourceTask = task
        let next = await task.value
        if sourceTask == task { sourceTask = nil }
        if let next {
            source = next
            await refresh()
        } else {
            refreshTask?.cancel()
            refreshTask = nil
            retryTask?.cancel()
            retryTask = nil
            source = nil
            calendars = []
            events = []
            loaded = nil
            upcomingRange = nil
            upcomingEvents = []
            fetchedAt = nil
            selected = nil
            form = nil
            status = .idle
            clearCache()
        }
    }

    func loadIfNeeded() async {
        if periodIsLoaded { return }
        await refresh()
    }

    /// Fetches the calendars and the events of the period on show. Cancels any prior in-flight refresh. When the period is not
    /// loaded, its days and a week each side come first and are merged into memory (without overwriting `calendar.json`); then
    /// the full window (about three months around it) is fetched and persisted in the background.
    func refresh() async {
        refreshTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration
        if source != nil { status = .loading }
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefresh(generation: generation)
        }
        refreshTask = task
        await task.value
        if refreshTask == task { refreshTask = nil }
    }

    private func performRefresh(generation: Int) async {
        guard let source = await resolveSource() else {
            guard !Task.isCancelled, generation == refreshGeneration else { return }
            if cache != nil { status = .failed("No Google account is signed in, so there is no calendar to show.") }
            return
        }
        guard !Task.isCancelled, generation == refreshGeneration else { return }
        status = .loading
        let calendar = LocalTime.calendar
        let shownDays = days
        let base = shownDays.first ?? periodStart
        let last = shownDays.last ?? base
        let reach = 2 * Self.periodDays(span) + 7
        let from = calendar.date(byAdding: .day, value: -max(28, reach), to: base) ?? base
        let to = calendar.date(byAdding: .day, value: max(70, (calendar.dateComponents([.day], from: base, to: last).day ?? 0) + 1 + reach), to: base) ?? base
        do {
            let lists = try await source.calendars()
            guard !Task.isCancelled, generation == refreshGeneration else { return }
            // What Google Calendar itself shows, plus the main calendar whatever its setting.
            let shown = lists.filter { $0.isSelected || $0.isPrimary }
            if !periodIsLoaded {
                let nearFrom = calendar.date(byAdding: .day, value: -7, to: base) ?? base
                let nearTo = calendar.date(byAdding: .day, value: 8, to: last) ?? last
                let near = try await source.fetchEvents(in: shown, from: nearFrom, to: nearTo)
                guard !Task.isCancelled, generation == refreshGeneration else { return }
                take(shown, near.events, from: nearFrom, to: nearTo, persist: false, mergeWithExisting: true, failedCalendarIDs: near.failedCalendarIDs)
            }
            let fetched = try await source.fetchEvents(in: shown, from: from, to: to)
            guard !Task.isCancelled, generation == refreshGeneration else { return }
            take(shown, fetched.events, from: from, to: to, persist: true, mergeWithExisting: false, failedCalendarIDs: fetched.failedCalendarIDs)
            status = .idle
            if fetched.failedCalendarIDs.isEmpty {
                retried = false
                retryTask?.cancel()
            } else {
                retryOnce()
            }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), generation == refreshGeneration else { return }
            status = .failed(error.localizedDescription)
            retryOnce()
            return
        }
        // The period moved on while this was fetching: fetch for where it is now within this same refresh task.
        if !periodIsLoaded, !followingUp, !Task.isCancelled, generation == refreshGeneration {
            followingUp = true
            defer { followingUp = false }
            await performRefresh(generation: generation)
        }
    }

    /// Draws what a fetch brought: the calendars, and the events with the writes still in their Undo time laid over them.
    /// Calendars in `failedCalendarIDs` keep their previously loaded events instead of being blanked out by a partial failure.
    private func take(_ shown: [CalendarInfo], _ fetched: [CalendarEvent], from: Date, to: Date,
                      persist: Bool = true, mergeWithExisting: Bool = false, failedCalendarIDs: Set<String> = []) {
        let currentNow = now
        gone = gone.filter { currentNow.timeIntervalSince($0.value) <= Self.goneFor }
        calendars = shown.sorted { $0.isPrimary != $1.isPrimary ? $0.isPrimary : $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        // A delete still waiting out its Undo time stays gone; a move or change still in its Undo time keeps its new times.
        // A new event still on its way to Google stays drawn.
        let fresh = fetched.filter { pendingDeletes[$0.id] == nil && !isGone($0.id) && !isHeldBySeriesDelete($0) }.map { pendingWrites[$0.id] ?? $0 }
        let freshIDs = Set(fresh.map(\.id))
        let preservedFromFailed = failedCalendarIDs.isEmpty ? [] : events.filter {
            failedCalendarIDs.contains($0.calendarID) && beingMade[$0.id] == nil && !freshIDs.contains($0.id)
                && pendingDeletes[$0.id] == nil && !isGone($0.id) && !isHeldBySeriesDelete($0)
        }.map { pendingWrites[$0.id] ?? $0 }
        let preservedIDs = freshIDs.union(preservedFromFailed.map(\.id))
        let combined: [CalendarEvent]
        if mergeWithExisting {
            let outer = events.filter {
                beingMade[$0.id] == nil && !preservedIDs.contains($0.id) && ($0.end <= from || $0.start >= to)
                    && pendingDeletes[$0.id] == nil && !isGone($0.id) && !isHeldBySeriesDelete($0)
            }
            combined = outer + preservedFromFailed + fresh + beingMade.values
        } else {
            combined = preservedFromFailed + fresh + beingMade.values
        }
        loaded = (from, to)
        events = combined
        fetchedAt = currentNow
        if let selected { self.selected = events.first { $0.id == selected.id } }
        if persist {
            scheduleCacheSave(CalendarSnapshot(calendars: calendars, events: events, from: from, to: to, fetchedAt: currentNow))
        }
    }

    /// One more try a little after a fetch failed. If that fails too, it waits for a click, the network, or the next scheduled fetch.
    private func retryOnce() {
        guard !retried else { return }
        retried = true
        let wait = retryDelay
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            await self.refresh()
        }
    }

    /// The thin line under the toolbar, or nil when the period is loaded and has something in it.
    var statusLine: StatusLine? {
        if case .failed(let why) = status { return .failed(reason: why, savedAt: fetchedAt) }
        if !periodIsLoaded { return status == .loading ? .fetching : nil }
        guard let first = days.first, let last = days.last,
              let end = LocalTime.calendar.date(byAdding: .day, value: 1, to: last) else { return nil }
        let from = span == .month ? periodStart : first
        let to = span == .month ? periodEnd : end
        return visible.contains { $0.start < to && $0.end > from } ? nil : .empty
    }

    /// The failed line in words: "Couldn't reach Google Calendar. Showing what was saved at 9:40 am." With nothing saved, the
    /// reason itself.
    static func failureWords(reason: String, savedAt: Date?, now: Date) -> String {
        guard let savedAt else {
            let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            return why.isEmpty ? "Couldn't reach Google Calendar." : (why.hasSuffix(".") ? why : "Couldn't reach Google Calendar: \(why).")
        }
        let when = Words.dayOffset(savedAt, from: now) == 0 ? "at \(clockTime(savedAt))" : "on \(readUpToWords(savedAt, now: now))"
        return "Couldn't reach Google Calendar. Showing what was saved \(when)."
    }

    /// What an empty period says, softly, in the middle of the grid.
    static func emptyWords(_ span: CalendarSpan) -> String {
        switch span {
        case .day: "Nothing on this day"
        case .threeDays: "Nothing in these 3 days"
        case .week: "Nothing this week"
        case .month: "Nothing this month"
        }
    }

    // MARK: Mail and calendar together

    /// True from ten minutes before a call starts until it ends: the mail side offers Join then.
    nonisolated static func joinable(_ event: CalendarEvent, now: Date) -> Bool {
        event.meetingURL != nil && now >= event.start.addingTimeInterval(-600) && now < event.end
    }

    /// What the calendar says about an event an email states: free, or what it clashes with. Nil when that day is not loaded
    /// or the event has no time. The stated event itself, once it is on the calendar, is not a clash with itself: `apart` is
    /// its id when this app added it, and one with the same title at the same start is taken to be it too (an invitation
    /// Google put there). All-day events never count: ones from a subscribed calendar (a census date, a holiday) come marked busy without being in the way.
    func availability(for event: BriefEvent, apart: String? = nil) -> String? {
        guard let day = LocalTime.date(fromDay: event.date), let loaded, day >= loaded.from, day < loaded.to,
              let startText = event.time, let start = Self.time(startText, on: day) else { return nil }
        let end = event.endTime.flatMap { Self.time($0, on: day) }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(statedEventLength)
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func isItself(_ other: CalendarEvent) -> Bool {
            if let apart, other.eventID == apart { return true }
            return other.start == start && !title.isEmpty && other.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title
        }
        let clashes = visible.filter {
            !$0.isAllDay && !$0.isFree && $0.myResponse?.lowercased() != "declined" && $0.start < end && $0.end > start && !isItself($0)
        }
        guard let first = clashes.first else { return "You're free then." }
        let range = "\(clockTime(first.start)) to \(clockTime(first.end))"
        return clashes.count == 1 ? "Clashes with \(first.title), \(range)." : "Clashes with \(first.title), \(range), and \(clashes.count - 1) more."
    }

    static func time(_ hhmm: String, on day: Date) -> Date? {
        let bits = hhmm.split(separator: ":").compactMap { Int($0) }
        guard bits.count == 2 else { return nil }
        return LocalTime.calendar.date(bySettingHour: bits[0], minute: bits[1], second: 0, of: day)
    }

    /// An event the mail side just added: shown at once, then confirmed by a fetch.
    func adopt(_ link: EventLink) {
        guard let day = LocalTime.date(fromDay: link.event.date) else { return }
        let start = link.event.time.flatMap { Self.time($0, on: day) } ?? day
        let allDay = link.event.time == nil
        let end = allDay ? (LocalTime.calendar.date(byAdding: .day, value: 1, to: day) ?? day)
            : (link.event.endTime.flatMap { Self.time($0, on: day) }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(statedEventLength))
        let id = "\(link.created.calendarID)/\(link.created.id)"
        guard !events.contains(where: { $0.eventID == link.created.id }) else { return }
        // "primary" is how the mail side names the main calendar; match the event's account email first.
        let home = calendars.first {
            $0.isPrimary && (link.created.accountEmail.isEmpty || $0.accountEmail.lowercased() == link.created.accountEmail.lowercased())
        } ?? calendars.first { $0.isPrimary } ?? calendars.first
        let event = CalendarEvent(id: home.map { "\($0.id)/\(link.created.id)" } ?? id, eventID: link.created.id, calendarID: home?.id ?? link.created.calendarID,
                                  accountEmail: link.created.accountEmail, title: link.event.title, start: start, end: end, isAllDay: allDay,
                                  location: link.event.place, notes: nil, webURL: link.created.webURL, isRecurring: false, originalStart: nil,
                                  isFree: false, guestCount: 0, myResponse: nil)
        events.append(event)
        (source as? SampleCalendarSource)?.add(event)
        Task { await refresh() }
    }

    /// The made-up source behind --demo and the pictures, so a picture can make its fetches fail.
    var sampleSource: SampleCalendarSource? { source as? SampleCalendarSource }

    /// An event the mail side just took back out.
    func forget(eventID: String) {
        events.removeAll { $0.eventID == eventID }
        (source as? SampleCalendarSource)?.remove(eventID: eventID)
        if selected?.eventID == eventID { selected = nil }
    }

    /// Shows the period of an event made from an email, with the event's details open.
    func reveal(_ link: EventLink) {
        guard let day = LocalTime.date(fromDay: link.event.date) else { return }
        let event = events.first { $0.eventID == link.created.id }
        show(event?.start ?? day)
        if let event { open(event, toggle: false) } else { selected = nil }
    }

    // MARK: Drawing a new event

    /// The start and end a drag from `fromY` to `toY` on `day`'s column gives: both ends on the quarter hour, in order (dragging up
    /// works), at least 15 minutes long and inside the day.
    nonisolated static func slot(fromY: CGFloat, toY: CGFloat, day: Date, hourHeight: CGFloat) -> (Date, Date) {
        func quarter(_ y: CGFloat) -> Int {
            let minutes = Double(y / hourHeight) * 60
            return min(24 * 60, max(0, Int((minutes / 15).rounded()) * 15))
        }
        var a = quarter(min(fromY, toY))
        var b = quarter(max(fromY, toY))
        if b - a < 15 {
            if a + 15 <= 24 * 60 { b = a + 15 } else { a = 24 * 60 - 15; b = 24 * 60 }
        }
        return (wallTime(minutes: a, on: day), wallTime(minutes: b, on: day))
    }

    /// A drag on empty time moved. `key` names the drag, so one Esc called off stays off until the next drag.
    func sketchChanged(day: Date, fromY: CGFloat, toY: CGFloat, hourHeight: CGFloat) {
        let key = "sketch \(day.timeIntervalSinceReferenceDate) \(fromY)"
        guard cancelledDrag != key else { return }
        cancelledDrag = nil
        guard dropIdleForm() else { return }
        if selected != nil { selected = nil }
        let (start, end) = Self.slot(fromY: fromY, toY: toY, day: day, hourHeight: hourHeight)
        // Only when the quarter hour changed, so a drag redraws the ghost a few times rather than on every small move.
        let next = Sketch(day: day, start: start, end: end)
        if sketch != next { sketch = next }
        if dragKey != key { dragKey = key }
    }

    /// The drag on empty time let go: the form opens on that time. Nothing is written until Save.
    func sketchEnded() {
        defer { cancelledDrag = nil; dragKey = nil }
        guard let sketch else { return }
        self.sketch = nil
        openNew(at: sketch.start, until: sketch.end)
    }

    /// For the picture of a drawn event.
    func stageSketchForStills(_ sketch: Sketch) { self.sketch = sketch }

    @ObservationIgnored private var dragKey: String?

    // MARK: Moving and resizing

    /// Where a dragged event would go: whole days from the sideways drag (kept inside the period), quarter hours from the
    /// vertical one. A move keeps the length; a resize keeps at least 15 minutes and never runs past the midnight that ends the
    /// day the event already ends on. A drag that comes to no change gives the event's own times back, so nothing is written.
    nonisolated static func proposed(for event: CalendarEvent, translation: CGSize, columnWidth: CGFloat, hourHeight: CGFloat,
                                     days: [Date], kind: MoveKind) -> (start: Date, end: Date) {
        let calendar = LocalTime.calendar
        let minutes = Int((Double(translation.height / hourHeight) * 60 / 15).rounded()) * 15
        let eventDay = calendar.startOfDay(for: event.start)
        switch kind {
        case .move:
            let index = days.firstIndex(of: eventDay) ?? 0
            let wanted = columnWidth > 0 ? Int((translation.width / columnWidth).rounded()) : 0
            let target = days.isEmpty ? index : min(days.count - 1, max(0, index + wanted))
            let shift = target - index
            let length = event.end.timeIntervalSince(event.start)
            let day = calendar.date(byAdding: .day, value: shift, to: eventDay) ?? eventDay
            guard shift != 0 || minutes != 0 else { return (event.start, event.end) }
            let startMinutes = Int((wallHours(of: event.start, on: eventDay) * 60).rounded()) + minutes
            let clamped = min(24 * 60 - 15, max(0, startMinutes))
            let start = wallTime(minutes: clamped, on: day)
            return (start, start.addingTimeInterval(length))
        case .resize:
            guard minutes != 0 else { return (event.start, event.end) }
            // An event that already runs past midnight keeps doing so: the limit is the end of the day it ends on.
            let lastDay = calendar.startOfDay(for: max(event.start, event.end.addingTimeInterval(-1)))
            let midnight = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? event.end
            var end = event.end.addingTimeInterval(TimeInterval(minutes * 60))
            end = max(end, event.start.addingTimeInterval(15 * 60))
            end = min(end, max(midnight, event.start.addingTimeInterval(15 * 60)))
            return (event.start, end)
        }
    }

    /// A drag on an event moved. Events that cannot be changed here never move.
    func moveChanged(_ event: CalendarEvent, translation: CGSize, columnWidth: CGFloat, hourHeight: CGFloat, kind: MoveKind) {
        guard canChange(event), dropIdleForm() else { return }
        let key = "move \(event.id)"
        guard cancelledDrag != key else { return }
        let (start, end) = Self.proposed(for: event, translation: translation, columnWidth: columnWidth, hourHeight: hourHeight, days: days, kind: kind)
        let next = Move(event: event, start: start, end: end, kind: kind)
        if moving != next { moving = next }
        if dragKey != key { dragKey = key }
    }

    /// The drag on an event let go: writes the new time when it changed.
    func moveEnded() async {
        defer { cancelledDrag = nil; dragKey = nil }
        guard let move = moving else { return }
        moving = nil
        guard move.start != move.event.start || move.end != move.event.end else { return }
        await self.move(move.event, start: move.start, end: move.end)
    }

    /// For the picture of an event being dragged.
    func stageMoveForStills(_ move: Move) { moving = move }

    /// Moves an event to new times: shown at once, written to Google, and Undo for six seconds writes the old times back.
    @discardableResult
    func move(_ event: CalendarEvent, start: Date, end: Date) async -> Bool {
        guard canChange(event), let source, pendingDeletes[event.id] == nil else { return false }
        var changed = event
        changed.start = start
        changed.end = end
        replace(event.id, with: changed)
        let serial = hold(changed)
        do {
            writesInFlight += 1
            defer { writesInFlight -= 1 }
            // Only the times go to Google: a drag never rewrites the title, place or notes.
            let written = try await source.retime(event, start: start, end: end)
            replace(event.id, with: written)
            if pendingWrites[event.id] != nil { pendingWrites[event.id] = written }
            let resized = LocalTime.calendar.isDate(start, inSameDayAs: event.start) && start == event.start
            let words = resized ? "Now \(Words.span(start, end))" : "Moved to \(Words.weekday(start)) \(Words.clock(start))"
            toast(words, "Undo", writeGrace) { [weak self] in
                Task { await self?.restore(event, over: written, failure: "Couldn't undo", timesOnly: true) }
            }
            release(event.id, serial: serial)
            return true
        } catch {
            pendingWrites[event.id] = nil
            replace(event.id, with: event)
            toast(Self.failure("Couldn't move it", error), nil, .seconds(5), nil)
            return false
        }
    }

    /// Undo of a move or change: writes the old event's details back over the new one.
    private func restore(_ old: CalendarEvent, over current: CalendarEvent, failure: String, timesOnly: Bool = false) async {
        guard let source else { return }
        replace(current.id, with: old)
        let serial = hold(old)
        do {
            writesInFlight += 1
            defer { writesInFlight -= 1 }
            // Undo of a drag puts the old times back and touches nothing else, as the drag did.
            let written = timesOnly ? try await source.retime(current, start: old.start, end: old.end) : try await source.update(current, to: Self.draft(of: old))
            replace(current.id, with: written)
            if pendingWrites[old.id] != nil { pendingWrites[old.id] = written }
            toast("Put back", nil, .seconds(2.6), nil)
        } catch {
            pendingWrites[old.id] = nil
            replace(old.id, with: current)
            toast("\(failure): \(error.localizedDescription)", nil, .seconds(4), nil)
        }
        release(old.id, serial: serial)
    }

    static func draft(of event: CalendarEvent) -> EventDraft {
        EventDraft(title: event.title, start: event.start, end: event.end, isAllDay: event.isAllDay, location: event.location ?? "", notes: event.notes ?? "",
                   showAsFree: event.isFree)
    }

    func replace(_ id: String, with event: CalendarEvent) {
        if let index = events.firstIndex(where: { $0.id == id }) { events[index] = event } else { events.append(event) }
        if selected?.id == id { selected = event }
    }

    /// Lays `event` over fetches until its Undo time is over.
    func hold(_ event: CalendarEvent) -> Int {
        writeSerial += 1
        pendingWrites[event.id] = event
        writeSerials[event.id] = writeSerial
        return writeSerial
    }

    func release(_ id: String, serial: Int) {
        let grace = writeGrace
        Task { [weak self] in
            try? await Task.sleep(for: grace + .milliseconds(400))
            guard let self, self.writeSerials[id] == serial else { return }
            self.pendingWrites[id] = nil
            self.writeSerials[id] = nil
        }
    }

    func clearHold(_ id: String, serial: Int) {
        guard writeSerials[id] == serial else { return }
        pendingWrites[id] = nil
        writeSerials[id] = nil
    }

    func clearPendingWrite(_ id: String) {
        pendingWrites[id] = nil
        writeSerials[id] = nil
    }

    // MARK: New, change, delete

    /// Changing or deleting an event with guests could email them, and that cannot be switched off from here, so those are
    /// left to Google Calendar. A calendar the user can only read cannot be changed at all.
    func canChange(_ event: CalendarEvent) -> Bool {
        (calendar(of: event)?.canEdit ?? false) && event.guestCount == 0 && beingMade[event.id] == nil
    }

    var editable: [CalendarInfo] { calendars.filter(\.canEdit) }

    /// Where a new event starts on `day` when no time is given: the next half hour if it is today, else Settings' hour (9 am).
    func defaultStart(on day: Date) -> Date {
        let calendar = LocalTime.calendar
        if calendar.isDate(day, inSameDayAs: now) { return Self.nextHalfHour(after: now) }
        return calendar.date(bySettingHour: preferences.newEventHour, minute: 0, second: 0, of: day) ?? day
    }

    /// How long a new event runs: Settings' fixed length, else `defaultLength`, the last one saved or picked.
    var newEventLength: TimeInterval { preferences.eventLength.seconds ?? defaultLength }

    /// How long an event runs when an email gives its start and no end: an hour, or Settings' fixed length. (With "the last length
    /// you picked" it stays an hour, as it always was.)
    var statedEventLength: TimeInterval { preferences.eventLength.seconds ?? 3600 }

    /// An email's event with the end Settings' fixed length gives it, for the one-click add, whose write can't read Settings. Unchanged
    /// when it has an end, is all day, or the length is "the last length you picked" (the write's own hour stands). An end that would
    /// pass midnight is 23:59, the last minute the event's day has.
    func withStatedEnd(_ event: BriefEvent) -> BriefEvent {
        guard preferences.eventLength.seconds != nil, event.endTime == nil, let startText = event.time,
              let day = LocalTime.date(fromDay: event.date), let start = Self.time(startText, on: day) else { return event }
        let end = start.addingTimeInterval(statedEventLength)
        let sameDay = LocalTime.calendar.isDate(end, inSameDayAs: start)
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: end)
        var made = event
        made.endTime = sameDay ? String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0) : "23:59"
        return made
    }

    /// The calendar Settings' "Goes in" names, while it is still loaded and can be written to; nil for "the one you last used"
    /// or a pick that is gone or view only, which fall back to the usual rule.
    var pickedCalendar: CalendarInfo? {
        guard let id = preferences.newEventCalendar.id else { return nil }
        return editable.first { $0.id == id }
    }

    /// Opens the form for a new event: from `start` to `end` (a drag), from `start` for the usual length (a click),
    /// else on the focused day.
    func openNew(at start: Date? = nil, until end: Date? = nil) {
        // A form with typing in it is never replaced by a new one: it shakes instead.
        if let form, form.isDirty { refuse(); return }
        guard let home = pickedCalendar ?? editable.first(where: \.isPrimary) ?? editable.first else {
            toast("None of your calendars can be changed from here.", nil, .seconds(4), nil)
            return
        }
        let begin = start ?? defaultStart(on: focusDay)
        let finish = end.flatMap { $0 > begin ? $0 : nil } ?? begin.addingTimeInterval(newEventLength)
        // Opens at once, with nothing else on the sheet moving in the same update.
        instantly {
            if selected != nil { selected = nil }
            form = Form(editing: nil, start: begin, end: finish, calendarID: home.id)
            // From the toolbar, N or the menu: the time it opens on is brought into view, so its ghost and card are seen.
            if start == nil { reveal(begin, allDay: false) }
        }
    }

    /// What an email gives the form: the title, the day, the times (or all day), the place, its subject for the notes, and the
    /// account it came to, which picks the calendar.
    struct Prefill: Equatable {
        var title: String
        var start: Date
        var end: Date
        var isAllDay = false
        var location = ""
        var notes = ""
        var accountEmail: String?
        /// How it repeats, from a quick-add line ("standup weekdays 9am").
        var repeatRule: RepeatRule?
        /// The calendar it goes in, when it can be written to (Duplicate keeps the event's own); else the usual rule.
        var calendarID: String?
        var showAsFree = false
    }

    /// The calendar a new event from an email goes to: the primary one of the account the email came to (the Freelance account
    /// goes to its Freelance calendar), else the one Settings names, else the last one an event was added to, else the main one.
    func home(forAccount account: String?) -> CalendarInfo? {
        let mine = editable
        if let account {
            let own = mine.filter { $0.accountEmail.caseInsensitiveCompare(account) == .orderedSame }
            if let pick = own.first(where: \.isPrimary) ?? own.first { return pick }
        }
        if let picked = pickedCalendar { return picked }
        if let last = lastCalendarID, let pick = mine.first(where: { $0.id == last }) { return pick }
        return mine.first(where: \.isPrimary) ?? mine.first
    }

    /// Opens the form for a new event filled in from an email. It counts as typed: a click elsewhere never loses it.
    func openNew(prefilling fill: Prefill) {
        if let form, form.isDirty { refuse(); return }
        guard let target = editable.first(where: { $0.id == fill.calendarID }) ?? home(forAccount: fill.accountEmail) else {
            toast("None of your calendars can be changed from here.", nil, .seconds(4), nil)
            return
        }
        var made = Form(editing: nil, title: fill.title, start: fill.start, end: fill.end, isAllDay: fill.isAllDay, calendarID: target.id,
                        location: fill.location, notes: fill.notes, showAsFree: fill.showAsFree)
        made.repeatRule = fill.repeatRule
        made.opened = Form(start: fill.start, end: fill.end, isAllDay: fill.isAllDay, calendarID: target.id).values
        instantly {
            if selected != nil { selected = nil }
            form = made
            reveal(fill.start, allDay: fill.isAllDay)
        }
    }

    /// Runs `change` with every animation switched off, so what it changes is drawn in its new place on the next frame.
    func instantly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    func refuse() { refusedSerial += 1 }

    static func nextHalfHour(after date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 1800).rounded(.up) * 1800)
    }

    /// A click on an event, or the keys landing on it. One that can be changed opens as its form at once, so there is no card
    /// to click through; a second click on it closes the form. One that cannot (it has guests, or its calendar is view only)
    /// shows its card. A form with typing in it stays, and shakes. `toggle` off is for showing an event from elsewhere (the
    /// command bar, the mail side), where it should end up open whatever it was.
    func open(_ event: CalendarEvent, toggle: Bool = true) {
        if let form {
            if form.isDirty { refuse(); return }
            if form.editing?.id == event.id {
                noteFocus(on: event.start)
                if toggle { closeForm() }
                return
            }
        }
        noteFocus(on: event.start)
        if canChange(event) {
            openEdit(event)
        } else {
            let again = toggle && selected?.id == event.id
            instantly { if form != nil { form = nil } }
            selected = again ? nil : event
        }
    }

    /// One click on empty time or a month day: the keys act on that day, and a new event opens at `start` (else the day's usual
    /// time). A card or form already open only closes, so the same click never closes one thing and opens another.
    func clickEmpty(day: Date, at start: Date?) {
        let wasOpen = selected != nil || form != nil
        focus(day)
        clickAway()
        guard !wasOpen else { return }
        openNew(at: start ?? defaultStart(on: day))
    }

    /// A click in a day's all-day row: a new all-day event on that day. Like a click on an empty slot, it only closes what
    /// is open when something is.
    func clickAllDay(day: Date) {
        let wasOpen = selected != nil || form != nil
        focus(day)
        clickAway()
        guard !wasOpen else { return }
        let start = LocalTime.calendar.startOfDay(for: day)
        openNew(prefilling: Prefill(title: "", start: start, end: start, isAllDay: true))
    }

    /// The keys act on the day an event is on, without closing a form that is on that event.
    private func noteFocus(on day: Date) {
        let start = LocalTime.calendar.startOfDay(for: day)
        if isDrawn(start) { focusDay = start }
    }

    /// A click on an empty part of the sheet: the open card goes, and so does a form nothing was changed in.
    func clickAway() {
        if selected != nil { selected = nil }
        dropIdleForm()
    }

    /// Closes a form nothing was changed in, before the sheet moves under it. False when a form with changes is in the way.
    @discardableResult
    private func dropIdleForm() -> Bool {
        guard let form else { return true }
        guard !form.isDirty else { return false }
        instantly { self.form = nil }
        return true
    }

    func openEdit(_ event: CalendarEvent) {
        guard canChange(event) else { return }
        if let form, form.isDirty { refuse(); return }
        // An all-day event ends at the midnight after its last day; the form shows the last day itself.
        let end = event.isAllDay ? (LocalTime.calendar.date(byAdding: .day, value: -1, to: event.end) ?? event.end) : event.end
        // The event's card goes and the form arrives on the event's own block, in one update.
        instantly {
            selected = nil
            form = Form(editing: event, title: event.title, start: event.start, end: max(end, event.start), isAllDay: event.isAllDay,
                        calendarID: event.calendarID, location: event.location ?? "", notes: event.notes ?? "", showAsFree: event.isFree)
        }
    }

    func closeForm() { form = nil }

    /// A click outside the form: closes it only when nothing in it was changed. False means it stayed open.
    @discardableResult
    func closeFormIfUnchanged() -> Bool {
        guard let form else { return false }
        guard !form.isDirty else {
            refuse()
            return false
        }
        closeForm()
        return true
    }

    /// The words a missing title is met with.
    static let titleMissingWords = "Give the event a title first."

    /// Esc, Cancel or Discard: the form closes. When something was typed, a note offers it back for six seconds.
    func discardForm() {
        guard let form else { return }
        self.form = nil
        guard form.isDirty else { return }
        toast(form.editing == nil ? "Event not added" : "Change not saved", "Undo", .seconds(6)) { [weak self] in
            guard let self, self.form == nil else { return }
            var again = form
            again.error = nil
            // A change to an event that has since gone has nothing to come back to.
            if let old = again.editing, !self.events.contains(where: { $0.id == old.id }) { return }
            self.form = again
        }
    }

    // MARK: The form's times

    /// A new start: the length stays the same, so the end moves with it.
    func setFormStart(_ start: Date) {
        guard var form else { return }
        let length = form.end.timeIntervalSince(form.start)
        form.start = start
        form.end = form.isAllDay ? max(form.end, start) : start.addingTimeInterval(max(length, 15 * 60))
        self.form = form
    }

    /// A new end. One before the start becomes 15 minutes after it rather than an error on Save.
    func setFormEnd(_ end: Date) {
        guard var form else { return }
        form.end = form.isAllDay ? max(end, form.start) : (end > form.start ? end : form.start.addingTimeInterval(15 * 60))
        self.form = form
    }

    /// The end a clock time typed into the form means. It is read on the start's day. At or before the start it is the next
    /// day's: "1 am" after a 10 pm start, or an event that already runs past midnight and is only being looked at. That only
    /// holds up to twelve hours on, so a slip ("9 am" after a 10 am start) does not become a 23-hour event.
    nonisolated static func formEnd(hour: Int, minute: Int, start: Date, current: Date) -> Date? {
        let calendar = LocalTime.calendar
        guard var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: calendar.startOfDay(for: start)) else { return nil }
        if date <= start, let next = calendar.date(byAdding: .day, value: 1, to: date), next == current || next.timeIntervalSince(start) <= 12 * 3600 {
            date = next
        }
        return date
    }

    /// A new day: start and end keep their times.
    func setFormDay(_ day: Date) {
        guard var form else { return }
        let calendar = LocalTime.calendar
        let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: form.start), to: calendar.startOfDay(for: day)).day ?? 0
        guard shift != 0 else { return }
        form.start = calendar.date(byAdding: .day, value: shift, to: form.start) ?? form.start
        form.end = calendar.date(byAdding: .day, value: shift, to: form.end) ?? form.end
        self.form = form
    }

    /// A length chip: the end is that long after the start, and new events start at that length from now on.
    func setFormLength(_ length: TimeInterval) {
        guard var form else { return }
        form.end = form.start.addingTimeInterval(length)
        self.form = form
        remember(length: length)
    }

    /// All day on or off. On keeps the last day sensible (the same day unless it already ran over more); off gives back a length.
    func setFormAllDay(_ on: Bool) {
        guard var form, form.isAllDay != on else { return }
        form.isAllDay = on
        let calendar = LocalTime.calendar
        if on {
            if form.end < form.start || (!calendar.isDate(form.start, inSameDayAs: form.end) && form.end.timeIntervalSince(form.start) < 86_400) {
                form.end = form.start
            }
        } else {
            // An all-day start sits at midnight; a timed one starts where a new event would on that day.
            if form.start == calendar.startOfDay(for: form.start) { form.start = defaultStart(on: form.start) }
            form.end = form.start.addingTimeInterval(newEventLength)
        }
        self.form = form
    }

    private func remember(length: TimeInterval) {
        guard length >= 15 * 60, length <= 12 * 3600 else { return }
        defaultLength = length
        defaults?.set(length, forKey: Self.lengthKey)
    }

    /// Save in the form: the new or changed event shows at once and the form closes, then it is written to Google Calendar.
    /// If the write fails the grid goes back and the form opens again with what was typed. Invites nobody.
    func save(scope: SeriesScope? = nil) async {
        // One save at a time: a second call while the first waits for the connection returns at once, so nothing is made twice.
        guard let form, !saving else { return }
        // While it asks which events to delete, Save does nothing; while it asks which to change, Save is its first answer.
        var scope = scope
        if let asking = form.asking {
            if asking.deleting { return }
            scope = scope ?? .single
        }
        saving = true
        var stillSaving = true
        defer { if stillSaving { saving = false } }
        // A save never goes nowhere: with no connection to Google yet, the form says so and keeps what was typed.
        let resolvedSource = await resolveSource()
        guard let resolvedSource else { self.form?.error = Self.notConnectedWords; return }
        let title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { self.form?.error = Self.titleMissingWords; return }
        let calendar = LocalTime.calendar
        var start = form.start
        var end = form.end
        if form.isAllDay {
            start = calendar.startOfDay(for: form.start)
            end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(form.end, form.start))) ?? start
        } else if end <= start {
            self.form?.error = "The end has to be after the start."
            return
        }
        guard let target = calendars.first(where: { $0.id == form.calendarID }) else {
            self.form?.error = Self.calendarMissingWords
            return
        }
        let editing = form.editing != nil
        let draft = EventDraft(title: title, start: start, end: end, isAllDay: form.isAllDay, location: form.location, notes: form.notes,
                               repeatRule: editing ? nil : form.repeatRule, reminder: form.reminder, withMeet: !editing && form.withMeet,
                               showAsFree: form.showAsFree)
        // One occurrence of a repeating event: which of its events, asked in the form before anything is written.
        if let old = form.editing, scope == nil, let question = seriesQuestion(for: old, deleting: false) {
            self.form?.asking = question
            return
        }
        var closed = form
        closed.asking = nil
        self.form = nil
        // Release the double-click guard as soon as this form closes so a subsequent form can save while this write is in flight.
        saving = false
        stillSaving = false
        if let old = form.editing {
            if let scope, scope != .single {
                await writeSeriesChange(old, to: draft, from: closed, scope: scope, source: resolvedSource)
            } else {
                await writeChange(old, to: draft, from: closed)
            }
        } else {
            // An event added to a calendar that was switched off would vanish from the grid: that calendar comes back on.
            let wasHidden = hidden.contains(target.id)
            if wasHidden { toggle(target) }
            remember(calendarID: target.id)
            await writeNew(draft, in: target, from: form, nowShown: wasHidden)
        }
    }

    /// A changed event: drawn with its new details straight away, then written. A failed write puts the old event back.
    private func writeChange(_ old: CalendarEvent, to draft: EventDraft, from form: Form) async {
        guard let source else { return }
        var shown = old
        shown.title = draft.title
        shown.start = draft.start
        shown.end = draft.end
        shown.isAllDay = draft.isAllDay
        shown.location = draft.location.isEmpty ? nil : draft.location
        shown.notes = draft.notes.isEmpty ? nil : draft.notes
        shown.isFree = draft.showAsFree
        // The person came from this event's card, so it opens again on the changed event, with nothing fading.
        instantly {
            replace(old.id, with: shown)
            selected = shown
        }
        let serial = hold(shown)
        writesInFlight += 1
        defer { writesInFlight -= 1 }
        do {
            let changed = try await source.update(old, to: draft)
            // Google's answer looks the same as what is drawn, so it goes in with no animation.
            instantly { replace(old.id, with: changed) }
            if pendingWrites[old.id] != nil { pendingWrites[old.id] = changed }
            toast("Event changed", "Undo", writeGrace) { [weak self] in
                Task { await self?.restore(old, over: changed, failure: "Couldn't undo") }
            }
            release(old.id, serial: serial)
        } catch {
            pendingWrites[old.id] = nil
            replace(old.id, with: old)
            reopen(form, because: error, doing: "change")
        }
    }

    /// A new event: drawn straight away under a stand-in id, then written, and the stand-in swapped for what Google made.
    /// Undo works from the first moment: before the write lands it is called off, after it the event is deleted.
    private func writeNew(_ draft: EventDraft, in target: CalendarInfo, from form: Form, nowShown: Bool = false) async {
        guard let source else { return }
        newSerial += 1
        let standIn = "new-\(newSerial)"
        let shown = CalendarEvent(id: "\(target.id)/\(standIn)", eventID: standIn, calendarID: target.id, accountEmail: target.accountEmail,
                                  title: draft.title, start: draft.start, end: draft.end, isAllDay: draft.isAllDay,
                                  location: draft.location.isEmpty ? nil : draft.location, notes: draft.notes.isEmpty ? nil : draft.notes,
                                  webURL: nil, isRecurring: draft.repeatRule != nil, originalStart: nil, isFree: draft.showAsFree,
                                  guestCount: 0, myResponse: nil)
        beingMade[shown.id] = shown
        // The block takes the ghost's place on the same frame the card leaves. It is not selected, so no card opens on it.
        instantly {
            events.append(shown)
            if !draft.isAllDay { remember(length: draft.end.timeIntervalSince(draft.start)) }
            reveal(draft.start, allDay: draft.isAllDay)
        }
        toast(nowShown ? "Added to \(target.title), now shown" : "Added to \(target.title)", "Undo", writeGrace) { [weak self] in self?.undoNew(shown.id) }
        writesInFlight += 1
        defer { writesInFlight -= 1 }
        do {
            let made = try await source.create(draft, in: target)
            beingMade[shown.id] = nil
            if calledOff.remove(shown.id) != nil {
                // Undone before it was written: take out what Google has just made.
                do { try await source.delete(made) } catch {
                    events.append(made)
                    toast("Couldn't undo: \(error.localizedDescription)", nil, .seconds(4), nil)
                }
                return
            }
            madeFor[shown.id] = made
            let standInID = shown.id
            let cleanupDelay = writeGrace + .milliseconds(400)
            Task { [weak self] in
                try? await Task.sleep(for: cleanupDelay)
                self?.madeFor[standInID] = nil
            }
            // The stand-in is swapped for Google's event with nothing moving or fading, a card open on it included.
            instantly {
                if events.contains(where: { $0.id == shown.id }) { replace(shown.id, with: made) } else { events.append(made) }
            }
            // A repeating event comes back as its first day only; a fetch brings the rest.
            if draft.repeatRule != nil { Task { await refresh() } }
        } catch {
            beingMade[shown.id] = nil
            let undone = calledOff.remove(shown.id) != nil
            events.removeAll { $0.id == shown.id }
            if selected?.id == shown.id { selected = nil }
            if !undone { reopen(form, because: error, doing: "add") }
        }
    }

    /// Brings `start` into view: the period holding it when its day is not on the sheet, else a scroll when its hour is out of
    /// sight. Stays where it is when the day is already on the sheet, so a scrolled week does not jump back to its first day.
    private func reveal(_ start: Date, allDay: Bool) {
        let day = LocalTime.calendar.startOfDay(for: start)
        if !isDrawn(day) {
            jump(to: start)
        } else if !allDay {
            let hour = Self.wallHours(of: start, on: day)
            // Only when it is out of sight.
            if let top = scrollHour, hour >= top, hour + 0.5 <= top + visibleHours {} else { scroll(toHour: max(0, hour - 1)) }
        }
    }

    /// Undo on a new event's note.
    private func undoNew(_ id: String) {
        if beingMade[id] != nil {
            calledOff.insert(id)
            events.removeAll { $0.id == id }
            if selected?.id == id { selected = nil }
            toast("Taken out of your calendar", nil, .seconds(2.6), nil)
        } else if let made = madeFor.removeValue(forKey: id) {
            Task { await deleteNow(made) }
        }
    }

    /// A write that failed after its form closed: the form comes back with what was typed and the reason, unless another form is
    /// open by now. With the mail side on show (or another form open) a toast says what failed, with a button to the calendar
    /// and the form, and the mode switch's dot turns red until the form is closed.
    func reopen(_ form: Form, because error: Error, doing verb: String) {
        var again = form
        again.error = error.localizedDescription
        let putBack = self.form == nil
        if putBack {
            self.form = again
            writeFailed = true
        }
        guard !putBack || !isShowing() else { return }
        toast("Couldn't \(verb) \(form.title): \(error.localizedDescription)", "Show", .seconds(8)) { [weak self] in
            guard let self else { return }
            self.showCalendar()
            if self.form == nil { self.form = again; self.writeFailed = true }
        }
    }

    static let notConnectedWords = "Not connected to Google Calendar yet. Try again"
    static let calendarMissingWords = "That calendar isn't available. Pick another"

    /// The calendar a new event goes to when nothing else says: the last one an event was added to.
    private(set) var lastCalendarID: String?

    private func remember(calendarID: String) {
        lastCalendarID = calendarID
        defaults?.set(calendarID, forKey: Self.lastCalendarKey)
    }

    private static let lastCalendarKey = "calendar.lastCalendar"

    /// New events drawn but not written yet, by their stand-in id; the ones Undo called off before the write landed; and
    /// what Google made for each stand-in, for Undo afterwards. `beingMade` is not observed: a stand-in goes in and comes out
    /// of it in the same update as its block, whose id changes with it, so watching it only redrew every other block on the
    /// sheet twice per Add.
    @ObservationIgnored private var beingMade: [String: CalendarEvent] = [:]
    private var calledOff: Set<String> = []
    private var madeFor: [String: CalendarEvent] = [:]
    private var newSerial = 0

    /// True while a new event is drawn but has not reached Google yet.
    func isBeingMade(_ event: CalendarEvent) -> Bool { beingMade[event.id] != nil }

    /// Writes on their way to Google right now: a move, a change, an Undo or a new event. Set only around a write.
    var writesInFlight = 0

    /// True while something has not reached Google yet: a delete in its Undo time, or a write on its way.
    var hasPending: Bool { !pendingDeletes.isEmpty || writesInFlight > 0 }

    /// On quit: deletes waiting out their Undo time are sent now, and writes on their way are waited for. Moves and changes are
    /// written the moment they are made (their Undo writes the old times back), so nothing else is waiting.
    func flushPending() async {
        let waiting = pendingDeletes
        for (id, task) in waiting {
            task.cancel()
            pendingDeletes[id] = nil
            if let event = deletedEvents[id] { await commitDelete(event) }
        }
        while writesInFlight > 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        await cacheSaveTask?.value
    }

    /// The events whose delete is waiting, so a flush can send them.
    private var deletedEvents: [String: CalendarEvent] = [:]

    /// Delete: the event leaves the grid at once and Google is told after the Undo time. With a scope past one occurrence, the
    /// loaded occurrences it reaches leave with it, and Undo brings them all back.
    func delete(_ event: CalendarEvent, scope: SeriesScope = .single) {
        guard canChange(event), pendingDeletes[event.id] == nil else { return }
        let along = scope == .single ? [] : events.filter { $0.id != event.id && event.reaches($0, scope: scope) }
        let leaving = Set(along.map(\.id) + [event.id])
        events.removeAll { leaving.contains($0.id) }
        if let open = selected, leaving.contains(open.id) { selected = nil }
        deletedScopes[event.id] = scope
        deletedAlong[event.id] = along
        guard deleteGrace != .zero else {
            Task { await commitDelete(event) }
            return
        }
        let grace = deleteGrace
        deletedEvents[event.id] = event
        pendingDeletes[event.id] = Task { [weak self] in
            try? await Task.sleep(for: grace + .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.commitDelete(event)
        }
        toast(SeriesQuestion.deletedWords(event.title, scope: scope), "Undo", grace) { [weak self] in self?.undoDelete(event) }
    }

    private func undoDelete(_ event: CalendarEvent) {
        guard let task = pendingDeletes[event.id] else { return }
        task.cancel()
        pendingDeletes[event.id] = nil
        deletedEvents[event.id] = nil
        deletedScopes[event.id] = nil
        events.append(event)
        events += deletedAlong.removeValue(forKey: event.id) ?? []
        toast("Back in your calendar", nil, .seconds(2.6), nil)
    }

    private func commitDelete(_ event: CalendarEvent) async {
        writesInFlight += 1
        defer { writesInFlight -= 1 }
        pendingDeletes[event.id] = nil
        deletedEvents[event.id] = nil
        let scope = deletedScopes.removeValue(forKey: event.id) ?? .single
        let along = deletedAlong.removeValue(forKey: event.id) ?? []
        for id in along.map(\.id) + [event.id] { gone[id] = now }
        do {
            // No source (the accounts are being read again) is a failure, never a quiet success.
            guard let source else { throw MailError("The calendar is still loading. Try again in a moment.") }
            try await source.delete(event, scope: scope)
            for id in along.map(\.id) + [event.id] { gone[id] = now }
            // Occurrences outside the loaded days are gone too; a fetch shows the series as Google now has it.
            if scope != .single { Task { await refresh() } }
        } catch {
            for id in along.map(\.id) + [event.id] { gone[id] = nil }
            events.append(event)
            events += along
            toast(Self.failure("Couldn't delete it", error), nil, .seconds(5), nil)
        }
    }

    /// How far each waiting delete reaches, and the loaded occurrences that left the grid with it, by the deleted event's id.
    private var deletedScopes: [String: SeriesScope] = [:]
    private var deletedAlong: [String: [CalendarEvent]] = [:]

    /// True for an occurrence that a delete still in its Undo time reaches, so a fetch never draws it back.
    private func isHeldBySeriesDelete(_ event: CalendarEvent) -> Bool {
        deletedEvents.contains { id, deleted in
            let scope = deletedScopes[id] ?? .single
            return scope != .single && deleted.reaches(event, scope: scope)
        }
    }

    /// Events deleted here a moment ago, by id, with when. A fetch that was already on its way when the delete landed can
    /// still hold them, so for a minute they are kept off the grid.
    private var gone: [String: Date] = [:]
    static let goneFor: TimeInterval = 60

    private func isGone(_ id: String) -> Bool {
        guard let at = gone[id] else { return false }
        if now.timeIntervalSince(at) > Self.goneFor {
            gone[id] = nil
            return false
        }
        return true
    }

    /// "Couldn't delete it: the reason", without saying "Couldn't" twice when the reason already starts that way.
    static func failure(_ lead: String, _ error: Error) -> String {
        let reason = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.hasPrefix("Couldn't") ? reason : "\(lead): \(reason)"
    }

    /// Undo of an event just made here: removed straight away.
    private func deleteNow(_ event: CalendarEvent) async {
        writesInFlight += 1
        defer { writesInFlight -= 1 }
        events.removeAll { $0.id == event.id }
        if selected?.id == event.id { selected = nil }
        do {
            gone[event.id] = now
            // No source (the accounts are being read again) is a failure, never a quiet success.
            guard let source else { throw MailError("The calendar is still loading. Try again in a moment.") }
            try await source.delete(event)
            gone[event.id] = now
            toast("Taken out of your calendar", nil, .seconds(2.6), nil)
        } catch {
            gone[event.id] = nil
            events.append(event)
            toast(Self.failure("Couldn't undo", error), nil, .seconds(5), nil)
        }
    }

    /// Esc: calls off a drag, else closes the form, else the open event. False when there was nothing to close.
    func escape() -> Bool {
        if sketch != nil || moving != nil {
            sketch = nil
            moving = nil
            cancelledDrag = dragKey
            return true
        }
        if form?.asking != nil { form?.asking = nil; return true }
        if form != nil { discardForm(); return true }
        if selected != nil { selected = nil; return true }
        return false
    }
}

/// Serializes calendar cache writes off the main actor so JSON encoding and file replacement never stall the UI.
private actor CalendarCacheWriter {
    private let cache: CalendarCacheFile

    init(cache: CalendarCacheFile) {
        self.cache = cache
    }

    func save(_ snapshot: CalendarSnapshot) {
        try? cache.save(snapshot)
    }
}

extension Color {
    /// "#aabbcc" as a colour; grey when it cannot be read.
    init(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            self = Color(red: 0.53, green: 0.53, blue: 0.53)
            return
        }
        self = Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
