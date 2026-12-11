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

    @Test func perAccountSourcesAreCachedAcrossReadsAndScopes() async throws {
        let created = Book()
        let book = Book()
        let source = AccountsCalendarSource(accounts: ["a@example.com", "b@example.com", "A@example.com"]) { account in
            created.add(account)
            return FakeAccountCalendar(account: account, book: book)
        }
        #expect(created.all == ["a@example.com", "b@example.com"])

        let event = CalendarEvent(
            id: "a@example.com/e1", eventID: "e1", calendarID: "a@example.com", accountEmail: "A@EXAMPLE.COM",
            title: "Standup", start: from, end: from.addingTimeInterval(3600), isAllDay: false, isRecurring: true,
            originalStart: "2026-12-01T10:00:00+11:00", seriesID: "s1"
        )
        for _ in 0..<20 {
            _ = source.scopes(for: event)
        }
        let calendars = try await source.calendars()
        _ = try await source.events(in: calendars, from: from, to: from.addingTimeInterval(86_400))
        _ = try await source.create(EventDraft(title: "Sync", start: from, end: from.addingTimeInterval(3600)), in: calendars[0])

        #expect(created.all == ["a@example.com", "b@example.com"], "make is only called once per unique account during init")
    }

    @Test func concurrencyIsBoundedAcrossAccountsAndCalendars() async throws {
        final class Tracker: @unchecked Sendable {
            private let lock = NSLock()
            private var inFlight = 0
            private var _peak = 0
            private var _total = 0

            func enter() {
                lock.withLock {
                    inFlight += 1
                    _total += 1
                    if inFlight > _peak { _peak = inFlight }
                }
            }

            func leave() {
                lock.withLock { inFlight -= 1 }
            }

            var peak: Int { lock.withLock { _peak } }
            var total: Int { lock.withLock { _total } }
        }

        final class SlowRunner: CommandRunning, @unchecked Sendable {
            let tracker = Tracker()
            func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
                tracker.enter()
                defer { tracker.leave() }
                try await Task.sleep(for: .milliseconds(25))
                let calID = arguments.last ?? "cal"
                let json = #"{"events":[{"id":"e_\#(calID)","summary":"Ev","start":{"dateTime":"2027-01-15T08:00:00Z"},"end":{"dateTime":"2027-01-15T09:00:00Z"}}]}"#
                return ShellResult(status: 0, stdout: json, stderr: "")
            }
        }

        let runner = SlowRunner()
        let accounts = ["a1@example.com", "a2@example.com", "a3@example.com"]
        let source = AccountsCalendarSource(accounts: accounts, runner: runner, gogPath: "/fake/gog", maxConcurrentFetches: 4)
        var calendars: [CalendarInfo] = []
        for account in accounts {
            for idx in 1...4 {
                calendars.append(CalendarInfo(id: "\(account)-cal-\(idx)", accountEmail: account, title: "Cal \(idx)"))
            }
        }
        let events = try await source.events(in: calendars, from: from, to: from.addingTimeInterval(86_400))
        #expect(runner.tracker.total == 12)
        #expect(runner.tracker.peak <= 4, "expected at most 4 concurrent gog subprocesses, observed \(runner.tracker.peak)")
        #expect(runner.tracker.peak >= 2, "expected concurrent execution up to the limit")
        #expect(events.count == 12)
    }

    @Test func partialFailureRetriesOnceAndReportsFailedCalendarIDsWithoutSilentlyAcceptingMalformedJSON() async throws {
        final class FlakyRunner: CommandRunning, @unchecked Sendable {
            private let lock = NSLock()
            private var attempts: [String: Int] = [:]

            func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
                let calID = arguments.last ?? ""
                let count = lock.withLock {
                    let next = (attempts[calID] ?? 0) + 1
                    attempts[calID] = next
                    return next
                }
                if calID == "transient" && count == 1 {
                    return ShellResult(status: 1, stdout: "", stderr: "rate limit 429")
                }
                if calID == "malformed" {
                    // Valid JSON, exit 0, but missing "events" key -> must be treated as failure, not 0 events.
                    return ShellResult(status: 0, stdout: #"{"ok":true}"#, stderr: "")
                }
                let json = #"{"events":[{"id":"e_\#(calID)","summary":"Ev \#(calID)","start":{"dateTime":"2027-01-15T08:00:00Z"},"end":{"dateTime":"2027-01-15T09:00:00Z"}}]}"#
                return ShellResult(status: 0, stdout: json, stderr: "")
            }
        }

        let source = AccountsCalendarSource(accounts: ["a@example.com"], runner: FlakyRunner(), gogPath: "/fake/gog", maxConcurrentFetches: 4)
        let cals = [
            CalendarInfo(id: "ok", accountEmail: "a@example.com", title: "OK", isPrimary: true),
            CalendarInfo(id: "transient", accountEmail: "a@example.com", title: "Transient"),
            CalendarInfo(id: "malformed", accountEmail: "a@example.com", title: "Malformed"),
        ]
        let batch = try await source.fetchEvents(in: cals, from: from, to: from.addingTimeInterval(86_400))
        #expect(batch.succeededCalendarIDs == ["ok", "transient"])
        #expect(batch.failedCalendarIDs == ["malformed"])
        #expect(batch.events.map(\.calendarID).sorted() == ["ok", "transient"])
    }
}
