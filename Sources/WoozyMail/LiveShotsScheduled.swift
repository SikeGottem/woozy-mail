// Live pictures of Send later: its menu by the reply's Send and the new email's, the picker, the line on a thread with a reply scheduled, and the Scheduled list.
import Foundation
import WoozyMailCore

@MainActor
func scheduledStageCases() -> [StageCase] {
    let nadia = "\(SampleMailService.freelance.id)/nadia"
    let maren = "\(SampleMailService.freelance.id)/fernhill"
    let words = "Hi Nadia,\n\nFriday works. I'll send all four drafts through by end of day.\n\nCheers,\nAlex C"

    /// A reply written on Nadia's email, scheduled for tomorrow morning.
    func scheduleNadia(_ model: AppModel) async {
        model.open(nadia)
        model.startDraft()
        model.draft.text = words
        model.openSendLater(.reply(nadia))
        if let first = model.sendLaterOptions.first { await model.sendLater(at: first.date) }
    }

    return [
        StageCase(name: "send-later-menu", liveOnly: true) { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.text = words
            model.openSendLater(.reply(nadia))
        },
        StageCase(name: "send-later-menu-pick", liveOnly: true) { model, _ in
            model.open(nadia)
            model.startDraft()
            model.draft.text = words
            model.openSendLater(.reply(nadia))
            model.scheduled.picking = true
        },
        StageCase(name: "send-later-compose", liveOnly: true) { model, _ in
            await stageComposeFrom(model)
            model.openSendLater(.compose)
            model.scheduled.selection = 2
        },
        StageCase(name: "scheduled-reply-line", liveOnly: true) { model, _ in
            await scheduleNadia(model)
            model.open(nadia)
        },
        StageCase(name: "scheduled-list", liveOnly: true) { model, _ in
            await scheduleNadia(model)
            model.escape()
            let now = model.now
            let monday = model.sendLaterOptions.last?.date ?? now.addingTimeInterval(3 * 86_400)
            _ = model.scheduled.put(ScheduledEmail(id: "picture-new", sendAt: monday, setAt: now, accountID: SampleMailService.freelance.id,
                                                   to: ["studio@example.com"], subject: "December invoice",
                                                   body: "Hi there,\n\nThe December invoice is attached.\n\nCheers,\nAlex C",
                                                   name: "studio@example.com"))
            _ = model.scheduled.put(ScheduledEmail(id: "picture-failed", sendAt: now.addingTimeInterval(-3600), setAt: now.addingTimeInterval(-86_400),
                                                   accountID: SampleMailService.freelance.id, threadKey: maren, subject: "Fernhill print run",
                                                   body: "Hi Maren,\n\nThe proofs look good.\n\nCheers,\nAlex C", name: "Maren", state: .failed,
                                                   reason: "Not sent: Gmail said the account needs signing in again."))
            model.filter = .scheduled
        },
    ]
}
