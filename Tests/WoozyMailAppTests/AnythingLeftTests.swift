// Tests "Anything left?" in AppModel on sample mail: what it lists, that it only looks when opened or refreshed, what letting go and Undo do, and that it never calls an unread mailbox finished.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let kofi = "\(SampleMailService.personal.id)/kofi"
private let saltline = "\(SampleMailService.personal.id)/sent-saltline"
private let changing = ["send", "sendNew", "archive", "markUnread", "setStarred", "completeTask", "makeTask"]

@MainActor
private func makeModel() async -> (AppModel, SpyService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.accounts = await sample.accounts()
    model.apply(sample.current)
    return (model, spy)
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor
@Suite("Anything left?")
struct AnythingLeftTests {
    @Test func opensTheListAndLooksOnceWithoutChangingAnyMail() async {
        let (model, spy) = await makeModel()
        #expect(spy.count("looseEnds") == 0, "nothing is read before he opens it")
        model.filter = .left
        #expect(model.leftHead.busy && model.leftHead.title.hasPrefix("Checking "))
        #expect(model.groups.owed.contains { $0.id == nadia }, "the inbox here shows at once")
        #expect(await waitFor { model.leftCheck != nil })
        #expect(model.groups.silent.first?.id == saltline, "longest silence first")
        #expect(model.leftDrafts.count == 1)
        #expect(model.leftHead.title == "3 waiting on you, 2 haven't replied, 1 unsent draft.")
        #expect(model.navigable.map(\.id) == (model.groups.owed + model.groups.silent).map(\.id))
        model.filter = .all
        #expect(model.groups.owed.isEmpty && model.groups.silent.isEmpty)
        model.filter = .left
        await model.lookForLeft()
        #expect(spy.count("looseEnds") == 1, "a look two minutes old or less is kept")
        #expect(changing.allSatisfy { spy.count($0) == 0 })
    }

    @Test func noReplyNeededAndDoneWaitingTakeThemOffAndUndoPutsThemBack() async {
        let (model, spy) = await makeModel()
        model.filter = .left
        await model.lookForLeft(force: true)

        await model.noReplyNeeded(kofi)
        #expect(!model.groups.owed.contains { $0.id == kofi })
        #expect(model.row(kofi)?.isHandled == true, "the inbox agrees")
        model.runToastAction(model.toast?.id)
        #expect(await waitFor { model.groups.owed.contains { $0.id == kofi } })

        await model.doneWaiting(saltline)
        #expect(!model.groups.silent.contains { $0.id == saltline })
        #expect(model.toast?.text == "Done waiting")
        model.runToastAction(model.toast?.id)
        #expect(await waitFor { model.groups.silent.contains { $0.id == saltline } })

        guard case .mailbox(let draft, _) = model.leftDrafts.first else { Issue.record("no draft"); return }
        await model.draftNotNeeded(draft)
        #expect(model.leftDrafts.isEmpty)
        await model.lookForLeft(force: true)
        #expect(model.leftDrafts.isEmpty, "kept past the next look")
        #expect(changing.allSatisfy { spy.count($0) == 0 })
    }

    @Test func nothingLeftIsOnlySaidWhenEveryMailboxAnswered() async {
        let (model, spy) = await makeModel()
        model.apply(InboxSnapshot(rows: [], lastSync: snapshotNow))
        model.filter = .left
        await model.lookForLeft(force: true)
        model.leftCheck?.rows = []
        model.leftCheck?.drafts = []
        #expect(model.leftHead.title == "Nothing left.")
        #expect(model.leftHead.detail == "Checked Freelance, Personal and Northfield, the last 60 days.")
        model.leftCheck?.problems = [SampleMailService.northfield.id: "Timed out"]
        #expect(model.leftHead.title == "Nothing left in what could be checked.")
        #expect(model.leftHead.detail?.contains("Couldn't check all of Northfield") == true)
        #expect(model.leftHead.tryAgain)

        spy.inner.looseEndProblems = Dictionary(uniqueKeysWithValues: model.accounts.map { ($0.id, "You're offline.") })
        model.leftCheck = nil
        await model.lookForLeft(force: true)
        #expect(model.leftHead.title == "Couldn't check your mail.")
    }

    @Test func whatWasFoundStaysWhenALaterLookReachesNothing() async {
        let (model, spy) = await makeModel()
        model.filter = .left
        await model.lookForLeft(force: true)
        let silent = model.groups.silent.map(\.id)
        spy.inner.looseEndProblems = Dictionary(uniqueKeysWithValues: model.accounts.map { ($0.id, "You're offline.") })
        await model.refresh()
        #expect(model.groups.silent.map(\.id) == silent && !silent.isEmpty)
        #expect(model.leftHead.title == "Couldn't check your mail.")
    }

    @Test func oneAccountNarrowsTheListAndItsWords() async {
        let (model, _) = await makeModel()
        model.filter = .left
        await model.lookForLeft(force: true)
        model.accountFilter = SampleMailService.personal.id
        #expect((model.groups.owed + model.groups.silent).allSatisfy { $0.account.id == SampleMailService.personal.id })
        #expect(model.leftDrafts.isEmpty)
        #expect(model.leftHead.detail == "Checked Personal, the last 60 days.")
    }

    @Test func anArchivedOrAnsweredThreadLeavesBeforeTheNextLook() async {
        let (model, spy) = await makeModel()
        model.filter = .left
        await model.lookForLeft(force: true)
        await model.archive(kofi)
        model.apply(spy.inner.current)
        #expect(!model.groups.owed.contains { $0.id == kofi })

        model.nudge(saltline)
        #expect(model.openKey == saltline && model.pane == .draft)
        model.draft.text = "Hey Jonah, any thoughts on the homepage?"
        await model.sendReply()
        #expect(!model.groups.silent.contains { $0.id == saltline })
        #expect(model.isSentOnly(saltline) && !model.movesToInbox(saltline))
    }

    @Test func aReplyLeftHereIsListedOnceAndTheCommandBarOpensTheList() async {
        let (model, _) = await makeModel()
        let jonah = "\(SampleMailService.personal.id)/jonah"
        model.keepDraft(AppModel.ParkedDraft(text: "Thanks!", replyAll: false, files: []), for: jonah)
        model.keepDraft(AppModel.ParkedDraft(text: "On it", replyAll: false, files: []), for: nadia)
        #expect(model.commandItems.contains { $0.id == "filter-left" })
        model.filter = .left
        await model.lookForLeft(force: true)
        #expect(model.leftDrafts.contains { $0.id == "reply-\(jonah)" })
        #expect(!model.leftDrafts.contains { $0.id == "reply-\(nadia)" }, "its row under Waiting on you already says so")
    }
}
