// Checks the calendar data layer: parsing calendars and events, paging, merging, exact gog arguments for every write, errors, and the cache file, all with a fake runner and canned JSON.
import Foundation
#if os(Windows)
import WinSDK
#endif
import Testing
import WoozyMailCore
@testable import WoozyMailCalendar

private final class Fake: CommandRunning, @unchecked Sendable {
    struct Call { var executable: String; var arguments: [String] }
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable ([String]) -> ShellResult
    init(_ handler: @escaping @Sendable ([String]) -> ShellResult) { self.handler = handler }
    var calls: [Call] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(Call(executable: executable, arguments: arguments)) }
        return handler(arguments)
    }
}

private let me = "me@example.test"
private func ok(_ json: String) -> ShellResult { ShellResult(status: 0, stdout: json, stderr: "") }
private func source(_ runner: Fake, gog: String? = "/fake/gog") -> GogCalendarSource { GogCalendarSource(accountEmail: me, runner: runner, gogPath: gog) }
private func cal(_ id: String = "work@example.test", title: String = "Work") -> CalendarInfo { CalendarInfo(id: id, accountEmail: me, title: title) }
private func sydney(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}
private func eventJSON(_ id: String, _ title: String, start: String = "2026-12-01T10:00:00+11:00", end: String = "2026-12-01T11:00:00+11:00", extra: String = "") -> String {
    #"{"id":"\#(id)","summary":"\#(title)","start":{"dateTime":"\#(start)"},"end":{"dateTime":"\#(end)"}\#(extra)}"#
}
private func eventsReply(_ items: [String], token: String? = nil) -> ShellResult {
    ok(#"{"events":[\#(items.joined(separator: ","))]\#(token.map { #","nextPageToken":"\#($0)""# } ?? "")}"#)
}
private let wholeMonth = (from: sydney(2026, 12, 1), to: sydney(2027, 1, 1))
private func mailMessage(_ error: Error) -> String? { (error as? MailError)?.message }

private func recurring(_ original: String? = "2026-12-01T10:00:00+11:00") -> CalendarEvent {
    CalendarEvent(id: "work@example.test/ev_1", eventID: "ev_1", calendarID: "work@example.test", accountEmail: me, title: "Standup",
                  start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11), isAllDay: false, isRecurring: true, originalStart: original)
}
private func plainEvent() -> CalendarEvent {
    CalendarEvent(id: "work@example.test/ev_2", eventID: "ev_2", calendarID: "work@example.test", accountEmail: me, title: "Lunch",
                  start: sydney(2026, 12, 1, 12), end: sydney(2026, 12, 1, 13), isAllDay: false)
}
private let replyEvent = ok(#"{"id":"new1","summary":"Done","htmlLink":"https://calendar.google.com/e/new1","start":{"dateTime":"2026-12-01T10:30:00+11:00"},"end":{"dateTime":"2026-12-01T11:30:00+11:00"}}"#)

// MARK: - Calendars

@Test func parsesCalendarRolesPrimarySelectedAndColour() async throws {
    let runner = Fake { _ in ok("""
    {"calendars":[
      {"id":"me@example.test","summary":"Me","accessRole":"owner","backgroundColor":"#aabbcc","selected":true},
      {"id":"team@example.test","summary":"Team","summaryOverride":"My team","accessRole":"writer","backgroundColor":"#112233","primary":false},
      {"id":"holidays","summary":"Holidays","accessRole":"reader","backgroundColor":"#00ff00","selected":true},
      {"id":"busy","summary":"Busy","accessRole":"freeBusyReader","primary":true},
      {"summary":"No id"}
    ],"nextPageToken":""}
    """) }
    let found = try await source(runner).calendars()
    #expect(runner.calls.first?.executable == "/fake/gog")
    #expect(runner.calls.first?.arguments == ["calendar", "calendars", "--account=me@example.test", "--json", "--max=250"])
    #expect(found.map(\.id) == ["me@example.test", "team@example.test", "holidays", "busy"])
    #expect(found[0] == CalendarInfo(id: me, accountEmail: me, title: "Me", colorHex: "#aabbcc", canEdit: true, isPrimary: true, isSelected: true))
    #expect(found[1].title == "My team" && found[1].canEdit && !found[1].isPrimary && !found[1].isSelected)
    #expect(!found[2].canEdit && found[2].isSelected)
    #expect(!found[3].canEdit && found[3].isPrimary && found[3].colorHex == "#888888" && !found[3].isSelected)
}

@Test func calendarListFollowsItsPageToken() async throws {
    let runner = Fake { args in
        args.contains("--page=p2") ? ok(#"{"calendars":[{"id":"b","summary":"B"}]}"#) : ok(#"{"calendars":[{"id":"a","summary":"A"}],"nextPageToken":"p2"}"#)
    }
    #expect(try await source(runner).calendars().map(\.id) == ["a", "b"])
    #expect(runner.calls.count == 2)
}

@Test func unreadableCalendarListIsPlain() async {
    let runner = Fake { _ in ok("nope") }
    do { _ = try await source(runner).calendars(); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Google Calendar's list of calendars couldn't be read.") }
}

// MARK: - Events

@Test func parsesTimedAllDayRepeatingAndCancelledEvents() async throws {
    let timed = eventJSON("t1", "Planning", extra: #","location":" Room 4 ","description":"<p>Bring <b>notes</b> &amp; coffee</p><div>Line&nbsp;two &#8217;x&#39;</div>","htmlLink":"https://calendar.google.com/e/t1","transparency":"transparent","attendees":[{"email":"me@example.test","self":true,"responseStatus":"accepted"},{"email":"a@x.test","responseStatus":"needsAction"},{"email":"b@x.test","organizer":true}]"#)
    let allDay = #"{"id":"d1","summary":"Holiday","start":{"date":"2026-12-24"},"end":{"date":"2026-12-26"},"htmlLink":"javascript:alert(1)"}"#
    let repeating = eventJSON("r1_20261203", "  ", start: "2026-12-03T09:00:00Z", end: "2026-12-03T09:30:00.500Z", extra: #","recurringEventId":"r1","originalStartTime":{"dateTime":"2026-12-03T20:00:00+11:00"}"#)
    let cancelled = eventJSON("c1", "Gone", extra: #","status":"cancelled""#)
    let runner = Fake { _ in eventsReply([cancelled, repeating, allDay, timed]) }
    let found = try await source(runner).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.eventID) == ["t1", "r1_20261203", "d1"])

    let t = found[0]
    #expect(t.id == "work@example.test/t1" && t.calendarID == "work@example.test" && t.accountEmail == me)
    #expect(t.title == "Planning" && t.start == sydney(2026, 12, 1, 10) && t.end == sydney(2026, 12, 1, 11) && !t.isAllDay)
    #expect(t.location == "Room 4")
    #expect(t.notes == "Bring notes & coffee\nLine two \u{2019}x'")
    #expect(t.webURL?.absoluteString == "https://calendar.google.com/e/t1")
    #expect(t.isFree && !t.isRecurring && t.originalStart == nil)
    #expect(t.guestCount == 2 && t.myResponse == "accepted")

    let d = found[2]
    #expect(d.isAllDay && d.start == sydney(2026, 12, 24) && d.end == sydney(2026, 12, 26))
    #expect(d.webURL == nil && d.myResponse == nil && d.guestCount == 0 && !d.isFree && d.location == nil && d.notes == nil)

    let r = found[1]
    #expect(r.title == "(No title)" && r.isRecurring && r.originalStart == "2026-12-03T20:00:00+11:00")
    #expect(r.start == sydney(2026, 12, 3, 20))
    #expect(r.end.timeIntervalSince(r.start) == 1800.5)
}

@Test func repeatingAllDayOccurrenceKeepsItsDateOnlyOriginalStart() async throws {
    let item = #"{"id":"a_20261205","summary":"Birthday","start":{"date":"2026-12-05"},"end":{"date":"2026-12-06"},"recurringEventId":"a","originalStartTime":{"date":"2026-12-05"}}"#
    let found = try await source(Fake { _ in eventsReply([item]) }).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.first?.originalStart == "2026-12-05" && found.first?.isAllDay == true)
}

@Test func malformedEventsAreSkippedNotErrors() async throws {
    let items = [
        #"{"summary":"no id","start":{"date":"2026-12-02"},"end":{"date":"2026-12-03"}}"#,
        #"{"id":"nostart","summary":"x","end":{"date":"2026-12-03"}}"#,
        #"{"id":"badtime","summary":"x","start":{"dateTime":"yesterday"},"end":{"dateTime":"2026-12-03T10:00:00Z"}}"#,
        #"{"id":"baddate","summary":"x","start":{"date":"2026-02-30"},"end":{"date":"2026-03-01"}}"#,
        #"{"id":"mixed","summary":"x","start":{"date":"2026-12-02"},"end":{"dateTime":"2026-12-03T10:00:00Z"}}"#,
        #"{"id":"backwards","summary":"x","start":{"dateTime":"2026-12-03T10:00:00Z"},"end":{"dateTime":"2026-12-03T09:00:00Z"}}"#,
        #"{"id":"empty","summary":"x","start":{},"end":{}}"#,
        eventJSON("good", "Good"),
    ]
    let found = try await source(Fake { _ in eventsReply(items) }).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.eventID) == ["good"])
}

@Test func onlyEventsOverlappingTheRangeAreKept() async throws {
    let items = [
        eventJSON("before", "Before", start: "2026-11-30T10:00:00+11:00", end: "2026-11-30T11:00:00+11:00"),
        eventJSON("spans", "Spans", start: "2026-11-30T23:00:00+11:00", end: "2026-12-01T01:00:00+11:00"),
        eventJSON("last", "Last", start: "2026-12-31T23:00:00+11:00", end: "2027-01-01T00:00:00+11:00"),
        eventJSON("after", "After", start: "2027-01-01T00:00:00+11:00", end: "2027-01-01T01:00:00+11:00"),
    ]
    let found = try await source(Fake { _ in eventsReply(items) }).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.eventID) == ["spans", "last"])
}

@Test func eventsListingArgumentsAndPaging() async throws {
    let runner = Fake { args in
        args.contains("--page=next1") ? eventsReply([eventJSON("b", "B")], token: "next2")
        : args.contains("--page=next2") ? eventsReply([eventJSON("c", "C")])
        : eventsReply([eventJSON("a", "A")], token: "next1")
    }
    let found = try await source(runner).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.eventID) == ["a", "b", "c"])
    let base = ["calendar", "events", "--account=me@example.test", "--json", "--from=2026-12-01T00:00:00+11:00", "--to=2027-01-01T00:00:00+11:00", "--max=250"]
    #expect(runner.calls.map(\.arguments) == [base + ["--", "work@example.test"], base + ["--page=next1", "--", "work@example.test"], base + ["--page=next2", "--", "work@example.test"]])
}

@Test func pagingStopsAtTwentyPages() async throws {
    let runner = Fake { _ in eventsReply([eventJSON("x", "X")], token: "forever") }
    _ = try await source(runner).events(in: [cal()], from: wholeMonth.from, to: wholeMonth.to)
    #expect(runner.calls.count == 20)
}

@Test func severalCalendarsAreMergedInOrder() async throws {
    let runner = Fake { args in
        if args.last == "a" { return eventsReply([eventJSON("a1", "Zebra", start: "2026-12-02T09:00:00+11:00", end: "2026-12-02T10:00:00+11:00"), eventJSON("a2", "Early", start: "2026-12-01T09:00:00+11:00", end: "2026-12-01T10:00:00+11:00")]) }
        return eventsReply([eventJSON("b1", "Apple", start: "2026-12-02T09:00:00+11:00", end: "2026-12-02T10:00:00+11:00")])
    }
    let found = try await source(runner).events(in: [cal("a", title: "A"), cal("b", title: "B")], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.id) == ["a/a2", "b/b1", "a/a1"])
    #expect(Set(runner.calls.compactMap(\.arguments.last)) == ["a", "b"])
}

@Test func oneCalendarFailingReturnsHealthyCalendarsAndAllFailingThrowsNamingIt() async throws {
    let runner = Fake { args in
        args.last == "bad" ? ShellResult(status: 1, stdout: "", stderr: "retrying\nerror: 403 forbidden\n") : eventsReply([eventJSON("a1", "A")])
    }
    let found = try await source(runner).events(in: [cal("good"), cal("bad", title: "Family")], from: wholeMonth.from, to: wholeMonth.to)
    #expect(found.map(\.id) == ["good/a1"], "one failing shared calendar must not abort the account's healthy calendars")

    do { _ = try await source(runner).events(in: [cal("bad", title: "Family")], from: wholeMonth.from, to: wholeMonth.to); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Couldn't read the events on \"Family\": error: 403 forbidden") }
}

@Test func unreadableEventsReplyNamesTheCalendar() async {
    let runner = Fake { _ in ok("<html>") }
    do { _ = try await source(runner).events(in: [cal(title: "Work")], from: wholeMonth.from, to: wholeMonth.to); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "The events on \"Work\" couldn't be read.") }
}

@Test func noCalendarsRunsNothing() async throws {
    let runner = Fake { _ in eventsReply([]) }
    #expect(try await source(runner).events(in: [], from: wholeMonth.from, to: wholeMonth.to).isEmpty)
    #expect(runner.calls.isEmpty)
}

// MARK: - Create

private let createBase = ["calendar", "create", "work@example.test", "--account=me@example.test", "--json", "--no-input", "--send-updates=none"]

@Test func createTimedSummerEventUsesPlus11() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "Site walk", start: sydney(2026, 12, 1, 10, 30), end: sydney(2026, 12, 1, 11, 30))
    let made = try await source(runner).create(draft, in: cal())
    #expect(runner.calls.first?.arguments == createBase + ["--summary=Site walk", "--from=2026-12-01T10:30:00+11:00", "--to=2026-12-01T11:30:00+11:00"])
    #expect(made.eventID == "new1" && made.id == "work@example.test/new1" && made.webURL?.absoluteString == "https://calendar.google.com/e/new1")
}

@Test func createTimedWinterEventUsesPlus10WithPlaceAndNotes() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "Coffee", start: sydney(2026, 6, 15, 8), end: sydney(2026, 6, 15, 9), location: "Cafe", notes: " Bring the plan ")
    _ = try await source(runner).create(draft, in: cal())
    #expect(runner.calls.first?.arguments == createBase + ["--summary=Coffee", "--from=2026-06-15T08:00:00+10:00", "--to=2026-06-15T09:00:00+10:00", "--location=Cafe", "--description=Bring the plan"])
}

@Test func createAllDayUsesDatesAndTheDayAfterTheLastDay() async throws {
    let runner = Fake { _ in ok(#"{"event":{"id":"ad","summary":"Trip","start":{"date":"2026-12-24"},"end":{"date":"2026-12-27"}}}"#) }
    let draft = EventDraft(title: "Trip", start: sydney(2026, 12, 24), end: sydney(2026, 12, 27), isAllDay: true)
    let made = try await source(runner).create(draft, in: cal())
    #expect(runner.calls.first?.arguments == createBase + ["--summary=Trip", "--all-day", "--from=2026-12-24", "--to=2026-12-27"])
    #expect(made.isAllDay && made.end == sydney(2026, 12, 27))
}

@Test func createNeverPassesAttendeesAndKeepsTextOnOneFlagValue() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "--force\nrm -rf", start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11), location: "-x Room\t4", notes: "--attendees=a@b.test")
    _ = try await source(runner).create(draft, in: cal())
    let a = runner.calls.first?.arguments ?? []
    #expect(a.contains("--summary=--force rm -rf") && a.contains("--location=-x Room 4") && a.contains("--description=--attendees=a@b.test"))
    #expect(!a.contains { $0.hasPrefix("--attendees") || $0.hasPrefix("--add-attendee") } && a.contains("--send-updates=none"))
}

@Test func createCapsLongText() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: String(repeating: "t", count: 500), start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11), location: String(repeating: "p", count: 900), notes: String(repeating: "n", count: 9000))
    _ = try await source(runner).create(draft, in: cal())
    let a = runner.calls.first?.arguments ?? []
    #expect(a.first { $0.hasPrefix("--summary=") }?.count == 10 + 200)
    #expect(a.first { $0.hasPrefix("--location=") }?.count == 11 + 300)
    #expect(a.first { $0.hasPrefix("--description=") }?.count == 14 + 4000)
}

@Test func daylightSavingStartIsOffsetCorrectly() async throws {
    let runner = Fake { _ in replyEvent }
    // Sydney clocks go forward on 4 October 2026 and back on 4 April 2027.
    _ = try await source(runner).create(EventDraft(title: "A", start: sydney(2026, 10, 4, 3), end: sydney(2026, 10, 4, 4)), in: cal())
    _ = try await source(runner).create(EventDraft(title: "B", start: sydney(2027, 4, 4, 3), end: sydney(2027, 4, 4, 4)), in: cal())
    let a = runner.calls.map(\.arguments)
    #expect(a[0].contains("--from=2026-10-04T03:00:00+11:00"))
    #expect(a[1].contains("--from=2027-04-04T03:00:00+10:00"))
}

// MARK: - Update

private let updateBase = ["calendar", "update", "--account=me@example.test", "--json", "--no-input"]

@Test func updatePlainEventSendsEveryFieldAndNoScope() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "Lunch with Sam", start: sydney(2026, 12, 1, 12, 30), end: sydney(2026, 12, 1, 13, 30))
    let changed = try await source(runner).update(plainEvent(), to: draft)
    #expect(runner.calls.first?.arguments == updateBase + ["--summary=Lunch with Sam", "--from=2026-12-01T12:30:00+11:00", "--to=2026-12-01T13:30:00+11:00", "--location=", "--description=", "--", "work@example.test", "ev_2"])
    #expect(changed.calendarID == "work@example.test" && changed.eventID == "new1")
}

@Test func updateOneOccurrenceOfARepeatingEventUsesSingleScope() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 1, 10, 15), end: sydney(2026, 12, 1, 10, 45), location: "Zoom", notes: "Agenda")
    _ = try await source(runner).update(recurring(), to: draft)
    #expect(runner.calls.first?.arguments == updateBase + ["--summary=Standup", "--from=2026-12-01T10:15:00+11:00", "--to=2026-12-01T10:45:00+11:00", "--location=Zoom", "--description=Agenda", "--scope=single", "--original-start=2026-12-01T10:00:00+11:00", "--", "work@example.test", "ev_1"])
}

@Test func updateToAllDayUsesDates() async throws {
    let runner = Fake { _ in replyEvent }
    _ = try await source(runner).update(plainEvent(), to: EventDraft(title: "Off", start: sydney(2026, 12, 2), end: sydney(2026, 12, 3), isAllDay: true))
    #expect(runner.calls.first?.arguments.contains("--all-day") == true)
    #expect(runner.calls.first?.arguments.contains("--from=2026-12-02") == true && runner.calls.first?.arguments.contains("--to=2026-12-03") == true)
}

@Test func updateOfARepeatingEventWithoutItsOriginalStartIsRefused() async {
    let runner = Fake { _ in replyEvent }
    do { _ = try await source(runner).update(recurring(nil), to: EventDraft(title: "x", start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11))); Issue.record("should have thrown") }
    catch { #expect(error is MailError) }
    #expect(runner.calls.isEmpty)
}

@Test func unreadableReplyToACreateOrUpdateSaysItMayHaveHappened() async {
    for out in ["", "not json", #"{"ok":true}"#, #"{"id":"x"}"#] {
        let draft = EventDraft(title: "x", start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11))
        do { _ = try await source(Fake { _ in ok(out) }).create(draft, in: cal()); Issue.record("create should have thrown") }
        catch { #expect(mailMessage(error)?.contains("check your calendar") == true) }
        do { _ = try await source(Fake { _ in ok(out) }).update(plainEvent(), to: draft); Issue.record("update should have thrown") }
        catch { #expect(mailMessage(error)?.contains("check your calendar") == true) }
    }
}

// MARK: - Delete

@Test func deletePlainEventRunsWithoutPrompting() async throws {
    let runner = Fake { _ in ok(#"{"deleted":true}"#) }
    try await source(runner).delete(plainEvent())
    #expect(runner.calls.first?.arguments == ["calendar", "delete", "--account=me@example.test", "--force", "--no-input", "--json", "--", "work@example.test", "ev_2"])
}

@Test func deletingAnEventGoogleNoLongerHasCountsAsDeleted() async throws {
    // What gog printed when the owner deleted an event that was already gone.
    let gone = Fake { _ in ShellResult(status: 1, stdout: "", stderr: "Google API error (410 deleted): Resource has been deleted\n") }
    try await source(gone).delete(plainEvent())
    let missing = Fake { _ in ShellResult(status: 1, stdout: "", stderr: "Google API error (404 notFound): Not Found\n") }
    try await source(missing).delete(plainEvent())
}

@Test func otherDeleteFailuresAreStillReported() async {
    let runner = Fake { _ in ShellResult(status: 1, stdout: "", stderr: "Google API error (403 forbidden): Forbidden\n") }
    do {
        try await source(runner).delete(plainEvent())
        Issue.record("a refused delete should have thrown")
    } catch {
        #expect(mailMessage(error)?.contains("Couldn't delete the event") == true)
        #expect(!GogCalendarSource.isAlreadyGone(error))
    }
}

@Test func deleteOneOccurrenceUsesSingleScope() async throws {
    let runner = Fake { _ in ok("{}") }
    try await source(runner).delete(recurring())
    #expect(runner.calls.first?.arguments == ["calendar", "delete", "--account=me@example.test", "--force", "--no-input", "--json", "--scope=single", "--original-start=2026-12-01T10:00:00+11:00", "--", "work@example.test", "ev_1"])
}

@Test func deleteOfARepeatingEventWithoutItsOriginalStartIsRefused() async {
    let runner = Fake { _ in ok("{}") }
    do { try await source(runner).delete(recurring(nil)); Issue.record("should have thrown") }
    catch { #expect(error is MailError) }
    #expect(runner.calls.isEmpty)
}

// MARK: - Validation and failures

@Test func badDraftsAreRefusedBeforeRunning() async {
    let start = sydney(2026, 12, 1, 10)
    let bad = [
        EventDraft(title: "  \n ", start: start, end: start.addingTimeInterval(3600)),
        EventDraft(title: "x", start: start, end: start),
        EventDraft(title: "x", start: start, end: start.addingTimeInterval(-60)),
        EventDraft(title: "x", start: sydney(2026, 12, 1), end: sydney(2026, 12, 1), isAllDay: true),
    ]
    for draft in bad {
        let runner = Fake { _ in replyEvent }
        do { _ = try await source(runner).create(draft, in: cal()); Issue.record("create should have thrown for \(draft)") }
        catch { #expect(error is MailError) }
        do { _ = try await source(runner).update(plainEvent(), to: draft); Issue.record("update should have thrown for \(draft)") }
        catch { #expect(error is MailError) }
        #expect(runner.calls.isEmpty)
    }
}

@Test func failingWriteSurfacesGogsLastErrorLine() async {
    let runner = Fake { _ in ShellResult(status: 1, stdout: "", stderr: "warming up\nerror: token expired\n\n") }
    let draft = EventDraft(title: "x", start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11))
    do { _ = try await source(runner).create(draft, in: cal()); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Couldn't add the event: error: token expired") }
    do { _ = try await source(runner).update(plainEvent(), to: draft); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Couldn't change the event: error: token expired") }
    do { try await source(runner).delete(plainEvent()); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Couldn't delete the event: error: token expired") }
}

@Test func failureWithNoMessageSaysSo() async {
    let runner = Fake { _ in ShellResult(status: 2, stdout: "", stderr: "") }
    do { try await source(runner).delete(plainEvent()); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error) == "Couldn't delete the event. gog gave no reason.") }
}

@Test func sourceMissingGogIsSaidPlainly() async {
    let runner = Fake { _ in ok("{}") }
    do { _ = try await source(runner, gog: nil).calendars(); Issue.record("should have thrown") }
    catch { #expect(mailMessage(error)?.contains("isn't installed") == true) }
    #expect(runner.calls.isEmpty)
}

@Test func blankAccountIsRefused() async {
    let runner = Fake { _ in ok("{}") }
    do { _ = try await GogCalendarSource(accountEmail: "  ", runner: runner, gogPath: "/fake/gog").calendars(); Issue.record("should have thrown") }
    catch { #expect(error is MailError) }
    #expect(runner.calls.isEmpty)
}

// MARK: - Cache file

private func tempFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-cache-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func snapshot() -> CalendarSnapshot {
    let event = CalendarEvent(id: "a/b", eventID: "b", calendarID: "a", accountEmail: me, title: "Planning", start: sydney(2026, 12, 1, 10), end: sydney(2026, 12, 1, 11), isAllDay: false,
                              location: "Room", notes: "Notes", webURL: URL(string: "https://calendar.google.com/e/b"), isRecurring: true, originalStart: "2026-12-01T10:00:00+11:00", isFree: true, guestCount: 3, myResponse: "tentative")
    return CalendarSnapshot(calendars: [CalendarInfo(id: "a", accountEmail: me, title: "Work", colorHex: "#aabbcc", canEdit: false, isPrimary: true, isSelected: true)],
                            events: [event], from: sydney(2026, 12, 1), to: sydney(2027, 1, 1), fetchedAt: sydney(2026, 12, 2, 8))
}

@Test func cacheFileRoundTripsAndIsPrivate() throws {
    let folder = tempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fileURL = folder.appendingPathComponent("nested/calendar.json")
    let file = CalendarCacheFile(url: fileURL)
    try file.save(snapshot())
    #expect(file.load() == snapshot())
    #if os(Windows)
    #expect(isProtectedPrivateDACL(fileURL))
    #else
    let mode = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    #endif
    // Saving again replaces the file, still private, and leaves no temporary files behind.
    var newer = snapshot()
    newer.events = []
    try file.save(newer)
    #expect(file.load() == newer)
    #if os(Windows)
    #expect(isProtectedPrivateDACL(fileURL))
    #else
    #expect(try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? Int == 0o600)
    #endif
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("nested").path) == ["calendar.json"])
}

#if os(Windows)
private func isProtectedPrivateDACL(_ url: URL) -> Bool {
    let native = url.withUnsafeFileSystemRepresentation { ptr in
        ptr.map { String(cString: $0) } ?? url.path
    }
    let pathW: [WCHAR] = Array(native.utf16) + [0]
    var sd: PSECURITY_DESCRIPTOR?
    let status = pathW.withUnsafeBufferPointer { ptr in
        GetNamedSecurityInfoW(ptr.baseAddress, SE_FILE_OBJECT, DWORD(DACL_SECURITY_INFORMATION), nil, nil, nil, nil, &sd)
    }
    guard status == DWORD(ERROR_SUCCESS), let sd else { return false }
    defer { LocalFree(sd) }
    var control: SECURITY_DESCRIPTOR_CONTROL = 0
    var revision: DWORD = 0
    guard GetSecurityDescriptorControl(sd, &control, &revision) else { return false }
    return (control & SECURITY_DESCRIPTOR_CONTROL(SE_DACL_PROTECTED)) != 0
}
#endif

@Test func missingCacheFileLoadsAsNil() {
    #expect(CalendarCacheFile(url: tempFolder().appendingPathComponent("nothing.json")).load() == nil)
}

@Test func corruptCacheFileLoadsAsNil() throws {
    let folder = tempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("calendar.json")
    try Data("{ not json".utf8).write(to: url)
    #expect(CalendarCacheFile(url: url).load() == nil)
    try Data(#"{"calendars":[]}"#.utf8).write(to: url)
    #expect(CalendarCacheFile(url: url).load() == nil)
}

// MARK: - Repeat, alert, Meet, free and joining

@Test func createSendsEachRepeatAlertMeetAndFree() async throws {
    let runner = Fake { _ in replyEvent }
    let start = sydney(2026, 12, 1, 10), end = sydney(2026, 12, 1, 11)
    let times = ["--summary=Standup", "--from=2026-12-01T10:00:00+11:00", "--to=2026-12-01T11:00:00+11:00"]
    let rules: [(RepeatRule, String)] = [
        (.daily, "--rrule=RRULE:FREQ=DAILY"),
        // gog splits the flag on commas unless they are escaped, so the weekday list is sent as one rule.
        (.weekdays, #"--rrule=RRULE:FREQ=WEEKLY;BYDAY=MO\,TU\,WE\,TH\,FR"#),
        (.weekly, "--rrule=RRULE:FREQ=WEEKLY"),
        (.fortnightly, "--rrule=RRULE:FREQ=WEEKLY;INTERVAL=2"),
        (.monthly, "--rrule=RRULE:FREQ=MONTHLY"),
        (.yearly, "--rrule=RRULE:FREQ=YEARLY"),
    ]
    for (rule, flag) in rules {
        _ = try await source(runner).create(EventDraft(title: "Standup", start: start, end: end, repeatRule: rule), in: cal())
        #expect(runner.calls.last?.arguments == createBase + times + [flag])
    }
    #expect(RepeatRule.weekdays.rrule == "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR")
    let alerts: [(Reminder, String)] = [(.tenMinutes, "popup:10m"), (.thirtyMinutes, "popup:30m"), (.hour, "popup:1h"), (.day, "popup:1d")]
    for (reminder, value) in alerts {
        _ = try await source(runner).create(EventDraft(title: "Standup", start: start, end: end, reminder: reminder), in: cal())
        #expect(runner.calls.last?.arguments == createBase + times + ["--reminder=\(value)"])
    }
    _ = try await source(runner).create(EventDraft(title: "Standup", start: start, end: end, withMeet: true, showAsFree: true), in: cal())
    #expect(runner.calls.last?.arguments == createBase + times + ["--with-meet", "--transparency=free"])
    _ = try await source(runner).create(EventDraft(title: "Standup", start: start, end: end), in: cal())
    #expect(runner.calls.last?.arguments == createBase + times, "the calendar's default alert sends nothing")
}

@Test func updateNeverSendsARepeatRuleOrAMeetLink() async throws {
    let runner = Fake { _ in replyEvent }
    let draft = EventDraft(title: "Standup", start: sydney(2026, 12, 1, 10, 15), end: sydney(2026, 12, 1, 10, 45), repeatRule: .daily, reminder: .hour,
                           withMeet: true, showAsFree: true)
    _ = try await source(runner).update(recurring(), to: draft)
    _ = try await source(runner).update(plainEvent(), to: draft)
    for call in runner.calls {
        #expect(!call.arguments.contains { $0.hasPrefix("--rrule") || $0 == "--with-meet" })
        #expect(call.arguments.contains("--reminder=popup:1h") && call.arguments.contains("--transparency=free"))
    }
    var free = plainEvent()
    free.isFree = true
    _ = try await source(runner).update(free, to: EventDraft(title: "Lunch", start: sydney(2026, 12, 1, 12), end: sydney(2026, 12, 1, 13)))
    #expect(runner.calls.last?.arguments.contains("--transparency=busy") == true, "busy again only when it changes")
    _ = try await source(runner).update(free, to: EventDraft(title: "Lunch", start: sydney(2026, 12, 1, 12), end: sydney(2026, 12, 1, 13), showAsFree: true))
    #expect(runner.calls.last?.arguments.contains { $0.hasPrefix("--transparency") } == false)
}

@Test func meetingLinksAreReadFromMeetConferenceDataAndNotes() {
    func parse(_ extra: String) -> CalendarEvent? {
        GogCalendarSource.parseEvent(GogCalendarSource.jsonObject(eventJSON("e1", "Call", extra: extra))!, calendar: "c", account: me)
    }
    #expect(parse(#","hangoutLink":"https://meet.google.com/abc-defg-hij""#)?.meetingURL?.absoluteString == "https://meet.google.com/abc-defg-hij")
    let conference = #","conferenceData":{"entryPoints":[{"entryPointType":"phone","uri":"tel:+61-2-555"},{"entryPointType":"video","uri":"https://meet.google.com/xyz-abcd-efg"}]}"#
    #expect(parse(conference)?.meetingURL?.absoluteString == "https://meet.google.com/xyz-abcd-efg")
    let zoom = #","description":"Agenda first.\nJoin: https://us02web.zoom.us/j/81234567890?pwd=abc123 then chat""#
    #expect(parse(zoom)?.meetingURL?.absoluteString == "https://us02web.zoom.us/j/81234567890?pwd=abc123")
    let teams = #","location":"https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0""#
    #expect(parse(teams)?.meetingURL?.host == "teams.microsoft.com")
    #expect(parse(#","location":"Room 4, http://meet.google.com/plain-http""#)?.meetingURL == nil, "only https")
    #expect(parse(#","description":"See https://example.com/zoom.us/j/1""#)?.meetingURL == nil)
    #expect(parse("")?.meetingURL == nil)
}

@Test func anOldCachedEventWithoutAMeetingLinkStillLoads() throws {
    let old = #"{"id":"c/e","eventID":"e","calendarID":"c","accountEmail":"me@example.test","title":"Lunch","start":"2026-12-01T01:00:00Z","end":"2026-12-01T02:00:00Z","isAllDay":false,"isRecurring":false,"isFree":false,"guestCount":0}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let event = try decoder.decode(CalendarEvent.self, from: Data(old.utf8))
    #expect(event.title == "Lunch" && event.meetingURL == nil)
}

// MARK: - Time-only writes

@Test func aMoveSendsOnlyTheTimes() throws {
    var lunch = plainEvent()
    lunch.notes = "Agenda with a link the app reads as plain text"
    lunch.location = "Room 4"
    let arguments = try GogCalendarSource.retimeArguments(lunch, start: sydney(2026, 12, 2, 13), end: sydney(2026, 12, 2, 14), account: me)
    #expect(arguments == ["calendar", "update", "--account=\(me)", "--json", "--no-input", "--from=2026-12-02T13:00:00+11:00", "--to=2026-12-02T14:00:00+11:00",
                          "--", "work@example.test", "ev_2"])
    #expect(!arguments.contains { $0.hasPrefix("--summary") || $0.hasPrefix("--description") || $0.hasPrefix("--location") })
}

@Test func aMoveOfOneOccurrenceKeepsItsScope() throws {
    let arguments = try GogCalendarSource.retimeArguments(recurring(), start: sydney(2026, 12, 1, 15), end: sydney(2026, 12, 1, 16), account: me)
    #expect(arguments.contains("--scope=single") && arguments.contains("--original-start=2026-12-01T10:00:00+11:00"))
    #expect(!arguments.contains { $0.hasPrefix("--summary") })
    #expect(throws: MailError.self) { try GogCalendarSource.retimeArguments(recurring(nil), start: sydney(2026, 12, 1, 15), end: sydney(2026, 12, 1, 16), account: me) }
    #expect(throws: MailError.self) { try GogCalendarSource.retimeArguments(plainEvent(), start: sydney(2026, 12, 1, 15), end: sydney(2026, 12, 1, 15), account: me) }
}

// MARK: - Parser parity & cached helpers

@Test func parseInstantHandlesWholeFractionalOffsetsAndInvalid() {
    let whole = GogCalendarSource.parseInstant("2026-12-01T10:00:00+11:00")
    let utc = GogCalendarSource.parseInstant(" 2026-11-30T23:00:00Z \n")
    let fractional = GogCalendarSource.parseInstant("2026-11-30T23:00:00.500Z")
    let offsetFractional = GogCalendarSource.parseInstant("2026-12-01T10:00:00.250+11:00")
    #expect(whole == sydney(2026, 12, 1, 10))
    #expect(utc == whole)
    #expect(fractional?.timeIntervalSince(whole!) == 0.5)
    #expect(offsetFractional?.timeIntervalSince(whole!) == 0.25)
    #expect(GogCalendarSource.parseInstant("") == nil)
    #expect(GogCalendarSource.parseInstant("not-a-date") == nil)
}

@Test func plainTextAndMeetingURLMatchExpectedParsing() {
    let html = """
    <h2>Agenda</h2><ul><li class="x">Item 1</li><li>Item 2</li></ul><p>Bring <b>notes</b> &amp;lt;draft&amp;gt;</p><br/><br/><br/><div>Line&nbsp;two &#8217;a&#x2019; &apos;b&apos; &quot;c&quot;</div>
    """
    let expected = "Agenda\n- Item 1\n- Item 2\nBring notes &lt;draft&gt;\n\nLine two \u{2019}a\u{2019} 'b' \"c\""
    #expect(GogCalendarSource.plainText(html) == expected)
    #expect(GogCalendarSource.plainText("Plain text only") == "Plain text only")

    #expect(GogCalendarSource.meetingURL([:], place: "Join HTTPS://MEET.GOOGLE.COM/abc-defg-hij now", notes: nil)?.absoluteString == "HTTPS://MEET.GOOGLE.COM/abc-defg-hij")
    #expect(GogCalendarSource.meetingURL([:], place: "Room 4", notes: "Zoom: https://zoom.us/j/123456789?pwd=xyz")?.absoluteString == "https://zoom.us/j/123456789?pwd=xyz")
    #expect(GogCalendarSource.meetingURL([:], place: "Room 4", notes: "No link here") == nil)
}

@Test func concurrencyLimiterCancelsWaitingTasksPromptly() async {
    let limiter = CalendarConcurrencyLimiter(limit: 1)
    let started = AsyncStream<Void>.makeStream()
    let blocker = Task {
        try await limiter.withPermit {
            started.continuation.yield(())
            try await Task.sleep(for: .seconds(5))
        }
    }
    for await _ in started.stream { break }

    let waiter = Task {
        try await limiter.withPermit { 42 }
    }
    try? await Task.sleep(for: .milliseconds(20))
    waiter.cancel()
    await #expect(throws: CancellationError.self) {
        _ = try await waiter.value
    }
    blocker.cancel()
    _ = try? await blocker.value
}
