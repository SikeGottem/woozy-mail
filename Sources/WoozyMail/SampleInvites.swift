// Made-up invitation emails' calendar files for the invites scenario (--demo pictures and tests): a Gmail invite that clashes, an Outlook series in a Windows time zone, and a cancelled one. example.com addresses only.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension SampleMailService {
    /// The thread ids, accounts and calendar files of the invites scenario.
    static let inviteThreads = (review: "invite-review", tutorial: "invite-tutorial", cancelled: "invite-cancelled")
    static let reviewUID = "fernhill-brand-review-2026@example.com"

    /// Friday 4:30 pm, the day after `now`'s Thursday in the pictures: over "Marek's birthday drinks" on the sample calendar.
    static func reviewStart(now: Date) -> Date {
        let friday = LocalTime.calendar.date(byAdding: .day, value: 1, to: LocalTime.calendar.startOfDay(for: now)) ?? now
        return LocalTime.calendar.date(bySettingHour: 16, minute: 30, second: 0, of: friday) ?? friday
    }

    /// The calendar file for one of the scenario's attachment ids, else nil.
    static func sampleInviteFile(attachmentID: String, now: Date) -> String? {
        let review = reviewStart(now: now)
        switch attachmentID {
        case "\(inviteThreads.review)-a1":
            return ics(method: "REQUEST", lines: [
                "UID:\(reviewUID)", "SEQUENCE:0", "DTSTART:\(utc(review))", "DTEND:\(utc(review.addingTimeInterval(3600)))",
                "SUMMARY:Fernhill brand review", "LOCATION:Fernhill office\\, Marrickville",
                "ORGANIZER;CN=Maren Holt:mailto:maren@example.com",
                "ATTENDEE;CN=Maren Holt;PARTSTAT=ACCEPTED:mailto:maren@example.com",
                "ATTENDEE;CN=\"Priya, Fernhill\";PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:priya@example.com",
                "ATTENDEE;CN=Alex Chen;PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:\(freelance.email)",
            ])
        case "\(inviteThreads.tutorial)-a1":
            let monday = LocalTime.calendar.date(byAdding: .day, value: 4, to: LocalTime.calendar.startOfDay(for: now)) ?? now
            return ics(method: "REQUEST", lines: [
                "UID:040000008200E00074C5B7101A82E008000000003C2D1B5D", "SEQUENCE:1",
                "DTSTART;TZID=AUS Eastern Standard Time:\(local(monday, hour: 11))", "DTEND;TZID=AUS Eastern Standard Time:\(local(monday, hour: 12))",
                "RRULE:FREQ=WEEKLY;COUNT=6", "SUMMARY:Week 6 tutorial swap", "LOCATION:Room G04",
                "ORGANIZER;CN=Sam Tutor:mailto:tutor@example.com",
                "ATTENDEE;CN=Alex Chen;PARTSTAT=NEEDS-ACTION:mailto:\(northfield.email)",
            ])
        case "\(inviteThreads.cancelled)-a1":
            let saturday = LocalTime.calendar.date(byAdding: .day, value: 2, to: LocalTime.calendar.startOfDay(for: now)) ?? now
            return ics(method: "CANCEL", lines: [
                "UID:tidepool-playtest-42@example.com", "SEQUENCE:2", "STATUS:CANCELLED",
                "DTSTART:\(utc(LocalTime.calendar.date(bySettingHour: 14, minute: 0, second: 0, of: saturday) ?? saturday))",
                "DTEND:\(utc(LocalTime.calendar.date(bySettingHour: 16, minute: 0, second: 0, of: saturday) ?? saturday))",
                "SUMMARY:Tidepool map playtest", "ORGANIZER;CN=Marek:mailto:marek@example.com",
                "ATTENDEE;PARTSTAT=ACCEPTED:mailto:\(personal.email)",
            ])
        default:
            return nil
        }
    }

    /// The Gmail invite's event as Google would have put it on the sample calendar: not answered yet, with guests.
    static func reviewEvent(now: Date) -> CalendarEvent {
        let start = reviewStart(now: now)
        var event = CalendarEvent(id: "freelance/invite-review-event", eventID: "invite-review-event", calendarID: "freelance",
                                  accountEmail: freelance.email, title: "Fernhill brand review", start: start, end: start.addingTimeInterval(3600),
                                  isAllDay: false, location: "Fernhill office, Marrickville", guestCount: 2, myResponse: "needsAction")
        event.iCalUID = reviewUID
        return event
    }

    private static func ics(method: String, lines: [String]) -> String {
        (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Example//Sample invites//EN", "METHOD:\(method)", "BEGIN:VEVENT"]
            + lines + ["END:VEVENT", "END:VCALENDAR"]).joined(separator: "\r\n") + "\r\n"
    }

    private static func utc(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d%02d%02dT%02d%02d00Z", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    private static func local(_ day: Date, hour: Int) -> String {
        let c = LocalTime.calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d%02d%02dT%02d0000", c.year ?? 0, c.month ?? 0, c.day ?? 0, hour)
    }
}
