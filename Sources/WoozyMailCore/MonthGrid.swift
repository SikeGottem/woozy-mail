// The month maths for the date card's calendar: the weeks of a month as Sydney days, from the week's first day (Monday unless asked), always six rows so paging never changes the height.
import Foundation

/// One cell of a month grid.
public struct MonthDay: Hashable, Sendable {
    /// "YYYY-MM-DD", a Sydney day.
    public var day: String
    /// The day of the month, 1 to 31.
    public var number: Int
    /// False for the days of the months either side that fill the first and last rows.
    public var inMonth: Bool
    public init(day: String, number: Int, inMonth: Bool) { self.day = day; self.number = number; self.inMonth = inMonth }
}

public enum MonthGrid {
    /// Six weeks of seven days for the month that holds `date`, each week beginning on `firstWeekday` (`Calendar`'s numbering: 1 is
    /// Sunday, 2 Monday, 7 Saturday). Days before the 1st and after the last belong to the months either side (`inMonth` false).
    public static func weeks(containing date: Date, firstWeekday: Int = 2, calendar: Calendar = LocalTime.calendar) -> [[MonthDay]] {
        let first = firstOfMonth(date, calendar: calendar)
        let lead = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        let month = calendar.component(.month, from: first)
        let start = calendar.date(byAdding: .day, value: -lead, to: first) ?? first
        return (0..<6).map { week in
            (0..<7).map { column in
                let date = calendar.date(byAdding: .day, value: week * 7 + column, to: start) ?? start
                return MonthDay(day: LocalTime.dayString(date), number: calendar.component(.day, from: date),
                                inMonth: calendar.component(.month, from: date) == month)
            }
        }
    }

    /// The first day of the month that holds `date`.
    public static func firstOfMonth(_ date: Date, calendar: Calendar = LocalTime.calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    /// The first day of the month `months` away from the one holding `date`.
    public static func month(_ months: Int, from date: Date, calendar: Calendar = LocalTime.calendar) -> Date {
        calendar.date(byAdding: .month, value: months, to: firstOfMonth(date, calendar: calendar)) ?? date
    }
}
