// Reads a quick-add line ("lunch with Sam fri 1pm", "dentist tomorrow 3:30-4:15", "standup weekdays 9am", "trip 12-15 jan", "call mum 7pm for 30 min") into a new event's title, days, times and repeat, in Sydney time, for the event form to confirm.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

/// What a quick-add line says. Words that don't read as a day, a time, a length or a repeat stay in the title exactly as typed;
/// anything unsure is left there too, never guessed. Nothing is written: the line only fills the event form.
///
/// The rules, plainly:
/// - A day: today, tonight, tomorrow, a weekday (the coming one, today included), "next fri" (a week after that), "3 dec",
///   "dec 3", "3rd of december 2027", "14/12" (day first), "in 3 days". A run of days: "12-15 jan", "30 dec - 2 jan",
///   "jan 12-15", "fri-sun".
/// - A time needs am or pm, a colon, noon or midnight, or "at" before it: "1pm", "3:30", "13:00", "at 7". A bare hour is read
///   in the day (7 to 11 morning, 12 to 6 afternoon; after "tonight", evening). A range ("3-4pm", "11-1pm", "9am to 5") lends
///   its am or pm to the end that has none.
/// - A length: "for 30 min", "for an hour", "for 1.5 hours", "for 1h30", or "30 min" straight after a time.
/// - A repeat, only as the event form can say it: daily, weekdays, weekly ("every fri", "mondays"), fortnightly ("every other
///   week"), monthly, yearly.
/// - A day with no time (or a run of days, or a repeat with no time) is all day. A time with no day is today, or tomorrow when
///   that time has gone. Neither (just a title) starts where New event would.
struct QuickAdd: Equatable {
    struct Clock: Equatable, Comparable {
        var hour: Int
        var minute: Int
        var minutes: Int { hour * 60 + minute }
        static func < (a: Clock, b: Clock) -> Bool { a.minutes < b.minutes }
    }

    var title: String
    /// 00:00 Sydney of the day named.
    var day: Date?
    /// The last day of a run ("12-15 jan"), 00:00 Sydney.
    var lastDay: Date?
    var start: Clock?
    var end: Clock?
    var length: TimeInterval?
    var allDay = false
    var repeatRule: RepeatRule?
    /// The weekday a weekly repeat names ("every fri"): 1 is Sunday, 7 Saturday.
    var repeatWeekday: Int?

    /// True when the line said when, how long or how often, not just a title.
    var saysWhen: Bool { day != nil || start != nil || length != nil || allDay || repeatRule != nil }

    /// The event the form opens with. `fallbackDay` and `startOn` are where New event would start (the focused day, and Settings'
    /// hour or the next half hour today); `length` is its usual length.
    struct Event: Equatable {
        var title: String
        var start: Date
        /// For all day, the last day itself (00:00 Sydney), as the form holds it.
        var end: Date
        var isAllDay: Bool
        var repeatRule: RepeatRule?
    }

    func resolve(now: Date, fallbackDay: Date, startOn: (Date) -> Date, length defaultLength: TimeInterval) -> Event {
        let calendar = LocalTime.calendar
        let today = calendar.startOfDay(for: now)
        func at(_ clock: Clock, on day: Date) -> Date {
            calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day) ?? day
        }
        func adding(_ days: Int, to day: Date) -> Date { calendar.date(byAdding: .day, value: days, to: day) ?? day }

        var first: Date
        if let day {
            first = day
        } else if start != nil || repeatRule != nil {
            first = today
            if let start, at(start, on: today) <= now { first = adding(1, to: today) }
        } else {
            first = calendar.startOfDay(for: fallbackDay)
        }
        // A repeat starts on a day it holds: "every fri" on a Friday, "weekdays" on a weekday.
        if let weekday = repeatWeekday {
            while calendar.component(.weekday, from: first) != weekday { first = adding(1, to: first) }
        }
        if repeatRule == .weekdays {
            while [1, 7].contains(calendar.component(.weekday, from: first)) { first = adding(1, to: first) }
        }

        let timed = start != nil || (length != nil && !allDay)
        if allDay || (!timed && saysWhen) {
            return Event(title: title, start: first, end: max(lastDay ?? first, first), isAllDay: true, repeatRule: repeatRule)
        }
        let begin = start.map { at($0, on: first) } ?? startOn(first)
        var finish: Date
        if let end {
            finish = at(end, on: lastDay ?? first)
            // An end at or before the start runs past midnight ("10pm-1am").
            if finish <= begin { finish = adding(1, to: finish) }
        } else {
            let span = length ?? defaultLength
            if let lastDay, lastDay > first {
                let clock = calendar.dateComponents([.hour, .minute], from: begin)
                finish = at(Clock(hour: clock.hour ?? 0, minute: clock.minute ?? 0), on: lastDay).addingTimeInterval(span)
            } else {
                finish = begin.addingTimeInterval(span)
            }
        }
        return Event(title: title, start: begin, end: finish, isAllDay: false, repeatRule: repeatRule)
    }

    /// What the line reads as, for the command bar: "Fri 12 Dec, 1 to 2 pm", "12 to 15 Jan", "Every weekday from Fri 11 Dec, 9 am".
    static func words(_ event: Event, now: Date) -> String {
        let calendar = LocalTime.calendar
        func day(_ date: Date) -> String { "\(Words.weekday(date)) \(Words.dayMonth(date, now: now))" }
        var when: String
        if event.isAllDay {
            if calendar.isDate(event.start, inSameDayAs: event.end) {
                when = day(event.start)
            } else {
                when = "\(Words.dayMonth(event.start, now: now)) to \(Words.dayMonth(event.end, now: now))"
            }
        } else if calendar.isDate(event.start, inSameDayAs: event.end) || event.end.timeIntervalSince(event.start) <= 12 * 3600 {
            when = "\(day(event.start)), \(Words.span(event.start, event.end))"
        } else {
            when = "\(day(event.start)) \(Words.clock(event.start)) to \(day(event.end)) \(Words.clock(event.end))"
        }
        if let rule = event.repeatRule { when = "\(rule.words) from \(when)" }
        return when
    }

    // MARK: Reading

    static func parse(_ text: String, now: Date) -> QuickAdd {
        var reader = QuickAddReader(text: text, now: now)
        return reader.read()
    }
}

/// Reads one line, left to right. Each part (day, time, length, repeat) is taken once; a second one stays in the title.
private struct QuickAddReader {
    let tokens: [String]
    let words: [String]
    /// The words as typed, and which of them each token came from, so the title keeps exactly what was typed.
    let typedWords: [String]
    let from: [Int]
    let now: Date
    var used: [Bool]
    var result = QuickAdd(title: "")
    private var night = false

    static let weekdays: [String: Int] = [
        "sunday": 1, "sun": 1, "monday": 2, "mon": 2, "tuesday": 3, "tue": 3, "tues": 3, "wednesday": 4, "wed": 4, "weds": 4,
        "thursday": 5, "thu": 5, "thur": 5, "thurs": 5, "friday": 6, "fri": 6, "saturday": 7, "sat": 7,
    ]
    static let months: Set<String> = [
        "january", "jan", "february", "feb", "march", "mar", "april", "apr", "may", "june", "jun", "july", "jul", "august", "aug",
        "september", "sep", "sept", "october", "oct", "november", "nov", "december", "dec",
    ]
    /// A word right before a bare day that makes the day part of the title: "from monday", "Black Friday", "the 8/11". The same
    /// list the to-do bar's due dates use, less "at", which here leads a time.
    static let binders: Set<String> = [
        "from", "since", "after", "until", "till", "last", "every", "each", "about", "re", "of", "to", "with", "the", "a", "an",
        "page", "step", "part", "chapter", "version", "room", "week", "black", "good", "cyber", "easter", "ash", "palm", "holy", "super",
    ]
    /// Short forms that are also words ("I sat", "some sun"), and the words before them that make the everyday reading likelier.
    static let everydayShortForms: Set<String> = ["sun", "sat", "wed"]
    static let everydayLeadWords: Set<String> = ["some", "more", "no", "my", "your", "our", "their", "his", "her", "its", "i", "he", "she", "they", "we", "was", "were", "had", "got"]
    static let rangeJoins: Set<String> = ["-", "to", "until", "till", "through", "thru"]
    static let tomorrow: Set<String> = ["tomorrow", "tmrw", "tmr", "tomoz", "2moro", "2morrow"]

    init(text: String, now: Date) {
        let typed = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var tokens: [String] = []
        var from: [Int] = []
        for (index, raw) in typed.enumerated() {
            let plain = raw.replacingOccurrences(of: "\u{2013}", with: "-").replacingOccurrences(of: "\u{2014}", with: "-")
            // A range written as one word ("3:30-4:15", "12-15", "fri-sun") is three: start, join, end.
            let parts = plain.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                let a = Self.clean(parts[0]), b = Self.clean(parts[1])
                if (Self.isNumberish(a) && Self.isNumberish(b)) || (Self.weekdays[a] != nil && Self.weekdays[b] != nil) {
                    tokens += [parts[0], "-", parts[1]]
                    from += [index, index, index]
                    continue
                }
            }
            tokens.append(plain)
            from.append(index)
        }
        self.typedWords = typed
        self.from = from
        self.tokens = tokens
        self.words = tokens.map(Self.clean)
        self.now = now
        self.used = Array(repeating: false, count: tokens.count)
    }

    static func clean(_ token: String) -> String {
        token.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",!?;()\"'").union(.whitespaces))
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// "3", "3:30", "3pm", "15th": a number that could start a time or a day.
    static func isNumberish(_ word: String) -> Bool {
        word.range(of: #"^\d{1,2}([:.]\d{2})?(am|pm|a|p|st|nd|rd|th)?$"#, options: .regularExpression) != nil
    }

    func word(_ index: Int) -> String? { index < words.count && index >= 0 ? words[index] : nil }

    mutating func read() -> QuickAdd {
        var index = 0
        while index < words.count {
            if !used[index], let end = take(at: index) {
                for i in index..<end { used[i] = true }
                index = end
            } else {
                index += 1
            }
        }
        // A typed word none of whose pieces was read stays exactly as typed; one partly read keeps the pieces that weren't.
        var left: [String] = []
        for (index, typed) in typedWords.enumerated() {
            let pieces = tokens.indices.filter { from[$0] == index }
            if pieces.allSatisfy({ !used[$0] }) {
                left.append(typed)
            } else {
                left += pieces.filter { !used[$0] }.map { tokens[$0] }
            }
        }
        result.title = left.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-\u{2013}\u{2014}"))
        return result
    }

    /// The first part that reads at `index`, put into the result, and where it ends.
    private mutating func take(at index: Int) -> Int? {
        if !result.allDay, let end = allDay(at: index) {
            result.allDay = true
            return end
        }
        if result.repeatRule == nil, let found = repeating(at: index) {
            result.repeatRule = found.rule
            result.repeatWeekday = found.weekday
            return found.end
        }
        if result.day == nil, let found = dayRun(at: index) {
            result.day = found.first
            result.lastDay = found.last
            return found.end
        }
        if result.day == nil, let found = day(at: index) {
            result.day = found.date
            if found.night { night = true }
            return found.end
        }
        if result.start == nil, let found = timeRange(at: index) {
            result.start = found.start
            result.end = found.end
            return found.endIndex
        }
        if result.start == nil, let found = time(at: index) {
            result.start = found.clock
            return found.end
        }
        if result.length == nil, let found = length(at: index) {
            result.length = found.seconds
            return found.end
        }
        return nil
    }

    // MARK: All day

    private func allDay(at index: Int) -> Int? {
        if word(index) == "all-day" || word(index) == "allday" { return index + 1 }
        if word(index) == "all", word(index + 1) == "day" { return index + 2 }
        return nil
    }

    // MARK: Repeats

    private func repeating(at start: Int) -> (rule: RepeatRule, weekday: Int?, end: Int)? {
        var index = start
        if word(index) == "on" { index += 1 }
        guard let first = word(index) else { return nil }
        switch first {
        case "daily", "everyday", "nightly": return (.daily, nil, index + 1)
        case "weekdays": return (.weekdays, nil, index + 1)
        case "weekly": return (.weekly, nil, index + 1)
        case "fortnightly", "biweekly": return (.fortnightly, nil, index + 1)
        case "monthly": return (.monthly, nil, index + 1)
        case "yearly", "annually": return (.yearly, nil, index + 1)
        case "every", "each": return afterEvery(at: index + 1)
        default:
            // "mondays": a weekly repeat on that day, unless a word ties it to the title ("the mondays").
            guard let weekday = plural(first), !isBound(start) else { return nil }
            if continuesList(after: index) { return nil }
            return (.weekly, weekday, index + 1)
        }
    }

    private func afterEvery(at index: Int) -> (rule: RepeatRule, weekday: Int?, end: Int)? {
        guard let next = word(index) else { return nil }
        switch next {
        case "day", "morning", "night", "evening", "afternoon", "arvo": return (.daily, nil, index + 1)
        case "weekday", "weekdays", "workday", "workdays": return (.weekdays, nil, index + 1)
        case "week": return (.weekly, nil, index + 1)
        case "fortnight": return (.fortnightly, nil, index + 1)
        case "month": return (.monthly, nil, index + 1)
        case "year": return (.yearly, nil, index + 1)
        case "other", "second", "2nd":
            if word(index + 1) == "week" { return (.fortnightly, nil, index + 2) }
            if let weekday = weekdayOrPlural(word(index + 1)), !continuesList(after: index + 1) { return (.fortnightly, weekday, index + 2) }
            return nil
        case "2", "two":
            if word(index + 1) == "weeks" { return (.fortnightly, nil, index + 2) }
            return nil
        default:
            // "every fri"; "every mon and thu" can't be said in the form, so it stays in the title.
            guard let weekday = weekdayOrPlural(next), !continuesList(after: index) else { return nil }
            return (.weekly, weekday, index + 1)
        }
    }

    private func weekdayOrPlural(_ word: String?) -> Int? {
        guard let word else { return nil }
        return Self.weekdays[word] ?? plural(word)
    }

    /// "mondays", never "thurs": only a full name takes a plural.
    private func plural(_ word: String) -> Int? {
        guard word.hasSuffix("days"), let day = Self.weekdays[String(word.dropLast())], word.count > 6 else { return nil }
        return day
    }

    /// True when another weekday follows ("mon and thu", "mon, wed"), which a single weekly repeat can't say.
    private func continuesList(after index: Int) -> Bool {
        if tokens[index].hasSuffix(","), weekdayOrPlural(word(index + 1)) != nil { return true }
        if let join = word(index + 1), ["and", "&", "or", "/"].contains(join), weekdayOrPlural(word(index + 2)) != nil { return true }
        return false
    }

    // MARK: Days

    /// True when the word before `index` makes a bare day part of the title.
    private func isBound(_ index: Int) -> Bool {
        guard index > 0, !used[index - 1] else { return false }
        let before = words[index - 1]
        if Self.binders.contains(before) { return true }
        // The end of a list of days left in the title: "every mon and thu".
        if ["and", "&", "or", "/"].contains(before), index > 1, !used[index - 2], weekdayOrPlural(words[index - 2]) != nil { return true }
        return Self.everydayShortForms.contains(words[index]) && Self.everydayLeadWords.contains(before)
    }

    private func dayNumber(_ word: String?) -> Int? {
        guard let word else { return nil }
        let digits = word.replacingOccurrences(of: "(st|nd|rd|th)$", with: "", options: .regularExpression)
        guard !digits.isEmpty, digits.count <= 2, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let day = Int(digits), (1...31).contains(day) else { return nil }
        return day
    }

    private func year(_ word: String?) -> String? {
        guard let word, word.count == 4, word.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return word
    }

    private func calendarDay(_ text: String) -> Date? { Words.parseDay(text, now: now) }

    /// A run of days: "12-15 jan", "12 to 15 jan 2027", "30 dec - 2 jan", "jan 12-15", "fri-sun", optionally after "from".
    private func dayRun(at start: Int) -> (first: Date, last: Date, end: Int)? {
        var index = start
        let led = word(index) == "from" || word(index) == "between"
        if led { index += 1 }
        if !led, isBound(start) { return nil }
        let calendar = LocalTime.calendar
        func joins(_ i: Int) -> Bool { word(i).map { Self.rangeJoins.contains($0) || (led && $0 == "and") } ?? false }
        func ordered(_ first: Date?, _ last: Date?, end: Int) -> (first: Date, last: Date, end: Int)? {
            guard let first, var last else { return nil }
            if last < first, let later = calendar.date(byAdding: .year, value: 1, to: last) { last = later }
            guard last >= first, (calendar.dateComponents([.day], from: first, to: last).day ?? 400) <= 366 else { return nil }
            return (first, last, end)
        }
        // "12-15 jan [2027]"
        if let a = dayNumber(word(index)), joins(index + 1), let b = dayNumber(word(index + 2)), let month = word(index + 3), Self.months.contains(month) {
            let y = year(word(index + 4))
            let tail = y.map { " \($0)" } ?? ""
            return ordered(calendarDay("\(a) \(month)\(tail)"), calendarDay("\(b) \(month)\(tail)"), end: index + (y == nil ? 4 : 5))
        }
        // "30 dec - 2 jan [2027]"
        if let a = dayNumber(word(index)), let m1 = word(index + 1), Self.months.contains(m1), joins(index + 2),
           let b = dayNumber(word(index + 3)), let m2 = word(index + 4), Self.months.contains(m2) {
            let y = year(word(index + 5))
            let last = calendarDay("\(b) \(m2)\(y.map { " \($0)" } ?? "")")
            var first = calendarDay("\(a) \(m1)")
            if y != nil, let last, let early = first, early > last, let back = calendar.date(byAdding: .year, value: -1, to: early) { first = back }
            return ordered(first, last, end: index + (y == nil ? 5 : 6))
        }
        // "jan 12-15 [2027]"
        if let month = word(index), Self.months.contains(month), let a = dayNumber(word(index + 1)), joins(index + 2), let b = dayNumber(word(index + 3)) {
            let y = year(word(index + 4))
            let tail = y.map { " \($0)" } ?? ""
            return ordered(calendarDay("\(month) \(a)\(tail)"), calendarDay("\(month) \(b)\(tail)"), end: index + (y == nil ? 4 : 5))
        }
        // "fri-sun", "fri to sun"
        if let a = word(index), let from = Self.weekdays[a], joins(index + 1), let b = word(index + 2), let to = Self.weekdays[b],
           let first = calendarDay(a) {
            let last = calendar.date(byAdding: .day, value: (to - from + 7) % 7, to: first)
            return ordered(first, last, end: index + 3)
        }
        return nil
    }

    /// One day, optionally after "on".
    private func day(at start: Int) -> (date: Date, end: Int, night: Bool)? {
        var index = start
        let led = word(index) == "on"
        if led { index += 1 }
        guard let first = word(index) else { return nil }
        let calendar = LocalTime.calendar
        let today = calendar.startOfDay(for: now)
        switch first {
        case "today": return (today, index + 1, false)
        case "tonight", "tonite": return (today, index + 1, true)
        default: break
        }
        if Self.tomorrow.contains(first) { return (calendar.date(byAdding: .day, value: 1, to: today) ?? today, index + 1, false) }
        if first == "in", let count = Int(word(index + 1) ?? ""), (1...365).contains(count), let unit = word(index + 2) {
            let days = ["day", "days"].contains(unit) ? count : ["week", "weeks"].contains(unit) ? count * 7 : nil
            if let days, let date = calendar.date(byAdding: .day, value: days, to: today) { return (date, index + 3, false) }
            return nil
        }
        if first == "this" || first == "next", let name = word(index + 1), Self.weekdays[name] != nil {
            guard let date = calendarDay(first == "next" ? "next \(name)" : name) else { return nil }
            return (date, index + 2, false)
        }
        if !led, isBound(start) { return nil }
        if let weekday = Self.weekdays[first] {
            // "fri 12 dec": the date decides; a weekday that doesn't match it means something is off, so neither is taken here.
            if let dated = date(at: index + 1) {
                guard calendar.component(.weekday, from: dated.date) == weekday else { return nil }
                return (dated.date, dated.end, false)
            }
            guard let date = calendarDay(first) else { return nil }
            return (date, index + 1, false)
        }
        return date(at: index).map { ($0.date, $0.end, false) }
    }

    /// "3 dec", "3rd of december", "dec 3", "3 dec 2027", "14/12", "14/12/2027".
    private func date(at index: Int) -> (date: Date, end: Int)? {
        guard let first = word(index) else { return nil }
        if first.contains("/") { return calendarDay(first).map { ($0, index + 1) } }
        if dayNumber(first) != nil {
            var next = index + 1
            if word(next) == "of" { next += 1 }
            guard let month = word(next), Self.months.contains(month) else { return nil }
            if let y = year(word(next + 1)), let date = calendarDay("\(first) \(month) \(y)") { return (date, next + 2) }
            return calendarDay("\(first) \(month)").map { ($0, next + 1) }
        }
        if Self.months.contains(first), dayNumber(word(index + 1)) != nil, let day = word(index + 1) {
            if let y = year(word(index + 2)), let date = calendarDay("\(first) \(day) \(y)") { return (date, index + 3) }
            return calendarDay("\(first) \(day)").map { ($0, index + 2) }
        }
        return nil
    }

    // MARK: Times

    /// A time as typed, before it is read as morning or afternoon.
    private struct Typed {
        var hour: Int
        var minute: Int
        /// "a" or "p" when am or pm was typed.
        var half: Character?
        var colon: Bool
        /// noon, midday or midnight.
        var named: Bool
        /// A 24-hour time ("15:30", "0:30") or a leading zero ("09:00"): it means what it says.
        var literal: Bool
        var end: Int
    }

    private func typed(at index: Int) -> Typed? {
        guard let text = word(index) else { return nil }
        switch text {
        case "noon", "midday": return Typed(hour: 12, minute: 0, half: "p", colon: false, named: true, literal: true, end: index + 1)
        case "midnight": return Typed(hour: 0, minute: 0, half: "a", colon: false, named: true, literal: true, end: index + 1)
        default: break
        }
        guard let match = text.firstMatch(of: #/^(\d{1,2})(?:([:.])(\d{2}))?(am|pm|a|p)?$/#) else { return nil }
        guard let hour = Int(match.1) else { return nil }
        let minute = match.3.flatMap { Int($0) } ?? 0
        guard (0...59).contains(minute) else { return nil }
        var half = match.4.map { Character(String($0.prefix(1))) }
        var end = index + 1
        if half == nil, let next = word(index + 1), next == "am" || next == "pm" {
            half = next.first
            end += 1
        }
        // "3.30" alone could be anything; with am or pm it is a time.
        if match.2 == "." && half == nil { return nil }
        if let _ = half {
            guard (1...12).contains(hour) else { return nil }
            return Typed(hour: hour, minute: minute, half: half, colon: match.2 != nil, named: false, literal: false, end: end)
        }
        guard (0...23).contains(hour) else { return nil }
        let literal = hour == 0 || hour > 12 || match.1.hasPrefix("0")
        return Typed(hour: hour, minute: minute, half: nil, colon: match.2 != nil, named: false, literal: literal, end: end)
    }

    /// True when a time alone can be trusted: am or pm, a colon, noon or midnight. A bare number needs "at" before it.
    private func certain(_ time: Typed) -> Bool { time.half != nil || time.colon || time.named }

    private func clock(_ time: Typed, half: Character) -> QuickAdd.Clock {
        QuickAdd.Clock(hour: time.hour % 12 + (half == "p" ? 12 : 0), minute: time.minute)
    }

    /// A time with no am or pm, in the day: 7 to 11 morning, 12 to 6 afternoon; after "tonight", evening.
    private func daytime(_ time: Typed) -> QuickAdd.Clock {
        if let half = time.half { return clock(time, half: half) }
        if time.literal { return QuickAdd.Clock(hour: time.hour, minute: time.minute) }
        if night { return clock(time, half: time.hour == 12 ? "a" : "p") }
        return QuickAdd.Clock(hour: (7...11).contains(time.hour) ? time.hour : time.hour % 12 + 12, minute: time.minute)
    }

    private func time(at start: Int) -> (clock: QuickAdd.Clock, end: Int)? {
        var index = start
        let led = word(index) == "at" || word(index) == "@"
        if led { index += 1 }
        guard let found = typed(at: index), led || certain(found) else { return nil }
        return (daytime(found), found.end)
    }

    private func timeRange(at start: Int) -> (start: QuickAdd.Clock, end: QuickAdd.Clock, endIndex: Int)? {
        var index = start
        let lead = word(index)
        let led = ["from", "at", "@", "between"].contains(lead ?? "")
        if led { index += 1 }
        guard let a = typed(at: index), let join = word(a.end), Self.rangeJoins.contains(join) || (lead == "between" && join == "and"),
              let b = typed(at: a.end + 1) else { return nil }
        guard led || certain(a) || certain(b) else { return nil }
        var first: QuickAdd.Clock
        var last: QuickAdd.Clock
        switch (a.half, b.half) {
        case (nil, let half?) where !a.literal:
            // "3-4pm", and "11-1pm", where the start is the morning's.
            last = clock(b, half: half)
            first = clock(a, half: half)
            if first >= last { first = clock(a, half: half == "p" ? "a" : "p") }
        case (let half?, nil) where !b.literal:
            first = clock(a, half: half)
            last = clock(b, half: half)
            if last <= first { last = clock(b, half: half == "p" ? "a" : "p") }
        default:
            first = daytime(a)
            if b.half != nil || b.literal {
                last = daytime(b)
            } else {
                // The first reading of the end after the start: "3:30-4:15" is 4:15 pm, "11:30-1:30" ends at 1:30 pm.
                let morning = QuickAdd.Clock(hour: b.hour % 12, minute: b.minute)
                let evening = QuickAdd.Clock(hour: b.hour % 12 + 12, minute: b.minute)
                last = morning > first ? morning : evening > first ? evening : morning
            }
        }
        return (first, last, b.end)
    }

    // MARK: Lengths

    private static let minuteUnits: Set<String> = ["m", "min", "mins", "minute", "minutes"]
    private static let hourUnits: Set<String> = ["h", "hr", "hrs", "hour", "hours"]

    /// "for 30 min", "for an hour", "for half an hour", "for 1.5 hours", "for 1h30", "for 1 hour 30 min"; or the same without
    /// "for" straight after a time.
    private func length(at start: Int) -> (seconds: TimeInterval, end: Int)? {
        var index = start
        let led = word(index) == "for"
        if led { index += 1 }
        guard led || (start > 0 && used[start - 1] && result.start != nil) else { return nil }
        guard var found = amount(at: index) else { return nil }
        // "1 hour 30 min"
        if let more = amount(at: found.end), more.seconds < 3600, found.seconds.truncatingRemainder(dividingBy: 3600) == 0 {
            found = (found.seconds + more.seconds, more.end)
        }
        guard (5 * 60...24 * 3600).contains(found.seconds) else { return nil }
        return found
    }

    private func amount(at index: Int) -> (seconds: TimeInterval, end: Int)? {
        guard let first = word(index) else { return nil }
        if first == "half", word(index + 1) == "an" || word(index + 1) == "a", word(index + 2).map(Self.hourUnits.contains) == true {
            return (1800, index + 3)
        }
        if first == "an" || first == "a", let unit = word(index + 1), Self.hourUnits.contains(unit) { return (3600, index + 2) }
        // "1h30", "1h30m", "90m", "1.5h", "2hrs".
        if let match = first.firstMatch(of: #/^(\d+(?:\.\d+)?)(m|min|mins|h|hr|hrs)(\d{1,2})?m?$/#), let value = Double(match.1) {
            let unit: TimeInterval = match.2.hasPrefix("h") ? 3600 : 60
            let extra = match.3.flatMap { Double($0) }.map { $0 * 60 } ?? 0
            if match.3 != nil && unit != 3600 { return nil }
            return (value * unit + extra, index + 1)
        }
        if let value = Double(first), value > 0, let unit = word(index + 1) {
            if Self.minuteUnits.contains(unit) { return (value * 60, index + 2) }
            if Self.hourUnits.contains(unit) { return (value * 3600, index + 2) }
        }
        return nil
    }
}
