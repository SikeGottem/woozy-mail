// Repeating tasks: reads the stored rule in tasks.recurring, works out the next due date, and says the rule in plain words (docs/TODO-PANEL.md, Repeating tasks).
import Foundation

/// A repeat rule. Weekdays use Calendar numbering: 1 is Sunday, 2 is Monday, through 7, Saturday.
public enum RepeatRule: Equatable, Sendable {
    case days(Int)
    case weekdays
    case weeks(Int, Set<Int>)
    /// Day of the month 1...31, or nil for the last day. A short month uses its last day.
    case months(Int, Int?)
    case yearly(month: Int, day: Int)

    static let dayCodes = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    /// Monday first, the order the rule and the words use.
    static let mondayFirst = [2, 3, 4, 5, 6, 7, 1]

    /// Reads a stored rule. `anchor` is the due date, which the legacy `weekly` and `monthly` need. Unreadable means no repeat.
    public init?(stored raw: String?, anchor: String? = nil) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else { return nil }
        let parts = raw.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        func weekdaySet(_ codes: ArraySlice<String>) -> Set<Int>? {
            guard !codes.isEmpty else { return nil }
            var found = Set<Int>()
            for code in codes {
                guard let index = Self.dayCodes.firstIndex(of: code) else { return nil }
                found.insert(index + 1)
            }
            return found
        }
        func monthDay(_ text: String) -> Int?? {
            if text == "last" { return .some(nil) }
            guard text.allSatisfy(\.isNumber), let day = Int(text), (1...31).contains(day) else { return nil }
            return .some(day)
        }
        switch parts[0] {
        case "daily" where parts.count == 1: self = .days(1)
        case "weekdays" where parts.count == 1: self = .weekdays
        case "weekly":
            if parts.count == 1 {
                guard let anchor = anchor.flatMap(CivilDate.init) else { return nil }
                self = .weeks(1, [anchor.weekday])
            } else {
                guard let set = weekdaySet(parts[1...]) else { return nil }
                self = .weeks(1, set)
            }
        case "monthly":
            if parts.count == 1 {
                guard let anchor = anchor.flatMap(CivilDate.init) else { return nil }
                self = .months(1, anchor.day)
            } else {
                guard parts.count == 2, let day = monthDay(parts[1]) else { return nil }
                self = .months(1, day)
            }
        case "yearly":
            guard parts.count == 3, parts[1].allSatisfy(\.isNumber), parts[2].allSatisfy(\.isNumber),
                  let month = Int(parts[1]), let day = Int(parts[2]), (1...12).contains(month),
                  (1...CivilDate.daysIn(month: month, year: 2028)).contains(day) else { return nil }
            self = .yearly(month: month, day: day)
        case "every":
            guard parts.count >= 3, parts[1].allSatisfy(\.isNumber), let count = Int(parts[1]), (2...99).contains(count) else { return nil }
            switch parts[2] {
            case "days" where parts.count == 3: self = .days(count)
            case "weeks":
                guard let set = weekdaySet(parts[3...]) else { return nil }
                self = .weeks(count, set)
            case "months":
                guard parts.count == 4, let day = monthDay(parts[3]) else { return nil }
                self = .months(count, day)
            default: return nil
            }
        default: return nil
        }
    }

    /// The canonical stored form.
    public var stored: String {
        switch self {
        case .days(1): return "daily"
        case .days(let n): return "every_\(n)_days"
        case .weekdays: return "weekdays"
        case .weeks(let n, let set):
            let codes = Self.mondayFirst.filter(set.contains).map { Self.dayCodes[$0 - 1] }.joined(separator: "_")
            return n == 1 ? "weekly_\(codes)" : "every_\(n)_weeks_\(codes)"
        case .months(let n, let day):
            let text = day.map(String.init) ?? "last"
            return n == 1 ? "monthly_\(text)" : "every_\(n)_months_\(text)"
        case .yearly(let month, let day): return String(format: "yearly_%02d_%02d", month, day)
        }
    }

    /// "every Monday", "every Mon and Thu", "every 2 weeks on Sat", "monthly on the 15th", "every year on 7 Nov".
    public var words: String {
        switch self {
        case .days(1): return "every day"
        case .days(2): return "every other day"
        case .days(let n): return "every \(n) days"
        case .weekdays: return "every weekday"
        case .weeks(let n, let set):
            let ordered = Self.mondayFirst.filter(set.contains)
            if n == 1, ordered.count == 7 { return "every day" }
            if n == 1, Set(ordered) == [2, 3, 4, 5, 6] { return "every weekday" }
            if ordered.count == 1 {
                let name = Self.fullNames[ordered[0] - 1]
                return n == 1 ? "every \(name)" : (n == 2 ? "every other \(name)" : "every \(n) weeks on \(Self.shortNames[ordered[0] - 1])")
            }
            let list = Self.joinedList(ordered.map { Self.shortNames[$0 - 1] })
            return n == 1 ? "every \(list)" : "every \(n) weeks on \(list)"
        case .months(let n, let day):
            let when = day.map { "the \(Self.ordinal($0))" } ?? "the last day"
            return n == 1 ? "monthly on \(when)" : "every \(n) months on \(when)"
        case .yearly(let month, let day):
            return "every year on \(day) \(Self.monthShort[month - 1])"
        }
    }

    /// The next due date after finishing the one due on `due`: the first date the rule allows strictly after the later of that date and today.
    public func next(afterDue due: String?, today: String) -> String? {
        guard let todayDate = CivilDate(today) else { return nil }
        let anchor = due.flatMap(CivilDate.init) ?? todayDate
        let ref = max(anchor, todayDate)
        return occurrence(after: ref, anchor: anchor)?.iso
    }

    /// The first due date on or after `start` (today counts). Every-N rules count from that date.
    public func first(onOrAfter start: String) -> String? {
        guard let day = CivilDate(start) else { return nil }
        // The first day the rule's days allow; that day then anchors the every-N count.
        for step in 0...400 where matches(day.adding(days: step), anchor: day) { return day.adding(days: step).iso }
        return nil
    }

    private func matches(_ day: CivilDate, anchor: CivilDate) -> Bool {
        switch self {
        case .days: return true
        case .weekdays: return (2...6).contains(day.weekday)
        case .weeks(_, let set): return set.contains(day.weekday)
        case .months(_, let target): return day.day == min(target ?? 31, CivilDate.daysIn(month: day.month, year: day.year))
        case .yearly(let month, let target): return day.month == month && day.day == min(target, CivilDate.daysIn(month: month, year: day.year))
        }
    }

    private func occurrence(after ref: CivilDate, anchor: CivilDate) -> CivilDate? {
        switch self {
        case .days(let n):
            let gap = ref.ordinal - anchor.ordinal
            return CivilDate(ordinal: anchor.ordinal + (gap / n + 1) * n)
        case .weekdays:
            var day = ref.adding(days: 1)
            while !(2...6).contains(day.weekday) { day = day.adding(days: 1) }
            return day
        case .weeks(let n, let set):
            let anchorWeek = anchor.mondayOrdinal
            for step in 1...(7 * n + 7) {
                let day = ref.adding(days: step)
                if set.contains(day.weekday), ((day.mondayOrdinal - anchorWeek) / 7) % n == 0 { return day }
            }
            return nil
        case .months(let n, let target):
            let start = anchor.year * 12 + anchor.month - 1
            for k in 0...1200 {
                let index = start + k * n
                let (year, month) = (index / 12, index % 12 + 1)
                let day = CivilDate(year: year, month: month, day: min(target ?? 31, CivilDate.daysIn(month: month, year: year)))
                if day > ref { return day }
            }
            return nil
        case .yearly(let month, let target):
            for year in anchor.year...(anchor.year + 9) {
                let day = CivilDate(year: year, month: month, day: min(target, CivilDate.daysIn(month: month, year: year)))
                if day > ref { return day }
            }
            return nil
        }
    }

    static let fullNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let shortNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func joinedList(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}

/// "Repeats every Monday", for a stored rule. Nil when there's no readable one.
public func repeatLabel(_ stored: String?, anchor: String?) -> String? {
    RepeatRule(stored: stored, anchor: anchor).map { "Repeats \($0.words)" }
}

/// A row's date line with its repeat: "Due Mon 9 Nov · repeats every Monday". Before saving (`firstOnly`): "Repeats every Monday · first due Mon 9 Nov".
public func dueAndRepeatLabel(date: String?, time: String?, recurring: String?, now: Date, clock: PanelClock = PanelClock(), firstOnly: Bool = false) -> String? {
    let due = dueLabel(date: date, time: time, now: now, clock: clock)
    guard let rule = RepeatRule(stored: recurring, anchor: date), let due else { return due }
    return firstOnly ? "Repeats \(rule.words) · first \(due.lowercasedFirst)" : "\(due) · repeats \(rule.words)"
}

/// A calendar date with no time zone, so day arithmetic can never trip on daylight saving.
struct CivilDate: Comparable, Hashable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(_ iso: String) {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard iso.count == 10, parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...Self.daysIn(month: m, year: y)).contains(d) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// Days since 1 Mar 0000 in the proleptic Gregorian calendar.
    var ordinal: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe
    }

    init(ordinal: Int) {
        let era = (ordinal >= 0 ? ordinal : ordinal - 146096) / 146097
        let doe = ordinal - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: d)
    }

    func adding(days: Int) -> CivilDate { CivilDate(ordinal: ordinal + days) }

    /// 1 is Sunday through 7, Saturday. 1 Mar 0000 was a Wednesday.
    var weekday: Int { ((ordinal + 3) % 7 + 7) % 7 + 1 }

    /// The ordinal of the Monday that starts this date's week.
    var mondayOrdinal: Int { ordinal - (weekday + 5) % 7 }

    var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    static func < (a: CivilDate, b: CivilDate) -> Bool { a.ordinal < b.ordinal }
}
