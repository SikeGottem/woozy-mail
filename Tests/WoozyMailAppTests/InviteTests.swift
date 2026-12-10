// Invitations in mail: the card's states (answerable, cancelled, read only for Outlook and other mail, not on the calendar), answering only on a click with Undo, the brief and toolbar stepping aside, and the calendar card's answers.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

private let review = "\(SampleMailService.freelance.id)/\(SampleMailService.inviteThreads.review)"
private let tutorial = "\(SampleMailService.northfield.id)/\(SampleMailService.inviteThreads.tutorial)"
private let cancelled = "\(SampleMailService.personal.id)/\(SampleMailService.inviteThreads.cancelled)"

@MainActor
private func makeModel(onCalendar: Bool = true) async -> (AppModel, SampleCalendarSource, Box) {
    let sample = SampleMailService(scenario: .invites, now: snapshotNow, draftDelay: .zero)
    let source = SampleCalendarSource(now: snapshotNow)
    if onCalendar { source.add(SampleMailService.reviewEvent(now: snapshotNow)) }
    let calendar = CalendarModel(source: source, clock: { snapshotNow })
    let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
    model.autoDraft = false
    await calendar.refresh()
    model.apply(sample.current)
    let box = Box()
    calendar.toast = { text, _, _, run in box.toasts.append(text); box.undo = run }
    return (model, source, box)
}

@MainActor
private final class Box {
    var toasts: [String] = []
    var undo: (() -> Void)?
}

@MainActor
private func card(_ model: AppModel, _ key: String) -> InviteCard? { model.row(key).flatMap(model.inviteCard(for:)) }

@MainActor
@Suite struct Invites {
    @Test func aGmailInviteOnTheCalendarCanBeAnswered() async throws {
        let (model, _, _) = await makeModel()
        #expect(card(model, review) == nil, "nothing is read before the email is opened")
        await model.loadInvite(review)
        guard case .answerable(let invitation, let event)? = card(model, review) else { Issue.record("not answerable: \(String(describing: card(model, review)))"); return }
        #expect(invitation.title == "Fernhill brand review")
        #expect(event.eventID == "invite-review-event")
        #expect(CalendarModel.answer(of: event) == .needsAction)
        #expect(model.hasInviteCard(review))
        let row = try #require(model.row(review))
        #expect(model.event(for: row) == nil, "it is on the calendar already: nothing to add")
    }

    @Test func theClashIsSaidFromTheCalendar() async throws {
        let (model, _, _) = await makeModel()
        await model.loadInvite(review)
        guard case .answerable(let invitation, let event)? = card(model, review) else { Issue.record("not answerable"); return }
        let words = model.calendar.availability(for: try #require(invitation.briefEvent()), apart: event.eventID)
        #expect(words?.hasPrefix("Clashes with Marek's birthday drinks") == true, "not with itself")
    }

    @Test func answeringHappensOnlyOnTheClickAndUndoPutsItBack() async throws {
        let (model, source, box) = await makeModel()
        await model.loadInvite(review)
        let before = try await source.events(in: [SampleCalendarSource.freelance], from: snapshotNow, to: snapshotNow.addingTimeInterval(86400 * 3))
        #expect(before.first { $0.eventID == "invite-review-event" }?.myResponse == "needsAction", "opening and reading answered nothing")

        await model.answerInvite(review, .accepted)
        let after = try await source.events(in: [SampleCalendarSource.freelance], from: snapshotNow, to: snapshotNow.addingTimeInterval(86400 * 3))
        #expect(after.first { $0.eventID == "invite-review-event" }?.myResponse == "accepted")
        guard case .answerable(_, let event)? = card(model, review) else { Issue.record("not answerable"); return }
        #expect(CalendarModel.answer(of: event) == .accepted, "the card shows the new answer at once")
        #expect(box.toasts.last == "Accepted Fernhill brand review")

        box.undo?()
        for _ in 0..<100 where model.calendar.events.first(where: { $0.eventID == "invite-review-event" })?.myResponse != "needsAction" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.calendar.events.first { $0.eventID == "invite-review-event" }?.myResponse == "needsAction")
        let undone = try await source.events(in: [SampleCalendarSource.freelance], from: snapshotNow, to: snapshotNow.addingTimeInterval(86400 * 3))
        #expect(undone.first { $0.eventID == "invite-review-event" }?.myResponse == "needsAction")
        #expect(box.toasts.last == "Put back")
    }

    @Test func pickingTheAnswerItAlreadyHasDoesNothing() async {
        let (model, _, box) = await makeModel()
        await model.loadInvite(review)
        await model.answerInvite(review, .accepted)
        await model.answerInvite(review, .accepted)
        #expect(box.toasts.count == 1)
    }

    @Test func aFailedAnswerPutsTheOldOneBackAndSaysSo() async throws {
        let sample = SampleMailService(scenario: .invites, now: snapshotNow, draftDelay: .zero)
        let calendar = CalendarModel(source: Refusing(), clock: { snapshotNow })
        let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
        await calendar.refresh()
        model.apply(sample.current)
        var toasts: [String] = []
        calendar.toast = { text, _, _, _ in toasts.append(text) }
        await model.loadInvite(review)
        guard case .answerable(_, let event)? = card(model, review) else { Issue.record("not answerable"); return }
        await model.answerFromCalendar(event, .declined)
        #expect(model.calendar.events.first { $0.id == event.id }?.myResponse == "needsAction")
        #expect(toasts.last?.hasPrefix("Couldn't send your answer") == true)
    }

    @Test func aGmailInviteGoogleHasntPutOnTheCalendarIsReadOnlyWithAdd() async throws {
        let (model, _, _) = await makeModel(onCalendar: false)
        await model.loadInvite(review)
        #expect(card(model, review).map { if case .notOnCalendar = $0 { true } else { false } } == true)
        let row = try #require(model.row(review))
        #expect(model.event(for: row)?.title == "Fernhill brand review", "Add to calendar uses the invitation's own times")
        #expect(model.event(for: row)?.time == "16:30")
    }

    @Test func anOutlookInviteSaysWhereToAnswerAndCanBeAdded() async throws {
        let (model, _, _) = await makeModel()
        await model.loadInvite(tutorial)
        guard case .answerElsewhere(let invitation, let place)? = card(model, tutorial) else { Issue.record("not read only"); return }
        #expect(place == "Outlook")
        #expect(invitation.repeats && invitation.isUpdate)
        let row = try #require(model.row(tutorial))
        let event = try #require(model.event(for: row))
        #expect(event.time == "11:00" && event.endTime == "12:00", "the Windows time zone was read")
        await model.addToCalendar(tutorial)
        #expect(model.row(tutorial)?.event != nil)
    }

    @Test func aCancelledInviteHasNoAnswersAndNothingToAdd() async throws {
        let (model, _, _) = await makeModel()
        await model.loadInvite(cancelled)
        guard case .cancelled(let invitation)? = card(model, cancelled) else { Issue.record("not cancelled"); return }
        #expect(InviteWords.heading(invitation) == "Cancelled by Marek")
        let row = try #require(model.row(cancelled))
        #expect(model.event(for: row) == nil)
    }

    @Test func emailWithoutAnInvitationHasNoCard() async {
        let (model, _, _) = await makeModel()
        let nadia = "\(SampleMailService.freelance.id)/nadia"
        await model.loadInvite(nadia)
        #expect(card(model, nadia) == nil)
        #expect(!model.hasInviteCard(nadia))
    }

    @Test func aCalendarThatCouldntBeReadIsNeverTakenForNotThere() async throws {
        let sample = SampleMailService(scenario: .invites, now: snapshotNow, draftDelay: .zero)
        let source = SampleCalendarSource(now: snapshotNow)
        source.add(SampleMailService.reviewEvent(now: snapshotNow))
        source.failFetches("You're offline.")
        let calendar = CalendarModel(source: source, clock: { snapshotNow })
        calendar.retryDelay = .seconds(600)
        let model = AppModel(service: sample, calendar: calendar, clock: { snapshotNow })
        model.apply(sample.current)
        await model.loadInvite(review)
        guard case .calendarUnreachable? = card(model, review) else { Issue.record("not unreachable: \(String(describing: card(model, review)))"); return }
        let row = try #require(model.row(review))
        #expect(model.event(for: row) == nil, "nothing to add that may already be on the calendar")

        // The calendar comes back: the card finds the event without being opened again.
        source.failFetches(nil)
        await calendar.refresh()
        guard case .answerable? = card(model, review) else { Issue.record("not healed"); return }
        // And opening it again looks again.
        await model.loadInvite(review)
        guard case .found? = model.invites.entries[review]?.lookup else { Issue.record("not looked again"); return }
    }

    @Test func theCalendarCardOffersAnswersWhileOneIsOwed() async throws {
        let (model, _, _) = await makeModel()
        let drinks = try #require(model.calendar.events.first { $0.title == "Marek's birthday drinks" })
        let declined = try #require(model.calendar.events.first { $0.title == "Design meetup" })
        let mine = try #require(model.calendar.events.first { $0.title == "Juniper December shoot" })
        let review = try #require(model.calendar.events.first { $0.eventID == "invite-review-event" })
        #expect(model.offersAnswers(drinks), "a maybe")
        #expect(model.offersAnswers(review), "not answered")
        #expect(!model.offersAnswers(declined))
        #expect(!model.offersAnswers(mine), "no guests, nothing to answer")
        await model.answerFromCalendar(review, .accepted)
        let answered = try #require(model.calendar.events.first { $0.eventID == "invite-review-event" })
        #expect(answered.myResponse == "accepted")
        #expect(model.offersAnswers(answered), "the answers stay in view after one is picked here")
    }
}

@Suite struct InviteCardStates {
    private let invitation = Invitation(kind: .request, uid: "u", title: "T", start: snapshotNow, end: nil, isAllDay: false)
    private let event = CalendarEvent(id: "c/e", eventID: "e", calendarID: "c", accountEmail: "a@example.com", title: "T", start: snapshotNow,
                                      end: snapshotNow, isAllDay: false, myResponse: "needsAction")

    @Test func eachKindOfAccountAndLookupGivesItsCard() {
        var entry = InviteBook.Entry(messageID: "m", attachmentID: "a")
        #expect(InviteCard.state(entry, account: .gmail) == .reading)
        entry.invitation = invitation
        #expect(InviteCard.state(entry, account: .gmail) == .looking(invitation))
        entry.lookup = .found(event)
        #expect(InviteCard.state(entry, account: .gmail) == .answerable(invitation, event))
        entry.lookup = .missing
        #expect(InviteCard.state(entry, account: .gmail) == .notOnCalendar(invitation))
        #expect(InviteCard.state(entry, account: .outlook) == .answerElsewhere(invitation, place: "Outlook"))
        #expect(InviteCard.state(entry, account: .imap) == .answerElsewhere(invitation, place: "your calendar app"))
        var unread = entry
        unread.lookup = .unchecked
        #expect(InviteCard.state(unread, account: .gmail) == .calendarUnreachable(invitation))
        #expect(InviteCard.calendarUnreachable(invitation).addableEvent == nil)
        var off = entry
        off.invitation?.kind = .cancelled
        #expect(InviteCard.state(off, account: .gmail) == .cancelled(off.invitation!))
        entry.unreadable = true
        #expect(InviteCard.state(entry, account: .gmail) == nil)
        #expect(InviteCard.state(nil, account: .gmail) == nil)
    }

    @Test func onlyReadOnlyCardsAddAnEvent() {
        #expect(InviteCard.answerable(invitation, event).addableEvent == nil)
        #expect(InviteCard.cancelled(invitation).addableEvent == nil)
        #expect(InviteCard.notOnCalendar(invitation).addableEvent != nil)
        #expect(InviteCard.answerElsewhere(invitation, place: "Outlook").addableEvent != nil)
    }

    @Test func theWords() {
        var invite = invitation
        invite.organizer = Invitation.Person(name: "Maren Holt", email: "maren@example.com")
        #expect(InviteWords.heading(invite) == "Invitation from Maren Holt")
        invite.sequence = 2
        #expect(InviteWords.heading(invite) == "Updated invitation from Maren Holt")
        invite.organizer = nil
        invite.kind = .cancelled
        #expect(InviteWords.heading(invite) == "Cancelled")
        #expect(CalendarModel.answerWords(.tentative, title: "Studio crit") == "Said maybe to Studio crit")
        #expect(CalendarModel.answerWords(.declined, title: String(repeating: "x", count: 80)).count < 60)
    }

    @Test func aCalendarFileIsFoundOnTheNewestMessageThatHasOne() {
        let ics = MailAttachment(id: "f1", messageID: "m1", name: "invite.ics", size: 900, mimeType: "text/calendar")
        let newer = MailAttachment(id: "f2", messageID: "m2", name: "update.ics", size: 900, mimeType: "application/ics")
        let pdf = MailAttachment(id: "f3", messageID: "m3", name: "agenda.pdf", size: 900, mimeType: "application/pdf")
        let huge = MailAttachment(id: "f4", messageID: "m3", name: "big.ics", size: 10_000_000, mimeType: "text/calendar")
        func message(_ id: String, _ files: [MailAttachment]) -> MailMessage {
            MailMessage(id: id, threadID: "t", from: MailAddress(email: "x@example.com"), subject: "s", date: snapshotNow, bodyText: "", attachments: files)
        }
        let thread = MailThread(id: "t", accountID: "a", subject: "s", messages: [message("m1", [ics]), message("m2", [newer]), message("m3", [pdf, huge])])
        #expect(AppModel.inviteFile(in: thread)?.id == "f2")
    }
}

/// A calendar that reads like the sample one and refuses every answer.
private final class Refusing: CalendarSource, @unchecked Sendable {
    let inner = SampleCalendarSource(now: snapshotNow)
    init() { inner.add(SampleMailService.reviewEvent(now: snapshotNow)) }
    func calendars() async throws -> [CalendarInfo] { try await inner.calendars() }
    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] { try await inner.events(in: calendars, from: from, to: to) }
    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent { try await inner.create(draft, in: calendar) }
    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent { try await inner.update(event, to: draft) }
    func delete(_ event: CalendarEvent) async throws { try await inner.delete(event) }
    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws { throw MailError("Google said no.") }
}
