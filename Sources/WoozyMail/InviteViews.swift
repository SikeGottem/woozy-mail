// The invitation card at the top of an email (what, when, where, who asks, a clash, and Accept, Maybe, Decline or where to answer), and the same three answers on the calendar's event card.
import SwiftUI
import WoozyMailCalendar
import WoozyMailCore

/// Reads the email's invitation when it opens, and shows its card once there is one. Draws nothing for other email.
struct InviteBlock: View {
    @Bindable var model: AppModel
    var row: InboxRow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Zero tall: only here to read the file when this email (or a newer invitation on it) is on show.
            Color.clear.frame(height: 0)
                .task(id: "\(row.id)#\(AppModel.inviteFile(in: row.thread)?.id ?? "")") { await model.loadInvite(row.id) }
            if let card = model.inviteCard(for: row) {
                InviteCardView(model: model, row: row, card: card).padding(.top, Space.l)
            }
        }
    }
}

/// The invitation as a wash card on the column's text edge: who asks (or that it was cancelled), the title, when in the
/// app's words, where, what the calendar holds then, and the answers or where to give them.
struct InviteCardView: View {
    @Bindable var model: AppModel
    var row: InboxRow
    var card: InviteCard
    @Environment(\.ink) private var ink

    var body: some View {
        InfoCard {
            if let invitation = card.invitation {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(InviteWords.heading(invitation)).type(.note, .semibold).foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(invitation.title).type(.body, .semibold).foregroundStyle(ink.primary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Text(InviteWords.when(invitation, now: model.now)).type(.body).foregroundStyle(ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = invitation.location {
                        Text(place).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    if !invitation.isCancelled, let event = invitation.briefEvent(), let free = model.calendar.availability(for: event, apart: matched?.eventID) {
                        let clash = free.hasPrefix("Clashes")
                        Text(free).type(.note, clash ? .semibold : .regular).foregroundStyle(clash ? ink.amber : ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // A cancelled one has nothing to answer: the heading says it all.
                    if !invitation.isCancelled { footer.padding(.top, Space.s) }
                }
            } else {
                HStack(spacing: Space.s) {
                    ProgressDot()
                    Text("Reading the invitation…").type(.note).foregroundStyle(ink.secondary)
                }
                .frame(minHeight: Height.compact)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Invitation")
    }

    private var matched: CalendarEvent? {
        if case .answerable(_, let event) = card { return event }
        return nil
    }

    @ViewBuilder private var footer: some View {
        switch card {
        case .reading, .cancelled:
            EmptyView()
        case .looking:
            HStack(spacing: Space.s) {
                ProgressDot()
                Text("Finding it on your calendar…").type(.note).foregroundStyle(ink.secondary)
            }
            .frame(minHeight: Height.compact)
        case .answerable(_, let event):
            InviteAnswerChips(current: CalendarModel.answer(of: event), sending: model.invites.sending[event.id]) { answer in
                Task { await model.answerInvite(row.id, answer) }
            }
        case .notOnCalendar:
            readOnly("It isn't on your Google Calendar, so answer it in Gmail.")
        case .calendarUnreachable:
            Text("Couldn't reach Google Calendar, so it can't be answered here yet. Open the email again to try, or answer it in Gmail.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
        case .answerElsewhere(_, let place):
            readOnly("Answer it in \(place).")
        }
    }

    /// Where to answer, then Add to calendar with the invitation's own times, or that it is in the calendar once added.
    private func readOnly(_ words: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(words).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            if let made = row.event {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").icon(IconSize.control).foregroundStyle(ink.green).accessibilityHidden(true)
                    Text("In your calendar").type(.note).foregroundStyle(ink.secondary)
                    if model.calendarIsOn {
                        TextButton(title: Verb.show, tone: .accent, help: "Show it in the calendar, ⌘2") { model.showInCalendar(made) }
                            .padding(.leading, Space.xs)
                    }
                }
                .frame(height: Height.compact)
            } else if card.addableEvent != nil {
                let adding = model.addingEvent.contains(row.id)
                TextButton(title: adding ? Verb.adding : Verb.addToCalendar, tone: .accent, busy: adding,
                           help: "Adds it to your calendar as your own event. Nobody is told.") { Task { await model.addToCalendarClick(row.id) } }
            }
        }
    }
}

/// "Going?" and Accept, Maybe, Decline as choice chips, the current answer picked. The one being sent shows its dot, and none
/// can be clicked until it lands.
struct InviteAnswerChips: View {
    var current: InviteAnswer?
    var sending: InviteAnswer?
    var pick: (InviteAnswer) -> Void
    @Environment(\.ink) private var ink

    static let answers: [(InviteAnswer, String)] = [(.accepted, Verb.accept), (.tentative, Verb.maybe), (.declined, Verb.decline)]

    var body: some View {
        HStack(spacing: Space.xl) {
            Text("Going?").type(.note).foregroundStyle(ink.secondary).fixedSize()
            ForEach(Self.answers, id: \.0) { answer, title in
                Chip(title: title, on: (sending ?? current) == answer, busy: sending == answer, label: InviteWords.spoken(answer)) { pick(answer) }
                    .disabled(sending != nil)
            }
        }
        .frame(minHeight: Height.compact)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your answer: \(InviteWords.current(current))")
    }
}

/// Accept, Maybe and Decline on the calendar's card for an event that still wants an answer (not answered, or maybe). They
/// stay after one is picked here, so a change of mind is one more click; the toast's Undo puts the answer before back.
struct EventAnswerRow: View {
    @Bindable var model: AppModel
    var event: CalendarEvent

    var body: some View {
        if model.offersAnswers(event) {
            InviteAnswerChips(current: CalendarModel.answer(of: event), sending: model.invites.sending[event.id]) { answer in
                Task { await model.answerFromCalendar(event, answer) }
            }
        }
    }
}

/// The card's words. Pure, so tests pin them.
enum InviteWords {
    /// "Invitation from Maren", "Updated invitation from Maren", "Cancelled by Maren".
    static func heading(_ invitation: Invitation) -> String {
        let who = invitation.organizer?.displayName
        if invitation.isCancelled { return who.map { "Cancelled by \($0)" } ?? "Cancelled" }
        let lead = invitation.isUpdate ? "Updated invitation" : "Invitation"
        return who.map { "\(lead) from \($0)" } ?? lead
    }

    /// "Thursday 3 Dec, 2 pm to 3 pm", with ", repeats" for a repeating one. A time zone this Mac can't read gives no time.
    static func when(_ invitation: Invitation, now: Date) -> String {
        guard let start = invitation.start else { return "The time is in a time zone this Mac can't read, so check the email for it." }
        var words: String
        if let end = invitation.end {
            words = eventTimeWords(CalendarEvent(id: "", eventID: "", calendarID: "", accountEmail: "", title: invitation.title, start: start,
                                                 end: end, isAllDay: invitation.isAllDay), now: now)
        } else {
            words = "\(Words.weekday(start, long: true)) \(Words.dayMonth(start, now: now)), \(clockTime(start))"
        }
        if invitation.repeats { words += ", repeats" }
        return words
    }

    static func spoken(_ answer: InviteAnswer) -> String {
        switch answer {
        case .accepted: "Accept, I'm going"
        case .tentative: "Maybe"
        case .declined: "Decline, I'm not going"
        case .needsAction: "Not answered"
        }
    }

    static func current(_ answer: InviteAnswer?) -> String {
        switch answer {
        case .accepted: "going"
        case .tentative: "maybe"
        case .declined: "not going"
        case .needsAction, nil: "not answered yet"
        }
    }
}
