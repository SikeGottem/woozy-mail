// Checks that days and hours follow the zone the app runs in: with the Mac in New York, a Google event, a search's dates, quiet
// hours, quick add and the zone handed to gog and claude are all New York's, and tests, the demo and pictures stay on Sydney.
import Foundation
import Testing
@testable import WoozyMail
@testable import WoozyMailCalendar
@testable import WoozyMailClaude
import WoozyMailCore

@Suite(.serialized) @MainActor struct TimeZoneTests {
    private let newYork = TimeZone(identifier: "America/New_York")!

    /// Runs `body` with the app's zone pinned to New York, and puts it back after.
    private func inNewYork(_ body: () throws -> Void) rethrows {
        LocalTime.pinned = newYork
        defer { LocalTime.pinned = nil }
        try body()
    }

    private func newYorkDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func testsAndPicturesStayOnSydneyUnlessPinned() {
        #expect(LocalTime.pinned == nil)
        #expect(LocalTime.timeZone.identifier == "Australia/Sydney")
        inNewYork { #expect(LocalTime.timeZone.identifier == "America/New_York") }
        #expect(LocalTime.timeZone.identifier == "Australia/Sydney")
    }

    @Test func aGoogleEventLandsOnNewYorkHours() throws {
        try inNewYork {
            // 1 pm in Sydney's summer is 9 pm the evening before in New York.
            let object: [String: Any] = ["id": "e1", "summary": "Studio crit",
                                         "start": ["dateTime": "2026-12-03T13:00:00+11:00"], "end": ["dateTime": "2026-12-03T14:00:00+11:00"]]
            let event = try #require(GogCalendarSource.parseEvent(object, calendar: "primary", account: "alex@example.com"))
            let parts = LocalTime.calendar.dateComponents([.day, .hour], from: event.start)
            #expect(parts.day == 2)
            #expect(parts.hour == 21)
            #expect(LocalTime.dayString(event.start) == "2026-12-02")
        }
    }

    @Test func anAllDayEventIsThatDayHere() throws {
        try inNewYork {
            let object: [String: Any] = ["id": "e2", "summary": "Trip", "start": ["date": "2026-12-05"], "end": ["date": "2026-12-06"]]
            let event = try #require(GogCalendarSource.parseEvent(object, calendar: "primary", account: "alex@example.com"))
            #expect(event.isAllDay)
            #expect(LocalTime.dayString(event.start) == "2026-12-05")
            #expect(LocalTime.calendar.component(.hour, from: event.start) == 0)
        }
    }

    @Test func searchDatesAreNewYorkDays() {
        inNewYork {
            // 10 pm on 2 December in New York is already 3 December in Sydney.
            let late = MailMessage(id: "m", threadID: "t", from: MailAddress(email: "sam@example.com"), subject: "Plans",
                                   date: newYorkDate(2026, 12, 2, 22), bodyText: "")
            let thread = MailThread(id: "t", accountID: "a", subject: "Plans", messages: [late])
            let now = newYorkDate(2026, 12, 10, 9)
            #expect(MailQuery("before:2026-12-03").matches(thread, inInbox: nil, now: now))
            #expect(!MailQuery("after:2026-12-03").matches(thread, inInbox: nil, now: now))
        }
    }

    @Test func quietHoursAreNewYorkHours() {
        inNewYork {
            let quiet = QuietHours(from: 22, to: 7)
            #expect(quiet.contains(newYorkDate(2026, 12, 2, 23)))
            #expect(!quiet.contains(newYorkDate(2026, 12, 2, 12)))
        }
    }

    @Test func quickAddReadsTheTimeHere() {
        inNewYork {
            let now = newYorkDate(2026, 12, 2, 9)  // a Wednesday morning
            let reading = QuickAdd.parse("lunch with Sam fri 1pm", now: now)
            let event = reading.resolve(now: now, fallbackDay: now, startOn: { $0 }, length: 3600)
            let parts = LocalTime.calendar.dateComponents([.weekday, .day, .hour], from: event.start)
            #expect(parts.weekday == 6)
            #expect(parts.day == 4)
            #expect(parts.hour == 13)
        }
    }

    @Test func gogAndClaudeAreToldTheSameZone() {
        inNewYork {
            #expect(ClaudeCommand.childEnvironment(["HOME": "/tmp"]).contains("TZ=America/New_York"))
        }
        #expect(ClaudeCommand.childEnvironment(["HOME": "/tmp"]).contains("TZ=Australia/Sydney"))
    }
}
