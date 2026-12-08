// Turns the on-device model's reading of a typed task into a ParsedDue: the model proposes a title and a date shape, this code decides.
import Foundation

/// A date as the model may describe it. It never writes a calendar date itself; `resolveSmartCapture` works the date out.
public enum ModelDate: Equatable, Sendable {
    case none
    case today
    case tomorrow
    /// 1 = Sunday ... 7 = Saturday (Calendar's numbering). `next` means the one in the following week.
    case weekday(Int, next: Bool)
    case inDays(Int)
    case dayMonth(day: Int, month: Int, year: Int?)
}

public struct ModelReading: Equatable, Sendable {
    public var title: String
    public var date: ModelDate
    /// "HH:mm", 24-hour.
    public var time: String?

    public init(title: String, date: ModelDate = .none, time: String? = nil) {
        self.title = title
        self.date = date
        self.time = time
    }
}

/// True when the text has any word a date could come from. Without one, a model date is dropped, so "buy milk" never gets a date.
public func hasDateWord(_ raw: String) -> Bool {
    let lower = raw.lowercased()
    if lower.contains(where: \.isNumber) { return true }
    let words = lower.split(whereSeparator: { !$0.isLetter }).map(String.init)
    let stems = ["today", "tonight", "tomorrow", "tmrw", "tmr", "tmw", "tomoz", "arvo", "morning", "evening", "night", "noon", "midday",
                 "week", "weekend", "fortnight", "month", "year", "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun",
                 "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "eod", "eow", "days", "day"]
    return words.contains { word in stems.contains { word.hasPrefix($0) } }
}

/// The model's reading, checked against the deterministic parser. The parser's date and repeat win whenever it found one;
/// the model's date is used only when the parser found none and the text has a date word. A title that's empty or runs long falls back.
public func resolveSmartCapture(_ reading: ModelReading, raw: String, now: Date, calendar: Calendar = sydneyCalendar()) -> ParsedDue {
    let base = parseDueText(raw, now: now, calendar: calendar)
    var result = base
    result.title = cleanModelTitle(reading.title, raw: raw) ?? base.title

    guard base.dueDate == nil, hasDateWord(raw), let date = resolve(reading.date, raw: raw, now: now, calendar: calendar) else { return result }
    result.dueDate = date
    result.dueTime = reading.time.flatMap(validTime)
    return result
}

private func cleanModelTitle(_ title: String, raw: String) -> String? {
    var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'.")))
    // Date words the model left in: the parser takes out what it knows, and the loose times go here.
    let reparsed = parseDueText(trimmed, now: Date())
    if reparsed.dueDate != nil { trimmed = reparsed.title }
    for tail in [" this arvo", " this afternoon", " this morning", " this evening", " tonight", " arvo", " today", " tomorrow", " tmrw"]
    where trimmed.lowercased().hasSuffix(tail) {
        trimmed = String(trimmed.dropLast(tail.count))
    }
    trimmed = trimmed.trimmingCharacters(in: .whitespaces)
    if let first = trimmed.first, first.isLowercase { trimmed = first.uppercased() + trimmed.dropFirst() }
    guard trimmed.count >= 2, trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
    guard trimmed.count <= max(raw.count + 15, Int(Double(raw.count) * 1.4)) else { return nil }
    return trimmed
}

private func validTime(_ text: String) -> String? {
    let parts = text.split(separator: ":")
    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
    return String(format: "%02d:%02d", h, m)
}

private func resolve(_ date: ModelDate, raw: String, now: Date, calendar: Calendar) -> String? {
    let today = calendar.startOfDay(for: now)
    let day: Date?
    switch date {
    case .none:
        return nil
    case .today:
        day = today
    case .tomorrow:
        day = calendar.date(byAdding: .day, value: 1, to: today)
    case .inDays(let n):
        guard (0...366).contains(n) else { return nil }
        day = calendar.date(byAdding: .day, value: n, to: today)
    case .weekday(let weekday, var next):
        guard (1...7).contains(weekday) else { return nil }
        // "next" only counts when it was typed.
        if !raw.lowercased().split(whereSeparator: { !$0.isLetter }).contains("next") { next = false }
        let current = calendar.component(.weekday, from: today)
        var ahead = (weekday - current + 7) % 7
        if ahead == 0 { ahead = 7 }
        if next, ahead < 7 { ahead += 7 }
        day = calendar.date(byAdding: .day, value: ahead, to: today)
    case .dayMonth(let d, let m, let y):
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        let thisYear = calendar.component(.year, from: today)
        var parts = DateComponents(year: y ?? thisYear, month: m, day: d)
        guard var candidate = calendar.date(from: parts), calendar.component(.day, from: candidate) == d else { return nil }
        if y == nil, candidate < today {
            parts.year = thisYear + 1
            guard let later = calendar.date(from: parts) else { return nil }
            candidate = later
        }
        guard candidate >= today else { return nil }
        day = candidate
    }
    guard let day else { return nil }
    let c = calendar.dateComponents([.year, .month, .day], from: day)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}
