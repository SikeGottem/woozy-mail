// Tests the model behind the reply pane's sentence: a picked chip fills the blank, a plain automatic draft says what it assumed, Return in a blank that is already written never throws a reply away, a kept reply is marked as kept, and the names "Reply to ..." uses.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func makeModel() -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
    model.apply(sample.current)
    return (model, spy, sample)
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let maren = "\(SampleMailService.freelance.id)/fernhill"

@MainActor
@Suite struct ReplySentence {
    @Test func pickingAChipPutsItsWordsInTheBlank() async {
        let (model, spy, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Need until Monday")
        // In the sentence's own case: "Reply to Nadia, saying need until Monday".
        #expect(model.draft.line == "need until Monday")
        #expect(model.draft.direction == "Need until Monday")
        #expect(spy.count("send") == 0)
    }

    @Test func aTypedLineIsLeftAsTyped() async {
        let (model, _, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        model.draft.line = "say yes but after exams"
        await model.writeFromLine()
        #expect(model.draft.line == "say yes but after exams")
        #expect(model.draft.direction == nil)
    }

    @Test func aPlainAutomaticDraftSaysWhatItAssumed() async {
        let (model, spy, sample) = makeModel()
        // Someone waiting, but the reader gave no directions: the draft is a plain answer.
        var snapshot = sample.current
        if let index = snapshot.rows.firstIndex(where: { $0.id == nadia }) { snapshot.rows[index].brief?.directions = [] }
        model.apply(snapshot)
        model.autoDraft = true
        model.open(nadia)
        model.startDraft()
        #expect(model.draft.line == "a short answer")
        #expect(await eventually { spy.count("draft") == 1 })
        #expect(model.draft.direction == nil)
    }

    @Test func aChipAutomaticDraftPutsTheChipInTheBlank() async {
        let (model, _, _) = makeModel()
        model.autoDraft = true
        model.open(nadia)
        model.startDraft()
        #expect(await eventually { !model.draft.text.isEmpty })
        #expect(model.draft.line == "yes, Friday works")
    }

    @Test func chipWordsReadInTheSentence() {
        #expect(AppModel.inSentence("Yes, Friday works") == "yes, Friday works")
        #expect(AppModel.inSentence("Approve it") == "approve it")
        #expect(AppModel.inSentence("I'll check") == "I'll check")
        #expect(AppModel.inSentence("OK to print") == "OK to print")
        #expect(AppModel.inSentence("already lower") == "already lower")
    }

    @Test func returnInAWrittenBlankKeepsAnEditedReply() async {
        let (model, spy, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        #expect(model.lineIsWritten)
        model.draft.text += "\nP.S. The cleanser shoot can move."
        let edited = model.draft.text
        // Return in the blank, which still says what the reply was written from: nothing is written again.
        await model.writeFromLine()
        #expect(model.draft.text == edited)
        #expect(spy.count("draft") == 1)
        #expect(spy.count("send") == 0)
    }

    @Test func aPlainAutomaticDraftIsNotWrittenAgainByReturn() async {
        let (model, spy, sample) = makeModel()
        var snapshot = sample.current
        if let index = snapshot.rows.firstIndex(where: { $0.id == nadia }) { snapshot.rows[index].brief?.directions = [] }
        model.apply(snapshot)
        model.autoDraft = true
        model.open(nadia)
        model.startDraft()
        #expect(await eventually { !model.draft.text.isEmpty })
        #expect(model.lineIsWritten)
        await model.writeFromLine()
        #expect(spy.count("draft") == 1)
    }

    @Test func aChangedLineStillWrites() async {
        let (model, spy, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        model.draft.line = "yes, but after exams"
        #expect(!model.lineIsWritten)
        await model.writeFromLine()
        #expect(spy.count("draft") == 2)
        #expect(model.lineIsWritten)
    }

    @Test func writingOverTypedWordsOffersThemBack() async {
        let (model, spy, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        model.draft.text = "Hi Nadia, my own words."
        await model.pickDirection("Need until Monday")
        #expect(model.draft.text != "Hi Nadia, my own words.")
        let undo = model.toasts.last { $0.text == "Writing a new reply" }
        #expect(undo?.action == "Undo")
        if let undo { model.runToastAction(undo.id) }
        #expect(model.draft.text == "Hi Nadia, my own words.")
        #expect(!model.draft.writing)
        #expect(spy.count("send") == 0)
    }

    @Test func writingOverClaudesOwnWordsAsksNothing() async {
        let (model, _, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        await model.pickDirection("Yes, Friday works")
        await model.pickDirection("Need until Monday")
        #expect(!model.toasts.contains { $0.text == "Writing a new reply" })
    }

    @Test func aKeptReplyIsMarkedUntilItIsChanged() async {
        let (model, _, _) = makeModel()
        model.open(maren)
        model.startDraft()
        #expect(model.draft.kept == nil)
        model.draft.text = "Hi Maren, approved."
        model.closePane()
        model.startDraft()
        #expect(model.draft.text == "Hi Maren, approved.")
        #expect(model.draft.kept == "Hi Maren, approved.")
        model.draft.text += " Thanks."
        #expect(model.draft.text != model.draft.kept)
    }

    @Test func theSentenceNamesEveryoneTheReplyReaches() {
        let (model, _, _) = makeModel()
        let solo = model.replyNames(model.row(nadia)!)
        #expect(solo.everyone == "Nadia" && solo.sender == "Nadia" && !solo.others && solo.line == "To Nadia")

        var row = model.row(maren)!
        let group = model.replyNames(row)
        #expect(group.everyone == "Maren and Priya" && group.sender == "Maren" && group.others)
        #expect(group.line == "To Maren  Cc Priya")

        // More people copied on Maren's newest message.
        let index = row.thread.messages.lastIndex { !$0.isFromMe }!
        row.thread.messages[index].cc.append(MailAddress(name: "Kofi Ali", email: "kofi@tidepool.example"))
        #expect(model.replyNames(row).everyone == "Maren, Priya and Kofi")
        row.thread.messages[index].cc.append(MailAddress(name: "Marek Lee", email: "marek@tidepool.example"))
        #expect(model.replyNames(row).everyone == "Maren and 3 others")
    }

    @Test func peopleWordsReadAsASentence() {
        #expect(AppModel.peopleWords(["Maren"]) == "Maren")
        #expect(AppModel.peopleWords(["Maren", "Priya"]) == "Maren and Priya")
        #expect(AppModel.peopleWords(["Maren", "Priya", "Kofi"]) == "Maren, Priya and Kofi")
        #expect(AppModel.peopleWords(["Maren", "Priya", "Kofi", "Marek"]) == "Maren and 3 others")
    }
}
