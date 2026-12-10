// What the Home dashboard shows, worked out from plain values with no UI: the date block, the one-sentence summary, the next event's figure, the Needs you cards and their pills, the reading rows (sender and subject, never an ask), today's events, the projects' next steps and loose to-dos, with their caps and empty states.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

/// Everything Home draws, built by `HomeContent.make` from the models' current state. Views only lay it out.
struct HomeContent: Equatable {
    /// A pill at a card's trailing edge: one or two words, filled when it is pressing.
    struct Pill: Equatable {
        var words: String
        var filled: Bool
    }

    /// One email that needs him, as a card in the middle column.
    struct Card: Equatable, Identifiable {
        var id: String
        var title: String
        var meta: String
        var account: MailAccount
        var pill: Pill?
    }

    /// What leads a list row. One language for every list: an event leads with its time, as a schedule does; a project with
    /// a filled square in its colour; an email with a square in its account's colour; a to-do with the app's hollow circle.
    enum Mark: Equatable {
        /// "4 pm", "now" or "All day", in a fixed-width column.
        case time(String)
        case project(ProjectSummary)
        case account(MailAccount)
        case todo
    }

    /// One line in a quiet list: a title, a meta line under it, and what clicking it opens.
    struct Row: Equatable, Identifiable {
        enum Opens: Equatable {
            case email(String)
            /// Calendar on today, with this event open.
            case event(String)
            case project(Int)
            case tasks
        }
        var id: String
        var mark: Mark
        var title: String
        /// Nil when the title says it all.
        var meta: String?
        var opens: Opens
        /// The event running now.
        var now = false
    }

    /// The figure at the bottom of the left column.
    struct Next: Equatable {
        /// "Next", "On now, ends" or "Today".
        var label: String
        /// The start, the end of the one running, or "Clear".
        var figure: String
        /// The event's title, or "Nothing more on."
        var title: String
    }

    /// One active project's state, read from the Tasks side.
    struct ProjectInput: Equatable {
        var project: ProjectSummary
        /// The step in progress, if any.
        var doing: String?
        /// Steps that can start, in tree order.
        var canStart: [String]
    }

    var month: String
    var day: String
    var dateLine: String
    var sentence: String
    var next: Next
    /// Said once, in the sentence; the middle column's heading carries no count.
    var needCount: Int
    var cards: [Card]
    /// Needs-you emails past the cap, said as "2 more".
    var more: Int
    /// "Just for reading" rows, only when nothing needs him.
    var reading: [Row]
    var events: [Row]
    var projects: [Row]
    var todos: [Row]
    /// True when the calendar has nothing for today at all.
    var noEvents: Bool { events.isEmpty }

    static let cardCap = 6
    static let readingCap = 3
    static let eventCap = 5
    static let projectCap = 5
    static let todoCap = 3

    static let monthLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// - Parameters:
    ///   - need: emails under Needs you he has not replied to, in list order.
    ///   - reading: emails just for reading, in list order.
    ///   - drafted: whether an email has a reply waiting.
    ///   - allDay: today's all-day events.
    ///   - coming: today's timed events not yet over, soonest first.
    ///   - projects: active projects with what can move.
    ///   - todos: loose to-dos due today.
    static func make(now: Date, need: [InboxRow], reading: [InboxRow], drafted: (InboxRow) -> Bool,
                     allDay: [CalendarEvent], coming: [CalendarEvent], projects: [ProjectInput], todos: [TodoItem]) -> HomeContent {
        let calendar = LocalTime.calendar
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let month = monthLong[(parts.month ?? 1) - 1]
        let dateLine = "\(Words.weekday(now, long: true)), \(parts.year ?? 0)"

        let cards = need.prefix(cardCap).map { card($0, now: now, drafted: drafted($0)) }
        let canStart = projects.reduce(0) { $0 + $1.canStart.count }
        let sentence = Self.sentence(people: need.count, eventsLeft: coming.count, canStart: canStart)

        var events: [Row] = allDay.map { Row(id: $0.id, mark: .time("All day"), title: $0.title, meta: nil, opens: .event($0.id)) }
        events += coming.map { event in
            let running = event.start <= now && event.end > now
            return Row(id: event.id, mark: .time(running ? "now" : shortClock(event.start)), title: event.title,
                       meta: "Until \(shortClock(event.end))", opens: .event(event.id), now: running)
        }

        let projectRows: [Row] = projects.compactMap { input in
            if let doing = input.doing {
                return Row(id: "project-\(input.project.id)", mark: .project(input.project), title: doing,
                           meta: "\(input.project.name) · Doing now", opens: .project(input.project.id))
            }
            guard let first = input.canStart.first else { return nil }
            let words = input.canStart.count == 1 ? "Can start" : "\(input.canStart.count) can start"
            return Row(id: "project-\(input.project.id)", mark: .project(input.project), title: first,
                       meta: "\(input.project.name) · \(words)", opens: .project(input.project.id))
        }

        let todoRows = todos.prefix(todoCap).map { item in
            Row(id: "todo-\(item.id)", mark: .todo, title: item.title, meta: item.dueTime.flatMap(readableTime).map { "Due \($0)" } ?? "Due today", opens: .tasks)
        }

        return HomeContent(month: month, day: "\(parts.day ?? 1)", dateLine: dateLine, sentence: sentence,
                           next: next(now: now, coming: coming),
                           needCount: need.count,
                           cards: Array(cards), more: max(0, need.count - cardCap),
                           reading: need.isEmpty ? reading.prefix(readingCap).map { readingRow($0, now: now) } : [],
                           events: Array(events.prefix(eventCap)), projects: Array(projectRows.prefix(projectCap)), todos: Array(todoRows))
    }

    /// "3 people need you. 2 events left today. 5 steps can start." Each clause only when true; "Nothing needs you." when all are clear.
    static func sentence(people: Int, eventsLeft: Int, canStart: Int) -> String {
        var clauses: [String] = []
        if people > 0 { clauses.append(people == 1 ? "1 person needs you." : "\(people) people need you.") }
        if eventsLeft > 0 { clauses.append(eventsLeft == 1 ? "1 event left today." : "\(eventsLeft) events left today.") }
        if canStart > 0 { clauses.append(canStart == 1 ? "1 step can start." : "\(canStart) steps can start.") }
        return clauses.isEmpty ? "Nothing needs you." : clauses.joined(separator: " ")
    }

    /// Each word once: the running event ("On now, ends" and its end), else the next one today ("Next" and its start), else
    /// "Today", "Clear" and "Nothing more on."
    static func next(now: Date, coming: [CalendarEvent]) -> Next {
        if let running = coming.first(where: { $0.start <= now && $0.end > now }) {
            return Next(label: "On now, ends", figure: shortClock(running.end), title: running.title)
        }
        if let next = coming.first(where: { $0.start > now }) {
            return Next(label: "Next", figure: shortClock(next.start), title: next.title)
        }
        return Next(label: "Today", figure: "Clear", title: "Nothing more on.")
    }

    /// The trailing pill: the deadline when there is one (filled when today or late), else "Reply drafted", else none.
    static func pill(_ row: InboxRow, now: Date, drafted: Bool) -> Pill? {
        if let deadline = freshBrief(row)?.deadline, let label = deadlineLabel(deadline, now: now) {
            switch label.tone {
            case .late: return Pill(words: "Late", filled: true)
            case .soon where label.short == "Today": return Pill(words: "Due today", filled: true)
            default: return Pill(words: "Due \(label.short)", filled: false)
            }
        }
        return drafted ? Pill(words: "Reply drafted", filled: false) : nil
    }

    static func card(_ row: InboxRow, now: Date, drafted: Bool) -> Card {
        Card(id: row.id, title: freshBrief(row)?.ask ?? row.thread.subject,
             meta: "\(row.senderName) · \(row.account.label) · \(timeLabel(row.thread.lastDate, now: now))",
             account: row.account, pill: pill(row, now: now, drafted: drafted))
    }

    /// An email just for reading (or one he marked as handled): who wrote and the subject, never an ask, which would read as a
    /// job still waiting.
    static func readingRow(_ row: InboxRow, now: Date) -> Row {
        Row(id: row.id, mark: .account(row.account), title: row.senderName,
            meta: "\(row.thread.subject) · \(timeLabel(row.thread.lastDate, now: now))", opens: .email(row.id))
    }
}

/// "2 pm", or "2:30 pm" when it isn't on the hour. Sydney time; "14:00", "14:30" on a 24-hour clock.
func shortClock(_ date: Date) -> String { shortClock(date, style: ClockWords.style) }

func shortClock(_ date: Date, style: ClockStyle) -> String {
    if style == .twentyFourHour { return clockTime(date, style: style) }
    let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
    let hour = parts.hour ?? 0, minute = parts.minute ?? 0
    let twelve = hour % 12 == 0 ? 12 : hour % 12
    let half = hour < 12 ? "am" : "pm"
    return minute == 0 ? "\(twelve) \(half)" : String(format: "%d:%02d %@", twelve, minute, half)
}
