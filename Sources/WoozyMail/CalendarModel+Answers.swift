// The calendar's side of answering invitations: finding the event an invitation email is about, and setting Accept, Maybe or Decline on it with Undo.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

extension CalendarModel {
    /// The user's answer on an event, when there is one to give: an event with guests whose list holds the user.
    nonisolated static func answer(of event: CalendarEvent) -> InviteAnswer? { InviteAnswer(google: event.myResponse) }

    /// The calendar card offers the three answers while one is still owed: not answered yet, or only a maybe.
    nonisolated static func asksForAnswer(_ event: CalendarEvent) -> Bool {
        answer(of: event) == .needsAction || answer(of: event) == .tentative
    }

    /// The event on `account`'s calendar the invitation is about, by its iCalUID: from what is loaded, else read for the
    /// invitation's own days. Nil when it isn't there (Google hasn't put it on the calendar, or it is on another account).
    /// Throws when the calendar couldn't be read, so a failed look is never taken for "not there".
    func invitedEvent(_ invitation: Invitation, account: String) async throws -> CalendarEvent? {
        if let found = Invitation.match(invitation, in: events, account: account) { return found }
        _ = await resolveSource()
        if calendars.isEmpty { await loadIfNeeded() }
        if let found = Invitation.match(invitation, in: events, account: account) { return found }
        guard let source = await resolveSource() else { throw MailError("No Google account is signed in for the calendar.") }
        if case .failed(let why) = status, calendars.isEmpty { throw MailError(why) }
        guard let start = invitation.recurrenceID ?? invitation.start else { return nil }
        let mine = calendars.filter { $0.accountEmail.caseInsensitiveCompare(account) == .orderedSame }
        guard !mine.isEmpty else { return nil }
        let day = LocalTime.calendar.startOfDay(for: start)
        let from = LocalTime.calendar.date(byAdding: .day, value: -1, to: day) ?? day
        let to = LocalTime.calendar.date(byAdding: .day, value: 2, to: day) ?? day
        let read = try await source.events(in: mine, from: from, to: to)
        try Task.checkCancellation()
        return Invitation.match(invitation, in: read, account: account)
    }

    /// Sets the user's answer: drawn at once on every loaded time it covers, sent to Google, and Undo for the usual time sets the
    /// answer before back. A failure puts the old answer back and says so. Only ever from an Accept, Maybe or Decline click.
    /// `wholeSeries` answers every time a repeating event repeats. `quiet` leaves the toast out (Undo's own write).
    @discardableResult
    func answer(_ event: CalendarEvent, with answer: InviteAnswer, wholeSeries: Bool, quiet: Bool = false,
                onUpdate: ((InviteAnswer) -> Void)? = nil) async -> Bool {
        guard let source = await resolveSource() else {
            toast("Couldn't send your answer: no Google account is signed in.", nil, .seconds(4), nil)
            return false
        }
        let before = Self.answer(of: event) ?? .needsAction
        let series = wholeSeries ? event.recurringEventID : nil
        let covered = events.filter { $0.id == event.id || (series != nil && $0.recurringEventID == series && $0.accountEmail == event.accountEmail) }
        var serials: [String: Int] = [:]
        for old in covered {
            var changed = old
            changed.myResponse = answer.rawValue
            replace(old.id, with: changed)
            serials[old.id] = hold(changed)
        }
        onUpdate?(answer)
        do {
            writesInFlight += 1
            defer { writesInFlight -= 1 }
            try await source.respond(event, answer: answer, wholeSeries: wholeSeries)
            for (id, serial) in serials { release(id, serial: serial) }
            guard !quiet else { return true }
            var answered = event
            answered.myResponse = answer.rawValue
            toast(Self.answerWords(answer, title: event.title), Verb.undo, writeGrace) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if await self.answer(answered, with: before, wholeSeries: wholeSeries, quiet: true, onUpdate: onUpdate) {
                        self.toast("Put back", nil, .seconds(2.6), nil)
                    }
                }
            }
            return true
        } catch {
            for old in covered {
                clearPendingWrite(old.id)
                replace(old.id, with: old)
            }
            onUpdate?(before)
            toast(Self.failure("Couldn't send your answer", error), nil, .seconds(5), nil)
            return false
        }
    }

    /// "Accepted Studio crit", "Said maybe to Studio crit", "Declined Studio crit": under 60 characters.
    nonisolated static func answerWords(_ answer: InviteAnswer, title: String) -> String {
        let name = title.count > 34 ? String(title.prefix(33)) + "…" : title
        switch answer {
        case .accepted: return "Accepted \(name)"
        case .tentative: return "Said maybe to \(name)"
        case .declined: return "Declined \(name)"
        case .needsAction: return "Not answered: \(name)"
        }
    }
}
