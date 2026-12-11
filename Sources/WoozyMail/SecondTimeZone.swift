// An optional second time zone shown beside the calendar's hour gutter and included when sharing free times.
import Foundation
import WoozyMailCore

/// Either off, or one IANA time zone (for example "America/Los_Angeles"). Stored as a preference string.
enum SecondTimeZone: PreferenceValue, Hashable, Sendable {
    case off
    case zone(String)

    struct Preset: Identifiable, Hashable, Sendable {
        var identifier: String
        var city: String
        var code: String
        var id: String { identifier }
    }

    /// Common cities offered in Settings and the command bar, west to east.
    static let presets: [Preset] = [
        Preset(identifier: "America/Los_Angeles", city: "San Francisco", code: "SF"),
        Preset(identifier: "America/New_York", city: "New York", code: "NYC"),
        Preset(identifier: "Europe/London", city: "London", code: "LON"),
        Preset(identifier: "Europe/Berlin", city: "Berlin / Paris", code: "CET"),
        Preset(identifier: "Asia/Dubai", city: "Dubai", code: "DXB"),
        Preset(identifier: "Asia/Kolkata", city: "India", code: "IST"),
        Preset(identifier: "Asia/Singapore", city: "Singapore", code: "SGP"),
        Preset(identifier: "Asia/Tokyo", city: "Tokyo", code: "TYO"),
        Preset(identifier: "Australia/Sydney", city: "Sydney", code: "SYD"),
        Preset(identifier: "Pacific/Auckland", city: "Auckland", code: "AKL"),
        Preset(identifier: "UTC", city: "UTC", code: "UTC"),
    ]

    init?(preference: String) {
        if preference == "off" || preference.isEmpty {
            self = .off
        } else if TimeZone(identifier: preference) != nil {
            self = .zone(preference)
        } else {
            return nil
        }
    }

    var preference: String {
        switch self {
        case .off: "off"
        case .zone(let id): id
        }
    }

    var identifier: String? {
        if case .zone(let id) = self { return id }
        return nil
    }

    var timeZone: TimeZone? {
        identifier.flatMap(TimeZone.init(identifier:))
    }

    /// True when a second zone is picked and differs from the Mac's current offset on `day`.
    func activeTimeZone(differingFrom local: TimeZone, on day: Date) -> TimeZone? {
        guard let other = timeZone, other.identifier != local.identifier else { return nil }
        return other
    }

    var title: String {
        switch self {
        case .off: return "Off"
        case .zone(let id):
            if let preset = Self.presets.first(where: { $0.identifier == id }) { return preset.city }
            return Self.friendlyName(for: id)
        }
    }

    /// Short header label for the calendar gutter ("SF", "LON", "AEDT", etc.).
    static func shortLabel(for zone: TimeZone, at date: Date) -> String {
        if let preset = presets.first(where: { $0.identifier == zone.identifier }) {
            return preset.code
        }
        if let abbr = zone.abbreviation(for: date), !abbr.isEmpty, abbr.count <= 5 {
            return abbr
        }
        return friendlyName(for: zone.identifier).prefix(3).uppercased()
    }

    /// The short city/zone name shown when formatting shared free times ("AEDT", "PST", "UTC").
    static func abbreviation(for zone: TimeZone, at date: Date) -> String {
        if let abbr = zone.abbreviation(for: date), !abbr.isEmpty { return abbr }
        return shortLabel(for: zone, at: date)
    }

    /// The wall-clock label in `secondZone` corresponding to `localHour:00` on `day` in `localZone`.
    /// Includes minutes when the offset isn't a whole hour (e.g. India +05:30 -> "9:30").
    static func hourLabel(
        forLocalHour hour: Int,
        on day: Date,
        localZone: TimeZone = LocalTime.timeZone,
        secondZone: TimeZone,
        clock: ClockStyle = ClockWords.style
    ) -> String {
        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localZone
        let dayStart = localCal.startOfDay(for: day)
        // Use wall-clock hour on `day` (falling back to elapsed hours for a skipped spring-forward hour)
        // so DST transitions never shift the second-timezone gutter by ±1 hour.
        let instant: Date
        if hour >= 0 && hour < 24, let wall = localCal.date(bySettingHour: hour, minute: 0, second: 0, of: dayStart) {
            instant = wall
        } else if let added = localCal.date(byAdding: .hour, value: hour, to: dayStart) {
            instant = added
        } else {
            return ""
        }

        var otherCal = Calendar(identifier: .gregorian)
        otherCal.timeZone = secondZone
        let comps = otherCal.dateComponents([.hour, .minute], from: instant)
        let h = comps.hour ?? 0
        let m = comps.minute ?? 0

        switch clock {
        case .twentyFourHour:
            return String(format: "%02d:%02d", h, m)
        case .twelveHour:
            let meridiem = h < 12 ? "am" : "pm"
            let h12 = h % 12 == 0 ? 12 : h % 12
            if m == 0 {
                return "\(h12)\(meridiem)"
            }
            return String(format: "%d:%02d%@", h12, m, meridiem)
        }
    }

    private static func friendlyName(for identifier: String) -> String {
        identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? identifier
    }
}
