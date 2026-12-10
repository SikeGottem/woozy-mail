// Mail and calendar on one screen: what the strip of a day beside the open email shows, and when an email stays beside the week.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension AppModel {
    /// True while the open email is drawn beside the week, with the calendar in use.
    var emailBesideShown: Bool { oneScreen && mode == .calendar && emailBeside && openKey != nil }

    /// True while there is an email on screen to act on: the mail side, or the one beside the week.
    var mailInUse: Bool { mode == .mail || emailBesideShown }

    /// The event the open email states that is not in the calendar yet. The strip shows where it would go.
    var openSuggestion: BriefEvent? {
        guard mailInUse, !compose.isOpen, let row = openRow, row.event == nil, !hiddenKeys.contains(row.id) else { return nil }
        return event(for: row)
    }

    /// The day the strip beside the email shows: the day the open email's event is on (stated, or already added), else today.
    var stripDay: Date {
        let today = LocalTime.calendar.startOfDay(for: now)
        guard !compose.isOpen, let row = openRow else { return today }
        if let stated = openSuggestion, let day = LocalTime.date(fromDay: stated.date) { return day }
        if let added = row.event, let match = calendar.events.first(where: { $0.eventID == added.created.id }) {
            return LocalTime.calendar.startOfDay(for: match.start)
        }
        return today
    }

    /// Where the stated event would sit on its day, or nil when it gives no time (an all-day event) or cannot be read.
    var suggestionSpan: (start: Date, end: Date)? {
        guard let stated = openSuggestion, let day = LocalTime.date(fromDay: stated.date), let time = stated.time,
              let start = CalendarModel.time(time, on: day) else { return nil }
        let end = stated.endTime.flatMap { CalendarModel.time($0, on: day) }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(calendar.statedEventLength)
        return (start, end)
    }

    /// The hour at the top of the strip's grid on today: a little before now.
    var stripOpeningHourToday: Double { max(0, CalendarModel.wallHours(of: now, on: LocalTime.calendar.startOfDay(for: now)) - 1.5) }

    /// Hours of the strip's grid that are surely in view at the default window, with today's tasks under it. An event that starts
    /// within them is already drawn, so the line over the grid does not name it again.
    static let stripSureHours: Double = 5

    /// One line for the top of the strip: whether the stated event fits, else what is next today, else that the day is clear.
    /// Empty when it would only name what the grid right under it already shows ('Now:', or 'Next:' within the hours in view).
    var stripLine: String {
        if let stated = openSuggestion {
            if let fits = calendar.availability(for: stated) { return fits }
            if case .failed = calendar.status { return Words.calendarNotLoaded }
            return stated.time == nil ? "All day" : "Not loaded this far ahead"
        }
        let day = stripDay
        // Never "Nothing on" for a day nothing was loaded for: a failed fetch or a day outside what is loaded says so.
        if calendar.isNotLoaded(day), !calendar.isLoaded(day) { return Words.calendarNotLoaded }
        if !calendar.isLoaded(day) { return "Getting your calendar…" }
        let today = LocalTime.calendar.startOfDay(for: now)
        let timed = calendar.timed(on: day).map(\.event).filter { $0.myResponse != "declined" }
        if day == today {
            if timed.contains(where: { $0.start <= now && $0.end > now }) { return "" }
            if let next = timed.first(where: { $0.start > now }) {
                let shown = CalendarModel.wallHours(of: next.start, on: day) < stripOpeningHourToday + Self.stripSureHours
                return shown ? "" : "Next: \(next.title), \(clockTime(next.start))"
            }
            return timed.isEmpty && calendar.allDay(on: day).isEmpty ? "Nothing on today" : "Nothing more today"
        }
        let count = timed.count + calendar.allDay(on: day).count
        return count == 0 ? "Nothing on" : (count == 1 ? "1 event" : "\(count) events")
    }

    /// People whose mail needs you, for the calendar's left column: who and what, newest first.
    var needsYouBeside: [InboxRow] { allGroups.need.filter { $0.link?.done != true } }
}

extension AppModel {
    /// A click on the strip: the calendar takes the screen, on the day the strip was showing.
    func openCalendar(on day: Date) {
        guard calendarIsOn else { return }
        let came = cameFromOpenEmail
        show(.calendar)
        // An email that came along beside the week has already put the calendar on its day.
        if !emailBeside, !calendar.isDrawn(LocalTime.calendar.startOfDay(for: day)) { calendar.show(day) }
        if came { emailBeside = true }
    }

    /// True while an email is open next to the strip: the calendar opens with that email beside the week, whether or not the
    /// email states a time.
    private var cameFromOpenEmail: Bool { mode == .mail && oneScreen && openKey != nil && !compose.isOpen }

    /// A click on an event in the strip: the calendar takes the screen with that event open.
    func openCalendar(showing event: CalendarEvent) {
        guard calendarIsOn else { return }
        let came = cameFromOpenEmail
        show(.calendar)
        if came { emailBeside = true }
        if !calendar.isDrawn(LocalTime.calendar.startOfDay(for: event.start)) { calendar.show(event.start) }
        calendar.open(event, toggle: false)
    }
}
