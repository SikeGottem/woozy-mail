// Due-date rules: reads a date or repeat phrase out of typed text (forgiving typos, never guessing), says a due date in plain words, and decides what the Today and Later lanes show.
import Foundation

// MARK: - Parsing typed text

/// What the capture field's text means. With no date, `title` is the text exactly as typed.
public struct ParsedDue: Equatable, Sendable {
    public var title: String
    /// "yyyy-MM-dd".
    public var dueDate: String?
    /// "HH:mm" on a 24-hour clock. Only ever set alongside a date.
    public var dueTime: String?
    /// The stored repeat rule ("weekly_mon"), only ever set alongside the first due date.
    public var recurring: String?

    public init(title: String, dueDate: String? = nil, dueTime: String? = nil, recurring: String? = nil) {
        self.title = title
        self.dueDate = dueDate
        self.dueTime = dueTime
        self.recurring = recurring
    }

    /// "Repeats every Monday", when there's a repeat.
    public var repeatWords: String? { repeatLabel(recurring, anchor: dueDate) }
}

/// The calendar every due date is worked out on.
public func sydneyCalendar() -> Calendar {
    Formatters.gregorian(TodoDatabase.timeZone)
}

/// Finds a date phrase at the end of the text, or directly after "due" or "by", and takes it out of the title.
/// Anything unsure, impossible, or that would leave no real title returns the text as typed with no date.
public func parseDueText(_ raw: String, now: Date, calendar: Calendar = sydneyCalendar()) -> ParsedDue {
    let plain = ParsedDue(title: raw)
    let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
    guard tokens.count >= 2 else { return plain }
    let parser = DuePhraseParser(tokens: tokens, now: now, calendar: calendar)
    if let repeating = parser.findRepeat() {
        let left = Array(tokens[..<repeating.start]) + Array(tokens[repeating.end...])
        let title = left.joined(separator: " ").trimmingCharacters(in: DuePhraseParser.titleEdges)
        guard title.count >= 2, title.contains(where: { $0.isLetter || $0.isNumber }) else { return plain }
        // A separate date as well: which one decides the first due date isn't knowable.
        if DuePhraseParser(tokens: left, now: now, calendar: calendar).find() != nil { return plain }
        return ParsedDue(title: title, dueDate: repeating.first, dueTime: repeating.time, recurring: repeating.rule.stored)
    }
    guard let match = parser.find() else { return plain }

    let left = Array(tokens[..<match.start]) + Array(tokens[match.end...])
    let title = left.joined(separator: " ").trimmingCharacters(in: DuePhraseParser.titleEdges)
    guard title.count >= 2, title.contains(where: { $0.isLetter || $0.isNumber }) else { return plain }
    // A second date still in the words: which one he meant isn't knowable.
    if DuePhraseParser(tokens: left, now: now, calendar: calendar).find() != nil { return plain }
    return ParsedDue(title: title, dueDate: match.date, dueTime: match.time)
}

private struct DuePhraseMatch {
    var start: Int
    var end: Int
    var date: String
    var time: String?
}

private struct DuePhraseParser {
    static let titleEdges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-\u{2013}\u{2014}"))
    private static let tokenEdges = CharacterSet(charactersIn: ",.!;:()")
    private static let leadIns: Set<String> = ["for", "by", "on", "due", "before"]
    private static let weekdays: [String: Int] = [
        "sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3, "wednesday": 4, "wed": 4, "weds": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "friday": 6, "fri": 6, "saturday": 7, "sat": 7,
    ]
    private static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5, "june": 6, "jun": 6,
        "july": 7, "jul": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9, "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12,
    ]
    private static let today: Set<String> = ["today"]
    private static let tonight: Set<String> = ["tonight", "tonite"]
    private static let tomorrow: Set<String> = ["tomorrow", "tmrw", "tmr", "tmoz", "tomoz", "2moro", "2morrow"]
    /// A word right before a bare date that makes it part of the title, not a due date: "from monday", "every sat", "Black Friday", "the 8/11".
    private static let binders: Set<String> = [
        "from", "since", "after", "until", "till", "last", "every", "each", "about", "re", "of", "at", "to", "with",
        "the", "a", "an", "page", "step", "part", "chapter", "version", "room", "week", "black", "good", "cyber", "easter", "ash", "palm", "holy", "super",
    ]
    /// Short forms that are also words: "some sun", "I sat", "they wed". Only these words make that reading more likely than a day.
    private static let everydayShortForms: Set<String> = ["sun", "sat", "wed", "mar", "may"]
    private static let everydayLeadWords: Set<String> = ["some", "more", "no", "my", "your", "our", "their", "his", "her", "its", "i", "he", "she", "they", "we", "was", "were", "had", "got"]

    let tokens: [String]
    let words: [String]
    let now: Date
    let calendar: Calendar

    init(tokens: [String], now: Date, calendar: Calendar) {
        self.tokens = tokens
        self.words = tokens.map { Keywords.normalize($0.lowercased().trimmingCharacters(in: Self.tokenEdges)) }
        self.now = now
        self.calendar = calendar
    }

    func find() -> DuePhraseMatch? {
        // At the end: the longest phrase that reaches it.
        for start in tokens.indices {
            guard let match = phrase(at: start), match.end == tokens.count else { continue }
            return match
        }
        // Inside the title, only straight after "due" or "by".
        for start in tokens.indices where words[start] == "due" || words[start] == "by" {
            if let match = phrase(at: start), match.end < tokens.count { return match }
        }
        return nil
    }

    private func phrase(at start: Int) -> DuePhraseMatch? {
        var index = start
        while index < words.count, index - start < 2, Self.leadIns.contains(words[index]) { index += 1 }
        let hasLeadIn = index > start
        if !hasLeadIn, start > 0, bindsToTitle(start) { return nil }

        // Date, then time: "sat at 5pm".
        if let day = date(at: index) {
            var end = day.end
            var time: String?
            if let found = clock(at: end) {
                time = found.time
                end = found.end
            }
            if day.night, let time, time < "12:00" { return nil }
            return DuePhraseMatch(start: start, end: end, date: day.iso, time: time)
        }
        // Time, then date: "at 5pm on sat".
        if let found = clock(at: index) {
            var next = found.end
            if next < words.count, Self.leadIns.contains(words[next]) { next += 1 }
            if let day = date(at: next), !(day.night && found.time < "12:00") {
                return DuePhraseMatch(start: start, end: day.end, date: day.iso, time: found.time)
            }
        }
        return nil
    }

    private func bindsToTitle(_ start: Int) -> Bool {
        let before = words[start - 1]
        if Self.binders.contains(before) || isDateWord(start - 1) || clock(at: start - 1) != nil { return true }
        return Self.everydayShortForms.contains(words[start]) && Self.everydayLeadWords.contains(before)
    }

    private func isDateWord(_ index: Int) -> Bool {
        let word = words[index]
        return Self.weekdays[word] != nil || Self.months[word] != nil || Self.today.contains(word) || Self.tonight.contains(word) || Self.tomorrow.contains(word)
            || (word.contains("/") && slashDate(word) != nil)
    }

    // MARK: Dates

    private struct Day {
        var iso: String
        var end: Int
        var night = false
    }

    private func date(at index: Int) -> Day? {
        guard index < words.count else { return nil }
        let word = words[index]
        if Self.today.contains(word) { return Day(iso: iso(offset: 0), end: index + 1) }
        if Self.tonight.contains(word) { return Day(iso: iso(offset: 0), end: index + 1, night: true) }
        if Self.tomorrow.contains(word) { return Day(iso: iso(offset: 1), end: index + 1) }

        if word == "this" || word == "next", index + 1 < words.count, let weekday = Self.weekdays[words[index + 1]] {
            let offset = word == "this" ? daysUntil(weekday) : daysUntilNextWeek(weekday)
            return Day(iso: iso(offset: offset), end: index + 2)
        }
        if let weekday = Self.weekdays[word] {
            // "sat 7 nov": the date decides, and a weekday that doesn't match it means something's wrong.
            if let exact = calendarDate(at: index + 1) {
                return exact.weekday == weekday ? Day(iso: exact.iso, end: exact.end) : nil
            }
            return Day(iso: iso(offset: daysUntil(weekday)), end: index + 1)
        }
        if word == "in", index + 2 < words.count, words[index + 2] == "days" || words[index + 2] == "day", let count = Int(words[index + 1]), (0...365).contains(count) {
            return Day(iso: iso(offset: count), end: index + 3)
        }
        return calendarDate(at: index).map { Day(iso: $0.iso, end: $0.end) }
    }

    private struct Exact {
        var iso: String
        var end: Int
        var weekday: Int
    }

    private func calendarDate(at index: Int) -> Exact? {
        guard index < words.count else { return nil }
        let word = words[index]
        if word.contains("/") {
            return slashDate(word).flatMap { resolve(day: $0.day, month: $0.month, year: $0.year, end: index + 1) }
        }
        // "8 nov", "8th of november", optionally a year.
        if let day = dayNumber(word) {
            var next = index + 1
            if next < words.count, words[next] == "of" { next += 1 }
            guard next < words.count, let month = Self.months[words[next]] else { return nil }
            next += 1
            let year = yearNumber(at: next)
            return resolve(day: day, month: month, year: year, end: year == nil ? next : next + 1)
        }
        // "nov 8", "november 8th", optionally a year.
        if let month = Self.months[word], index + 1 < words.count, let day = dayNumber(words[index + 1]) {
            let year = yearNumber(at: index + 2)
            return resolve(day: day, month: month, year: year, end: year == nil ? index + 2 : index + 3)
        }
        return nil
    }

    /// Day first, the Australian way: "8/11", "8/11/27", "8/11/2027".
    private func slashDate(_ word: String) -> (day: Int, month: Int, year: Int?)? {
        let parts = word.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 || parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts[0].count <= 2, parts[1].count <= 2, let day = Int(parts[0]), let month = Int(parts[1]) else { return nil }
        guard parts.count == 3 else { return (day, month, nil) }
        guard parts[2].count == 2 || parts[2].count == 4, let year = Int(parts[2]) else { return nil }
        return (day, month, parts[2].count == 2 ? 2000 + year : year)
    }

    private func dayNumber(_ word: String) -> Int? {
        var digits = word
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) {
            digits = String(digits.dropLast(2))
            break
        }
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy(\.isNumber), let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    private func yearNumber(at index: Int) -> Int? {
        guard index < words.count, words[index].count == 4, words[index].allSatisfy(\.isNumber) else { return nil }
        return Int(words[index])
    }

    /// With no year: this year, or next year once it's past. An impossible date, or a year he typed that's already gone, is no date.
    private func resolve(day: Int, month: Int, year: Int?, end: Int) -> Exact? {
        let today = calendar.startOfDay(for: now)
        func valid(_ year: Int) -> Date? {
            let parts = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: year, month: month, day: day)
            return parts.isValidDate(in: calendar) ? calendar.date(from: parts) : nil
        }
        let found: Date?
        if let year {
            found = valid(year).flatMap { $0 >= today ? $0 : nil }
        } else {
            let thisYear = calendar.component(.year, from: now)
            if let date = valid(thisYear), date >= today {
                found = date
            } else {
                found = valid(thisYear + 1)
            }
        }
        guard let found else { return nil }
        return Exact(iso: isoDay(found, calendar: calendar), end: end, weekday: calendar.component(.weekday, from: found))
    }

    private func iso(offset: Int) -> String {
        isoDay(calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) ?? now, calendar: calendar)
    }

    /// The coming one. Naming today means today.
    private func daysUntil(_ weekday: Int) -> Int {
        (weekday - calendar.component(.weekday, from: now) + 7) % 7
    }

    /// The one in the following Monday-to-Sunday week.
    private func daysUntilNextWeek(_ weekday: Int) -> Int {
        let intoThisWeek = (calendar.component(.weekday, from: now) + 5) % 7
        return 7 - intoThisWeek + (weekday + 5) % 7
    }

    // MARK: Times

    /// "at 5pm", "5:30pm", "5.30 pm", "at 17:30". A bare "at 5" or "5:30" could be either end of the day, so it isn't a time.
    private func clock(at start: Int) -> (time: String, end: Int)? {
        var index = start
        if index < words.count, words[index] == "at" || words[index] == "@" { index += 1 }
        guard index < words.count else { return nil }
        let word = words[index]
        if let hours = meridiemTime(word, meridiem: nil) { return (hours, index + 1) }
        if index + 1 < words.count, words[index + 1] == "am" || words[index + 1] == "pm",
           let hours = meridiemTime(word + words[index + 1], meridiem: nil) {
            return (hours, index + 2)
        }
        if let hours = twentyFourHour(word) { return (hours, index + 1) }
        return nil
    }

    private func meridiemTime(_ word: String, meridiem: String?) -> String? {
        guard word.hasSuffix("am") || word.hasSuffix("pm") else { return nil }
        let isPM = word.hasSuffix("pm")
        let parts = word.dropLast(2).split(omittingEmptySubsequences: false) { $0 == ":" || $0 == "." }.map(String.init)
        guard parts.count == 1 || parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }), let hour = Int(parts[0]), (1...12).contains(hour) else { return nil }
        var minute = 0
        if parts.count == 2 {
            guard parts[1].count == 2, let value = Int(parts[1]), (0..<60).contains(value) else { return nil }
            minute = value
        }
        return String(format: "%02d:%02d", (hour % 12) + (isPM ? 12 : 0), minute)
    }

    /// Only a form that can't be misread: 13:00 and up, or a leading zero.
    private func twentyFourHour(_ word: String) -> String? {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[1].count == 2, parts[0].count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute),
              hour >= 13 || parts[0].hasPrefix("0") else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }
}

// MARK: - Repeat phrases

struct RepeatMatch {
    var start: Int
    var end: Int
    var rule: RepeatRule
    var first: String
    var time: String?
}

extension DuePhraseParser {
    private static let starters: Set<String> = ["starting", "start", "starts", "from", "beginning"]
    private static let numberWords: [String: Int] = [
        "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6,
    ]
    private static let repeatBinders: Set<String> = ["from", "since", "until", "till", "the", "of", "a", "my", "our", "your", "his", "her", "their"]

    /// A repeat phrase that reaches the end of the text, or one that opens it with "every" or "each".
    func findRepeat() -> RepeatMatch? {
        for start in tokens.indices {
            if let match = repeatPhrase(at: start), match.end == tokens.count { return match }
        }
        if let match = repeatPhrase(at: 0) {
            let index = clock(at: 0)?.end ?? 0
            if index < words.count, words[index] == "every" || words[index] == "each" { return match }
        }
        return nil
    }

    private func repeatPhrase(at start: Int) -> RepeatMatch? {
        var index = start
        var time: String?
        // "at 5pm every day".
        if let found = clock(at: index) {
            time = found.time
            index = found.end
        }
        if index < words.count, words[index] == "on" { index += 1 }
        guard let core = repeatCore(at: index) else { return nil }
        // A word that ties it to the title: "from mondays", "case of the mondays".
        if start > 0, Self.repeatBinders.contains(words[start - 1]) { return nil }
        var end = core.end
        if time == nil, let found = clock(at: end) {
            time = found.time
            end = found.end
        }
        var startDay: String?
        if end < words.count, Self.starters.contains(words[end]) {
            var next = end + 1
            if next < words.count, words[next] == "on" || words[next] == "from" { next += 1 }
            guard let day = date(at: next) else { return nil }
            startDay = day.iso
            end = day.end
            if time == nil, let found = clock(at: end) {
                time = found.time
                end = found.end
            }
        }
        let todayISO = iso(offset: 0)
        guard let anchor = CivilDate(startDay ?? todayISO) else { return nil }
        let rule = core.build(anchor)
        guard let first = rule.first(onOrAfter: anchor.iso) else { return nil }
        return RepeatMatch(start: start, end: end, rule: rule, first: first, time: time)
    }

    private struct Core {
        var end: Int
        var build: (CivilDate) -> RepeatRule
    }

    private func repeatCore(at index: Int) -> Core? {
        guard index < words.count else { return nil }
        let word = words[index]
        switch word {
        case "daily", "everyday", "nightly":
            return Core(end: index + 1) { _ in .days(1) }
        case "weekdays":
            return Core(end: index + 1) { _ in .weekdays }
        case "weekly":
            return weeksTail(count: 1, at: index + 1)
        case "fortnightly", "biweekly":
            return weeksTail(count: 2, at: index + 1)
        case "monthly":
            return monthsTail(count: 1, at: index + 1)
        case "yearly", "annually":
            return Core(end: index + 1) { .yearly(month: $0.month, day: $0.day) }
        case "every", "each":
            return afterEvery(at: index + 1)
        case "the":
            // "the 1st of every month".
            return monthDayOfEvery(at: index + 1)
        default:
            // "mondays", "mondays and thursdays".
            if let list = weekdayList(at: index, pluralOnly: true) {
                return Core(end: list.end) { _ in .weeks(1, list.days) }
            }
            return monthDayOfEvery(at: index)
        }
    }

    private func afterEvery(at start: Int) -> Core? {
        var index = start
        if index < words.count, words[index] == "single" { index += 1 }
        guard index < words.count else { return nil }
        let word = words[index]
        switch word {
        case "day", "morning", "night", "evening", "afternoon", "arvo":
            return Core(end: index + 1) { _ in .days(1) }
        case "weekday", "workday":
            return Core(end: index + 1) { _ in .weekdays }
        case "week":
            return weeksTail(count: 1, at: index + 1)
        case "fortnight":
            return weeksTail(count: 2, at: index + 1)
        case "month":
            return monthsTail(count: 1, at: index + 1)
        case "year":
            return Core(end: index + 1) { .yearly(month: $0.month, day: $0.day) }
        case "work" where index + 1 < words.count && words[index + 1] == "day":
            return Core(end: index + 2) { _ in .weekdays }
        case "other":
            return interval(2, at: index + 1)
        default:
            if let list = weekdayList(at: index, pluralOnly: false) {
                return Core(end: list.end) { _ in .weeks(1, list.days) }
            }
            if let count = intervalNumber(word) {
                if let core = interval(count, at: index + 1) { return core }
            }
            // "every 15th", "every last day of the month".
            if word == "last", index + 1 < words.count, words[index + 1] == "day" {
                return Core(end: ofTheMonth(at: index + 2)) { _ in .months(1, nil) }
            }
            if let day = ordinalDay(word) {
                return Core(end: ofTheMonth(at: index + 1)) { _ in .months(1, day) }
            }
            return nil
        }
    }

    /// After "every other" or "every 3": a unit, or weekdays.
    private func interval(_ count: Int, at index: Int) -> Core? {
        guard index < words.count else { return nil }
        switch words[index] {
        case "day", "days":
            return Core(end: index + 1) { _ in .days(count) }
        case "week", "weeks", "wk", "wks":
            return weeksTail(count: count, at: index + 1)
        case "month", "months":
            return monthsTail(count: count, at: index + 1)
        default:
            if count == 2, let list = weekdayList(at: index, pluralOnly: false) {
                return Core(end: list.end) { _ in .weeks(2, list.days) }
            }
            return nil
        }
    }

    /// "weekly", optionally "on mon and thu". With no day, the first one's weekday.
    private func weeksTail(count: Int, at index: Int) -> Core? {
        if index < words.count, words[index] == "on", let list = weekdayList(at: index + 1, pluralOnly: false) {
            return Core(end: list.end) { _ in .weeks(count, list.days) }
        }
        return Core(end: index) { anchor in .weeks(count, [anchor.weekday]) }
    }

    /// "monthly", optionally "on the 15th" or "on the last day". With no day, the first one's day.
    private func monthsTail(count: Int, at index: Int) -> Core? {
        var next = index
        if next < words.count, words[next] == "on" {
            next += 1
            if next < words.count, words[next] == "the" { next += 1 }
            if next < words.count, words[next] == "last", next + 1 < words.count, words[next + 1] == "day" {
                return Core(end: next + 2) { _ in .months(count, nil) }
            }
            if next < words.count, let day = ordinalDay(words[next]) ?? plainDay(words[next]) {
                return Core(end: next + 1) { _ in .months(count, day) }
            }
            return nil
        }
        return Core(end: index) { anchor in .months(count, anchor.day) }
    }

    /// "1st of every month", "15th of each month", "last day of every month".
    private func monthDayOfEvery(at index: Int) -> Core? {
        guard index < words.count else { return nil }
        var day: Int??
        var next = index
        if words[index] == "last", index + 1 < words.count, words[index + 1] == "day" {
            day = .some(nil)
            next = index + 2
        } else if let found = ordinalDay(words[index]) {
            day = .some(found)
            next = index + 1
        }
        guard let day, next + 2 < words.count, words[next] == "of", words[next + 1] == "every" || words[next + 1] == "each",
              words[next + 2] == "month" else { return nil }
        return Core(end: next + 3) { _ in .months(1, day) }
    }

    /// "of the month", "of every month", "of each month", or nothing, after "every 15th".
    private func ofTheMonth(at index: Int) -> Int {
        if index + 2 < words.count, words[index] == "of", ["the", "every", "each"].contains(words[index + 1]), words[index + 2] == "month" { return index + 3 }
        return index
    }

    /// "mon", "monday and thursday", "mon, wed and fri", "mon/wed", "mondays & thursdays".
    private func weekdayList(at start: Int, pluralOnly: Bool) -> (days: Set<Int>, end: Int)? {
        var days = Set<Int>()
        var index = start
        var end = start
        while index < words.count {
            let raw = words[index]
            let parts = raw.split(whereSeparator: { $0 == "/" || $0 == "," }).map { Keywords.normalize(String($0)) }
            var found: [Int] = []
            for part in parts {
                guard let day = weekdayNumber(part, pluralOnly: pluralOnly) else { found = []; break }
                found.append(day)
            }
            guard !found.isEmpty, found.count == parts.count else { break }
            days.formUnion(found)
            end = index + 1
            // Keep going past "and", "&", or a comma the token ended with.
            if index + 1 < words.count, ["and", "&", "or"].contains(words[index + 1]) {
                index += 2
            } else if tokens[index].hasSuffix(",") {
                index += 1
            } else {
                break
            }
        }
        return days.isEmpty ? nil : (days, end)
    }

    private func weekdayNumber(_ word: String, pluralOnly: Bool) -> Int? {
        let names: [String: Int] = [
            "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
            "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "weds": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7,
        ]
        // Only a full name takes a plural: "mondays", never "thurs".
        if word.hasSuffix("days"), let day = names[String(word.dropLast())] { return day }
        if pluralOnly { return nil }
        return names[word]
    }

    private func intervalNumber(_ word: String) -> Int? {
        if let value = Self.numberWords[word] { return value }
        var digits = word
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) {
            digits = String(digits.dropLast(2))
            break
        }
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy(\.isNumber), let value = Int(digits), (2...99).contains(value) else { return nil }
        return value
    }

    /// "15th", "1st", "first": a day of the month that's plainly an ordinal.
    private func ordinalDay(_ word: String) -> Int? {
        let named: [String: Int] = ["first": 1, "second": 2, "third": 3]
        if let day = named[word] { return day }
        guard ["st", "nd", "rd", "th"].contains(where: { word.hasSuffix($0) }) else { return nil }
        let digits = String(word.dropLast(2))
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy(\.isNumber), let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    private func plainDay(_ word: String) -> Int? {
        guard !word.isEmpty, word.count <= 2, word.allSatisfy(\.isNumber), let day = Int(word), (1...31).contains(day) else { return nil }
        return day
    }
}

func isoDay(_ date: Date, calendar: Calendar = sydneyCalendar()) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

// MARK: - In plain words

extension PanelClock {
    /// "5 pm" or "5:30 pm" (or "17:00"), for a due time.
    public func dueTime(_ date: Date) -> String {
        full(date).replacingOccurrences(of: ":00 ", with: " ")
    }
}

/// "Due Sat 7 Nov", "Due tomorrow", "Due today, 5 pm", "Was due Mon 2 Nov". The year only shows when it isn't this one. Nil with no readable date.
public func dueLabel(date: String?, time: String?, now: Date, clock: PanelClock = PanelClock()) -> String? {
    guard let date, let days = dueDays(date, now: now), let day = dueStart(date) else { return nil }
    let moment = dueMoment(date, time: time)
    let clockPart = moment.map { ", \(clock.dueTime($0))" } ?? ""
    var calendar = sydneyCalendar()
    calendar.timeZone = clock.timeZone
    let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
    let named = clock.dayLabel(day) + (sameYear ? "" : " \(calendar.component(.year, from: day))")
    if days < 0 { return "Was due \(named)\(clockPart)" }
    if days == 0 {
        if let moment, now > moment { return "Was due \(clock.dueTime(moment))" }
        return "Due today\(clockPart)"
    }
    if days == 1 { return "Due tomorrow\(clockPart)" }
    return "Due \(named)\(clockPart)"
}

extension String {
    /// "Due today" to "due today", inside a sentence.
    public var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

private func dueStart(_ iso: String) -> Date? {
    guard TodoDatabase.isISODate(iso) else { return nil }
    let parts = iso.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return sydneyCalendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
}

// MARK: - The lanes

extension TodoTask {
    /// Due today or overdue. Unreadable dates aren't.
    public func dueHasArrived(now: Date) -> Bool {
        (dueDays(dueDate, now: now) ?? 1) <= 0
    }

    var isBlocked: Bool { !(blockedReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }

    /// In Today only because its day has come. He hasn't picked it, so its section still says where it came from.
    public var isInTodayByDate: Bool { section != "today" }
}

/// Overdue first, oldest first, then due today, then his picks. Within each, the order given is kept.
public func todayLaneOrder(_ tasks: [TodoTask], now: Date) -> [TodoTask] {
    func rank(_ task: TodoTask) -> (Int, String) {
        guard let days = dueDays(task.dueDate, now: now), days <= 0, let date = task.dueDate else { return (2, "") }
        return days < 0 ? (0, date) : (1, task.dueTime ?? "24:00")
    }
    return tasks.enumerated().sorted { a, b in
        let (x, y) = (rank(a.element), rank(b.element))
        return x != y ? x < y : a.offset < b.offset
    }.map(\.element)
}

/// Dated first, soonest first. Undated rows keep the order given.
public func laterLaneOrder(_ tasks: [TodoTask], now: Date) -> [TodoTask] {
    func key(_ task: TodoTask) -> String? {
        guard let date = task.dueDate, dueDays(date, now: now) != nil else { return nil }
        return date + (task.dueTime ?? "24:00")
    }
    return tasks.enumerated().sorted { a, b in
        switch (key(a.element), key(b.element)) {
        case let (x?, y?) where x != y: return x < y
        case (.some, .none): return true
        case (.none, .some): return false
        default: return a.offset < b.offset
        }
    }.map(\.element)
}

/// What the Today lane holds, by the contract's display rule: his picks, plus anything open whose day has come, unless he's kept it out for the day or it's waiting on someone.
public func todayLaneTasks(_ tasks: [TodoTask], keptOut: Set<Int64>, now: Date) -> [TodoTask] {
    todayLaneOrder(tasks.filter { task in
        task.section == "today" || (task.dueHasArrived(now: now) && !task.isBlocked && !keptOut.contains(task.id))
    }, now: now)
}
