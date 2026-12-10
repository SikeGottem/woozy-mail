// Reads the ISO 8601 dates event pages give, turns them into an Australia/Sydney day and time, and writes the start the way a person would read it.
import Foundation
import WoozyMailCore

/// A moment as the calendar wants it: the Sydney day and, unless it is all-day, the Sydney time.
struct SydneyMoment: Hashable, Sendable {
    /// "YYYY-MM-DD".
    var day: String
    /// "HH:MM" 24-hour, nil for a date with no time.
    var time: String?
}

enum EventDates {
    private static let pattern = try! NSRegularExpression(pattern:
        #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,]\d{1,9})?)?\s*(Z|z|[+-]\d{2}(?::?\d{2})?)?)?$"#)

    private static var gmt: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar
    }

    /// "2026-12-01" is all-day. "2026-12-01T10:30" with no offset is taken as written. "2026-11-30T23:30:00Z" or one with
    /// "+10:00" is a real instant and becomes the Sydney day and time it falls on, with daylight saving applied. Nil for
    /// anything else, including dates that do not exist.
    static func parse(_ raw: String) -> SydneyMoment? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 40,
              let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
        func part(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        guard let year = part(1).flatMap(Int.init), let month = part(2).flatMap(Int.init), let day = part(3).flatMap(Int.init),
              (1900...2200).contains(year) else { return nil }
        let hour = part(4).flatMap(Int.init), minute = part(5).flatMap(Int.init)
        let second = part(6).flatMap(Int.init) ?? 0
        if let hour, let minute { guard hour <= 23, minute <= 59, second <= 59 else { return nil } }

        // Building the moment in GMT and reading it back rejects dates such as 31 June.
        let calendar = gmt
        let wanted = DateComponents(year: year, month: month, day: day, hour: hour ?? 12, minute: minute ?? 0, second: second)
        guard let written = calendar.date(from: wanted) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: written)
        guard back.year == year, back.month == month, back.day == day else { return nil }

        let dayString = String(format: "%04d-%02d-%02d", year, month, day)
        guard let hour, let minute else { return SydneyMoment(day: dayString, time: nil) }
        guard let zone = part(7) else { return SydneyMoment(day: dayString, time: hhmm(hour, minute)) }
        guard let offset = offsetSeconds(zone) else { return nil }
        let instant = written.addingTimeInterval(TimeInterval(-offset))
        let sydney = LocalTime.calendar.dateComponents([.hour, .minute], from: instant)
        return SydneyMoment(day: LocalTime.dayString(instant), time: hhmm(sydney.hour ?? 0, sydney.minute ?? 0))
    }

    /// "Z", "+11:00", "+1100" or "+11" as seconds east of UTC.
    private static func offsetSeconds(_ zone: String) -> Int? {
        if zone == "Z" || zone == "z" { return 0 }
        let sign = zone.hasPrefix("-") ? -1 : 1
        let digits = zone.dropFirst().filter(\.isNumber)
        guard let hours = Int(digits.prefix(2)) else { return nil }
        let minutes = digits.count > 2 ? Int(digits.dropFirst(2)) ?? 0 : 0
        guard hours <= 14, minutes <= 59 else { return nil }
        return sign * (hours * 3600 + minutes * 60)
    }

    private static func hhmm(_ hour: Int, _ minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }

    private static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                                 "October", "November", "December"]

    /// "Tuesday 1 December 2026, 10:30 am", or without the time for an all-day event. Spelled out in English by hand so the
    /// words never depend on the Mac's language settings.
    static func quote(_ moment: SydneyMoment) -> String {
        let bits = moment.day.split(separator: "-").compactMap { Int($0) }
        guard bits.count == 3, (1...12).contains(bits[1]), let midnight = LocalTime.date(fromDay: moment.day) else { return moment.day }
        // Noon of the day, so a daylight saving change at midnight can never shift the weekday.
        let noon = midnight.addingTimeInterval(12 * 3600)
        let weekday = LocalTime.calendar.component(.weekday, from: noon)
        var text = "\(weekdays[(weekday - 1) % 7]) \(bits[2]) \(months[bits[1] - 1]) \(bits[0])"
        if let time = moment.time {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 {
                let hour = parts[0] % 12 == 0 ? 12 : parts[0] % 12
                text += ", \(hour):\(String(format: "%02d", parts[1])) \(parts[0] < 12 ? "am" : "pm")"
            }
        }
        return text
    }
}
