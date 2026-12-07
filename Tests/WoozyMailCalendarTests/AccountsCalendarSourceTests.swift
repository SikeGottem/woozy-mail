// Tests the calendar over several Google accounts with fake per-account sources: every account's calendars listed, a calendar shared into two listed once, events read and changes sent through the account each calendar belongs to, and one failing account not hiding the rest.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailCalendar

private final class Book: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    func add(_ line: String) { lock.withLock { log.append(line) } }
    var all: [String] { lock.withLock { log } }
}

private struct FakeAccountCalendar: CalendarSource {
    let account: String
    let book: Book
    var fails = false

    func calendars() async throws -> [CalendarInfo] {
        book.add("\(account) calendars")
        if fails { throw MailError("gog: \(account) is signed out") }
        return [CalendarInfo(id: account, accountEmail: account, title: "Main", isPrimary: true),
                CalendarInfo(id: "holidays@group.example", accountEmail: account, title: "Holidays")]
    }

    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        book.add("\(account) events \(calendars.map(\.id).sorted().joined(separator: ","))")
        if fails { throw MailError("gog: \(account) is signed out") }
        return calendars.map { CalendarEvent(id: "\($0.id)/e", eventID: "e", calendarID: $0.id, accountEmail: account, title: "\($0.title) of \(account)",
                                              start: from.addingTimeInterval(account.hasPrefix("b") ? 60 : 0), end: from.addingTimeInterval(3600), isAllDay: false) }
    }

    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        book.add("\(account) create in \(calendar.id)")
        return CalendarEvent(id: "\(calendar.id)/new", eventID: "new", calendarID: calendar.id, accountEmail: account, title: draft.title,
                             start: draft.start, end: draft.end, isAllDay: false)
    }

    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        book.add("\(account) update \(event.id)")
        return event
    }

    func delete(_ event: CalendarEvent) async throws { book.add("\(account) delete \(event.id)") }
}

@Suite("Calendar over several accounts")
struct AccountsCalendarSourceTests {
    let from = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func everyAccountsCalendarsAreListedAndASharedOneOnce() async throws {
        let book = Book()
        let source = AccountsCalendarSource(accounts: ["a@example.com", "b@example.com", "A@example.com"]) { FakeAccountCalendar(account: $0, book: book) }
        #expect(source.accounts == ["a@example.com", "b@example.com"])
        let lists = try await source.calendars()
        #expect(lists.map(\.id) == ["a@example.com", "holidays@group.example", "b@example.com"])
        #expect(lists.filter(\.isPrimary).map(\.accountEmail) == ["a@example.com", "b@example.com"])

        let events = try await source.events(in: lists, from: from, to: from.addingTimeInterval(86_400))
        #expect(Set(book.all.filter { $0.contains("events") }) == ["a@example.com events a@example.com,holidays@group.example", "b@example.com events b@example.com"])
        #expect(Set(events.map(\.id)).count == events.count)
        #expect(events.count == 3)
    }

    @Test func changesGoThroughTheAccountTheCalendarBelongsTo() async throws {
        let book = Book()
        let source = AccountsCalendarSource(accounts: ["a@example.com", "b@example.com"]) { FakeAccountCalendar(account: $0, book: book) }
        let second = CalendarInfo(id: "b@example.com", accountEmail: "b@example.com", title: "Main", isPrimary: true)
        let made = try await source.create(EventDraft(title: "Tutorial", start: from, end: from.addingTimeInterval(3600), isAllDay: false), in: second)
        _ = try await source.update(made, to: EventDraft(title: "Tutorial", start: from, end: from.addingTimeInterval(7200), isAllDay: false))
        try await source.delete(made)
        #expect(book.all == ["b@example.com create in b@example.com", "b@example.com update b@example.com/new", "b@example.com delete b@example.com/new"])
    }

    @Test func oneFailingAccountDoesNotHideTheOthers() async throws {
        let book = Book()
        let source = AccountsCalendarSource(accounts: ["a@example.com", "b@example.com"]) {
            FakeAccountCalendar(account: $0, book: book, fails: $0.hasPrefix("a"))
        }
        let lists = try await source.calendars()
        #expect(lists.map(\.accountEmail).allSatisfy { $0 == "b@example.com" })
        let events = try await source.events(in: lists, from: from, to: from.addingTimeInterval(86_400))
        #expect(events.count == 2)

        let allBroken = AccountsCalendarSource(accounts: ["a@example.com"]) { FakeAccountCalendar(account: $0, book: book, fails: true) }
        await #expect(throws: MailError.self) { try await allBroken.calendars() }
    }
}
