// Reads the invitation in an email's calendar file (iCalendar, RFC 5545 with RFC 5546's METHOD): the event, who sent it, your answer, and which calendar event it is.
import Foundation
import WoozyMailCore

/// Your answer to an invitation, in Google Calendar's words (its `responseStatus`).
public enum InviteAnswer: String, CaseIterable, Hashable, Sendable {
    case needsAction, accepted, tentative, declined

    /// An iCalendar PARTSTAT. Nil for one that isn't an answer (DELEGATED, a made-up value).
    public init?(partstat: String) {
        switch partstat.uppercased() {
        case "NEEDS-ACTION": self = .needsAction
        case "ACCEPTED": self = .accepted
        case "TENTATIVE": self = .tentative
        case "DECLINED": self = .declined
        default: return nil
        }
    }

    /// Google's `responseStatus` as gog prints it. Nil for anything else.
    public init?(google: String?) {
        guard let google, let answer = InviteAnswer(rawValue: google) else { return nil }
        self = answer
    }
}

/// The one event an invitation is about, read from its calendar file. Everything in it came in an email: untrusted words, made
/// safe to show (one line, cut to length) and never acted on except through a click.
public struct Invitation: Hashable, Sendable {
    /// What the sender asks: answer this (REQUEST, or ADD), or know that it is off (CANCEL, or a REQUEST whose event is
    /// STATUS:CANCELLED). A file that asks neither (a REPLY, a PUBLISH, a plain "add to calendar" file) is not an invitation.
    public enum Kind: Hashable, Sendable { case request, cancelled }

    public struct Person: Hashable, Sendable {
        public var name: String?
        public var email: String
        /// Their PARTSTAT, for an attendee.
        public var answer: InviteAnswer?
        public init(name: String? = nil, email: String, answer: InviteAnswer? = nil) { self.name = name; self.email = email; self.answer = answer }
        public var displayName: String { MailAddress(name: name, email: email).displayName }
    }

    public var kind: Kind
    public var uid: String
    public var title: String
    /// Nil when the file names a time zone this Mac can't read: no time is shown rather than a wrong one.
    public var start: Date?
    /// The end as an instant (for an all-day event, midnight after the last day, Sydney). Nil when the file gives none.
    public var end: Date?
    public var isAllDay: Bool
    public var location: String?
    public var organizer: Person?
    public var attendees: [Person]
    /// The event has an RRULE (or RDATE): it repeats.
    public var repeats: Bool
    /// Set when the file is about one time of a repeating event.
    public var recurrenceID: Date?
    /// Goes up each time the organizer changes the event; above 0 the invitation is an update.
    public var sequence: Int

    public init(kind: Kind, uid: String, title: String, start: Date?, end: Date?, isAllDay: Bool, location: String? = nil,
                organizer: Person? = nil, attendees: [Person] = [], repeats: Bool = false, recurrenceID: Date? = nil, sequence: Int = 0) {
        self.kind = kind; self.uid = uid; self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay
        self.location = location; self.organizer = organizer; self.attendees = attendees; self.repeats = repeats
        self.recurrenceID = recurrenceID; self.sequence = sequence
    }

    public var isCancelled: Bool { kind == .cancelled }
    public var isUpdate: Bool { sequence > 0 }

    /// The answer the file holds for the first of `addresses` it lists as an attendee.
    public func answer(for addresses: [String]) -> InviteAnswer? {
        let mine = Set(addresses.map { $0.lowercased() })
        return attendees.first { mine.contains($0.email.lowercased()) }?.answer
    }

    /// The event as the mail side states events: a Sydney day, and "HH:MM" times when it has them (an end only on the same
    /// day). Nil when its time could not be read.
    public func briefEvent() -> BriefEvent? {
        guard let start else { return nil }
        let day = LocalTime.dayString(start)
        guard !isAllDay else { return BriefEvent(title: title, date: day, place: location, quote: title) }
        func hhmm(_ date: Date) -> String {
            let parts = LocalTime.calendar.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        let endTime = end.flatMap { $0 > start && LocalTime.dayString($0) == day ? hhmm($0) : nil }
        return BriefEvent(title: title, date: day, time: hhmm(start), endTime: endTime, place: location, quote: title)
    }

    /// The event on the user's calendar this invitation is about: the same iCalUID in the same account. For one time of a
    /// repeating event, that time; otherwise the time nearest the invitation's own start.
    public static func match(_ invitation: Invitation, in events: [CalendarEvent], account: String) -> CalendarEvent? {
        let uid = invitation.uid
        let candidates = events.filter { $0.iCalUID == uid && $0.accountEmail.caseInsensitiveCompare(account) == .orderedSame }
        guard !candidates.isEmpty else { return nil }
        if let wanted = invitation.recurrenceID {
            if let exact = candidates.first(where: { $0.originalStart.flatMap(ICalendar.googleInstant) == wanted || $0.start == wanted }) { return exact }
        }
        guard let start = invitation.start else { return candidates.first }
        return candidates.min { abs($0.start.timeIntervalSince(start)) < abs($1.start.timeIntervalSince(start)) }
    }
}

/// The few parts of iCalendar an invitation needs. Pure: no files, no network.
public enum ICalendar {
    /// Larger files are not read: an invitation is a few kilobytes.
    public static let byteLimit = 256 * 1024

    /// The file's media types and name that say it is a calendar file.
    public static func isCalendarFile(name: String, mimeType: String) -> Bool {
        let type = mimeType.lowercased()
        return type.hasPrefix("text/calendar") || type.hasPrefix("application/ics") || type.hasPrefix("text/x-vcalendar")
            || name.lowercased().hasSuffix(".ics")
    }

    public static func invitation(in text: String) -> Invitation? { invitation(in: Data(text.utf8)) }

    public static func invitation(in data: Data) -> Invitation? {
        guard data.count <= byteLimit else { return nil }
        let unfolded = unfold(data)
        guard let text = String(data: unfolded, encoding: .utf8) ?? String(data: unfolded, encoding: .isoLatin1) else { return nil }

        var method: String?
        var stack: [String] = []
        var events: [[Line]] = []
        // "\r\n" is one Character in Swift, so split on any newline character.
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            guard let line = contentLine(String(raw)) else { continue }
            switch line.name {
            case "BEGIN":
                let component = line.value.uppercased()
                stack.append(component)
                if component == "VEVENT" { events.append([]) }
            case "END":
                if let index = stack.lastIndex(of: line.value.uppercased()) { stack.removeSubrange(index...) }
            default:
                if stack.last == "VCALENDAR", line.name == "METHOD" { method = line.value.trimmingCharacters(in: .whitespaces).uppercased() }
                // Only the event's own lines: an alarm inside it has a DESCRIPTION and a TRIGGER of its own.
                if stack.last == "VEVENT", !events.isEmpty { events[events.count - 1].append(line) }
            }
        }
        // The event itself, not a change to one of its times, when the file carries both.
        guard let lines = events.first(where: { !$0.contains { $0.name == "RECURRENCE-ID" } }) ?? events.first else { return nil }
        func first(_ name: String) -> Line? { lines.first { $0.name == name } }

        let status = first("STATUS")?.value.uppercased()
        let kind: Invitation.Kind
        switch method {
        case "REQUEST", "ADD": kind = status == "CANCELLED" ? .cancelled : .request
        case "CANCEL": kind = .cancelled
        default: return nil
        }
        guard let uid = first("UID")?.value.trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty else { return nil }

        let title = oneLine(unescape(first("SUMMARY")?.value ?? ""), limit: 200)
        let place = oneLine(unescape(first("LOCATION")?.value ?? ""), limit: 300)
        let start = first("DTSTART").flatMap(moment)
        var end: Date?
        if let start, let date = start.date {
            if let stated = first("DTEND").flatMap(moment)?.date, stated > date {
                end = stated
            } else if let length = first("DURATION").flatMap({ duration($0.value) }), length > 0 {
                end = date.addingTimeInterval(length)
            } else if start.allDay {
                end = LocalTime.calendar.date(byAdding: .day, value: 1, to: date)
            }
        }
        return Invitation(
            kind: kind, uid: uid, title: title.isEmpty ? "(No title)" : title, start: start?.date, end: end, isAllDay: start?.allDay ?? false,
            location: place.isEmpty ? nil : place, organizer: first("ORGANIZER").flatMap(person),
            attendees: lines.filter { $0.name == "ATTENDEE" }.compactMap(person),
            repeats: lines.contains { $0.name == "RRULE" || $0.name == "RDATE" },
            recurrenceID: first("RECURRENCE-ID").flatMap(moment)?.date,
            sequence: first("SEQUENCE").flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) } ?? 0)
    }

    // MARK: Lines

    /// One content line: its name and parameters upper-cased (parameter values without their quotes), and its value as written.
    struct Line: Equatable {
        var name: String
        var params: [String: String]
        var value: String
    }

    /// Joins folded lines (a line break followed by one space or tab), working on bytes so a fold inside a multibyte
    /// character still joins into that character.
    static func unfold(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            if byte == 0x0D, i + 2 < bytes.count, bytes[i + 1] == 0x0A, bytes[i + 2] == 0x20 || bytes[i + 2] == 0x09 { i += 3; continue }
            if byte == 0x0A, i + 1 < bytes.count, bytes[i + 1] == 0x20 || bytes[i + 1] == 0x09 { i += 2; continue }
            out.append(byte)
            i += 1
        }
        return Data(out)
    }

    /// Splits `NAME;PARAM=a;PARAM="b:c;d":value` on the first colon outside quotes.
    static func contentLine(_ raw: String) -> Line? {
        let chars = Array(raw)
        var index = 0
        var name = ""
        while index < chars.count, chars[index] != ";", chars[index] != ":" { name.append(chars[index]); index += 1 }
        name = name.trimmingCharacters(in: .whitespaces).uppercased()
        guard !name.isEmpty, index < chars.count else { return nil }
        var params: [String: String] = [:]
        while index < chars.count, chars[index] == ";" {
            index += 1
            var key = ""
            while index < chars.count, chars[index] != "=", chars[index] != ";", chars[index] != ":" { key.append(chars[index]); index += 1 }
            var value = ""
            if index < chars.count, chars[index] == "=" {
                index += 1
                var quoted = false
                while index < chars.count {
                    let c = chars[index]
                    if c == "\"" { quoted.toggle(); index += 1; continue }
                    if !quoted, c == ";" || c == ":" { break }
                    value.append(c)
                    index += 1
                }
            }
            params[key.trimmingCharacters(in: .whitespaces).uppercased()] = value
        }
        guard index < chars.count, chars[index] == ":" else { return nil }
        return Line(name: name, params: params, value: String(chars[(index + 1)...]))
    }

    /// TEXT values: `\,` `\;` `\\` and `\n` (or `\N`) back to what they stand for.
    static func unescape(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var out = ""
        var escaping = false
        for c in text {
            if escaping {
                out.append(c == "n" || c == "N" ? "\n" : c)
                escaping = false
            } else if c == "\\" {
                escaping = true
            } else {
                out.append(c)
            }
        }
        if escaping { out.append("\\") }
        return out
    }

    static func oneLine(_ text: String, limit: Int) -> String {
        let flat = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        let cleaned = String(flat.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(limit))
    }

    /// `mailto:` (any case) and the CN and PARTSTAT parameters. Nil without an address.
    static func person(_ line: Line) -> Invitation.Person? {
        var address = line.value.trimmingCharacters(in: .whitespaces)
        if address.lowercased().hasPrefix("mailto:") { address = String(address.dropFirst(7)) }
        address = address.trimmingCharacters(in: .whitespaces)
        guard address.contains("@"), !address.contains(where: \.isWhitespace) else { return nil }
        let name = line.params["CN"].map { oneLine(unescape($0), limit: 120) }.flatMap { $0.isEmpty || $0.caseInsensitiveCompare(address) == .orderedSame ? nil : $0 }
        return Invitation.Person(name: name, email: address, answer: line.params["PARTSTAT"].flatMap(InviteAnswer.init(partstat:)))
    }

    // MARK: Times

    /// A DTSTART, DTEND or RECURRENCE-ID as an instant: UTC with a Z, in its TZID's zone, Sydney when floating, and a date
    /// alone (VALUE=DATE, or eight digits) as Sydney midnight of that day. `date` is nil when the zone can't be read.
    static func moment(_ line: Line) -> (date: Date?, allDay: Bool)? {
        let value = line.value.trimmingCharacters(in: .whitespaces)
        let digits = value.filter(\.isNumber)
        if line.params["VALUE"]?.uppercased() == "DATE" || (value.count == 8 && digits.count == 8) {
            guard digits.count >= 8 else { return nil }
            let day = "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.dropFirst(6).prefix(2))"
            guard let date = LocalTime.date(fromDay: day) else { return nil }
            return (date, true)
        }
        // YYYYMMDDTHHMMSS, then Z or nothing.
        let parts = value.uppercased().split(separator: "T")
        guard parts.count == 2, parts[0].count == 8, parts[0].allSatisfy(\.isNumber) else { return nil }
        let utc = parts[1].hasSuffix("Z")
        let time = parts[1].prefix(6)
        guard time.count >= 4, time.allSatisfy(\.isNumber) else { return nil }
        let zone: TimeZone?
        if utc { zone = TimeZone(identifier: "UTC") } else if let tzid = line.params["TZID"] { zone = timeZone(tzid) } else { zone = LocalTime.timeZone }
        guard let zone else { return (nil, false) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = Array(parts[0]), t = Array(time)
        func number(_ chars: ArraySlice<Character>) -> Int? { Int(String(chars)) }
        let components = DateComponents(year: number(d[0..<4]), month: number(d[4..<6]), day: number(d[6..<8]),
                                        hour: number(t[0..<2]), minute: number(t[2..<4]), second: t.count >= 6 ? number(t[4..<6]) : 0)
        guard let date = calendar.date(from: components) else { return nil }
        return (date, false)
    }

    /// `P1D`, `PT1H30M`, `P1W` in seconds. Nil for a negative or unreadable one.
    static func duration(_ text: String) -> TimeInterval? {
        let value = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard value.hasPrefix("P") || value.hasPrefix("+P") else { return nil }
        var total: TimeInterval = 0
        var number = ""
        var any = false
        for c in value.drop(while: { $0 != "P" }).dropFirst() {
            if c.isNumber { number.append(c); continue }
            if c == "T" { continue }
            guard let n = Double(number) else { return nil }
            switch c {
            case "W": total += n * 7 * 86400
            case "D": total += n * 86400
            case "H": total += n * 3600
            case "M": total += n * 60
            case "S": total += n
            default: return nil
            }
            number = ""
            any = true
        }
        return any && number.isEmpty ? total : nil
    }

    /// An Olson name ("Australia/Sydney"), one with a vendor prefix ("/mozilla.org/20050126_1/Australia/Sydney"), or the
    /// Windows names Outlook sends ("AUS Eastern Standard Time"). Nil for anything else.
    static func timeZone(_ tzid: String) -> TimeZone? {
        let name = tzid.trimmingCharacters(in: .whitespaces)
        if let zone = TimeZone(identifier: name) { return zone }
        if let olson = windowsZones[name], let zone = TimeZone(identifier: olson) { return zone }
        let pieces = name.split(separator: "/").map(String.init)
        for count in [3, 2] where pieces.count >= count {
            if let zone = TimeZone(identifier: pieces.suffix(count).joined(separator: "/")) { return zone }
        }
        return nil
    }

    static let windowsZones: [String: String] = [
        "AUS Eastern Standard Time": "Australia/Sydney", "E. Australia Standard Time": "Australia/Brisbane",
        "Cen. Australia Standard Time": "Australia/Adelaide", "AUS Central Standard Time": "Australia/Darwin",
        "W. Australia Standard Time": "Australia/Perth", "Tasmania Standard Time": "Australia/Hobart",
        "New Zealand Standard Time": "Pacific/Auckland", "UTC": "UTC", "GMT Standard Time": "Europe/London",
        "W. Europe Standard Time": "Europe/Berlin", "Romance Standard Time": "Europe/Paris", "Central Europe Standard Time": "Europe/Budapest",
        "Eastern Standard Time": "America/New_York", "Central Standard Time": "America/Chicago", "Mountain Standard Time": "America/Denver",
        "Pacific Standard Time": "America/Los_Angeles", "India Standard Time": "Asia/Kolkata", "Singapore Standard Time": "Asia/Singapore",
        "China Standard Time": "Asia/Shanghai", "Tokyo Standard Time": "Asia/Tokyo", "Korea Standard Time": "Asia/Seoul",
        "SE Asia Standard Time": "Asia/Bangkok", "Arabian Standard Time": "Asia/Dubai", "Hawaiian Standard Time": "Pacific/Honolulu",
    ]

    /// Google's original start of one time of a repeating event (RFC 3339, or a date alone) as an instant.
    static func googleInstant(_ text: String) -> Date? {
        if let date = GogCalendarSource.parseInstant(text) { return date }
        return GogCalendarBridge.Day(text).flatMap { LocalTime.date(fromDay: $0.text) }
    }
}
