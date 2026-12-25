// Tests for the Unfold layout's behaviour: numbered answers open a draft and never send, Esc closes, and the free lines say what the calendar holds.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let timetable = "\(SampleMailService.northfield.id)/northfield-timetable"

@MainActor
private func makeModel() -> (AppModel, SpyService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy)
}

@MainActor private func settle(_ done: () -> Bool) async {
    for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

/// A time on the sample Thursday, or `days` after it.
private func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Date {
    let day = LocalTime.calendar.date(byAdding: .day, value: days, to: LocalTime.calendar.startOfDay(for: snapshotNow))!
    return LocalTime.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
}

private func busy(_ from: Date, _ to: Date, free: Bool = false, response: String? = nil, allDay: Bool = false) -> CalendarEvent {
    CalendarEvent(id: "a/\(from)", eventID: "\(from)", calendarID: "a", accountEmail: "a@example.com", title: "Busy", start: from, end: to,
                  isAllDay: allDay, isFree: free, myResponse: response)
}

@MainActor
@Suite struct UnfoldAnswers {
    @Test func openingAnEmailWritesNothing() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(model.pane == .none)
        #expect(spy.count("draft") == 0)
    }

    @Test func aNumberOpensThatAnswerAsADraftAndSendsNothing() async throws {
        let (model, spy) = makeModel()
        model.open(nadia)
        let answers = model.answers(for: try #require(model.openRow))
        #expect(answers.count == 3)
        #expect(model.handle(.one, typing: false))
        await settle { model.draftHasWords && !model.draft.writing }
        #expect(model.pane == .draft)
        #expect(model.draft.direction == answers[0])
        #expect(model.draftHasWords)
        #expect(spy.count("send") == 0)
    }

    @Test func theNumberAfterTheLastAnswerIsYourOwnEmptyReply() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        #expect(model.handle(.four, typing: false))
        #expect(model.pane == .draft && model.draft.direction == nil && !model.draftHasWords)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(spy.count("draft") == 0, "nothing is written until it is asked for")
    }

    @Test func rIsYourOwnReplyAndEscClosesItThenTheEmail() async {
        let (model, spy) = makeModel()
        model.open(nadia)
        #expect(model.handle(.r, typing: false))
        #expect(model.pane == .draft && !model.draftHasWords)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(spy.count("draft") == 0)
        #expect(model.handle(.escape, typing: false))
        #expect(model.pane == .none && model.openKey == nadia)
        #expect(model.handle(.escape, typing: false))
        #expect(model.openKey == nil)
    }

    @Test func numbersAreLettersWhileTypingAndDoNothingWithNoEmailOpen() {
        let (model, _) = makeModel()
        #expect(!model.pickAnswer(number: 1))
        model.open(nadia)
        #expect(!model.handle(.one, typing: true))
        #expect(model.pane == .none)
    }

    @Test func mailNobodyReadsRepliesToOffersNoAnswers() throws {
        let (model, _) = makeModel()
        model.open(timetable)
        #expect(model.answers(for: try #require(model.openRow)).isEmpty)
    }

    @Test func wordsAlreadyWrittenAreKeptWhenTheEmailCloses() {
        let (model, _) = makeModel()
        model.open(nadia)
        model.startOwnReply()
        model.draft.text = "Friday works, thanks"
        model.closeOpenEmail()
        #expect(model.openKey == nil)
        model.open(nadia)
        model.startOwnReply()
        #expect(model.draft.text.contains("Friday works, thanks"))
    }
}

@Suite struct UnfoldFreeWords {
    @Test func aDaySaysItsLongestGap() {
        let friday = at(0, days: 1)
        #expect(FreeWords.day(friday, events: [], now: snapshotNow) == "Friday is clear")
        #expect(FreeWords.day(friday, events: [busy(at(16, days: 1), at(18, days: 1))], now: snapshotNow) == "Friday is clear from 8 am to 4 pm")
        #expect(FreeWords.day(friday, events: [busy(at(8, days: 1), at(10, days: 1))], now: snapshotNow) == "Friday is clear after 10 am")
        #expect(FreeWords.day(friday, events: [busy(at(7, days: 1), at(19, days: 1))], now: snapshotNow) == "Friday is full")
    }

    @Test func allDayFreeAndDeclinedEventsLeaveADayClear() {
        let events = [busy(at(0, days: 1), at(0, days: 2), allDay: true), busy(at(9, days: 1), at(12, days: 1), free: true),
                      busy(at(13, days: 1), at(15, days: 1), response: "declined")]
        #expect(FreeWords.day(at(0, days: 1), events: events, now: snapshotNow) == "Friday is clear")
    }

    @Test func overlapsAndShortGapsAreNotFreeTime() {
        let events = [busy(at(8, days: 1), at(12, days: 1)), busy(at(9, days: 1), at(10, days: 1)), busy(at(12, 20, days: 1), at(18, days: 1))]
        #expect(FreeWords.gaps(at(0, days: 1), events: events, now: snapshotNow).isEmpty)
    }

    @Test func todaysHeadline() {
        // Thursday 2:10 pm.
        #expect(FreeWords.today(events: [busy(at(13), at(15)), busy(at(16), at(17, 30))], now: snapshotNow) == "Free from 3 to 4, then after 5:30")
        #expect(FreeWords.today(events: [busy(at(16), at(18))], now: snapshotNow) == "Free until 4")
        #expect(FreeWords.today(events: [], now: snapshotNow) == "Free from now on")
        #expect(FreeWords.today(events: [], now: at(8)) == "Free all day")
        #expect(FreeWords.today(events: [busy(at(13), at(18))], now: snapshotNow) == "Busy until 6")
        #expect(FreeWords.today(events: [], now: at(19)) == "The day is done")
    }
}

@Suite struct UnfoldMeasures {
    @Test func columnsTightenThenStack() {
        #expect(UnfoldColumns.at(1180) == UnfoldColumns())
        #expect(UnfoldColumns.at(1180).middle == 216)
        #expect(!UnfoldColumns.at(700).stacked && UnfoldColumns.at(700).left == 104)
        #expect(UnfoldColumns.at(560).stacked && UnfoldColumns.at(560).middle == UnfoldColumns.at(560).leading)
    }

    @MainActor @Test func eventTimesAreSpoken() {
        #expect(!spokenRange(at(13), at(15)).contains("–"))
        #expect(spokenRange(at(13), at(15)).contains(" to "))
    }
}

@MainActor
@Suite struct UnfoldLists {
    @Test func unreadKeepsTheOpenEmailUntilItCloses() {
        let (model, _) = makeModel()
        model.filter = .unread
        #expect(model.navigable.contains { $0.id == nadia })
        model.open(nadia)
        #expect(model.openRow?.thread.isUnread == false)
        #expect(model.navigable.contains { $0.id == nadia }, "opening marks it read, and it stays where it was")
        model.back()
        #expect(!model.navigable.contains { $0.id == nadia })
    }

    /// A reply puts its brief out of date, which moves it below the asks. That must not take it from under whoever is reading it.
    @Test func theOpenEmailKeepsItsPlaceUntilItCloses() throws {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, clock: { snapshotNow })
        model.autoDraft = false
        model.apply(sample.current)
        let before = model.navigable.map(\.id)
        let key = try #require(before.first)
        model.open(key)
        #expect(model.navigable.map(\.id) == before)
        sample.receive(on: key, body: "One more thing.")
        model.apply(sample.current)
        #expect(model.navigable.map(\.id) == before)
        model.back()
        #expect(model.navigable.map(\.id) != before)
        #expect(Set(model.navigable.map(\.id)) == Set(before))
    }

    @Test func aHeldEmailGoesAfterTheLineItFollowedAndNeverStaysFolded() {
        let rows = SampleMailService(now: snapshotNow).current.rows
        let (a, b, c, d) = (rows[0], rows[1], rows[2], rows[3])
        let before = InboxGroups(need: [a, b, c])
        #expect(InboxGroups(need: [d, a, c], fyi: [b]).holding(b.id, asIn: before) == InboxGroups(need: [d, a, b, c]))
        #expect(InboxGroups(need: [b, c]).holding(b.id, asIn: before) == InboxGroups(need: [b, c]), "the line above it went")
        #expect(InboxGroups(need: [d, b, c]).holding(a.id, asIn: before) == InboxGroups(need: [d, b, c]), "it is gone from the list")
        let folded = InboxGroups(need: [a], bulk: [b, c])
        #expect(InboxGroups(need: [b, a], bulk: [c]).holding(b.id, asIn: folded) == InboxGroups(need: [b, a], bulk: [c]), "Archive all takes what is folded")
    }

    @Test func anythingLeftSaysWhichWayEachOneIsWaiting() async {
        let (model, spy) = makeModel()
        #expect(!model.isLeftOwed(nadia), "only in that list")
        model.filter = .left
        await model.lookForLeft(force: true)
        #expect(model.isLeftOwed(nadia) && !model.isLeftSilent(nadia))
        await model.noReplyNeeded(nadia)
        #expect(!model.isLeftOwed(nadia))
        model.runToastAction(model.toast?.id)
        #expect(model.isLeftOwed(nadia), "Undo puts it back")
        #expect(["send", "sendNew", "archive"].allSatisfy { spy.count($0) == 0 })
    }
}
