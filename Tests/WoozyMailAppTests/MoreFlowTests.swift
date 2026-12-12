// Tests the smaller flow fixes: a refresh that times out, replies on the Sent list, the empty pane and N inside a filter, Change after a quick task, and New address in compose.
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
    for _ in 0..<700 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

private let nadia = "\(SampleMailService.freelance.id)/nadia"

@MainActor
@Suite struct MoreFlow {
    @Test func aRefreshThatRunsPastItsTimeoutSaysSoAndALateOneClearsIt() async {
        let (model, spy, _) = makeModel()
        spy.refreshDelay = .seconds(2)
        model.refreshTimeout = .milliseconds(40)
        await model.refresh()
        #expect(model.refreshTimedOut, "the banner says it couldn't check for mail")
        #expect(!model.refreshing)
        #expect(await waitFor { !model.refreshTimedOut }, "the late answer takes the banner away")
        spy.refreshDelay = .zero
        model.refreshTimeout = .seconds(30)
        await model.refresh()
        #expect(!model.refreshTimedOut)
    }

    @Test func aReplyTopsSentAndMarksItStale() async {
        let (model, _, _) = makeModel()
        await model.loadSent()
        #expect(model.labelLoadedAt[.sent] != nil)
        model.open(nadia)
        model.startDraft()
        model.draft.text = "Yes, Friday works."
        await model.sendReply()
        #expect(model.labelLoadedAt[.sent] == nil, "Sent is asked for again at the next look")
        #expect(await waitFor { model.sentRows.first?.id.hasPrefix("sent-here/") == true })
        #expect(model.sentRows.first?.thread.subject == model.row(nadia)?.thread.subject, "under the thread's own subject")
    }

    @Test func theEmptyPaneDescribesTheFilterAndTheInboxHeadlineIsOnlyForAll() {
        let (model, _, _) = makeModel()
        #expect(model.paneHeadline == model.headlineText)
        model.filter = .unread
        #expect(model.paneHeadline == "Unread")
        #expect(model.paneSubline.contains("email"))
        model.filter = .starred
        #expect(model.paneHeadline == "Starred")
        #expect(model.paneHeadline != model.headlineText)
    }

    @Test func previewAndKeyboardFollowTheVisibleSearchWithoutReadingMail() {
        let (model, _, _) = makeModel()
        let maren = "\(SampleMailService.freelance.id)/fernhill"
        #expect(model.mailPreview?.id == nadia)
        model.listQuery = "proof"
        #expect(model.mailPreview?.id == maren)
        #expect(model.nextNeeding(after: nil) == maren)
        #expect(model.focusFirstSearchResult())
        #expect(model.selectedKey == maren)
        #expect(model.openKey == nil)
        #expect(model.row(maren)?.thread.isUnread == true)
        model.openSelected()
        #expect(model.openKey == maren)
    }

    @Test func emptySearchCannotOpenAnEarlierSelection() {
        let (model, _, _) = makeModel()
        model.moveSelection(by: 1)
        #expect(model.mailPreview?.id == model.selectedKey)
        model.listQuery = "nonexistent-subject-857"
        #expect(!model.cursorShown)
        #expect(!model.focusFirstSearchResult())
        #expect(model.mailPreview == nil)
        #expect(!model.openNextNeeding())
        model.openSelected()
        #expect(model.openKey == nil)
    }

    @Test func nGoesThroughTheUnreadRowsOfTheListOnShowInAFilter() {
        let (model, _, _) = makeModel()
        model.filter = .unread
        let keys = model.groups.navigable(bulkOpen: true).map(\.id)
        #expect(keys.count >= 2)
        #expect(model.nextNeeding(after: keys[0]) == keys[1])
        #expect(model.nextNeeding(after: keys.last) == keys[0], "it wraps")
    }

    @Test func changeAfterAQuickTaskOpensTheFormAndTakesTheFirstOutOnlyWhenTheChangedOneIsAdded() async {
        let (model, spy, sample) = makeModel()
        model.open(nadia)
        await model.startTask()
        let toast = model.toasts.last { $0.text.hasPrefix("Task added") }
        #expect(toast?.extra == "Change" && toast?.action == "Undo")
        model.runToastExtra(toast!.id)
        #expect(await waitFor { model.pane == .task && model.taskForm != nil })
        #expect(spy.count("undoTask") == 0, "closing the form would leave the first task alone")
        #expect(model.taskForm?.title.isEmpty == false, "filled from the task as made")
        #expect(model.taskForm?.replaces == true)
        await model.addTask()
        #expect(spy.count("undoTask") == 1, "the bridge cannot update a task, so the first one is taken back as the changed one is added")
        model.apply(sample.current)
        #expect(model.link(nadia) != nil, "the changed task is linked")
    }

    @Test func composeNotesAnAddressNobodyKnows() async {
        let (model, _, _) = makeModel()
        model.startCompose()
        #expect(await waitFor { !model.compose.contacts.isEmpty })
        model.compose.to = "someone.new@example.com"
        #expect(model.compose.newAddresses == ["someone.new@example.com"])
        let known = model.compose.contacts[0].email
        model.compose.to = known
        #expect(model.compose.newAddresses.isEmpty)
        model.compose.to = "\(known), typo@nowhere.example"
        #expect(model.compose.newAddresses == ["typo@nowhere.example"])
    }
}
