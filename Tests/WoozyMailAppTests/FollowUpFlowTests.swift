// Tests Remind me if no reply, Undo for Mark as read and Save all in AppModel on sample mail: the Sent note's offer, the menu and W, No reply yet with Nudge and Done waiting, and every Undo.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func makeModel() -> (AppModel, SpyService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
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

private let maren = "\(SampleMailService.freelance.id)/fernhill"
private let kofi = "\(SampleMailService.personal.id)/kofi"
private let saltline = "\(SampleMailService.personal.id)/sent-saltline"

/// Sends a reply on Maren's email from its pane, so he wrote last.
@MainActor
private func replyToMaren(_ model: AppModel) async {
    model.open(maren)
    model.startDraft()
    model.draft.text = "Hi Maren,\n\nLooks good to me.\n\nKind Regards,\nAlex"
    await model.sendReply()
}

@MainActor
@Suite struct FollowUpFlows {
    @Test func theSentNoteOffersAReminderThatCmdZNeverTakesUp() async {
        let (model, spy) = makeModel()
        await replyToMaren(model)
        model.apply(spy.inner.current)
        let note = model.toast
        #expect(note?.text.hasPrefix("Sent to Maren") == true && note?.text.hasSuffix(". Remind me if no reply?") == true)
        #expect(note?.action == "In 3 days")
        #expect(!model.canRunToast, "Cmd-Z only takes things back")
        model.handle(.commandZ, typing: false)
        #expect(spy.count("setFollowUp") == 0)

        model.runToastAction(note?.id)
        #expect(await waitFor { spy.count("setFollowUp") == 1 && model.toast?.action == Verb.undo })
        model.apply(spy.inner.current)
        let reminder = model.followUp(maren)
        #expect(reminder?.due == snapshotNow.addingTimeInterval(3 * 86_400))
        #expect(model.toast?.text.hasPrefix("Back Sunday") == true)
        #expect(model.toast?.action == Verb.undo)

        model.runToastAction()
        #expect(await waitFor { spy.count("clearFollowUp") == 1 })
        model.apply(spy.inner.current)
        #expect(model.followUp(maren) == nil)
        #expect(spy.count("send") == 1, "nothing but his own Send sends")
    }

    @Test func wOpensTheMenuAndReturnPicksItsLine() async {
        let (model, spy) = makeModel()
        model.open(kofi)
        model.handle(.w, typing: false)
        #expect(model.followUpMenu.key == nil, "he did not write last on it")
        await replyToMaren(model)
        model.apply(spy.inner.current)
        model.open(maren)
        model.handle(.w, typing: false)
        #expect(model.followUpMenu.key == maren && model.followUpMenu.selection == 1)
        model.handle(.up, typing: false)
        model.handle(.returnKey, typing: false)
        #expect(await waitFor { spy.count("setFollowUp") == 1 })
        model.apply(spy.inner.current)
        #expect(model.followUp(maren)?.due == snapshotNow.addingTimeInterval(86_400))
        #expect(model.followUpMenu.key == nil)
        model.handle(.w, typing: false)
        model.handle(.escape, typing: false)
        #expect(model.followUpMenu.key == nil && model.openKey == maren, "Esc closes the menu first")
    }

    @Test func aReminderThatCameBackLeadsUnderNoReplyYetAndDoneWaitingHasUndo() async throws {
        let (model, spy) = makeModel()
        let due = FollowUp(threadKey: saltline, due: snapshotNow.addingTimeInterval(-60), since: snapshotNow.addingTimeInterval(-6 * 86_400))
        try await spy.inner.setFollowUp(due)
        model.apply(spy.inner.current)
        #expect(model.groups.noReply.map(\.id) == [saltline])
        #expect(model.navigable.first?.id == saltline)
        #expect(!model.groups.need.contains { $0.id == saltline })

        await model.doneWaiting(saltline)
        model.apply(spy.inner.current)
        #expect(model.groups.noReply.isEmpty)
        #expect(model.toast?.text == "Done waiting")
        model.runToastAction()
        #expect(await waitFor { spy.count("setFollowUp") == 1 })
        model.apply(spy.inner.current)
        #expect(model.followUp(saltline) == due, "Undo puts back the same reminder, though its time has passed")
        #expect(model.groups.noReply.map(\.id) == [saltline])
    }

    @Test func nudgeOpensAnEmptyReplyAndWritesNothing() async throws {
        let (model, spy) = makeModel()
        try await spy.inner.setFollowUp(FollowUp(threadKey: saltline, due: snapshotNow.addingTimeInterval(-60), since: snapshotNow.addingTimeInterval(-6 * 86_400)))
        model.apply(spy.inner.current)
        model.nudge(saltline)
        #expect(model.openKey == saltline && model.pane == .draft)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spy.count("draft") == 0, "Claude writes only when Draft is clicked")
        #expect(spy.count("send") == 0)
    }

    @Test func markAsReadByHandOffersUndo() async {
        let (model, spy) = makeModel()
        #expect(model.row(kofi)?.thread.isUnread == true)
        await model.toggleUnread(kofi)
        #expect(model.row(kofi)?.thread.isUnread == false)
        #expect(model.toast?.text == "Marked as read" && model.toast?.action == Verb.undo)
        model.runToastAction()
        #expect(await waitFor { spy.count("markUnread") == 1 })
        model.apply(spy.inner.current)
        #expect(model.row(kofi)?.thread.isUnread == true)
    }

    @Test func saveAllPutsEveryFileInTheFolderWithoutOverwriting() async throws {
        let (model, _) = makeModel()
        let files = model.row(maren)?.thread.messages.flatMap { $0.attachments } ?? []
        #expect(files.count >= 2)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-save-all-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        await model.saveAll(files, in: maren, to: folder)
        #expect(model.toast?.text == "Saved \(files.count) files to \(folder.lastPathComponent)")
        await model.saveAll(files, in: maren, to: folder)
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(saved.count == files.count * 2, "a second save sits beside the first")
        #expect(model.savingAllKeys.isEmpty)
    }

    @Test func saveAllNamesWhatDidNotSave() {
        #expect(AppModel.saveAllWords(saved: 1, failed: [], folder: "Proofs") == "Saved 1 file to Proofs")
        #expect(AppModel.saveAllWords(saved: 2, failed: ["plan.pdf"], folder: "Proofs") == "Saved 2 of 3 to Proofs. Couldn't save plan.pdf")
        #expect(AppModel.saveAllWords(saved: 0, failed: ["a.pdf", "b.pdf"], folder: "Proofs") == "Couldn't save a.pdf or b.pdf")
    }

    @Test func saveAllIntoAFolderThatIsGoneSaysWhatDidNotSave() async {
        let (model, _) = makeModel()
        let files = model.row(maren)?.thread.messages.flatMap { $0.attachments } ?? []
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-gone-\(UUID().uuidString)", isDirectory: true)
        await model.saveAll(files, in: maren, to: gone)
        #expect(model.toast?.text == AppModel.saveAllWords(saved: 0, failed: files.map(\.name), folder: gone.lastPathComponent))
        #expect(model.toast?.text.hasPrefix("Couldn't save \(files.first?.name ?? "")") == true)
        #expect(model.savingAllKeys.isEmpty)
    }

    @Test func aNudgeOnASentThreadThatCameBackSendsAndEndsTheReminder() async throws {
        let (model, spy) = makeModel()
        try await spy.inner.setFollowUp(FollowUp(threadKey: saltline, due: snapshotNow.addingTimeInterval(-60), since: snapshotNow.addingTimeInterval(-6 * 86_400)))
        model.apply(spy.inner.current)
        model.nudge(saltline)
        model.draft.text = "Hey Jonah,\n\nAny thoughts on the homepage?\n\nCheers,\nAlex C"
        await model.sendReply()
        model.apply(spy.inner.current)
        #expect(spy.count("send") == 1)
        #expect(model.followUp(saltline) == nil)
        #expect(model.groups.noReply.isEmpty)
    }
}
