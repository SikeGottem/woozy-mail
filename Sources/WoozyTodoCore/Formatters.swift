// Shared date formatters and Gregorian calendars: making a DateFormatter costs far more than using one, and the merge and every row ask for the same few patterns thousands of times.
import Foundation

/// Formatters are made once per pattern, locale and zone and never changed after, which is what makes sharing them across threads safe
/// (DateFormatter and ISO8601DateFormatter are thread-safe for parsing and formatting once configured).
public enum Formatters {
    private struct Key: Hashable {
        let pattern: String
        let locale: String
        let timeZone: String?
        let gregorian: Bool
        let lenient: Bool?
        let lowerAmPm: Bool
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var dates: [Key: DateFormatter] = [:]
    nonisolated(unsafe) private static var calendars: [String: Calendar] = [:]
    nonisolated(unsafe) private static var iso: [Bool: ISO8601DateFormatter] = [:]

    /// A configured DateFormatter. Callers must not change it.
    public static func date(_ pattern: String, locale: String, timeZone: TimeZone?, gregorian: Bool = true, lenient: Bool? = nil,
                            lowerAmPm: Bool = false) -> DateFormatter {
        let key = Key(pattern: pattern, locale: locale, timeZone: timeZone?.identifier, gregorian: gregorian, lenient: lenient, lowerAmPm: lowerAmPm)
        lock.lock()
        defer { lock.unlock() }
        if let known = dates[key] { return known }
        let formatter = DateFormatter()
        if gregorian { formatter.calendar = Calendar(identifier: .gregorian) }
        formatter.locale = Locale(identifier: locale)
        if let timeZone { formatter.timeZone = timeZone }
        formatter.dateFormat = pattern
        if let lenient { formatter.isLenient = lenient }
        if lowerAmPm {
            formatter.amSymbol = "am"
            formatter.pmSymbol = "pm"
        }
        dates[key] = formatter
        return formatter
    }

    /// The Gregorian calendar in a zone.
    public static func gregorian(_ timeZone: TimeZone) -> Calendar {
        lock.lock()
        defer { lock.unlock() }
        if let known = calendars[timeZone.identifier] { return known }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendars[timeZone.identifier] = calendar
        return calendar
    }

    /// Internet date-time, with or without fractional seconds.
    public static func iso8601(fractional: Bool) -> ISO8601DateFormatter {
        lock.lock()
        defer { lock.unlock() }
        if let known = iso[fractional] { return known }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        iso[fractional] = formatter
        return formatter
    }

    /// "yyyy-MM-dd HH:mm:ss" in UTC, as SQLite's datetime('now') writes it.
    public static var sqliteStamp: DateFormatter { date("yyyy-MM-dd HH:mm:ss", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC")) }
}
