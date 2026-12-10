// Tests mail and calendar on one screen: what the strip beside the email shows, when an email stays beside the week, and that the old one-side-at-a-time behaviour holds in a window too narrow for both.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func makeBoth(oneScreen: Bool = true) async -> AppModel {
    let service = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: service, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(service.current)
    model.oneScreen = oneScreen
    await calendar.refresh()
    return model
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let jonah = "\(SampleMailService.personal.id)/jonah"

@MainActor
@Suite struct OneScreen {
    @Test func theStripShowsTodayUntilAnEmailNamesADay() async {
        let model = await makeBoth()
        #expect(LocalTime.dayString(model.stripDay) == "2026-11-26")
        #expect(model.openSuggestion == nil)
        // Draft Juniper posts is on at 2:10 pm on the sample day, and its block is on the grid right under the line, so the
        // line says nothing rather than name it a second time.
        #expect(model.stripLine == "", "the event on now is already drawn on the grid")
        model.open(jonah)
        #expect(LocalTime.dayString(model.stripDay) == "2026-11-26", "an email with no event leaves it on today")
        model.open(maren)
        #expect(model.openSuggestion?.title == "Fernhill site walk")
        #expect(LocalTime.dayString(model.stripDay) == "2026-12-01", "the day the email's event is on")
        #expect(model.stripLine == "You're free then.")
        let span = model.suggestionSpan
        #expect(span.map { clockTime($0.start) } == "10:30 am")
        #expect(span.map { $0.end.timeIntervalSince($0.start) } == 3600, "an hour when the email gives no end")
    }

    @Test func addingTheEventTakesTheDashedBlockAway() async {
        let model = await makeBoth()
        model.open(maren)
        await model.addToCalendar()
        #expect(model.openSuggestion == nil, "once it is in the calendar there is nothing left to suggest")
        #expect(model.suggestionSpan == nil)
    }

    @Test func anEmailThatNamesATimeComesAlongBesideTheWeek() async {
        let model = await makeBoth()
        model.open(maren)
        model.show(.calendar)
        #expect(model.mode == .calendar)
        #expect(model.emailBesideShown)
        #expect(model.openKey == maren)
        #expect(model.calendar.contains(LocalTime.date(fromDay: "2026-12-01")!), "the week opens on the event's day")
        #expect(model.canReply, "the email beside the week can still be acted on")
        #expect(model.openSuggestion != nil, "and its event is still on offer")
    }

    @Test func anEmailWithNoEventStaysOnTheMailSide() async {
        let model = await makeBoth()
        model.open(jonah)
        model.show(.calendar)
        #expect(!model.emailBesideShown, "the week gets the whole sheet")
        #expect(model.openKey == jonah, "the email is still open when mail comes back")
        model.show(.mail)
        #expect(model.openKey == jonah)
        #expect(!model.emailBeside)
    }

    @Test func anEmailOpenedFromTheCalendarStaysBesideIt() async {
        let model = await makeBoth()
        model.show(.calendar)
        #expect(model.needsYouBeside.map(\.id).contains(nadia))
        model.showEmail(nadia)
        #expect(model.mode == .calendar, "the calendar stays in use")
        #expect(model.emailBesideShown)
        #expect(model.openKey == nadia)
        // Esc closes the calendar's own things first, then the email.
        model.calendar.selected = model.calendar.events.first
        #expect(model.handle(.escape, typing: false))
        #expect(model.calendar.selected == nil)
        #expect(model.emailBesideShown)
        #expect(model.handle(.escape, typing: false))
        #expect(!model.emailBesideShown)
        #expect(model.openKey == nil)
        #expect(model.mode == .calendar)
    }

    @Test func writingAReplyStaysBesideTheWeek() async {
        let model = await makeBoth()
        model.show(.calendar)
        model.showEmail(nadia)
        model.startDraft()
        #expect(model.mode == .calendar, "the reply opens in the beside column, so the calendar stays in use")
        #expect(model.pane == .draft)
        #expect(model.openKey == nadia)
        #expect(model.emailBesideShown)
    }

    @Test func aClickOnTheStripOpensTheCalendarOnItsDay() async {
        let model = await makeBoth()
        model.openCalendar(on: model.stripDay)
        #expect(model.mode == .calendar)
        #expect(model.calendar.showsToday)
        model.show(.mail)
        let event = model.calendar.events.first { $0.title == "Family lunch" }!
        model.openCalendar(showing: event)
        #expect(model.mode == .calendar)
        #expect(model.calendar.form?.editing?.id == event.id, "open as its form, ready to change")
    }

    @Test func inANarrowerWindowEachSideIsOnItsOwnAsBefore() async {
        let model = await makeBoth(oneScreen: false)
        model.open(maren)
        model.show(.calendar)
        #expect(!model.emailBesideShown)
        #expect(!model.canReply, "nothing of mail is on screen to act on")
        model.showEmail(nadia)
        #expect(model.mode == .mail, "an email opened from the calendar goes to the mail side")
        #expect(model.openKey == nadia)
    }

    @Test func threeDaysWhileAnEmailSharesTheSheet() async {
        let model = await makeBoth()
        model.open(maren)
        model.show(.calendar)
        // The window does this when the email is beside the week.
        model.calendar.setNarrow(model.emailBesideShown)
        #expect(model.calendar.span == .threeDays)
        #expect(model.calendar.contains(LocalTime.date(fromDay: "2026-12-01")!))
        #expect(model.handle(.escape, typing: false))
        model.calendar.setNarrow(model.emailBesideShown)
        #expect(model.calendar.span == .week)
    }
}
