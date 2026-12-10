// Tests the app's side of sending safely: a reply written ahead says what it assumed, a stale or unsure reply is not sent from its card, a send that ended unclear never says "Not sent", and Undo on a send loses nothing.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func make(predrafting: Bool = false) async -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: spy, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.sendHold = .zero
    await calendar.refresh()
    model.predrafting = predrafting
    model.apply(sample.current)
    return (model, spy, sample)
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"

@MainActor
@Suite struct WrittenAheadReplies {
    @Test func theCardSaysWhatTheReplyWasWrittenToSay() async {
        let (model, _, _) = await make(predrafting: true)
        #expect(await waitFor { model.predrafts[nadia] != nil })
        let waiting = model.waitingReply(for: model.row(nadia)!)
        #expect(waiting?.kept == false)
        #expect(waiting?.saying == model.predrafts[nadia]?.line && waiting?.saying?.isEmpty == false, "the choice the app made is on the card")
        #expect(waiting?.canSendFromCard == true)
    }

    @Test func oneOpenedAndClosedUntouchedIsStillADraftWrittenForHim() async {
        let (model, _, _) = await make(predrafting: true)
        #expect(await waitFor { model.predrafts[maren] != nil && model.predraftTask == nil })
        let written = model.predrafts[maren]!
        model.open(maren)
        model.startDraft()
        #expect(model.draft.text == written.text)
        model.closePane()
        #expect(!model.hasKeptDraft(maren), "words he never touched are not his own draft")
        #expect(model.waitingReply(for: model.row(maren)!)?.kept == false)
        #expect(model.waitingReply(for: model.row(maren)!)?.saying == written.line)
        #expect(!model.toasts.contains { $0.text.hasPrefix("Reply kept") })

        // One changed word makes it his.
        model.startDraft()
        model.draft.text += " One more thing."
        model.closePane()
        #expect(model.hasKeptDraft(maren))
        #expect(model.waitingReply(for: model.row(maren)!)?.kept == true)
    }

    @Test func aDraftWrittenForHimGoesStaleWhenTheyWriteAgain() async {
        let (model, _, sample) = await make(predrafting: true)
        #expect(await waitFor { model.predrafts[maren] != nil && model.predraftTask == nil })
        model.predrafting = false
        model.open(maren)
        model.startDraft()
        model.closePane()
        sample.receive(on: maren, body: "Actually, hold off. The printer found a fault.")
        model.apply(sample.current)
        #expect(model.waitingReply(for: model.row(maren)!) == nil, "it answered the older message, so it is gone")
    }

    @Test func theCalendarFactIsNotAClashWithTheEmailsOwnEvent() async {
        let (model, _, _) = await make()
        let row = model.row(maren)!
        let stated = model.event(for: row)!
        let day = LocalTime.date(fromDay: stated.date)!
        let start = CalendarModel.time(stated.time!, on: day)!
        var same = model.calendar.events.first { !$0.isAllDay }!
        same.id = "added"; same.eventID = "added"; same.title = "Something he named himself"; same.start = start; same.end = start.addingTimeInterval(3600)
        same.isFree = false
        model.calendar.sampleSource?.add(same)
        await model.calendar.refresh()
        #expect(model.calendar.availability(for: stated)?.hasPrefix("Clashes") == true, "to anything else it is in the way")
        #expect(model.calendar.availability(for: stated, apart: "added") == "You're free then.", "the event the email led to is not in its own way")

        // An invitation Google put there itself: same title, same start.
        var invite = same
        invite.id = "invite"; invite.eventID = "invite"; invite.title = stated.title.uppercased()
        model.calendar.sampleSource?.add(invite)
        await model.calendar.refresh()
        #expect(model.calendar.availability(for: stated, apart: "added") == "You're free then.")
    }
}

@MainActor
@Suite struct HonestSends {
    @Test func aKeptReplyIsNotSentFromItsCardAfterANewerMessage() async {
        let (model, spy, sample) = await make()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nFriday works.\n\nCheers,\nAlex C"
        model.closePane()
        #expect(model.waitingReply(for: model.row(nadia)!)?.canSendFromCard == true)

        sample.receive(on: nadia, body: "Change of plan: I need them Wednesday.")
        model.apply(sample.current)
        let waiting = model.waitingReply(for: model.row(nadia)!)
        #expect(waiting?.kept == true && waiting?.newerSince == true)
        #expect(waiting?.canSendFromCard == false)
        await model.sendWaitingReply()
        #expect(spy.count("send") == 0, "the card does not send a reply to an older message")

        // Opening it is being told: the pane says so, and Send then answers the newest message.
        model.startDraft()
        #expect(model.draft.newerSince)
        await model.sendReply()
        #expect(await waitFor { spy.count("send") == 1 })
        #expect(sample.sentReplies.count == 1)
    }

    @Test func sendStopsOnceWhenSomeoneWroteWhileTheReplyWasOpen() async {
        let (model, spy, sample) = await make()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        sample.receive(on: nadia, body: "Change of plan: I need them Wednesday.")
        model.apply(sample.current)
        await model.sendReply()
        #expect(spy.count("send") == 0)
        #expect(model.pane == .draft && model.draft.text == "Hi Nadia, Friday works.", "the reply stays as it was")
        #expect(model.draft.error == "Nadia wrote again on this thread. Read it, then send.")
        await model.sendReply()
        #expect(await waitFor { spy.count("send") == 1 }, "the second Send is his answer to having read it")
    }

    @Test func theProvidersOwnRefusalForANewerMessageKeepsTheReply() async {
        let (model, spy, sample) = await make()
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        // The mailbox has a message this Mac has not fetched yet.
        sample.sendOutcome = .newerMessage(id: "not-seen-yet", from: "Nadia")
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(model.pane == .draft && model.draft.text == "Hi Nadia, Friday works.")
        #expect(model.draft.error == "Not sent. Nadia wrote again on this thread. Read it, then send.")
        #expect(model.draft.answering == "not-seen-yet" && !model.draft.maySent)
    }

    @Test func aSendWithNoClearAnswerNeverSaysNotSent() async {
        let (model, spy, sample) = await make()
        sample.sendOutcome = .unknown("gog took longer than 90 seconds.")
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        await model.sendReply()
        #expect(spy.count("send") == 1)
        #expect(model.draft.maySent && !model.canSend, "Send is off: the email may have gone")
        #expect(model.draft.error == "gog took longer than 90 seconds.")
        #expect(model.draft.error?.contains("Not sent") == false)
        await model.sendReply()
        #expect(spy.count("send") == 1, "a second click on Send does nothing")

        // Left and come back to, it still says so, and its card offers no Send.
        model.closePane()
        let waiting = model.waitingReply(for: model.row(nadia)!)
        #expect(waiting?.maySent == true && waiting?.canSendFromCard == false)
        #expect(model.unsentDrafts.replies[nadia]?.maySent == true, "and it is saved that way")
        await model.sendWaitingReply()
        #expect(spy.count("send") == 1)

        // Send anyway is the one way on, after he has looked.
        sample.sendOutcome = nil
        model.startDraft()
        #expect(model.draft.maySent)
        await model.sendReplyAnyway()
        #expect(await waitFor { spy.count("send") == 2 && sample.sentReplies.count == 1 })
    }

    @Test func aRefusedSendStillSaysNotSentAndCanGoAgain() async {
        let (model, _, sample) = await make()
        sample.sendFailure = "Gmail said no."
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        await model.sendReply()
        #expect(model.draft.error == "Not sent: Gmail said no.")
        #expect(!model.draft.maySent && model.canSend)
    }

    @Test func aHeldSendWithNoClearAnswerComesBackSayingItMayHaveSent() async {
        let (model, spy, sample) = await make()
        sample.sendOutcome = .unknown("Gmail did not confirm the send.")
        model.sendHold = .milliseconds(30)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        await model.sendReply()
        #expect(await waitFor { spy.count("send") == 1 && model.pane == .draft })
        #expect(model.draft.maySent && !model.canSend)
        #expect(model.draft.text == "Hi Nadia, Friday works.")
        #expect(!model.toasts.contains { $0.text.contains("Not sent") })
    }

    @Test func aReplyOnItsWayAtQuitIsSavedAsOneThatMayHaveSent() async {
        let (model, spy, sample) = await make()
        sample.sendDelay = .milliseconds(400)
        model.sendHold = .milliseconds(20)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia, Friday works."
        await model.sendReply()
        #expect(await waitFor { spy.count("send") == 1 })
        #expect(model.unsentDrafts.replies[nadia]?.maySent == true, "quitting now would bring it back with the warning, not as a plain draft")
        #expect(await waitFor { sample.sentReplies.count == 1 })
        #expect(await waitFor { model.unsentDrafts.replies[nadia] == nil }, "once it has gone there is nothing to keep")
    }

    @Test func savedFlagsComeBackAfterAQuit() async {
        let (model, _, _) = await make()
        model.keepDraft(AppModel.ParkedDraft(text: "Hi", replyAll: false, files: [], answering: "m1", maySent: true), for: nadia)
        let saved = model.unsentDrafts
        let data = try! JSONEncoder().encode(saved)
        let back = try! JSONDecoder().decode(SavedDrafts.self, from: data)
        #expect(back.replies[nadia]?.answering == "m1" && back.replies[nadia]?.maySent == true)
        // A file written before the flags existed still reads.
        let old = #"{"replies":{"k":{"text":"Hi","replyAll":true,"files":[]}}}"#
        #expect(try! JSONDecoder().decode(SavedDrafts.self, from: Data(old.utf8)).replies["k"]?.maySent == nil)
    }
}

@MainActor
@Suite struct UndoLosesNothing {
    @Test func undoOnASendKeepsAReplyStartedSince() async {
        let (model, spy, _) = await make()
        model.sendHold = .milliseconds(400)
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        await model.sendReply()
        // He opens the reply again on the same email and starts another thought.
        model.startDraft()
        model.draft.text = "One more thing: the green."
        #expect(model.handle(.commandZ, typing: false))
        #expect(model.pane == .draft)
        #expect(model.draft.text == "Hi Maren, approved.\n\nOne more thing: the green.", "the undone reply first, then what he typed since")
        try? await Task.sleep(for: .milliseconds(500))
        #expect(spy.count("send") == 0)
    }

    @Test func undoOnASendWithTheReplyOpenAndEmptyBringsItBack() async {
        let (model, _, _) = await make()
        model.sendHold = .milliseconds(400)
        model.open(maren)
        model.startDraft()
        model.draft.text = "Hi Maren, approved."
        await model.sendReply()
        model.startDraft()
        #expect(model.draft.text.isEmpty)
        #expect(model.handle(.commandZ, typing: false))
        #expect(model.pane == .draft && model.draft.text == "Hi Maren, approved.", "it used to be lost here")
    }

    @Test func undoOnANewEmailSetsAsideTheOneBeingWritten() async {
        let (model, spy, _) = await make()
        model.sendHold = .milliseconds(400)
        model.startCompose()
        #expect(await waitFor { !model.compose.accountID.isEmpty })
        model.compose.to = "maren@fernhillearlylearning.example"
        model.compose.subject = "First"
        model.compose.body = "Hi Maren, which day?"
        await model.compose.send()
        // A second email is started and left closed, then Undo is pressed on the first.
        model.startCompose()
        model.compose.to = "nadia@juniperskincare.example"
        model.compose.subject = "Second"
        model.compose.body = "Hi Nadia, a question."
        model.compose.close()
        model.compose.undoHeld()
        #expect(model.compose.isOpen && model.compose.subject == "First" && model.compose.body == "Hi Maren, which day?")
        #expect(model.compose.setAside.map(\.subject) == ["Second"], "the second is set aside, not thrown away")
        #expect(model.unsentDrafts.newEmail?.subject == "First")

        // When the first is discarded (or sent), the second is back where New email opens it.
        model.compose.discard()
        #expect(model.compose.subject == "Second" && model.compose.body == "Hi Nadia, a question." && !model.compose.isOpen)
        #expect(model.compose.setAside.isEmpty)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(spy.count("sendNew") == 0)
    }
}
