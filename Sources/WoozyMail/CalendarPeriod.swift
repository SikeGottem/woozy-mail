// The stretch of time the calendar shows (a day, three days, a week or a month): where each one starts, how it steps, its days and its title, in Sydney time.
import Foundation
import WoozyMailCore

/// How much of the calendar is on show. Three days stands in for Week in a narrow window, so the columns keep their room.
enum CalendarSpan: String, CaseIterable {
    case day, threeDays, week, month

    /// "Day", "3 days", "Week", "Month", for the picker.
    var label: String {
        switch self {
        case .day: "Day"
        case .threeDays: "3 days"
        case .week: "Week"
        case .month: "Month"
        }
    }

    /// "day", "week", "month", for help text: "Next week (J)".
    var noun: String {
        switch self {
        case .day: "day"
        case .threeDays: "3 days"
        case .week: "week"
        case .month: "month"
        }
    }
}

/// Pure date sums for a period. Every one goes through the Sydney calendar, so a daylight saving change never shifts a day.
enum CalendarPeriod {
    /// Where the period holding `date` begins. A week begins on `weekStart` (Settings' choice; the caller reads it when it acts).
    nonisolated static func start(of span: CalendarSpan, containing date: Date, weekStart: WeekStart = .monday) -> Date {
        let calendar = LocalTime.calendar
        switch span {
        case .day, .threeDays: return calendar.startOfDay(for: date)
        case .week: return weekStart.firstDay(of: date)
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: 1)) ?? calendar.startOfDay(for: date)
        }
    }

    /// The start `n` periods on from `start`.
    nonisolated static func step(_ start: Date, span: CalendarSpan, by n: Int) -> Date {
        let calendar = LocalTime.calendar
        switch span {
        case .day: return calendar.date(byAdding: .day, value: n, to: start) ?? start
        case .threeDays: return calendar.date(byAdding: .day, value: 3 * n, to: start) ?? start
        case .week: return calendar.date(byAdding: .day, value: 7 * n, to: start) ?? start
        case .month: return calendar.date(byAdding: .month, value: n, to: start) ?? start
        }
    }

    /// True for a Saturday or a Sunday in Sydney.
    nonisolated static func isWeekend(_ day: Date) -> Bool {
        let weekday = LocalTime.calendar.component(.weekday, from: day)
        return weekday == 1 || weekday == 7
    }

    /// The days drawn, each at 00:00: one, three, seven, or the 42 days of the month grid, from the week's first day on. A week
    /// without `weekends` is its five weekdays, Monday to Friday, whichever day the week starts on; the month keeps all 42.
    nonisolated static func days(start: Date, span: CalendarSpan, weekStart: WeekStart = .monday, weekends: Bool = true) -> [Date] {
        let calendar = LocalTime.calendar
        let first: Date
        let count: Int
        switch span {
        case .day: first = start; count = 1
        case .threeDays: first = start; count = 3
        case .week: first = start; count = 7
        case .month: first = weekStart.firstDay(of: start); count = 42
        }
        let all = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
        return span == .week && !weekends ? all.filter { !isWeekend($0) } : all
    }

    /// The first moment after the period: the day after its last day, or the 1st of the next month.
    nonisolated static func end(start: Date, span: CalendarSpan) -> Date { step(start, span: span, by: 1) }

    /// True when `date` falls in the period. For a month that is the month itself, not the grid's spill-over days.
    nonisolated static func contains(_ date: Date, start: Date, span: CalendarSpan) -> Bool {
        date >= start && date < end(start: start, span: span)
    }

    /// "Thursday 26 November 2026" for a day, "23 – 29 November 2026" for three days or a week, "November 2026" for a month.
    /// `short` gives the toolbar's label: "Thu 26 Nov", "26 – 28 Nov" and "Nov 2026", with the year on a day or week only
    /// when it is not this year's. A week without `weekends` is titled by the days it draws, "23 – 27 November 2026".
    nonisolated static func title(start: Date, span: CalendarSpan, now: Date, short: Bool = false, weekends: Bool = true) -> String {
        let calendar = LocalTime.calendar
        let a = calendar.dateComponents([.day, .month, .year], from: start)
        let months = short ? Words.monthShort : CalendarModel.monthLong
        let thisYear = calendar.component(.year, from: now)
        func year(_ y: Int?) -> String { short && y == thisYear ? "" : " \(y ?? 0)" }
        switch span {
        case .day:
            return "\(Words.weekday(start, long: !short)) \(a.day ?? 1) \(months[(a.month ?? 1) - 1])\(year(a.year))"
        case .month:
            return "\(months[(a.month ?? 1) - 1]) \(a.year ?? 0)"
        case .threeDays, .week:
            let shown = span == .week && !weekends ? days(start: start, span: .week, weekends: false) : []
            let last = calendar.date(byAdding: .day, value: span == .week ? 6 : 2, to: start) ?? start
            let a = calendar.dateComponents([.day, .month, .year], from: shown.first ?? start)
            let b = calendar.dateComponents([.day, .month, .year], from: shown.last ?? last)
            if a.month == b.month { return "\(a.day ?? 1) – \(b.day ?? 1) \(months[(b.month ?? 1) - 1])\(year(b.year))" }
            return "\(a.day ?? 1) \(Words.monthShort[(a.month ?? 1) - 1]) – \(b.day ?? 1) \(Words.monthShort[(b.month ?? 1) - 1])\(year(b.year))"
        }
    }
}
