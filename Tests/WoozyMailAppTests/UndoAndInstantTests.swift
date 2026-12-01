// Tests one 7 second Undo for every undoable action, Star and Move to inbox showing at once, the toolbar's swap to Archive, and that Sent-only threads are never offered Move to inbox.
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
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"

@MainActor
@Suite struct UndoAndInstant {
    @Test func oneUndoGraceOfSevenSeconds() {
        #expect(AppModel.undoGrace == .seconds(7))
        #expect(AppModel.batchGrace == .seconds(7))
        let model = AppModel(service: SampleMailService(now: snapshotNow), clock: { snapshotNow })
        #expect(model.archiveGrace == .seconds(7))
    }

    @Test func starOffersUndoForSevenSeconds() async {
        let (model, _, _) = makeModel()
        await model.toggleStar(nadia)
        let toast = model.toasts.last { $0.text == "Starred" }
        #expect(toast?.action == "Undo" && toast?.duration == .seconds(7))
        #expect(model.row(nadia)?.thread.isStarred == true)
        model.runToastAction(toast?.id)
        #expect(await waitFor { model.row(nadia)?.thread.isStarred == false })
    }

    @Test func unstarringOutOfStarredToastsMovesTheSelectionAndUndoBringsItBack() async {
        let (model, _, _) = makeModel()
        await model.toggleStar(nadia)
        model.filter = .starred
        #expect(await waitFor { model.starredState == .done })
        let keys = model.navigable.map(\.id)
        #expect(keys.count >= 2, "the sample has more than one starred thread")
        let first = keys[0]
        model.selectedKey = first
        await model.toggleStar(first)
        let toast = model.toasts.last { $0.text == "Star removed" }
        #expect(toast?.action == "Undo")
        #expect(model.selectedKey == keys[1], "the selection moves to the next row")
        #expect(!model.navigable.contains { $0.id == first })
        model.runToastAction(toast?.id)
        #expect(await waitFor { model.navigable.contains { $0.id == first } && model.selectedKey == first })
    }

    @Test func markAsUnreadOffersUndo() async {
        let (model, _, _) = makeModel()
        let read = model.snapshot.rows.first { !$0.thread.isUnread }!.id
        await model.toggleUnread(read)
        let toast = model.toasts.last { $0.text == "Marked as unread" }
        #expect(toast?.action == "Undo" && toast?.duration == .seconds(7))
        #expect(model.row(read)?.thread.isUnread == true)
        model.runToastAction(toast?.id)
        #expect(await waitFor { model.row(read)?.thread.isUnread == false })
    }

    @Test func moveToInboxShowsAtOnceSwapsTheToolbarAndCanBeUndone() async {
        let (model, spy, sample) = makeModel()
        try? await sample.archive(threadKey: nadia)
        model.apply(sample.current)
        let away = nadia
        model.filter = .archived
        #expect(await waitFor { model.archivedRows.contains { $0.id == away } })
        model.open(away)
        #expect(model.isArchived(away) && model.movesToInbox(away), "the toolbar offers Move to inbox")
        await model.unarchive()
        #expect(!model.isArchived(away), "the toolbar swaps to Archive at once")
        #expect(model.inboxOverride[away] != nil)
        #expect(spy.count("unarchive") == 1)
        #expect(!model.groups.fyi.contains { $0.id == away }, "the Archived list lets go of it")
        let toast = model.toasts.last { $0.text == "Back in your inbox" }
        #expect(toast?.action == "Undo" && toast?.duration == .seconds(7))
        model.runToastAction(toast?.id)
        #expect(await waitFor { spy.count("archive") == 1 })
        #expect(await waitFor { model.isArchived(away) })
    }

    @Test func aRowMovedBackIsInTheInboxListBeforeTheSnapshotSaysSo() async {
        let (model, _, sample) = makeModel()
        try? await sample.archive(threadKey: nadia)
        model.apply(sample.current)
        let away = nadia
        model.filter = .archived
        #expect(await waitFor { model.archivedRows.contains { $0.id == away } })
        await model.unarchive(away)
        #expect(model.allGroups.navigable(bulkOpen: true).contains { $0.id == away })
    }

    @Test func wakeNowPutsTheRowBackAtOnce() async {
        let (model, spy, sample) = makeModel()
        let key = nadia
        try? await sample.snooze(threadKey: key, until: snapshotNow.addingTimeInterval(86_400))
        model.apply(sample.current)
        #expect(model.snapshot.snoozed.contains { $0.id == key })
        #expect(model.snoozeState(key) != nil)
        await model.wakeNow(key)
        #expect(model.snoozeState(key) == nil)
        model.filter = .snoozed
        #expect(!model.groups.fyi.contains { $0.id == key }, "gone from Snoozed")
        #expect(model.allGroups.navigable(bulkOpen: true).contains { $0.id == key }, "and in the inbox")
    }

    @Test func aSentOnlyThreadIsNeverOfferedMoveToInbox() async {
        let (model, _, sample) = makeModel()
        model.filter = .sent
        #expect(await waitFor { model.sentState == .done && !model.sentRows.isEmpty })
        let sent = model.sentRows.first { row in !model.snapshot.rows.contains { $0.id == row.id } }!
        #expect(model.isSentOnly(sent.id))
        #expect(!model.movesToInbox(sent.id))
        _ = sample
    }
}
