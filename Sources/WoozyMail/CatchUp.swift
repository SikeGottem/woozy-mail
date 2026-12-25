// The catch-up pass's rules: which of Today's tasks are from an earlier day and in what order, the day each choice means, the section a move puts a task in, and the quiet words ("From Tue") said about them.
import Foundation
import WoozyMailCore

/// Pure rules, worked out from the list and a clock, so they are tested without a list or a window.
enum CatchUp {
    /// Where the pass can move a task. There is no Done: completion is never inferred, and a task is ticked the normal way.
    enum Choice: Equatable {
        case today
        case tomorrow
        case nextWeek
        case day(String)
        case noDate

        /// The words on its button.
        var label: String {
            switch self {
            case .today: "Today"
            case .tomorrow: "Tomorrow"
            case .nextWeek: "Next week"
            case .day: "Pick a day"
            case .noDate: "No date"
            }
        }
    }

    /// A day that has gone by. A task due earlier today is "late", which is the row's own word, and is not part of the pass.
    static func isEarlier(_ item: TodoItem, today: String) -> Bool {
        guard let due = item.dueDate, isDay(due) else { return false }
        return due < today
    }

    /// The tasks from earlier days, oldest day first, then the earliest time on it, then the list's own order.
    static func earlier(_ items: [TodoItem], today: String) -> [TodoItem] {
        items.enumerated()
            .filter { isEarlier($0.element, today: today) }
            .sorted { a, b in
                let (x, y) = (a.element.dueDate ?? "", b.element.dueDate ?? "")
                if x != y { return x < y }
                let (s, t) = (a.element.dueTime ?? "99:99", b.element.dueTime ?? "99:99")
                if s != t { return s < t }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// The day a choice means, from the clock: next week is a week on, as the Tasks screen's own due menu has it.
    static func day(for choice: Choice, now: Date) -> String? {
        func on(_ offset: Int) -> String { LocalTime.dayString(LocalTime.calendar.date(byAdding: .day, value: offset, to: now) ?? now) }
        switch choice {
        case .today: return on(0)
        case .tomorrow: return on(1)
        case .nextWeek: return on(7)
        case .day(let day): return isDay(day) ? day : nil
        case .noDate: return nil
        }
    }

    /// The section to move it to with its new day, or nil to leave it. A later day takes a task pinned to Today off Today, into
    /// This week, since a pinned task would otherwise stay in Today whatever its date. Today and No date leave it where it is.
    static func section(for day: String?, current: String?, today: String) -> String? {
        guard let day, day > today, current == "today" else { return nil }
        return "this_week"
    }

    /// Moving to today a task whose time has already gone by today drops that time, so it doesn't land as late the moment it moves.
    static func clearsTime(_ item: TodoItem, day: String?, now: Date) -> Bool {
        guard let day, day == LocalTime.dayString(now), let time = item.dueTime else { return false }
        return String(time.prefix(5)) <= clock(now)
    }

    /// "From Tue" within the week gone, else "From 28 Nov"; nil when the day hasn't gone by.
    static func fromWords(_ dueDate: String?, now: Date) -> String? {
        guard let dueDate, isDay(dueDate), dueDate < LocalTime.dayString(now), let date = LocalTime.date(fromDay: dueDate) else { return nil }
        let days = LocalTime.calendar.dateComponents([.day], from: date, to: LocalTime.calendar.startOfDay(for: now)).day ?? 0
        return "From " + (days < 7 ? Words.weekday(date) : Words.dayMonth(date, now: now))
    }

    /// The line above the list: "3 from earlier".
    static func lineWords(_ count: Int) -> String { "\(count) from earlier" }

    /// The note after a move: "Tomorrow: Fernhill proof". Short, so it fits the toast.
    static func movedWords(_ choice: Choice, day: String?, title: String, now: Date) -> String {
        let when: String
        switch choice {
        case .today, .tomorrow, .noDate: when = choice.label
        case .nextWeek, .day:
            when = day.flatMap(LocalTime.date(fromDay:)).map { "\(Words.weekday($0)) \(Words.dayMonth($0, now: now))" } ?? choice.label
        }
        return "\(when): \(short(title))"
    }

    /// A title cut to fit the toast.
    static func short(_ title: String) -> String { title.count > 40 ? String(title.prefix(39)) + "…" : title }

    static func isDay(_ text: String) -> Bool {
        text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// "14:05" on the Sydney clock.
    private static func clock(_ date: Date) -> String {
        let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
