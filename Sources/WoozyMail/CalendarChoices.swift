// What Settings' calendar choices mean to the calendar: where a week begins (the first day of the week holding a date, and the weekday names a grid writes over its columns, rotated to start there), the span the calendar opens on, and how long a new event runs.
import Foundation
import WoozyMailCore

extension WeekStart {
    /// The start of the Sydney day that begins the week holding `date`. Monday gives what the calendar always did.
    nonisolated func firstDay(of date: Date) -> Date {
        let calendar = LocalTime.calendar
        let day = calendar.startOfDay(for: date)
        // Calendar weekday: 1 is Sunday. How many days the week's first day is behind this one.
        let back = (calendar.component(.weekday, from: day) - firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -back, to: day) ?? day
    }

    /// The weekday names in column order: "Mon" … "Sun", or "Sun" … "Sat".
    var columnNames: [String] { Self.rotated(Words.weekdayShort, from: firstWeekday) }

    /// The one-letter names for a small month, in column order: "M T W T F S S", or "S M T W T F S".
    var columnInitials: [String] { columnNames.map { String($0.prefix(1)) } }

    /// `names` (Sunday first) turned so it begins with weekday number `first` (1 is Sunday).
    private static func rotated(_ names: [String], from first: Int) -> [String] {
        (0..<names.count).map { names[(first - 1 + $0) % names.count] }
    }
}

extension CalendarOpensOn {
    /// The span a fixed choice opens on; nil for "Where you left off".
    var span: CalendarSpan? {
        switch self {
        case .lastUsed: nil
        case .day: .day
        case .week: .week
        case .month: .month
        }
    }
}

extension EventLength {
    /// A fixed choice as a length; nil for "The last length you picked".
    var seconds: TimeInterval? { minutes.map { TimeInterval($0 * 60) } }
}
