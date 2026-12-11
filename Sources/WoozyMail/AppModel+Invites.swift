// Invitations in mail: finds an email's calendar file, reads it when the email is opened, matches it to the event on the Google calendar, and sets Accept, Maybe or Decline only on a click.
import Foundation
import WoozyMailCalendar
import WoozyMailCore

/// What the app knows about each email's invitation, by thread key, and the answers on their way. Observed, so the cards redraw
/// as an invitation is read and answered.
@MainActor
@Observable
final class InviteBook {
    /// Where the invitation's event is on the Google calendar.
    /// `unchecked`: the calendar couldn't be read, which is never taken for "not there"; the next open looks again.
    enum Lookup: Equatable { case looking, found(CalendarEvent), missing, unchecked }

    struct Entry: Equatable {
        var messageID: String
        var attachmentID: String
        /// Nil while the file is on its way.
        var invitation: Invitation?
        /// Gmail accounts only.
        var lookup: Lookup?
        /// The file holds no invitation (a reply, a plain event file) or could not be read: no card.
        var unreadable = false
    }

    var entries: [String: Entry] = [:]
    @ObservationIgnored private var entryOrder: [String] = []
    /// Answers on their way to Google, by calendar event id.
    var sending: [String: InviteAnswer] = [:]
    /// Events answered on the calendar's card in this launch, so the card keeps its three answers in view after one is picked.
    var answeredHere: Set<String> = []
    @ObservationIgnored private var answeredOrder: [String] = []

    func storeEntry(_ entry: Entry, for key: String, keepOpen: String? = nil) {
        entries[key] = entry
        entryOrder.removeAll { $0 == key }
        entryOrder.append(key)
        while entryOrder.count > 200 {
            let oldest = entryOrder.removeFirst()
            if oldest != keepOpen { entries[oldest] = nil }
        }
    }

    func noteAnsweredHere(_ eventID: String) {
        if answeredHere.insert(eventID).inserted {
            answeredOrder.append(eventID)
            if answeredOrder.count > 200 {
                let oldest = answeredOrder.removeFirst()
                answeredHere.remove(oldest)
            }
        }
    }
}

/// What an email's invitation card shows. Pure, so tests pin it.
enum InviteCard: Equatable {
    /// The calendar file is being fetched.
    case reading
    /// The organizer called it off: no answers.
    case cancelled(Invitation)
    /// A Gmail invitation whose event is being looked for on the calendar.
    case looking(Invitation)
    /// A Gmail invitation whose event is on the calendar: Accept, Maybe and Decline set the answer there.
    case answerable(Invitation, CalendarEvent)
    /// A Gmail invitation Google hasn't put on the calendar: read only, with Add to calendar.
    case notOnCalendar(Invitation)
    /// A Gmail invitation whose calendar couldn't be read: no answers, and nothing to add that may already be there.
    case calendarUnreachable(Invitation)
    /// An account this app can't answer for (Outlook, other mail): read only, with Add to calendar and where to answer.
    case answerElsewhere(Invitation, place: String)

    static func state(_ entry: InviteBook.Entry?, account: MailAccountKind, current: (CalendarEvent) -> CalendarEvent = { $0 }) -> InviteCard? {
        guard let entry, !entry.unreadable else { return nil }
        guard let invitation = entry.invitation else { return .reading }
        if invitation.isCancelled { return .cancelled(invitation) }
        switch account {
        case .outlook: return .answerElsewhere(invitation, place: "Outlook")
        case .imap: return .answerElsewhere(invitation, place: "your calendar app")
        case .gmail:
            switch entry.lookup {
            case .found(let event): return .answerable(invitation, current(event))
            case .missing: return .notOnCalendar(invitation)
            case .unchecked: return .calendarUnreachable(invitation)
            case .looking, nil: return .looking(invitation)
            }
        }
    }

    var invitation: Invitation? {
        switch self {
        case .reading: nil
        case .cancelled(let i), .looking(let i), .answerable(let i, _), .notOnCalendar(let i), .calendarUnreachable(let i), .answerElsewhere(let i, _): i
        }
    }

    /// The event Add to calendar writes: only for a card that can't be answered here and isn't cancelled.
    var addableEvent: BriefEvent? {
        switch self {
        case .notOnCalendar(let i), .answerElsewhere(let i, _): i.briefEvent()
        default: nil
        }
    }
}

extension AppModel {
    /// The calendar file of the newest message that has one, small enough to read.
    nonisolated static func inviteFile(in thread: MailThread) -> MailAttachment? {
        for message in thread.messages.reversed() {
            if let file = message.attachments.first(where: { ICalendar.isCalendarFile(name: $0.name, mimeType: $0.mimeType) && $0.size <= ICalendar.byteLimit }) {
                return file
            }
        }
        return nil
    }

    /// The card for this email's invitation, or nil when it has none.
    func inviteCard(for row: InboxRow) -> InviteCard? {
        guard var entry = invites.entries[row.id], Self.inviteFile(in: row.thread)?.id == entry.attachmentID else { return nil }
        let events = calendar.events
        // Not found yet (still looking, or looked before the calendar had loaded): the calendar as it is now may hold it.
        if row.account.kind == .gmail, let invitation = entry.invitation, !invitation.isCancelled, entry.lookup != .looking {
            if case .found = entry.lookup {} else if let found = Invitation.match(invitation, in: events, account: row.account.email) {
                entry.lookup = .found(found)
            }
        }
        return InviteCard.state(entry, account: row.account.kind) { found in events.first { $0.id == found.id } ?? found }
    }

    /// True while the invitation card speaks for this email's event: its brief's event row and the toolbar's Add to calendar
    /// step aside, so one invitation is never added twice.
    func hasInviteCard(_ key: String) -> Bool { row(key).flatMap(inviteCard(for:)) != nil }

    /// What the invitation says about Add to calendar: `decides` while a card is shown, and then the event to add (only for a card
    /// that can't be answered here).
    func inviteEvent(for row: InboxRow) -> (decides: Bool, event: BriefEvent?) {
        guard let card = inviteCard(for: row) else { return (false, nil) }
        return (true, card.addableEvent)
    }

    /// Reads the email's invitation when it is opened: fetches its calendar file (a few kilobytes, parsed as text and never
    /// opened), then for Gmail finds its event on the calendar. Nothing is answered or added here.
    func loadInvite(_ key: String) async {
        guard let row = row(key), let file = Self.inviteFile(in: row.thread) else { return }
        if let known = invites.entries[key], known.attachmentID == file.id, known.messageID == file.messageID {
            // Read already: only a look at the calendar that couldn't be made is made again.
            if let invitation = known.invitation, known.lookup == .unchecked { await lookUp(invitation, key: key, row: row, file: file) }
            return
        }
        invites.storeEntry(InviteBook.Entry(messageID: file.messageID, attachmentID: file.id), for: key, keepOpen: openKey)
        let read: Invitation?
        do {
            let url = try await service.attachment(threadKey: key, messageID: file.messageID, attachmentID: file.id, name: file.name)
            read = await Task.detached { Self.readInvitation(at: url) }.value
        } catch {
            Log.failure("invite", "calendar file not fetched", error)
            // Tried again the next time the email is opened.
            if invites.entries[key]?.attachmentID == file.id { invites.entries[key] = nil }
            return
        }
        guard invites.entries[key]?.attachmentID == file.id else { return }
        guard let invitation = read else {
            invites.entries[key]?.unreadable = true
            return
        }
        invites.entries[key]?.invitation = invitation
        guard !invitation.isCancelled, row.account.kind == .gmail else { return }
        await lookUp(invitation, key: key, row: row, file: file)
    }

    /// Finds the Gmail invitation's event on the calendar. A calendar that couldn't be read (offline, or the look was cut
    /// short) leaves it unchecked, never "not on your calendar".
    private func lookUp(_ invitation: Invitation, key: String, row: InboxRow, file: MailAttachment) async {
        invites.entries[key]?.lookup = .looking
        let lookup: InviteBook.Lookup
        do {
            let found = try await calendar.invitedEvent(invitation, account: row.account.email)
            lookup = Task.isCancelled ? .unchecked : found.map { .found($0) } ?? .missing
        } catch {
            Log.failure("invite", "calendar not read for an invitation", error)
            lookup = .unchecked
        }
        guard invites.entries[key]?.attachmentID == file.id else { return }
        invites.entries[key]?.lookup = lookup
    }

    nonisolated static func readInvitation(at url: URL) -> Invitation? {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size <= ICalendar.byteLimit, let data = try? Data(contentsOf: url) else { return nil }
        return ICalendar.invitation(in: data)
    }

    /// Accept, Maybe or Decline on the email's invitation card. A repeating invitation is answered for every time it repeats;
    /// one about a single time, for that time.
    func answerInvite(_ key: String, _ answer: InviteAnswer) async {
        guard let row = row(key), case .answerable(let invitation, let event)? = inviteCard(for: row) else { return }
        let updateEntry: (InviteAnswer) -> Void = { [weak self] newAnswer in
            guard let self, let index = self.invites.entries[key], case .found(var stored)? = index.lookup else { return }
            stored.myResponse = newAnswer.rawValue
            self.invites.entries[key]?.lookup = .found(stored)
        }
        await answerEvent(event, answer, wholeSeries: invitation.repeats && invitation.recurrenceID == nil, onUpdate: updateEntry)
    }

    /// Accept, Maybe or Decline on the calendar's event card. A time of a repeating event answers the whole series, as the
    /// invitation did.
    func answerFromCalendar(_ event: CalendarEvent, _ answer: InviteAnswer) async {
        invites.noteAnsweredHere(event.id)
        await answerEvent(event, answer, wholeSeries: event.recurringEventID != nil)
    }

    /// The three answers show on the calendar's card while one is owed (not answered, or maybe), and stay after one is picked there.
    func offersAnswers(_ event: CalendarEvent) -> Bool {
        guard CalendarModel.answer(of: event) != nil else { return false }
        return CalendarModel.asksForAnswer(event) || invites.answeredHere.contains(event.id)
    }

    private func answerEvent(_ event: CalendarEvent, _ answer: InviteAnswer, wholeSeries: Bool,
                             onUpdate: ((InviteAnswer) -> Void)? = nil) async {
        guard invites.sending[event.id] == nil, CalendarModel.answer(of: event) != answer else { return }
        invites.sending[event.id] = answer
        defer { invites.sending[event.id] = nil }
        await calendar.answer(event, with: answer, wholeSeries: wholeSeries, onUpdate: onUpdate)
    }
}
