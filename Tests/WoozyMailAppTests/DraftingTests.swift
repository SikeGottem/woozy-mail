// Tests that drafting never locks the box: Stop and typing call a draft off and keep his words, and only mail that needs him is drafted for on its own.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCore

@MainActor
private func makeModel(delay: Duration = .milliseconds(120)) -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: delay)
    let spy = SpyService(sample)
    let model = AppModel(service: spy, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = true
    model.apply(sample.current)
    return (model, spy, sample)
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"

@MainActor
@Suite struct Drafting {
    @Test func aDraftOnItsWayCanBeStoppedAndNeverLandsAfterwards() async {
        let (model, _, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        for _ in 0..<100 where !model.draft.writing { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.draft.writing)
        model.stopDrafting()
        #expect(!model.draft.writing)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(model.draft.text.isEmpty, "the stopped draft does not arrive")
        #expect(!model.draft.writing)
    }

    @Test func typingWhileADraftIsOnItsWayKeepsHisWordsAndCallsTheDraftOff() async {
        let (model, _, _) = makeModel()
        model.open(nadia)
        model.startDraft()
        for _ in 0..<100 where !model.draft.writing { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.draft.writing)
        model.draft.text = "Friday works, but"
        model.stopDrafting()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(model.draft.text == "Friday works, but")
        #expect(model.canSend, "and the box can be sent as he wrote it")
    }

    @Test func aNeedsYouEmailIsDraftedForOnItsOwn() async {
        let (_, _, sample) = makeModel()
        let row = sample.current.rows.first { $0.id == nadia }!
        #expect(AppModel.autoDirection(row) != nil)
    }

    @Test func mailForReadingAndThreadsAlreadyRepliedToOpenEmpty() async {
        let (model, spy, sample) = makeModel(delay: .zero)
        let fyi = sample.current.rows.first { $0.id == "\(SampleMailService.northfield.id)/northfield-timetable" }!
        #expect(AppModel.autoDirection(fyi) == nil)
        var replied = sample.current.rows.first { $0.id == nadia }!
        replied.thread.messages[replied.thread.messages.count - 1].isFromMe = true
        #expect(AppModel.autoDirection(replied) == nil)
        // A brief that is not "needs you" is not drafted for, even with directions.
        var reading = sample.current.rows.first { $0.id == nadia }!
        reading.brief?.kind = .fyi
        #expect(AppModel.autoDirection(reading) == nil)
        var snapshot = sample.current
        if let index = snapshot.rows.firstIndex(where: { $0.id == nadia }) { snapshot.rows[index] = reading }
        model.apply(snapshot)
        model.open(nadia)
        model.startDraft()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(spy.count("draft") == 0 && model.draft.text.isEmpty && !model.draft.writing)
    }

    @Test func composeCanBeStoppedAndItsBodyStays() async {
        let (model, _, _) = makeModel()
        model.startCompose()
        model.compose.to = "nadia@example.com"
        model.compose.line = "thanks for the proof"
        Task { await model.compose.write() }
        for _ in 0..<100 where !model.compose.writing { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.compose.writing)
        model.compose.body = "My own start"
        model.compose.stopWriting()
        #expect(!model.compose.writing)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(model.compose.body == "My own start", "the draft does not overwrite what he typed")
    }
}
