// Computes open time slots across visible calendars and formats them as plain, copy-ready availability for replies and the clipboard.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

/// Pure availability calculator and formatter. Never sends anything; only turns loaded calendar events into clean text.
enum FreeTimes {
    struct Slot: Equatable, Sendable {
        var start: Date
        var end: Date
    }

    struct DaySlots: Equatable, Sendable {
        var day: Date
        var slots: [Slot]
    }

    /// Presets offered in Reply, Compose, Calendar and ⌘K.
    enum RangeChoice: String, CaseIterable, Equatable, Sendable {
        case nextThreeWorkdays
        case todayAndTomorrow
        case thisWeek
        case nextWeek

        var title: String {
            switch self {
            case .nextThreeWorkdays: "Next 3 workdays"
            case .todayAndTomorrow: "Today and tomorrow"
            case .thisWeek: "Rest of this week"
            case .nextWeek: "Next week"
            }
        }

        var shortTitle: String {
            switch self {
            case .nextThreeWorkdays: "next 3 workdays"
            case .todayAndTomorrow: "today and tomorrow"
            case .thisWeek: "rest of this week"
            case .nextWeek: "next week"
            }
        }
    }

    /// The exact days a range choice inspects, starting at local midnight for each day.
    static func days(
        for choice: RangeChoice,
        now: Date,
        weekStart: WeekStart = .monday,
        includeWeekends: Bool = false,
        calendar: Calendar = LocalTime.calendar
    ) -> [Date] {
        let today = calendar.startOfDay(for: now)
        func isWeekend(_ d: Date) -> Bool {
            let wd = calendar.component(.weekday, from: d)
            return wd == 1 || wd == 7
        }

        switch choice {
        case .todayAndTomorrow:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            return [today, tomorrow]

        case .nextThreeWorkdays:
            var out: [Date] = []
            var offset = 0
            while out.count < 3 && offset < 14 {
                if let candidate = calendar.date(byAdding: .day, value: offset, to: today), !isWeekend(candidate) {
                    out.append(candidate)
                }
                offset += 1
            }
            return out

        case .thisWeek:
            let startOfWeek = weekStart.firstDay(of: today)
            var out: [Date] = []
            for offset in 0..<7 {
                if let candidate = calendar.date(byAdding: .day, value: offset, to: startOfWeek), candidate >= today {
                    if includeWeekends || !isWeekend(candidate) {
                        out.append(candidate)
                    }
                }
            }
            // If today is already on the weekend when weekends are off, show next week's workdays instead of an empty set.
            if out.isEmpty {
                return days(for: .nextWeek, now: now, weekStart: weekStart, includeWeekends: includeWeekends, calendar: calendar)
            }
            return out

        case .nextWeek:
            let startOfThisWeek = weekStart.firstDay(of: today)
            let startOfNextWeek = calendar.date(byAdding: .day, value: 7, to: startOfThisWeek) ?? today
            var out: [Date] = []
            for offset in 0..<7 {
                if let candidate = calendar.date(byAdding: .day, value: offset, to: startOfNextWeek) {
                    if includeWeekends || !isWeekend(candidate) {
                        out.append(candidate)
                    }
                }
            }
            return out
        }
    }

    /// Computes free slots per day across `events`, ignoring free/declined items, applying `bufferMinutes` around timed busy
    /// events, and dropping slots shorter than `minSlotMinutes`.
    static func compute(
        events: [CalendarEvent],
        days: [Date],
        now: Date,
        workStartHour: Int = 9,
        workEndHour: Int = 17,
        workEndMinute: Int = 30,
        bufferMinutes: Int = 15,
        minSlotMinutes: Int = 30,
        calendar: Calendar = LocalTime.calendar
    ) -> [DaySlots] {
        let buffer = TimeInterval(max(0, bufferMinutes) * 60)
        let minDuration = TimeInterval(max(5, minSlotMinutes) * 60)
        let today = calendar.startOfDay(for: now)
        let earliestToday = roundUpToQuarterHour(now.addingTimeInterval(15 * 60))

        // Only busy, non-declined events block availability.
        let blocking = events.filter { !$0.isFree && $0.myResponse != "declined" }

        var result: [DaySlots] = []
        for day in days {
            let dayStart = calendar.startOfDay(for: day)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }

            // If an all-day busy event covers this day, skip it entirely.
            let blockedAllDay = blocking.contains { event in
                event.isAllDay && event.start < nextDay && event.end > dayStart
            }
            if blockedAllDay { continue }

            guard var windowStart = calendar.date(bySettingHour: workStartHour, minute: 0, second: 0, of: dayStart),
                  let windowEnd = calendar.date(bySettingHour: workEndHour, minute: workEndMinute, second: 0, of: dayStart),
                  windowEnd > windowStart
            else { continue }

            if dayStart == today {
                windowStart = max(windowStart, earliestToday)
                if windowStart >= windowEnd { continue }
            }

            // Collect buffered busy intervals intersecting this day's work window.
            var busy: [(Date, Date)] = []
            for event in blocking where !event.isAllDay {
                let s = max(windowStart, event.start.addingTimeInterval(-buffer))
                let e = min(windowEnd, event.end.addingTimeInterval(buffer))
                if e > s { busy.append((s, e)) }
            }
            busy.sort { $0.0 < $1.0 }

            // Merge overlapping busy intervals.
            var merged: [(Date, Date)] = []
            for interval in busy {
                if let last = merged.last, interval.0 <= last.1 {
                    merged[merged.count - 1].1 = max(last.1, interval.1)
                } else {
                    merged.append(interval)
                }
            }

            // Subtract busy intervals from [windowStart, windowEnd].
            var free: [Slot] = []
            var cursor = windowStart
            for interval in merged {
                if interval.0 > cursor && interval.0.timeIntervalSince(cursor) >= minDuration {
                    free.append(Slot(start: cursor, end: interval.0))
                }
                cursor = max(cursor, interval.1)
            }
            if windowEnd > cursor && windowEnd.timeIntervalSince(cursor) >= minDuration {
                free.append(Slot(start: cursor, end: windowEnd))
            }

            if !free.isEmpty {
                result.append(DaySlots(day: dayStart, slots: free))
            }
        }
        return result
    }

    /// Formats computed slots into clean, human-ready plain text. Returns nil when there are no free slots.
    static func format(
        _ days: [DaySlots],
        now: Date,
        localZone: TimeZone = LocalTime.timeZone,
        secondZone: TimeZone? = nil,
        clock: ClockStyle = ClockWords.style
    ) -> String? {
        guard !days.isEmpty else { return nil }
        let refDate = days.first?.day ?? now
        let localAbbr = SecondTimeZone.abbreviation(for: localZone, at: refDate)
        let activeSecond = secondZone.flatMap { $0.identifier == localZone.identifier ? nil : $0 }

        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localZone
        localCal.locale = Locale(identifier: "en_AU")

        var lines: [String] = []
        if let activeSecond {
            let secondAbbr = SecondTimeZone.abbreviation(for: activeSecond, at: refDate)
            lines.append("I'm free (\(localAbbr) / \(secondAbbr)):")
        } else {
            lines.append("I'm free (\(localAbbr)):")
        }

        var otherCal: Calendar?
        if let activeSecond {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = activeSecond
            cal.locale = Locale(identifier: "en_AU")
            otherCal = cal
        }

        for entry in days {
            let dayLabel = formatDay(entry.day, calendar: localCal)
            let localYMD = localCal.dateComponents([.year, .month, .day], from: entry.day)
            let slotStrings = entry.slots.map { slot -> String in
                let localRange = formatRange(slot.start, slot.end, zone: localZone, clock: clock)
                if let activeSecond, let otherCal {
                    let slotLocalAbbr = SecondTimeZone.abbreviation(for: localZone, at: slot.start)
                    let otherRange = formatRange(slot.start, slot.end, zone: activeSecond, clock: clock)
                    let otherAbbr = SecondTimeZone.abbreviation(for: activeSecond, at: slot.start)
                    let otherYMD = otherCal.dateComponents([.year, .month, .day], from: slot.start)
                    if otherYMD != localYMD {
                        let otherDay = formatDay(slot.start, calendar: otherCal)
                        return "\(localRange) \(slotLocalAbbr) (\(otherDay) \(otherRange) \(otherAbbr))"
                    }
                    return "\(localRange) \(slotLocalAbbr) (\(otherRange) \(otherAbbr))"
                }
                return localRange
            }
            lines.append("- \(dayLabel): \(slotStrings.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }

    private static func roundUpToQuarterHour(_ date: Date) -> Date {
        let step: TimeInterval = 15 * 60
        let t = date.timeIntervalSince1970
        let rounded = ceil(t / step) * step
        return Date(timeIntervalSince1970: rounded)
    }

    private static func formatDay(_ day: Date, calendar: Calendar) -> String {
        let wd = calendar.component(.weekday, from: day)
        let d = calendar.component(.day, from: day)
        let m = calendar.component(.month, from: day)
        let weekday = Words.weekdayShort[(wd - 1 + 7) % 7]
        let month = Words.monthShort[(m - 1 + 12) % 12]
        return "\(weekday) \(d) \(month)"
    }

    private static func formatRange(_ start: Date, _ end: Date, zone: TimeZone, clock: ClockStyle) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let s = cal.dateComponents([.hour, .minute], from: start)
        let e = cal.dateComponents([.hour, .minute], from: end)
        let sh = s.hour ?? 0, sm = s.minute ?? 0
        let eh = e.hour ?? 0, em = e.minute ?? 0

        switch clock {
        case .twentyFourHour:
            return String(format: "%02d:%02d–%02d:%02d", sh, sm, eh, em)
        case .twelveHour:
            let sMeridiem = sh < 12 ? "am" : "pm"
            let eMeridiem = eh < 12 ? "am" : "pm"
            let startText = format12(hour: sh, minute: sm, includeMeridiem: sMeridiem != eMeridiem)
            let endText = format12(hour: eh, minute: em, includeMeridiem: true)
            return "\(startText)–\(endText)"
        }
    }

    private static func format12(hour: Int, minute: Int, includeMeridiem: Bool) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        let m = minute == 0 ? "" : String(format: ":%02d", minute)
        let suffix = includeMeridiem ? (hour < 12 ? "am" : "pm") : ""
        return "\(h)\(m)\(suffix)"
    }
}
