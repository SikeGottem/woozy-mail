// Tests reading an event's own popup alert from gog's JSON: the one nearest the start, nothing for the calendar's default or email-only alerts.
import Foundation
import Testing
@testable import WoozyMailCalendar

private func parse(_ reminders: String) -> CalendarEvent? {
    let json = #"{"id":"e1","summary":"Call","start":{"dateTime":"2026-12-01T10:00:00+11:00"},"end":{"dateTime":"2026-12-01T11:00:00+11:00"}\#(reminders)}"#
    return GogCalendarSource.parseEvent(GogCalendarSource.jsonObject(json)!, calendar: "c", account: "me@example.com")
}

@Test func anEventsOwnPopupAlertIsRead() {
    #expect(parse(#","reminders":{"useDefault":false,"overrides":[{"method":"popup","minutes":30},{"method":"popup","minutes":5}]}"#)?.alertMinutes == 5)
    #expect(parse(#","reminders":{"useDefault":false,"overrides":[{"method":"email","minutes":15},{"method":"popup","minutes":60}]}"#)?.alertMinutes == 60)
    #expect(parse(#","reminders":{"useDefault":false,"overrides":[{"method":"email","minutes":15}]}"#)?.alertMinutes == nil)
    #expect(parse(#","reminders":{"useDefault":true}"#)?.alertMinutes == nil)
    #expect(parse("")?.alertMinutes == nil)
}
