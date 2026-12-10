// The staged pictures of invitations: the card on a Gmail invite that clashes, on an Outlook series, on a cancelled one, and Accept, Maybe and Decline on the calendar's event card.
import Foundation
import WoozyMailCore

@MainActor
func inviteStageCases() -> [StageCase] {
    let ids = SampleMailService.inviteThreads
    return [
        // Opened only: the card's own read when the email shows is what fills it, as in the app.
        StageCase(name: "invite-card", scenario: .invites, liveOnly: true) { model, _ in
            await stageInvite(model, "\(SampleMailService.freelance.id)/\(ids.review)", byHand: false)
        },
        StageCase(name: "invite-card-dark", dark: true, scenario: .invites, liveOnly: true) { model, _ in
            await stageInvite(model, "\(SampleMailService.freelance.id)/\(ids.review)")
        },
        StageCase(name: "invite-card-answered", scenario: .invites, liveOnly: true) { model, _ in
            let key = "\(SampleMailService.freelance.id)/\(ids.review)"
            await stageInvite(model, key)
            await model.answerInvite(key, .accepted)
        },
        StageCase(name: "invite-card-outlook", scenario: .invites, liveOnly: true) { model, _ in
            await stageInvite(model, "\(SampleMailService.northfield.id)/\(ids.tutorial)")
        },
        StageCase(name: "invite-card-cancelled", scenario: .invites, liveOnly: true) { model, _ in
            await stageInvite(model, "\(SampleMailService.personal.id)/\(ids.cancelled)")
        },
        StageCase(name: "calendar-event-answer", scenario: .invites, liveOnly: true) { model, _ in
            await addReviewEvent(model)
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Fernhill brand review" }) { model.calendar.open(event, toggle: false) }
        },
        StageCase(name: "calendar-event-maybe", liveOnly: true) { model, _ in
            model.show(.calendar)
            if let event = model.calendar.events.first(where: { $0.title == "Marek's birthday drinks" }) { model.calendar.open(event, toggle: false) }
        },
    ]
}

/// Google has put the Gmail invite on the sample calendar, not answered yet.
@MainActor
private func addReviewEvent(_ model: AppModel) async {
    model.calendar.sampleSource?.add(SampleMailService.reviewEvent(now: snapshotNow))
    await model.calendar.refresh()
}

/// Opens the invitation email and waits until its card has read the file and looked for the event.
@MainActor
private func stageInvite(_ model: AppModel, _ key: String, byHand: Bool = true) async {
    await addReviewEvent(model)
    model.open(key)
    if byHand { await model.loadInvite(key) }
    for _ in 0..<300 {
        if let row = model.row(key), let card = model.inviteCard(for: row), card != .reading {
            if case .looking = card {} else { break }
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
}
