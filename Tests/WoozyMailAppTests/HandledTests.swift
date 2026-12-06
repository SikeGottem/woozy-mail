// Tests Mark as handled with the sample service: the email moves from Needs you to Just for reading, counts follow, Undo, the mark kept across launches and ended by a newer message, and replies written ahead dropped and not written again. Also the automated sample mail: no reply drafted ahead, an action kept in Needs you.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func make(_ scenario: SampleMailService.Scenario = .standard, predrafting: Bool = false,
                  store: HandledStore? = nil) -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(scenario: scenario, now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow }, handled: store)
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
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

private func tempHandledStore() -> HandledStore {
    HandledStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-handled-tests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("handled.json"))
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let jonah = "\(SampleMailService.personal.id)/jonah"
private let signIn = "\(SampleMailService.personal.id)/signin"
private let booking = "\(SampleMailService.personal.id)/booking"

@MainActor
@Suite struct MarkAsHandled {
    @Test func theEmailMovesToJustForReadingAndTheCountsFollow() async {
        let (model, spy, _) = make()
        let before = model.allGroups
        #expect(before.need.contains { $0.id == nadia })
        let waiting = before.waiting
        let unreadNeed = before.need.filter(\.thread.isUnread).count
        #expect(Badge.label(for: model.snapshot.rows.map(model.withHandled)) == "\(unreadNeed)")
        model.markHandled(nadia)
        let after = model.allGroups
        #expect(!after.need.contains { $0.id == nadia })
        #expect(after.fyi.contains { $0.id == nadia }, "just for reading, not archived")
        #expect(after.waiting == waiting - 1)
        #expect(model.headlineText == headline(waiting: waiting - 1, unread: after.awaitingBrief))
        #expect(Badge.label(for: model.snapshot.rows.map(model.withHandled)) == (unreadNeed > 1 ? "\(unreadNeed - 1)" : nil))
        #expect(!model.needsYouBeside.contains { $0.id == nadia })
        #expect(model.toast?.text == "Marked Nadia's email as handled" && model.toast?.action == Verb.undo)
        #expect(spy.count("archive") == 0, "nothing reaches the mailbox")
    }

    @Test func undoPutsItBack() async {
        let (model, _, _) = make()
        model.markHandled(nadia)
        model.runToastAction()
        #expect(model.allGroups.need.contains { $0.id == nadia })
        #expect(model.handledMarks.isEmpty)
    }

    @Test func onlyMailThatNeedsHimCanBeMarked() async {
        let (model, _, _) = make()
        #expect(model.canToggleHandled(nadia))
        #expect(!model.canToggleHandled(jonah), "already just for reading")
        model.markHandled(jonah)
        #expect(model.handledMarks.isEmpty)
        model.markHandled(nadia)
        #expect(model.canToggleHandled(nadia), "the reverse is offered on the one he marked")
        let moved = try! #require(model.allGroups.fyi.first { $0.id == nadia })
        #expect(moved.isHandled && !needsYou(moved), "the row's hover offers no Mark as handled once it is marked")
        model.markNotHandled(nadia)
        #expect(model.allGroups.need.contains { $0.id == nadia })
        #expect(model.toast?.text == "Nadia's email needs you again")
    }

    @Test func theKeyAndTheCommandBarDoIt() async {
        let (model, _, _) = make()
        model.open(maren)
        #expect(model.commandItems.contains { $0.action == .handled && $0.label == Verb.markHandled && $0.hint == "H" })
        #expect(model.handle(.h, typing: false))
        #expect(model.row(maren)?.isHandled == true)
        #expect(model.handledMenuWord == Verb.markNotHandled)
        #expect(model.commandItems.contains { $0.action == .handled && $0.label == Verb.markNotHandled })
        #expect(model.handle(.h, typing: false), "H again takes the mark off")
        #expect(model.row(maren)?.isHandled == false)
        model.back()
        #expect(!model.handle(.h, typing: false), "from the list only on a row the keys picked")
        #expect(!model.handle(.h, typing: true), "never while typing")
    }

    @Test func itIsKeptAcrossLaunchesAndTheDemoKeepsNothing() async {
        let store = tempHandledStore()
        let (first, _, _) = make(store: store)
        first.markHandled(nadia)
        #expect(FileManager.default.fileExists(atPath: store.url.path))
        let (second, _, _) = make(store: store)
        #expect(second.row(nadia)?.isHandled == true)
        #expect(second.allGroups.fyi.contains { $0.id == nadia })
        second.markNotHandled(nadia)
        #expect(!FileManager.default.fileExists(atPath: store.url.path), "no marks, no file")
        let (demo, _, _) = make()
        demo.markHandled(nadia)
        #expect(demo.handledStore == nil, "the demo, tests and pictures write nothing")
    }

    @Test func aNewerMessageFromThemEndsTheMark() async {
        let store = tempHandledStore()
        let (model, _, sample) = make(store: store)
        model.markHandled(nadia)
        sample.receive(on: nadia, body: "One more thing: can you add the gift guide?")
        model.apply(sample.current)
        #expect(model.allGroups.need.contains { $0.id == nadia } == false, "the old brief no longer describes the newest message")
        #expect(model.row(nadia)?.isHandled == false)
        #expect(model.handledMarks[nadia] == nil, "the mark is let go of")
        #expect(store.load().isEmpty)
    }

    @Test func hisOwnReplyKeepsTheMark() async {
        let (model, _, _) = make()
        model.markHandled(nadia)
        var row = model.row(nadia)!
        row.thread.messages.append(MailMessage(id: "mine", threadID: "nadia", from: MailAddress(email: SampleMailService.freelance.email),
                                               subject: "Re", date: snapshotNow, bodyText: "Done.", isFromMe: true))
        #expect(model.withHandled(row).isHandled, "only someone else writing again ends it")
    }

    @Test func aReplyWrittenAheadIsDroppedAndNotWrittenAgain() async {
        let (model, spy, _) = make(predrafting: true)
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predraftTask == nil })
        let drafts = spy.count("draft")
        model.markHandled(nadia)
        #expect(model.predrafts[nadia] == nil)
        #expect(model.waitingReply(for: model.row(nadia)!) == nil)
        model.apply(model.snapshot)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(spy.count("draft") == drafts, "nothing is written for it while it is marked")
        #expect(AppModel.autoDirection(model.row(nadia)!) == nil, "Reply opens empty")
        // Undo brings the reply back as it was, without writing it again.
        model.runToastAction()
        #expect(model.predrafts[nadia] != nil)
        #expect(spy.count("draft") == drafts)
    }

    @Test func aReplyHeTypedIsLeftAlone() async {
        let (model, _, _) = make()
        model.keepDraft(AppModel.ParkedDraft(text: "Hi Nadia, on it.", replyAll: true, files: []), for: nadia)
        model.markHandled(nadia)
        #expect(model.keptDraftText(nadia) == "Hi Nadia, on it.")
    }
}

@MainActor
@Suite struct AutomatedSampleMail {
    @Test func anActionFromANoReplySenderStaysInNeedsYouWithNothingToReply() async {
        let (model, _, _) = make(.automated)
        let row = try! #require(model.row(signIn))
        #expect(model.allGroups.need.contains { $0.id == signIn }, "checking a sign-in is still his to do")
        #expect(freshBrief(row)?.directions == [], "no Yes, that was me")
        #expect(AppModel.autoDirection(row) == nil)
    }

    @Test func anAskOnlyForAReplyIsJustForReading() async {
        let (model, _, _) = make(.automated)
        #expect(model.allGroups.fyi.contains { $0.id == booking })
        #expect(!model.allGroups.need.contains { $0.id == booking })
    }

    @Test func noReplyIsWrittenAheadForEither() async {
        let (model, spy, _) = make(.automated, predrafting: true)
        let people = model.groups.need.filter { !$0.thread.isReplied && AutomatedMail.takesReply($0.thread) }
        #expect(await waitFor { model.predrafts.count == people.count && model.predraftTask == nil })
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.predrafts[signIn] == nil && model.predrafts[booking] == nil)
        #expect(spy.count("draft") == people.count)
    }

    @Test func theStandardInboxIsUnchanged() async {
        let (standard, _, _) = make()
        #expect(standard.row(signIn) == nil && standard.row(booking) == nil)
    }
}
