// Tests replies written ahead: which emails get one, what the calendar adds, when one goes stale, and changing a reply by asking.
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore

@MainActor
private func make(predrafting: Bool = true) async -> (AppModel, SpyService, SampleMailService) {
    let sample = SampleMailService(now: snapshotNow, draftDelay: .zero)
    let spy = SpyService(sample)
    let calendar = CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow })
    let model = AppModel(service: spy, calendar: calendar, clock: { snapshotNow })
    model.openURL = { _ in }
    model.archiveGrace = .zero
    model.autoDraft = false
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
private let jonah = "\(SampleMailService.personal.id)/jonah"

@MainActor
@Suite struct Predrafts {
    @Test func mailThatNeedsHimGetsAReplyWrittenAheadAndNothingElseDoes() async {
        let (model, spy, _) = await make()
        let waiting = model.groups.need.filter { !$0.thread.isReplied }
        #expect(await waitFor { model.predrafts.count == waiting.count && model.predraftTask == nil })
        #expect(Set(model.predrafts.keys) == Set(waiting.map(\.id)))
        #expect(model.predrafts[jonah] == nil, "mail for reading is left alone")
        #expect(spy.count("draft") == waiting.count)
        #expect(spy.count("send") == 0, "writing ahead never sends")
        // A second snapshot writes nothing again.
        model.apply(model.snapshot)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(spy.count("draft") == waiting.count)
    }

    @Test func nothingIsWrittenAheadWhenItIsOff() async {
        let (model, spy, _) = await make(predrafting: false)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.predrafts.isEmpty && spy.count("draft") == 0)
    }

    @Test func replyOpensWithTheWaitingReplyAndWritesNothingMore() async {
        let (model, spy, _) = await make()
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predraftTask == nil })
        let asked = spy.count("draft")
        model.autoDraft = true
        model.open(nadia)
        let ahead = model.predrafts[nadia]!
        #expect(model.waitingReply(for: model.row(nadia)!)?.text == ahead.text)
        model.startDraft()
        #expect(model.draft.text == ahead.text && !model.draft.writing)
        #expect(model.draft.line == ahead.line && model.lineIsWritten, "the blank says what it was written from")
        try? await Task.sleep(for: .milliseconds(30))
        #expect(spy.count("draft") == asked)
    }

    @Test func theCalendarIsReadForTheTimeTheEmailNames() async {
        let (model, _, sample) = await make()
        #expect(await waitFor { model.predrafts[maren] != nil && model.predraftTask == nil })
        let row = model.row(maren)!
        let free = model.calendarFacts(for: row)
        #expect(free.words == "You're free then.")
        // Only what the calendar shows: a free hour is not a yes, and the event's title (the email's own words) is not in it.
        #expect(free.facts.first?.hasPrefix("My calendar has nothing on at") == true)
        #expect(free.facts.first?.contains("so I can") == false)
        #expect(model.predrafts[maren]?.calendar == "You're free then.")

        // Something already on at that time: the model is told he cannot make it, without the other event's name.
        var clash = model.calendar.events.first { !$0.isAllDay }!
        let start = CalendarModel.time("10:00", on: LocalTime.date(fromDay: "2026-12-01")!)!
        clash.id = "clash"; clash.eventID = "clash"; clash.title = "Dentist"; clash.start = start; clash.end = start.addingTimeInterval(7200)
        clash.isFree = false
        model.calendar.sampleSource?.add(clash)
        await model.calendar.refresh()
        let busy = model.calendarFacts(for: row)
        #expect(busy.words?.hasPrefix("Clashes with Dentist") == true)
        #expect(busy.facts.first?.contains("already has something else on") == true)
        #expect(busy.facts.first?.contains("Dentist") == false)
        model.autoDraft = true
        model.predrafts[maren] = nil
        model.open(maren)
        model.startDraft()
        #expect(await waitFor { sample.lastFacts == busy.facts }, "a reply asked for by hand gets the same facts")
    }

    @Test func aNewerMessageOrAnAnswerMakesItStale() async {
        let (model, _, _) = await make()
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predrafts[maren] != nil && model.predraftTask == nil })
        var rows = model.snapshot.rows
        let at = rows.firstIndex { $0.id == nadia }!
        var newer = rows[at].thread.lastIncoming!
        newer.id = "newer"
        rows[at].thread.messages.append(newer)
        model.predrafting = false
        model.prunePredrafts(rows)
        #expect(model.predrafts[nadia] == nil && model.predrafts[maren] != nil)
        #expect(model.predraft(for: rows[at]) == nil)
    }

    @Test func aReplyHeTypedWinsOverOneWrittenAhead() async {
        let (model, _, _) = await make()
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predraftTask == nil })
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nMine.\n\nCheers,\nAlex C"
        model.closePane()
        let waiting = model.waitingReply(for: model.row(nadia)!)
        #expect(waiting?.kept == true && waiting?.text.contains("Mine.") == true)
        #expect(model.predraft(for: model.row(nadia)!) == nil)
    }

    @Test func discardTakesItAwayForGoodAndUndoBringsItBack() async {
        let (model, spy, _) = await make()
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predraftTask == nil })
        let asked = spy.count("draft")
        let row = model.row(nadia)!
        let ahead = model.predrafts[nadia]
        model.discardWaitingReply(row)
        #expect(model.waitingReply(for: row) == nil)
        model.apply(model.snapshot)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.predrafts[nadia] == nil && spy.count("draft") == asked, "not written again")
        model.runToastAction(model.toasts.last?.id)
        #expect(model.predrafts[nadia] == ahead)
    }

    @Test func sendOnTheWaitingReplySendsItTheUsualWay() async {
        let (model, spy, _) = await make()
        #expect(await waitFor { model.predrafts[nadia] != nil && model.predraftTask == nil })
        model.open(nadia)
        await model.sendWaitingReply()
        #expect(spy.count("send") == 1)
        #expect(model.pane == .none)
    }
}

@MainActor
@Suite struct ChangingAReply {
    private func opened() async -> (AppModel, SpyService, SampleMailService) {
        let (model, spy, sample) = await make(predrafting: false)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Hi Nadia,\n\nFriday works. I'll send all four through by end of day.\n\nCheers,\nAlex C"
        return (model, spy, sample)
    }

    @Test func aChipChangesTheReplyInTheBoxAndUndoPutsItBack() async {
        let (model, spy, _) = await opened()
        let before = model.draft.text
        #expect(model.canAdjust)
        await model.adjustDraft("Shorter")
        #expect(model.draft.text == "Hi Nadia,\n\nFriday works.\n\nCheers,\nAlex C")
        #expect(spy.count("adjust") == 1 && spy.count("send") == 0)
        #expect(model.draft.adjusting == nil)
        #expect(model.toasts.last?.text == "Reply changed")
        model.runToastAction(model.toasts.last?.id)
        #expect(model.draft.text == before)
    }

    @Test func theBlankSaysWhatToChangeAndIsClearedAfter() async {
        let (model, _, _) = await opened()
        model.draft.adjustLine = "the serum shots are done"
        await model.adjustFromLine()
        #expect(model.draft.text.contains("The serum shots are done."))
        #expect(model.draft.adjustLine.isEmpty)
    }

    @Test func nothingToChangeMeansNothingIsAsked() async {
        let (model, spy, _) = await make(predrafting: false)
        model.open(nadia)
        model.startDraft()
        #expect(!model.canAdjust)
        await model.adjustDraft("Shorter")
        model.draft.text = "Hi"
        await model.adjustDraft("   ")
        #expect(spy.count("adjust") == 0)
    }

    @Test func aFailedChangeLeavesTheReplyAndSaysWhy() async {
        let (model, _, sample) = await opened()
        let before = model.draft.text
        sample.draftFailure = "the model is busy"
        await model.adjustDraft("Shorter")
        #expect(model.draft.text == before)
        #expect(model.draft.error == "Couldn't change it: the model is busy")
        #expect(model.draft.adjusting == nil)
    }
}
