// Checks reading invitations from calendar files (folded lines, escapes, quoted names, time zones, all-day days, methods, cancelled), matching them to calendar events by UID, and the exact gog arguments that set an answer, all with a fake runner.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailCalendar

private final class Fake: CommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    private let result: ShellResult
    init(_ result: ShellResult = ShellResult(status: 0, stdout: "{}", stderr: "")) { self.result = result }
    var calls: [[String]] { lock.withLock { _calls } }
    func run(_ executable: String, _ arguments: [String], stdin: String?, environment: [String: String]?, timeout: TimeInterval) async throws -> ShellResult {
        lock.withLock { _calls.append(arguments) }
        return result
    }
}

private let me = "alex@example.com"

private func sydney(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// A calendar file with CRLF line ends, as mail carries them.
private func ics(method: String? = "REQUEST", _ lines: [String], extra: [String] = []) -> String {
    var parts: [String] = ["BEGIN:VCALENDAR", "VERSION:2.0"]
    if let method { parts.append("METHOD:\(method)") }
    parts.append(contentsOf: extra)
    parts.append("BEGIN:VEVENT")
    parts.append(contentsOf: lines)
    parts.append(contentsOf: ["END:VEVENT", "END:VCALENDAR"])
    return parts.joined(separator: "\r\n") + "\r\n"
}

private let basic = [
    "UID:abc123@example.com", "DTSTART:20261203T030000Z", "DTEND:20261203T040000Z", "SUMMARY:Studio crit",
    "ORGANIZER;CN=Maren Holt:mailto:maren@example.com",
    "ATTENDEE;CN=Alex;PARTSTAT=NEEDS-ACTION;RSVP=TRUE:mailto:\(me)",
]

// MARK: - Reading

@Test func readsARequestWithItsTimesPeopleAndAnswer() throws {
    let invite = try #require(ICalendar.invitation(in: ics(basic)))
    #expect(invite.kind == .request)
    #expect(invite.uid == "abc123@example.com")
    #expect(invite.title == "Studio crit")
    #expect(invite.start == sydney(2026, 12, 3, 14), "03:00 UTC is 2 pm in Sydney summer time")
    #expect(invite.end == sydney(2026, 12, 3, 15))
    #expect(!invite.isAllDay && !invite.repeats && !invite.isUpdate)
    #expect(invite.organizer == Invitation.Person(name: "Maren Holt", email: "maren@example.com"))
    #expect(invite.answer(for: ["ALEX@example.com"]) == .needsAction)
    #expect(invite.answer(for: ["someone@example.com"]) == nil)
}

@Test func foldedLinesJoinEvenInsideAMultibyteCharacter() throws {
    // "Café" with the two bytes of é split by a fold.
    var bytes = Array("BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nUID:u1\r\nDTSTART:20261203T030000Z\r\nSUMMARY:Caf".utf8)
    bytes += [0xC3, 0x0D, 0x0A, 0x20, 0xA9]
    bytes += Array(" catch-up with a long\r\n\tline\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n".utf8)
    let invite = try #require(ICalendar.invitation(in: Data(bytes)))
    #expect(invite.title == "Café catch-up with a longline")
}

@Test func foldsWithBareNewlinesJoinToo() throws {
    let text = "BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nUID:u2\nDTSTART:20261203T030000Z\nLOCATION:Level 2\n , Fishburners\nEND:VEVENT\nEND:VCALENDAR\n"
    #expect(ICalendar.invitation(in: text)?.location == "Level 2, Fishburners")
}

@Test func escapedCommasSemicolonsAndNewlinesAreUndone() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u3", "DTSTART:20261203T030000Z",
                                                             #"SUMMARY:Review\, plan\; and \\ notes"#, #"LOCATION:Room 4\nLevel 2"#])))
    #expect(invite.title == #"Review, plan; and \ notes"#)
    #expect(invite.location == "Room 4, Level 2", "one line for the card")
}

@Test func quotedNamesKeepTheirColonsAndSemicolonsAndMailtoIsAnyCase() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u4", "DTSTART:20261203T030000Z",
                                                             #"ORGANIZER;CN="Holt, Maren; PhD: Lead":MAILTO:maren@example.com"#,
                                                             #"ATTENDEE;PARTSTAT=ACCEPTED;CN="Priya: Fernhill":mailto:priya@example.com"#,
                                                             "ATTENDEE;PARTSTAT=TENTATIVE:Mailto:\(me)"])))
    #expect(invite.organizer?.name == "Holt, Maren; PhD: Lead")
    #expect(invite.organizer?.email == "maren@example.com")
    #expect(invite.attendees.map(\.email) == ["priya@example.com", me])
    #expect(invite.attendees.first?.name == "Priya: Fernhill")
    #expect(invite.answer(for: [me]) == .tentative)
}

@Test func tzidTimesAreReadInTheirZone() throws {
    let olson = try #require(ICalendar.invitation(in: ics(["UID:u5", "DTSTART;TZID=Europe/London:20261203T090000", "DTEND;TZID=Europe/London:20261203T100000"])))
    #expect(olson.start == sydney(2026, 12, 3, 20), "9 am in London is 8 pm in Sydney")
    let quoted = try #require(ICalendar.invitation(in: ics(["UID:u6", #"DTSTART;TZID="America/New_York":20261203T090000"#])))
    #expect(quoted.start == sydney(2026, 12, 4, 1))
    let prefixed = try #require(ICalendar.invitation(in: ics(["UID:u7", "DTSTART;TZID=/mozilla.org/20050126_1/Australia/Perth:20261203T090000"])))
    #expect(prefixed.start == sydney(2026, 12, 3, 12))
}

@Test func outlooksWindowsZoneNamesAreRead() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u8", "DTSTART;TZID=AUS Eastern Standard Time:20261207T110000",
                                                             "DTEND;TZID=AUS Eastern Standard Time:20261207T120000", "RRULE:FREQ=WEEKLY;COUNT=6"])))
    #expect(invite.start == sydney(2026, 12, 7, 11))
    #expect(invite.end == sydney(2026, 12, 7, 12))
    #expect(invite.repeats)
}

@Test func aZoneThisMacCantReadGivesNoTimeRatherThanAWrongOne() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u9", "SUMMARY:Somewhere", "DTSTART;TZID=Made Up Standard Time:20261203T090000"])))
    #expect(invite.start == nil && invite.end == nil)
    #expect(invite.briefEvent() == nil)
}

@Test func floatingTimesAreSydneyTime() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u10", "DTSTART:20261203T090000"])))
    #expect(invite.start == sydney(2026, 12, 3, 9))
    #expect(invite.end == nil, "no end and no duration: none is made up")
}

@Test func allDayDaysWithValueDateOrEightDigits() throws {
    let marked = try #require(ICalendar.invitation(in: ics(["UID:u11", "DTSTART;VALUE=DATE:20261205", "DTEND;VALUE=DATE:20261207"])))
    #expect(marked.isAllDay)
    #expect(marked.start == sydney(2026, 12, 5))
    #expect(marked.end == sydney(2026, 12, 7), "the end is the day after the last day")
    let bare = try #require(ICalendar.invitation(in: ics(["UID:u12", "DTSTART:20261205"])))
    #expect(bare.isAllDay && bare.end == sydney(2026, 12, 6), "one day when no end is given")
    #expect(bare.briefEvent() == BriefEvent(title: "(No title)", date: "2026-12-05", quote: "(No title)"))
}

@Test func durationGivesTheEnd() throws {
    let invite = try #require(ICalendar.invitation(in: ics(["UID:u13", "DTSTART:20261203T030000Z", "DURATION:PT1H30M"])))
    #expect(invite.end == sydney(2026, 12, 3, 15, 30))
    #expect(ICalendar.duration("P1W") == TimeInterval(7 * 86400))
    #expect(ICalendar.duration("P1DT2H") == TimeInterval(86400 + 7200))
    #expect(ICalendar.duration("-PT1H") == nil)
}

@Test func onlyRequestsAndCancellationsAreInvitations() throws {
    #expect(ICalendar.invitation(in: ics(method: "REQUEST", basic))?.kind == .request)
    #expect(ICalendar.invitation(in: ics(method: "ADD", basic))?.kind == .request)
    #expect(ICalendar.invitation(in: ics(method: "CANCEL", basic))?.kind == .cancelled)
    #expect(ICalendar.invitation(in: ics(method: "REQUEST", basic + ["STATUS:CANCELLED"]))?.isCancelled == true)
    #expect(ICalendar.invitation(in: ics(method: "REPLY", basic)) == nil, "someone's answer to your own invitation")
    #expect(ICalendar.invitation(in: ics(method: "PUBLISH", basic)) == nil, "a plain event file")
    #expect(ICalendar.invitation(in: ics(method: nil, basic)) == nil, "an add-to-calendar file from a website")
    #expect(ICalendar.invitation(in: ics(["DTSTART:20261203T030000Z", "SUMMARY:No uid"])) == nil)
    #expect(ICalendar.invitation(in: "not a calendar at all") == nil)
}

@Test func theEventItselfIsReadNotItsAlarmOrAChangedTime() throws {
    let text = ics(["UID:u14", "RECURRENCE-ID:20261210T030000Z", "DTSTART:20261210T050000Z", "SUMMARY:Moved one"])
        .replacingOccurrences(of: "END:VCALENDAR", with: [
            "BEGIN:VEVENT", "UID:u14", "DTSTART:20261203T030000Z", "RRULE:FREQ=WEEKLY", "SUMMARY:Weekly sync", "SEQUENCE:3",
            "BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:Reminder", "SUMMARY:Alarm words", "TRIGGER:-PT10M", "END:VALARM",
            "LOCATION:Room 1", "END:VEVENT", "END:VCALENDAR",
        ].joined(separator: "\r\n"))
    let invite = try #require(ICalendar.invitation(in: text))
    #expect(invite.title == "Weekly sync")
    #expect(invite.location == "Room 1", "lines after the alarm still belong to the event")
    #expect(invite.repeats && invite.recurrenceID == nil && invite.isUpdate)
    let one = try #require(ICalendar.invitation(in: ics(["UID:u15", "RECURRENCE-ID:20261210T030000Z", "DTSTART:20261210T050000Z"])))
    #expect(one.recurrenceID == sydney(2026, 12, 10, 14))
}

@Test func tooBigAFileIsNotRead() {
    let padding = String(repeating: "X-PAD:" + String(repeating: "a", count: 70) + "\r\n", count: 4000)
    #expect(ICalendar.invitation(in: ics(basic).replacingOccurrences(of: "BEGIN:VEVENT", with: padding + "BEGIN:VEVENT")) == nil)
}

@Test func calendarFilesAreKnownByTypeOrName() {
    #expect(ICalendar.isCalendarFile(name: "invite.ics", mimeType: "application/octet-stream"))
    #expect(ICalendar.isCalendarFile(name: "x", mimeType: "text/calendar; method=REQUEST"))
    #expect(ICalendar.isCalendarFile(name: "x", mimeType: "application/ics"))
    #expect(!ICalendar.isCalendarFile(name: "invite.pdf", mimeType: "application/pdf"))
}

@Test func theBriefEventIsSydneyDayAndTimes() throws {
    let invite = try #require(ICalendar.invitation(in: ics(basic + ["LOCATION:Studio 2"])))
    #expect(invite.briefEvent() == BriefEvent(title: "Studio crit", date: "2026-12-03", time: "14:00", endTime: "15:00", place: "Studio 2", quote: "Studio crit"))
}

// MARK: - Matching

private func event(_ id: String, uid: String?, account: String = me, start: Date, original: String? = nil, series: String? = nil) -> CalendarEvent {
    var event = CalendarEvent(id: "primary/\(id)", eventID: id, calendarID: "primary", accountEmail: account, title: "Studio crit", start: start,
                              end: start.addingTimeInterval(3600), isAllDay: false, isRecurring: series != nil, originalStart: original,
                              guestCount: 2, myResponse: "needsAction")
    event.iCalUID = uid
    event.recurringEventID = series
    return event
}

@Test func matchesByUIDInTheSameAccountOnly() throws {
    let invite = try #require(ICalendar.invitation(in: ics(basic)))
    let others = [event("a", uid: "other@example.com", start: sydney(2026, 12, 3, 14)),
                  event("b", uid: "abc123@example.com", account: "someone@example.com", start: sydney(2026, 12, 3, 14))]
    #expect(Invitation.match(invite, in: others, account: me) == nil)
    let mine = event("c", uid: "abc123@example.com", start: sydney(2026, 12, 3, 14))
    #expect(Invitation.match(invite, in: others + [mine], account: "ALEX@example.com")?.eventID == "c")
}

@Test func aRepeatingOneMatchesTheTimeNearestItsStartOrTheTimeItNames() throws {
    let weekly = try #require(ICalendar.invitation(in: ics(["UID:w1", "DTSTART:20261203T030000Z", "RRULE:FREQ=WEEKLY"])))
    let times = [event("w1_a", uid: "w1", start: sydney(2026, 12, 10, 14), original: "2026-12-10T14:00:00+11:00", series: "w1"),
                 event("w1_b", uid: "w1", start: sydney(2026, 12, 3, 14), original: "2026-12-03T14:00:00+11:00", series: "w1")]
    #expect(Invitation.match(weekly, in: times, account: me)?.eventID == "w1_b")
    let one = try #require(ICalendar.invitation(in: ics(["UID:w1", "RECURRENCE-ID:20261210T030000Z", "DTSTART:20261210T050000Z"])))
    #expect(Invitation.match(one, in: times, account: me)?.eventID == "w1_a")
}

// MARK: - Answering through gog

@Test func respondSendsTheStatusForTheEventOrItsSeries() async throws {
    let runner = Fake()
    let source = GogCalendarSource(accountEmail: me, runner: runner, gogPath: "/fake/gog")
    let single = event("ev1", uid: "u", start: sydney(2026, 12, 3, 14))
    try await source.respond(single, answer: .accepted, wholeSeries: false)
    let time = event("ser_20261203", uid: "u", start: sydney(2026, 12, 3, 14), series: "ser")
    try await source.respond(time, answer: .declined, wholeSeries: true)
    try await source.respond(time, answer: .tentative, wholeSeries: false)
    try await source.respond(single, answer: .needsAction, wholeSeries: true)
    let head = ["calendar", "respond", "--account=\(me)", "--json", "--no-input"]
    let expected: [[String]] = [
        head + ["--status=accepted", "--", "primary", "ev1"],
        head + ["--status=declined", "--", "primary", "ser"],
        head + ["--status=tentative", "--", "primary", "ser_20261203"],
        head + ["--status=needsAction", "--", "primary", "ev1"],
    ]
    #expect(runner.calls == expected)
}

@Test func aRefusedAnswerSaysWhy() async {
    let runner = Fake(ShellResult(status: 1, stdout: "", stderr: "Google API error (403): forbidden"))
    let source = GogCalendarSource(accountEmail: me, runner: runner, gogPath: "/fake/gog")
    do {
        try await source.respond(event("ev1", uid: "u", start: sydney(2026, 12, 3, 14)), answer: .accepted, wholeSeries: false)
        Issue.record("should have thrown")
    } catch {
        #expect((error as? MailError)?.message.hasPrefix("Couldn't send your answer") == true)
    }
}

@Test func anEventsUIDAndSeriesAreRead() throws {
    let object: [String: Any] = [
        "id": "ser_20261203T030000Z", "iCalUID": "abc123@example.com", "recurringEventId": "ser", "summary": "Sync",
        "start": ["dateTime": "2026-12-03T14:00:00+11:00"], "end": ["dateTime": "2026-12-03T15:00:00+11:00"],
        "originalStartTime": ["dateTime": "2026-12-03T14:00:00+11:00"],
        "attendees": [["email": me, "self": true, "responseStatus": "needsAction"], ["email": "maren@example.com"]],
    ]
    let parsed = try #require(GogCalendarSource.parseEvent(object, calendar: "primary", account: me))
    #expect(parsed.iCalUID == "abc123@example.com")
    #expect(parsed.recurringEventID == "ser")
    #expect(InviteAnswer(google: parsed.myResponse) == .needsAction)
}

@Test func theAccountsSourceSendsTheAnswerToTheEventsAccount() async throws {
    let runners = ["a@example.com": Fake(), "b@example.com": Fake()]
    let source = AccountsCalendarSource(accounts: ["a@example.com", "b@example.com"]) { account in
        GogCalendarSource(accountEmail: account, runner: runners[account]!, gogPath: "/fake/gog")
    }
    try await source.respond(event("ev1", uid: "u", account: "b@example.com", start: sydney(2026, 12, 3, 14)), answer: .accepted, wholeSeries: false)
    #expect(runners["a@example.com"]!.calls.isEmpty)
    #expect(runners["b@example.com"]!.calls.first?.contains("--account=b@example.com") == true)
}

@Test func oldCachesWithoutTheNewFieldsStillLoad() throws {
    let json = #"{"id":"c/e","eventID":"e","calendarID":"c","accountEmail":"a@example.com","title":"T","start":"2026-12-03T03:00:00Z","end":"2026-12-03T04:00:00Z","isAllDay":false,"isRecurring":false,"isFree":false,"guestCount":0}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let event = try decoder.decode(CalendarEvent.self, from: Data(json.utf8))
    #expect(event.iCalUID == nil && event.recurringEventID == nil)
}
