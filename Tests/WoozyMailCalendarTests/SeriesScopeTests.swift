// Checks changes and deletes of a repeating event's occurrences through gog: the series id is read and kept, the exact arguments for only this one, this and following, and all of them, the series' own start moved for an all-events time change, and that no repeating write ever leaves out its scope. A fake runner only; gog never runs.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailCalendar

private final class Fake: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    private let handler: @Sendable ([String]) -> ShellResult
    init(_ handler: @escaping @Sendable ([String]) -> ShellResult) { self.handler = handler }
    var calls: [[String]] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(arguments) }
        return handler(arguments)
    }
}

private let me = "me@example.test"
private func ok(_ json: String) -> ShellResult { ShellResult(status: 0, stdout: json, stderr: "") }
private func source(_ runner: Fake) -> GogCalendarSource { GogCalendarSource(accountEmail: me, runner: runner, gogPath: "/fake/gog") }
private func sydney(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// The Thursday 10 Dec occurrence of a weekly standup whose series began on Thursday 5 Nov.
private func occurrence(series: String? = "std", original: String? = "2026-12-10T09:00:00+11:00") -> CalendarEvent {
    CalendarEvent(id: "work@example.test/std_20261209T220000Z", eventID: "std_20261209T220000Z", calendarID: "work@example.test", accountEmail: me,
                  title: "Standup", start: sydney(2026, 12, 10, 9), end: sydney(2026, 12, 10, 9, 30), isAllDay: false,
                  isRecurring: true, originalStart: original, seriesID: series)
}
private let seriesReply = ok(#"{"event":{"id":"std","summary":"Standup","start":{"dateTime":"2026-11-05T09:00:00+11:00"},"end":{"dateTime":"2026-11-05T09:30:00+11:00"},"recurrence":["RRULE:FREQ=WEEKLY"]}}"#)
private let updateBase = ["calendar", "update", "--account=me@example.test", "--json", "--no-input"]
private let deleteBase = ["calendar", "delete", "--account=me@example.test", "--force", "--no-input", "--json"]

// MARK: - Reading the series

@Test func anOccurrenceKeepsItsSeriesID() async throws {
    let item = #"{"id":"std_20261209T220000Z","summary":"Standup","recurringEventId":"std","originalStartTime":{"dateTime":"2026-12-10T09:00:00+11:00"},"start":{"dateTime":"2026-12-10T09:00:00+11:00"},"end":{"dateTime":"2026-12-10T09:30:00+11:00"}}"#
    let plain = #"{"id":"lunch","summary":"Lunch","recurringEventId":"ignored-when-not-repeating","start":{"dateTime":"2026-12-10T12:00:00+11:00"},"end":{"dateTime":"2026-12-10T13:00:00+11:00"}}"#
    let parsed = GogCalendarSource.parseEvent(try #require(GogCalendarSource.jsonObject(item)), calendar: "work@example.test", account: me)
    #expect(parsed?.seriesID == "std" && parsed?.isRecurring == true)
    // Any recurringEventId makes it a repeat; one that is empty does not, and carries no series.
    let empty = plain.replacingOccurrences(of: "ignored-when-not-repeating", with: "")
    let none = GogCalendarSource.parseEvent(try #require(GogCalendarSource.jsonObject(empty)), calendar: "work@example.test", account: me)
    #expect(none?.seriesID == nil && none?.isRecurring == false)
}

@Test func aCacheFromBeforeTheSeriesWasKeptStillLoads() throws {
    // An event written before `seriesID` existed has no such key.
    let old = #"{"accountEmail":"me@example.test","calendarID":"c","end":"2026-12-10T00:00:00Z","eventID":"e","guestCount":0,"id":"c/e","isAllDay":false,"isFree":false,"isRecurring":true,"start":"2026-12-09T23:00:00Z","title":"Old"}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let event = try decoder.decode(CalendarEvent.self, from: Data(old.utf8))
    #expect(event.seriesID == nil && event.isRecurring)
}

@Test func scopesNeedTheSeriesAndTheOccurrencesOwnDate() {
    let gog = source(Fake { _ in ok("{}") })
    #expect(gog.scopes(for: occurrence()) == [.single, .future, .all])
    // Without its series (an old cache) or its own date, only this one, as before.
    #expect(gog.scopes(for: occurrence(series: nil)) == [.single])
    #expect(gog.scopes(for: occurrence(original: nil)) == [.single])
    var plain = occurrence(series: nil, original: nil)
    plain.isRecurring = false
    #expect(gog.scopes(for: plain) == [.single])
}

// MARK: - Changes

@Test func onlyThisOneNamesTheOccurrenceWithItsDateAsBefore() async throws {
    let runner = Fake { _ in ok(#"{"id":"std_20261209T220000Z","summary":"Standup","start":{"dateTime":"2026-12-10T09:15:00+11:00"},"end":{"dateTime":"2026-12-10T09:45:00+11:00"}}"#) }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 9, 15), end: sydney(2026, 12, 10, 9, 45))
    _ = try await source(runner).update(occurrence(), to: draft, scope: .single)
    #expect(runner.calls == [updateBase + ["--summary=Standup", "--from=2026-12-10T09:15:00+11:00", "--to=2026-12-10T09:45:00+11:00", "--location=", "--description=",
                                           "--scope=single", "--original-start=2026-12-10T09:00:00+11:00", "--", "work@example.test", "std_20261209T220000Z"]])
}

@Test func thisAndFollowingSendsTheNewTimesFromThisOccurrence() async throws {
    let runner = Fake { _ in ok(#"{"event":{"id":"std"}}"#) }
    let draft = EventDraft(title: "Team standup", start: sydney(2026, 12, 10, 9, 30), end: sydney(2026, 12, 10, 10), location: "Room 2")
    let changed = try await source(runner).update(occurrence(), to: draft, scope: .future)
    #expect(runner.calls == [updateBase + ["--summary=Team standup", "--from=2026-12-10T09:30:00+11:00", "--to=2026-12-10T10:00:00+11:00", "--location=Room 2", "--description=",
                                           "--scope=future", "--original-start=2026-12-10T09:00:00+11:00", "--", "work@example.test", "std"]])
    // Google answers with the series; what comes back is this occurrence as changed.
    #expect(changed.id == occurrence().id && changed.title == "Team standup" && changed.start == sydney(2026, 12, 10, 9, 30))
}

@Test func allEventsWithTheSameTimesLeavesTheTimesOut() async throws {
    let runner = Fake { _ in ok("{}") }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 9), end: sydney(2026, 12, 10, 9, 30), notes: "Bring blockers")
    _ = try await source(runner).update(occurrence(), to: draft, scope: .all)
    // No --from or --to: sending this occurrence's day would move the whole series to start here.
    #expect(runner.calls == [updateBase + ["--summary=Standup", "--location=", "--description=Bring blockers", "--scope=all", "--", "work@example.test", "std"]])
}

@Test func allEventsWithNewTimesMovesTheSeriesOwnStartByTheSameAmount() async throws {
    let runner = Fake { args in args.contains("event") ? seriesReply : ok("{}") }
    // This Thursday's 9:00 moved to Friday 9:30 for an hour.
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 11, 9, 30), end: sydney(2026, 12, 11, 10, 30))
    _ = try await source(runner).update(occurrence(), to: draft, scope: .all)
    #expect(runner.calls.count == 2)
    #expect(runner.calls.first == ["calendar", "event", "--account=me@example.test", "--json", "--", "work@example.test", "std"])
    // The series began Thursday 5 Nov; it now begins Friday 6 Nov at 9:30, an hour long.
    #expect(runner.calls.last == updateBase + ["--summary=Standup", "--from=2026-11-06T09:30:00+11:00", "--to=2026-11-06T10:30:00+11:00", "--location=", "--description=",
                                               "--scope=all", "--", "work@example.test", "std"])
}

@Test func allEventsStopsWhenTheSeriesCantBeRead() async {
    let runner = Fake { args in args.contains("event") ? ok("nope") : ok("{}") }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 10), end: sydney(2026, 12, 10, 10, 30))
    do { _ = try await source(runner).update(occurrence(), to: draft, scope: .all); Issue.record("should have thrown") }
    catch { #expect((error as? MailError)?.message.contains("nothing was changed") == true) }
    #expect(runner.calls.count == 1, "nothing is written after a failed read")
}

@Test func seriesTimesKeepWholeDaysForAllDay() {
    let first = CalendarEvent(id: "c/s", eventID: "s", calendarID: "c", accountEmail: me, title: "Bins", start: sydney(2026, 11, 2), end: sydney(2026, 11, 3), isAllDay: true)
    var occ = occurrence()
    occ.start = sydney(2026, 12, 7); occ.end = sydney(2026, 12, 8); occ.isAllDay = true
    let draft = EventDraft(title: "Bins", start: sydney(2026, 12, 8), end: sydney(2026, 12, 10), isAllDay: true)
    let times = GogCalendarSource.seriesTimes(first: first, occurrence: occ, draft: draft)
    #expect(times.start == sydney(2026, 11, 3) && times.end == sydney(2026, 11, 5))
}

@Test func scopesPastOneNeedTheSeries() async {
    let runner = Fake { _ in ok("{}") }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 9), end: sydney(2026, 12, 10, 9, 30))
    for scope in [SeriesScope.future, .all] {
        do { _ = try await source(runner).update(occurrence(series: nil), to: draft, scope: scope); Issue.record("should have thrown") }
        catch { #expect(error is MailError) }
        do { try await source(runner).delete(occurrence(series: nil), scope: scope); Issue.record("should have thrown") }
        catch { #expect(error is MailError) }
    }
    #expect(runner.calls.isEmpty)
}

// MARK: - Deletes

@Test func deleteArgumentsForEachScope() async throws {
    let runner = Fake { _ in ok("{}") }
    for scope in SeriesScope.allCases { try await source(runner).delete(occurrence(), scope: scope) }
    #expect(runner.calls == [
        deleteBase + ["--scope=single", "--original-start=2026-12-10T09:00:00+11:00", "--", "work@example.test", "std_20261209T220000Z"],
        deleteBase + ["--scope=future", "--original-start=2026-12-10T09:00:00+11:00", "--", "work@example.test", "std"],
        deleteBase + ["--scope=all", "--", "work@example.test", "std"],
    ])
}

@Test func anOccurrenceWithoutItsSeriesStillNamesItselfForOnlyThisOne() async throws {
    let runner = Fake { _ in ok("{}") }
    try await source(runner).delete(occurrence(series: nil), scope: .single)
    #expect(runner.calls.first == deleteBase + ["--scope=single", "--original-start=2026-12-10T09:00:00+11:00", "--", "work@example.test", "std_20261209T220000Z"])
}

/// gog's own default scope is all, so a repeating write that left the flag out would reach every occurrence.
@Test func noRepeatingWriteLeavesOutItsScope() async throws {
    let runner = Fake { args in args.contains("event") ? seriesReply : ok(#"{"id":"std_20261209T220000Z","start":{"dateTime":"2026-12-10T09:00:00+11:00"},"end":{"dateTime":"2026-12-10T09:30:00+11:00"}}"#) }
    let gog = source(runner)
    let moved = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 10), end: sydney(2026, 12, 10, 10, 30))
    for scope in SeriesScope.allCases {
        _ = try await gog.update(occurrence(), to: moved, scope: scope)
        try await gog.delete(occurrence(), scope: scope)
    }
    _ = try await gog.update(occurrence(), to: moved)
    _ = try await gog.retime(occurrence(), start: moved.start, end: moved.end)
    try await gog.delete(occurrence())
    let writes = runner.calls.filter { $0.contains("update") || $0.contains("delete") }
    #expect(writes.count == 9)
    for write in writes { #expect(write.contains { $0.hasPrefix("--scope=") }, "\(write) has no scope") }
}

// MARK: - Every account

private struct Recorder: CalendarSource {
    let log: Log
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _lines: [String] = []
        var lines: [String] { lock.withLock { _lines } }
        func add(_ line: String) { lock.withLock { _lines.append(line) } }
    }
    func calendars() async throws -> [CalendarInfo] { [] }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { [] }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw MailError("no") }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { log.add("update"); return event }
    func delete(_ event: CalendarEvent) async throws { log.add("delete") }
    func scopes(for event: CalendarEvent) -> [SeriesScope] { SeriesScope.allCases }
    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent { log.add("update \(scope)"); return event }
    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws { log.add("delete \(scope)") }
}

@Test func theAccountsSourcePassesTheScopeToTheEventsOwnAccount() async throws {
    let log = Recorder.Log()
    let accounts = AccountsCalendarSource(accounts: [me]) { _ in Recorder(log: log) }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 9), end: sydney(2026, 12, 10, 9, 30))
    #expect(accounts.scopes(for: occurrence()) == SeriesScope.allCases)
    _ = try await accounts.update(occurrence(), to: draft, scope: .future)
    try await accounts.delete(occurrence(), scope: .all)
    #expect(log.lines == ["update future", "delete all"])
}

@Test func aSourceWithoutScopesRefusesMoreThanOne() async {
    struct Plain: CalendarSource {
        func calendars() async throws -> [CalendarInfo] { [] }
        func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { [] }
        func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { throw MailError("no") }
        func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { event }
        func delete(_ event: CalendarEvent) async throws {}
    }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 10, 9), end: sydney(2026, 12, 10, 9, 30))
    #expect(Plain().scopes(for: occurrence()) == [.single])
    do { _ = try await Plain().update(occurrence(), to: draft, scope: .all); Issue.record("should have thrown") } catch {}
    do { try await Plain().delete(occurrence(), scope: .future); Issue.record("should have thrown") } catch {}
    _ = try? await Plain().update(occurrence(), to: draft, scope: .single)
}

/// The source the live app builds (every account through gog) offers all three for a repeating event.
@Test func theLiveSourceOffersEveryScope() {
    #expect(AccountsCalendarSource(accounts: [me]).scopes(for: occurrence()) == [.single, .future, .all])
}

@Test func reachesFollowsTheScope() {
    let here = occurrence()
    var earlier = occurrence(); earlier.id = "work@example.test/std_a"; earlier.start = sydney(2026, 12, 3, 9)
    var later = occurrence(); later.id = "work@example.test/std_b"; later.start = sydney(2026, 12, 17, 9)
    var other = occurrence(series: "other"); other.id = "work@example.test/o"; other.start = sydney(2026, 12, 17, 9)
    #expect(here.reaches(here, scope: .single) && !here.reaches(later, scope: .single))
    #expect(here.reaches(later, scope: .future) && !here.reaches(earlier, scope: .future))
    #expect(here.reaches(earlier, scope: .all) && here.reaches(later, scope: .all) && !here.reaches(other, scope: .all))
}
