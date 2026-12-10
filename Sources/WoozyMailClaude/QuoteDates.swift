// Reads what a deadline quote itself says about its day and time, so the model's date and time are kept only when the quoted words state them.
import Foundation
import WoozyMailCore

/// The day and time words in one deadline quote. A deadline's date must agree with every day word found, and its time with a
/// time word, or they are dropped. Nothing here guesses: a quote with no day word gives no date.
struct QuoteDates {
    enum Anchor: Equatable {
        /// "2026-12-04", "4 December", "Dec 4th, 2026". Year nil when the quote gives none.
        case day(year: Int?, month: Int, day: Int)
        /// "4/12" or "4/12/26": day/month as written in Australia, or month/day as an American sender would.
        case slash(first: Int, second: Int, year: Int?)
        /// "the 4th": a day of the month, soon after the message.
        case ordinal(Int)
        /// Calendar weekday, 1 is Sunday.
        case weekday(Int)
        /// Days after the message that holds the quote: today and tonight 0, tomorrow 1.
        case relative(Int)
    }

    var anchors: [Anchor] = []
    /// "HH:MM" for every time the quote names.
    var times: Set<String> = []

    /// True when the quote names a day at all.
    var namesDay: Bool { !anchors.isEmpty }

    /// A weekday or "the 4th" alone may point at most this many days past the message that holds the quote.
    static let weekdayReach = 13
    static let ordinalReach = 62

    init(_ quote: String) {
        let text = quote.lowercased()
        var anchors: [Anchor] = []
        var times: Set<String> = []
        /// Words already read, per kind, so "4th December" is one day and not also "the 4th", and "5:30 pm" is not also 05:30.
        var used: [String: [NSRange]] = [:]

        func each(_ regex: NSRegularExpression, _ kind: String, _ body: (NSTextCheckingResult) -> Void) {
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            where !(used[kind] ?? []).contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
                used[kind, default: []].append(match.range)
                body(match)
            }
        }
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
            guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        func number(_ match: NSTextCheckingResult, _ index: Int) -> Int? { group(match, index).flatMap { Int($0) } }
        func year(_ match: NSTextCheckingResult, _ index: Int) -> Int? {
            guard let value = number(match, index) else { return nil }
            return value < 100 ? 2000 + value : value
        }

        // Times first, so "5:30 pm" is never also read as a 24-hour 05:30.
        each(Self.meridiemTime, "time") { match in
            guard let hour = number(match, 1), (1 ... 12).contains(hour) else { return }
            let minute = number(match, 2) ?? 0
            guard minute < 60 else { return }
            let pm = group(match, 3)?.hasPrefix("p") == true
            times.insert(String(format: "%02d:%02d", (hour % 12) + (pm ? 12 : 0), minute))
        }
        each(Self.clockTime, "time") { match in
            guard let hour = number(match, 1), let minute = number(match, 2) else { return }
            times.insert(String(format: "%02d:%02d", hour, minute))
        }
        each(Self.namedTime, "time") { match in
            times.insert(group(match, 1) == "midnight" ? "00:00" : "12:00")
        }

        each(Self.iso, "day") { match in
            guard let y = number(match, 1), let m = number(match, 2), let d = number(match, 3) else { return }
            anchors.append(.day(year: y, month: m, day: d))
        }
        each(Self.slash, "day") { match in
            guard let a = number(match, 1), let b = number(match, 2) else { return }
            anchors.append(.slash(first: a, second: b, year: year(match, 3)))
        }
        each(Self.dayThenMonth, "day") { match in
            guard let d = number(match, 1), let m = group(match, 2).flatMap(Self.month) else { return }
            anchors.append(.day(year: year(match, 3), month: m, day: d))
        }
        each(Self.monthThenDay, "day") { match in
            guard let m = group(match, 1).flatMap(Self.month), let d = number(match, 2) else { return }
            anchors.append(.day(year: year(match, 3), month: m, day: d))
        }
        each(Self.ordinalDay, "day") { match in
            if let d = number(match, 1) { anchors.append(.ordinal(d)) }
        }
        // "sat", "sun" and "wed" are everyday words, so they count only right next to a day number.
        each(Self.shortWeekdayBeforeNumber, "weekday") { match in
            if let w = group(match, 1).flatMap(Self.weekday) { anchors.append(.weekday(w)) }
        }
        each(Self.shortWeekdayAfterNumber, "weekday") { match in
            if let w = group(match, 1).flatMap(Self.weekday) { anchors.append(.weekday(w)) }
        }
        each(Self.weekdayWord, "weekday") { match in
            if let w = group(match, 1).flatMap(Self.weekday) { anchors.append(.weekday(w)) }
        }
        each(Self.relativeWord, "relative") { match in
            anchors.append(.relative(group(match, 1) == "tomorrow" ? 1 : 0))
        }
        self.anchors = anchors
        self.times = times
    }

    /// True when `date` (a Sydney day) is what every day word in the quote says, read from `written`, the Sydney day of the
    /// message that holds the quote.
    func agrees(with date: Date, written: Date) -> Bool {
        guard namesDay else { return false }
        let calendar = LocalTime.calendar
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let y = parts.year, let m = parts.month, let d = parts.day, let w = parts.weekday else { return false }
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: written), to: calendar.startOfDay(for: date)).day ?? .max
        let hasFullDay = anchors.contains { anchor in
            switch anchor {
            case .day, .slash: return true
            default: return false
            }
        }
        return anchors.allSatisfy { anchor in
            switch anchor {
            case .day(let year, let month, let day):
                return month == m && day == d && (year == nil || year == y)
            case .slash(let first, let second, let year):
                return ((first == d && second == m) || (first == m && second == d)) && (year == nil || year == y)
            case .ordinal(let day):
                return day == d && (hasFullDay || (-1 ... Self.ordinalReach).contains(offset))
            case .weekday(let weekday):
                return weekday == w && (hasFullDay || (-1 ... Self.weekdayReach).contains(offset))
            case .relative(let days):
                return offset == days
            }
        }
    }

    // MARK: Patterns

    private static let monthNames: [(String, Int)] = [
        ("january", 1), ("february", 2), ("march", 3), ("april", 4), ("may", 5), ("june", 6), ("july", 7), ("august", 8),
        ("september", 9), ("october", 10), ("november", 11), ("december", 12),
        ("sept", 9), ("jan", 1), ("feb", 2), ("mar", 3), ("apr", 4), ("jun", 6), ("jul", 7), ("aug", 8), ("sep", 9),
        ("oct", 10), ("nov", 11), ("dec", 12),
    ]
    private static let weekdayNames: [(String, Int)] = [
        ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6), ("saturday", 7),
        ("tues", 3), ("tue", 3), ("thurs", 5), ("thur", 5), ("thu", 5), ("weds", 4), ("mon", 2), ("fri", 6),
        ("sat", 7), ("sun", 1), ("wed", 4),
    ]

    static func month(_ word: String) -> Int? { monthNames.first { $0.0 == word.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }?.1 }
    static func weekday(_ word: String) -> Int? { weekdayNames.first { $0.0 == word.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }?.1 }

    private static let months = monthNames.map(\.0).joined(separator: "|")
    private static let ordinal = #"(?:st|nd|rd|th)?"#

    static let meridiemTime = Text.regex(#"\b(\d{1,2})(?:[:.](\d{2}))?\s?(a\.?m\.?|p\.?m\.?)(?![a-z])"#)
    static let clockTime = Text.regex(#"\b([01]?\d|2[0-3]):([0-5]\d)\b"#)
    static let namedTime = Text.regex(#"\b(noon|midday|midnight)\b"#)
    static let iso = Text.regex(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#)
    static let slash = Text.regex(#"\b(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?\b"#)
    static let dayThenMonth = Text.regex(#"\b(\d{1,2})"# + ordinal + #"(?:\s+of)?\s+("# + months + #")\b\.?(?:,?\s+(\d{4})\b)?"#)
    static let monthThenDay = Text.regex(#"\b("# + months + #")\b\.?\s+(\d{1,2})"# + ordinal + #"\b(?:,?\s+(\d{4})\b)?"#)
    /// "the 4th", but not "the 2nd round" or "1st draft": an ordinal followed by another word is not a day.
    static let ordinalDay = Text.regex(#"\b(\d{1,2})(?:st|nd|rd|th)\b(?!\s+(?!(?:of|at|by|before|on|and|or|please|latest)\b)[a-z])"#)
    static let shortWeekdayBeforeNumber = Text.regex(#"\b(sat|sun|wed)\b\.?,?\s+\d{1,2}"# + ordinal + #"\b"#)
    static let shortWeekdayAfterNumber = Text.regex(#"\b\d{1,2}"# + ordinal + #"\s+(sat|sun|wed)\b"#)
    static let weekdayWord = Text.regex(#"\b(sunday|monday|tuesday|wednesday|thursday|friday|saturday|tues|tue|thurs|thur|thu|weds|mon|fri)\b"#)
    static let relativeWord = Text.regex(#"\b(today|tonight|tomorrow)\b"#)
}
