// Tests the app's pure helpers with dates passed in: the headline and its small line, row grouping, deadline labels and tones, Sydney time labels and the top status line.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

/// Thursday 26 November 2026 at the given Sydney time.
private func sydney(_ day: Int = 26, _ hour: Int = 14, _ minute: Int = 10, month: Int = 11, year: Int = 2026) -> Date {
    LocalTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private let account = MailAccount(email: "me@example.com", kind: .gmail, label: "Personal")

private func row(_ id: String, kind: BriefKind? = nil, bulk: Bool = false, replied: Bool = false, staleBrief: Bool = false) -> InboxRow {
    var messages = [MailMessage(id: "\(id)-1", threadID: id, from: MailAddress(name: "Sam", email: "sam@example.com"), subject: "S", date: sydney(), bodyText: "x")]
    if replied {
        messages.append(MailMessage(id: "\(id)-2", threadID: id, from: MailAddress(email: "me@example.com"), subject: "Re: S", date: sydney(), bodyText: "y", isFromMe: true))
    }
    let thread = MailThread(id: id, accountID: account.id, subject: "S", messages: messages, isBulk: bulk)
    let brief = kind.map {
        Brief(threadKey: thread.key, messageID: staleBrief ? "older" : "\(id)-1", kind: $0, ask: "Ask \(id)", want: "w",
              task: SuggestedTask(title: "t"), generatedAt: sydney())
    }
    return InboxRow(thread: thread, account: account, brief: brief)
}

@Test func headlineWords() {
    #expect(headline(waiting: 3, unread: 0) == "3 people need you.")
    #expect(headline(waiting: 1, unread: 0) == "1 person needs you.")
    #expect(headline(waiting: 0, unread: 0) == "Nobody is waiting on you.")
    #expect(headline(waiting: 0, unread: 2) == "2 emails aren't sorted yet.", "never claims nobody is waiting while mail is unread by Claude")
    #expect(headline(waiting: 2, unread: 5) == "2 people need you.")
}

@Test func sublineWords() {
    #expect(subline(fyi: 2, bulk: 14, unread: 0, waiting: 3) == "2 just for reading, 14 you can ignore.")
    #expect(subline(fyi: 0, bulk: 0, unread: 0, waiting: 0) == "Nothing else in the inbox.")
    #expect(subline(fyi: 1, bulk: 0, unread: 1, waiting: 2) == "1 new one not sorted yet, 1 just for reading.")
    #expect(subline(fyi: 0, bulk: 0, unread: 2, waiting: 1) == "2 new ones not sorted yet.")
}

@Test func groupingPutsEachRowInItsPlace() {
    let rows = [row("a", kind: .needsYou), row("b"), row("c", kind: .fyi), row("d", kind: .needsYou, bulk: true),
                row("e", kind: .needsYou, replied: true), row("f", kind: .needsYou, staleBrief: true)]
    let groups = groupRows(rows)
    #expect(groups.need.map(\.thread.id) == ["a", "e"])
    #expect(groups.unread.map(\.thread.id) == ["b", "f"], "no brief, or a brief for an older message, is unread by Claude")
    #expect(groups.fyi.map(\.thread.id) == ["c"])
    #expect(groups.bulk.map(\.thread.id) == ["d"], "bulk wins even when briefed")
    #expect(groups.waiting == 1, "a replied ask no longer counts")
    #expect(groups.main.map(\.thread.id) == ["a", "e", "b", "f"])
    #expect(groups.navigable(bulkOpen: false).count == 5)
    #expect(groups.navigable(bulkOpen: true).count == 6)
}

@Test func staleBriefIsNotFresh() {
    #expect(freshBrief(row("x", kind: .needsYou)) != nil)
    #expect(freshBrief(row("x", kind: .needsYou, staleBrief: true)) == nil)
}

@Test func deadlineToday() {
    let label = deadlineLabel(day: "2026-11-26", now: sydney())
    #expect(label?.short == "Today")
    #expect(label?.tone == .soon)
}

@Test func deadlineTomorrowIsAmberWeekday() {
    let label = deadlineLabel(day: "2026-11-27", now: sydney())
    #expect(label?.short == "Fri")
    #expect(label?.tone == .soon)
    #expect(label?.full == "Friday 27 Nov")
}

@Test func deadlinePastIsRed() {
    let label = deadlineLabel(day: "2026-11-24", now: sydney())
    #expect(label?.tone == .late)
    #expect(label?.short == "24 Nov")
    // Late at night on the 26th, the 25th is still past.
    #expect(deadlineLabel(day: "2026-11-25", now: sydney(26, 23, 59))?.tone == .late)
}

@Test func deadlineThisWeekIsGreyWeekday() {
    let label = deadlineLabel(day: "2026-11-30", now: sydney())
    #expect(label?.short == "Mon")
    #expect(label?.tone == .plain)
}

@Test func deadlineFarIsDayMonth() {
    #expect(deadlineLabel(day: "2026-12-01", now: sydney(23))?.short == "1 Dec", "eight days out")
    #expect(deadlineLabel(day: "2026-12-10", now: sydney())?.short == "10 Dec")
    #expect(deadlineLabel(day: "2027-01-15", now: sydney())?.short == "15 Jan 2027")
    #expect(deadlineLabel(day: "2026-12-10", now: sydney())?.tone == .plain)
}

@Test func deadlineWithTimeAndBadInput() {
    #expect(deadlineLabel(day: "2026-11-27", time: "17:00", now: sydney())?.full == "Friday 27 Nov, 5 pm")
    #expect(deadlineLabel(day: "2026-11-27", time: "09:30", now: sydney())?.full == "Friday 27 Nov, 9:30 am")
    #expect(deadlineLabel(day: "soon", now: sydney()) == nil)
}

@Test func timeLabelsInSydney() {
    let now = sydney()
    #expect(timeLabel(sydney(26, 14, 2), now: now) == "2:02 pm")
    #expect(timeLabel(sydney(26, 0, 5), now: now) == "12:05 am")
    #expect(timeLabel(sydney(26, 12, 40), now: now) == "12:40 pm")
    #expect(timeLabel(sydney(25, 9), now: now) == "Yesterday")
    #expect(timeLabel(sydney(23, 9), now: now) == "Mon")
    #expect(timeLabel(sydney(10, 9), now: now) == "10 Nov")
    // 03:30 UTC on the 26th is 2:30 pm in Sydney (UTC+11), whatever the machine's zone.
    let utc = ISO8601DateFormatter().date(from: "2026-11-26T03:30:00Z")!
    #expect(timeLabel(utc, now: now) == "2:30 pm")
    #expect(dayHeader(now) == "Thu 26 Nov")
}

@Test func statusLineWhenReady() {
    let snapshot = InboxSnapshot(rows: [row("a", kind: .needsYou)], engine: .ready, lastSync: sydney(), readUpTo: sydney(26, 14, 2))
    let items = statusItems(snapshot, now: sydney())
    // Routine: all is well, so it is said in Refresh's tooltip and not on the footer line.
    #expect(items == [StatusItem(text: "Sorted up to 2:02 pm", tone: .live, routine: true)])
}

@Test func statusLineWhileReading() {
    let snapshot = InboxSnapshot(rows: [row("a", kind: .needsYou), row("b")], engine: .ready, lastSync: sydney(), readUpTo: sydney(26, 14, 2))
    #expect(statusItems(snapshot, now: sydney()).first?.text == "Sorting 1 new email")
}

@Test func repliedRowsWithoutABriefAreNotCountedAsBeingRead() {
    // Claude never briefs a thread Alex has already answered, so counting it as "being read" would never clear.
    let rows = [row("a", kind: .needsYou), row("b", replied: true), row("c", replied: true)]
    let groups = groupRows(rows)
    #expect(groups.unread.map(\.thread.id) == ["b", "c"], "still drawn by sender and subject")
    #expect(groups.awaitingBrief == 0)
    let snapshot = InboxSnapshot(rows: rows, engine: .ready, lastSync: sydney(), readUpTo: sydney(26, 14, 2))
    #expect(statusItems(snapshot, now: sydney()).first?.text == "Sorted up to 2:02 pm")
    #expect(inboxHeadline(snapshot).headline == "1 person needs you.")

    let onlyReplied = InboxSnapshot(rows: [row("b", replied: true)], engine: .ready, lastSync: sydney())
    #expect(inboxHeadline(onlyReplied).headline == "Nobody is waiting on you.")
    #expect(inboxHeadline(onlyReplied).subline == "Nothing else in the inbox.")
    #expect(statusItems(onlyReplied, now: sydney()).first?.text == "Nothing to sort yet")

    let mixed = InboxSnapshot(rows: [row("b", replied: true), row("d")], engine: .ready, lastSync: sydney())
    #expect(statusItems(mixed, now: sydney()).first?.text == "Sorting 1 new email")
}

@Test func statusLineSignedOutShowsTheFix() {
    let snapshot = InboxSnapshot(rows: [], engine: .signedOut(fix: "claude auth login"), lastSync: sydney(), readUpTo: sydney(26, 14, 2))
    let items = statusItems(snapshot, now: sydney())
    #expect(items.count == 1)
    #expect(items[0].tone == .warn)
    #expect(items[0].action == .copy("claude auth login"))
    #expect(!items[0].text.contains("read everything"), "a signed-out Claude never claims to be up to date")
}

@Test func statusLineMissingAndFailing() {
    #expect(statusItems(InboxSnapshot(engine: .missing), now: sydney()).first?.text.hasPrefix("Nothing on this Mac can sort mail") == true)
    let failing = statusItems(InboxSnapshot(engine: .failing(message: "rate limited")), now: sydney())
    #expect(failing.first == StatusItem(text: "Sorting isn't working: rate limited", tone: .error))
}

@Test func statusLineNamesFailedAccounts() {
    let snapshot = InboxSnapshot(rows: [row("a", kind: .needsYou)], engine: .ready, lastSync: sydney(), readUpTo: sydney(26, 14, 2),
                                 accountErrors: [account.id: "token expired"])
    let items = statusItems(snapshot, now: sydney())
    #expect(items.count == 2)
    #expect(items[1] == StatusItem(text: "Couldn't get new Personal mail: token expired.", tone: .error, action: .retry))
}

@Test func statusLineBeforeFirstSync() {
    #expect(statusItems(InboxSnapshot(), now: sydney()).first?.text == "Fetching mail")
}

@Test func readUpToAnotherDay() {
    #expect(readUpToWords(sydney(25, 16, 10), now: sydney()) == "Yesterday, 4:10 pm")
}

@Test func projectDotsMatchWoozyTodo() {
    #expect(projectDotIndex(nil) == nil)
    #expect(projectDotIndex("  ") == nil)
    #expect(projectDotIndex("General") == nil)
    #expect(projectDotIndex("None") == nil)
    #expect(projectDotIndex("Juniper Skincare") == projectDotIndex("juniper skincare"))
    #expect((0 ..< 8).contains(projectDotIndex("Tidepool") ?? -1))
}

@Test func beforeTheFirstFetchNothingIsClaimed() {
    let empty = inboxHeadline(InboxSnapshot())
    #expect(empty.headline == "Checking your mail.")
    #expect(empty.subline == "Nothing has been fetched yet.")
    #expect(inboxHeadline(InboxSnapshot(rows: [], lastSync: sydney())).headline == "Nobody is waiting on you.", "after a fetch, an empty inbox really is empty")
    #expect(inboxHeadline(InboxSnapshot(rows: [row("a", kind: .needsYou)])).headline == "1 person needs you.")
}

@Test func aFailedFirstFetchIsNotStillChecking() {
    let failed = inboxHeadline(InboxSnapshot(accountErrors: ["me@example.com": "Gmail is signed out."]))
    #expect(failed.headline == "No mail to show.")
    #expect(failed.subline == "Nothing could be fetched yet. The line above says why.")
    let none = LaunchingMailService.markNoAccounts(InboxSnapshot(rows: [], lastSync: sydney()))
    #expect(none.lastSync == nil)
    // No account at all is a first launch, not a fault: it is welcomed, and the line still names what is missing.
    #expect(inboxHeadline(none).headline == "Welcome to Woozy Mail.")
    #expect(inboxHeadline(none).subline == "One step left: connect your mail.")
    #expect(statusItems(none, now: sydney()).contains { $0.tone == .warn && $0.action == .openAccounts && $0.text.contains("Google") })
}

@Test func gmailLabelsAndColoursCanBeOverridden() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-app-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    try Data(#"{"gmail":{"accounts":[{"email":"Studio@Example.com","label":"Freelance","colorIndex":4}]}}"#.utf8)
        .write(to: home.appendingPathComponent("accounts.json"))
    let accounts = [MailAccount(email: "studio@example.com", kind: .gmail, label: "Personal", colorIndex: 0),
                    MailAccount(email: "other@example.com", kind: .gmail, label: "Gmail 2", colorIndex: 1)]
    let changed = MailAccounts.applyGmailOverrides(accounts, home: home)
    #expect(changed[0].label == "Freelance")
    #expect(changed[0].colorIndex == 4)
    #expect(changed[1] == accounts[1])
}

@Test func typedTimesAreRead() {
    let morning = sydney(26, 7, 0)
    func read(_ text: String, near: Date = morning) -> String? {
        Words.parseClock(text, near: near).map { String(format: "%02d:%02d", $0.hour ?? -1, $0.minute ?? -1) }
    }
    #expect(read("3") == "15:00", "a bare 3 is in the afternoon")
    #expect(read("3p") == "15:00")
    #expect(read("3pm") == "15:00")
    #expect(read("3 PM") == "15:00")
    #expect(read("15:30") == "15:30")
    #expect(read("3.30pm") == "15:30")
    #expect(read("9am") == "09:00")
    #expect(read("12am") == "00:00")
    #expect(read("12pm") == "12:00")
    #expect(read("noon") == "12:00")
    #expect(read("midnight") == "00:00")
    #expect(read("9") == "09:00", "before 9 am, a bare 9 is the morning")
    #expect(read("9", near: sydney(26, 14, 0)) == "21:00", "after it, the next 9 o'clock is at night")
    #expect(read("4", near: sydney(26, 15, 0)) == "16:00")
    #expect(read("12") == "12:00")
    #expect(read("7:15") == "07:15")
    #expect(read("09:00", near: sydney(26, 14, 0)) == "09:00", "a leading zero means what it says")
    #expect(read("25") == nil)
    #expect(read("abc") == nil)
    #expect(read("3:7") == nil)
    #expect(read("13pm") == nil)
    #expect(read("") == nil)
}

@MainActor @Test func theEventFormNamesItsLengthOnceAndPicksAPresetOnlyWhenOneSaysIt() {
    func form(_ minutes: Int, allDay: Bool = false) -> CalendarModel.Form {
        CalendarModel.Form(start: sydney(26, 15, 0), end: sydney(26, 15, 0).addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: allDay, calendarID: "c")
    }
    #expect(form(30).length == .halfHour)
    #expect(form(60).length == .hour)
    #expect(form(120).length == .twoHours)
    #expect(form(30).lengthWords == nil, "a preset already says it")
    #expect(form(15).length == .other)
    #expect(form(15).lengthWords == "15 min", "a length no preset covers is still said")
    #expect(form(90).lengthWords == "1 h 30 min")
    #expect(form(0, allDay: true).length == .allDay)
    #expect(form(60, allDay: true).length == .allDay, "all day wins over a length that happens to match")
    #expect(form(0, allDay: true).lengthWords == nil, "the two days say an all-day event's length")
    #expect(CalendarModel.Form.presetLengths.map(\.words) == ["30 min", "1 h", "2 h"])
}

@Test func lengthsAndRangesInWords() {
    #expect(Words.length(from: sydney(26, 9, 0), to: sydney(26, 9, 30)) == "30 min")
    #expect(Words.length(from: sydney(26, 9, 0), to: sydney(26, 10, 0)) == "1 h")
    #expect(Words.length(from: sydney(26, 9, 0), to: sydney(26, 10, 30)) == "1 h 30 min")
    #expect(Words.span(sydney(26, 15, 0), sydney(26, 16, 30)) == "3 to 4:30 pm")
    #expect(Words.span(sydney(26, 15, 0), sydney(26, 16, 30), minutes: true) == "3:00 to 4:30 pm")
    #expect(Words.span(sydney(26, 11, 30), sydney(26, 13, 0)) == "11:30 am to 1 pm")
    #expect(Words.clock(sydney(26, 15, 0)) == "3 pm")
}

@Test func daysTypedIntoTheCommandBar() {
    let now = sydney()  // Thursday 26 November 2026.
    func day(_ d: Int, _ m: Int, _ y: Int = 2026) -> Date { LocalTime.calendar.date(from: DateComponents(year: y, month: m, day: d))! }
    #expect(Words.parseDay("today", now: now) == day(26, 11))
    #expect(Words.parseDay("Tomorrow", now: now) == day(27, 11))
    #expect(Words.parseDay("fri", now: now) == day(27, 11))
    #expect(Words.parseDay("friday", now: now) == day(27, 11))
    #expect(Words.parseDay("thu", now: now) == day(26, 11), "a weekday that is today means today")
    #expect(Words.parseDay("mon", now: now) == day(30, 11))
    #expect(Words.parseDay("next friday", now: now) == day(4, 12), "a week after the coming one")
    #expect(Words.parseDay("3 dec", now: now) == day(3, 12))
    #expect(Words.parseDay("dec 3", now: now) == day(3, 12))
    #expect(Words.parseDay("3rd December", now: now) == day(3, 12))
    #expect(Words.parseDay("14/12", now: now) == day(14, 12), "day then month")
    #expect(Words.parseDay("14/12/2027", now: now) == day(14, 12, 2027))
    #expect(Words.parseDay("14/12/27", now: now) == day(14, 12, 2027))
    #expect(Words.parseDay("3 dec 2027", now: now) == day(3, 12, 2027))
    // Without a year, the next one: today counts, a day already gone this year is next year's.
    #expect(Words.parseDay("26 nov", now: now) == day(26, 11))
    #expect(Words.parseDay("20 nov", now: now) == day(20, 11, 2027))
    #expect(Words.parseDay("1 jan", now: now) == day(1, 1, 2027))
    #expect(Words.parseDay("29/2", now: now) == day(29, 2, 2028), "the next 29 February is in a leap year")
    for nonsense in ["", "hello", "next", "3", "december", "32 dec", "31/2/2027", "14/13", "3 dec dec", "1/2/3/4", "next week", "fr"] {
        #expect(Words.parseDay(nonsense, now: now) == nil, "\(nonsense)")
    }
}

@Test func theCalendarLineShortensBeforeItCuts() {
    #expect(Words.comingLine(now: true, title: "Draft Juniper posts", time: "1:00 pm", more: 1)
        == ["Now: Draft Juniper posts, 1:00 pm, and 1 more today", "Now: Draft Juniper posts, 1:00 pm, and 1 more", "Now: Draft Juniper posts, 1:00 pm"])
    #expect(Words.comingLine(now: false, title: "Shoot", time: "4 pm", more: 0) == ["Next: Shoot, 4 pm"], "nothing to drop")
}
