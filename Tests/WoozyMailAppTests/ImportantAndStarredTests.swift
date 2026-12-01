// Tests the Important list (what Gmail marks important, in or out of the inbox) and that Starred shows everything Gmail has starred, not only mail this Mac has seen.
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

private let nadia = "\(SampleMailService.freelance.id)/nadia"
private let jonah = "\(SampleMailService.personal.id)/jonah"

@MainActor
@Suite struct ImportantAndStarred {
    @Test func importantAsksGmailAndListsWhatItMarks() async {
        let (model, spy) = makeModel()
        #expect(AppModel.importantQuery == "is:important")
        model.filter = .important
        #expect(await waitFor { model.importantState == .done })
        #expect(spy.count("search") >= 1)
        #expect(model.filter.heading == "Important")
        let rows = model.navigable
        #expect(rows.contains { $0.id == nadia })
        let inbox = Set(model.snapshot.rows.map(\.id))
        #expect(rows.contains { !inbox.contains($0.id) }, "important mail that has left the inbox is listed too")
        #expect(rows.map(\.thread.lastDate) == rows.map(\.thread.lastDate).sorted(by: >), "newest first")
        #expect(!model.bulkShown)
    }

    @Test func anImportantEmailOutsideTheInboxOpensAndCanMoveBack() async {
        let (model, _) = makeModel()
        model.filter = .important
        #expect(await waitFor { model.importantState == .done })
        let inbox = Set(model.snapshot.rows.map(\.id))
        guard let away = model.navigable.first(where: { !inbox.contains($0.id) }) else {
            Issue.record("the sample should mark something outside the inbox as important")
            return
        }
        model.open(away.id)
        #expect(model.openKey == away.id)
        #expect(model.row(away.id) != nil)
        #expect(model.isArchived(away.id), "it is offered Move to inbox, not Archive")
        #expect(!model.isArchived(nadia), "one still in the inbox is not")
    }

    @Test func starredShowsWhatGmailHasStarredBeyondThisMac() async throws {
        let (model, spy) = makeModel()
        // An old thread this Mac has never listed, starred in Gmail.
        let inbox = Set(model.snapshot.rows.map(\.id))
        var old = try #require(try await spy.inner.search("is:important", limit: 50).first { !inbox.contains($0.id) })
        old.thread.isStarred = true
        model.filter = .starred
        #expect(await waitFor { model.starredState == .done })
        #expect(AppModel.starredQuery == "is:starred")
        #expect(model.navigable.map(\.id) == [jonah], "the one starred in the inbox, once, though Gmail's list holds it too")
        model.starredRows.append(old)
        #expect(Set(model.navigable.map(\.id)) == [jonah, old.id])
        await model.toggleStar(old.id)
        #expect(model.navigable.map(\.id) == [jonah], "taking its star off takes it out of the list")
    }

    @Test func refreshLoadsTheListOnShowAgain() async {
        let (model, spy) = makeModel()
        model.filter = .important
        #expect(await waitFor { model.importantState == .done })
        let before = spy.count("search")
        await model.refresh()
        #expect(spy.count("search") == before + 1)
    }

    @Test func bothAreOfferedInTheCommandBar() async {
        let (model, _) = makeModel()
        model.commandOpen = true
        let labels = model.commandItems.map(\.label)
        #expect(labels.contains("Show important"))
        #expect(labels.contains("Show starred"))
    }
}

@MainActor
@Suite struct ImportantWithoutTheWait {
    /// A model whose Gmail answers slowly, with one inbox thread this Mac already knows is marked important.
    private func slow() -> (AppModel, SpyService, InboxSnapshot) {
        let sample = SampleMailService(now: snapshotNow, draftDelay: .milliseconds(150))
        let spy = SpyService(sample)
        let model = AppModel(service: spy, clock: { snapshotNow })
        model.openURL = { _ in }
        model.autoDraft = false
        var snapshot = sample.current
        if let index = snapshot.rows.firstIndex(where: { $0.id == jonah }) { snapshot.rows[index].thread.isImportant = true }
        snapshot.lastSync = snapshotNow
        model.apply(snapshot)
        return (model, spy, snapshot)
    }

    @Test func whatThisMacKnowsIsImportantShowsBeforeGmailAnswers() async {
        let (model, _, _) = slow()
        model.filter = .important
        #expect(await waitFor { model.importantState == .looking })
        #expect(model.navigable.map(\.id) == [jonah], "on show while Gmail is still being asked")
        #expect(await waitFor { model.importantState == .done })
        #expect(model.navigable.contains { $0.id == nadia }, "Gmail's own list takes over")
    }

    @Test func aSecondClickSoonAfterShowsTheListAsItIs() async {
        let (model, spy) = makeModel()
        model.filter = .important
        #expect(await waitFor { model.importantState == .done })
        let asked = spy.count("search")
        let listed = model.navigable.map(\.id)
        model.filter = .all
        model.filter = .important
        try? await Task.sleep(for: .milliseconds(40))
        #expect(spy.count("search") == asked, "not fetched again inside two minutes")
        #expect(model.navigable.map(\.id) == listed, "and on show at once")
        await model.loadImportant(force: true)
        #expect(spy.count("search") == asked + 1, "Refresh still asks")
    }

    @Test func theListStaysOnShowWhileANewerOneIsFetched() async {
        let (model, _, _) = slow()
        await model.loadImportant()
        model.filter = .important
        let listed = model.navigable.map(\.id)
        let again = Task { await model.loadImportant(force: true) }
        #expect(await waitFor { model.importantState == .looking })
        #expect(model.navigable.map(\.id) == listed && !listed.isEmpty)
        await again.value
    }

    @Test func theRunningAppFetchesEveryLabelListOnceAfterTheFirstSync() async {
        let (model, spy, snapshot) = slow()
        #expect(spy.count("search") == 0, "tests and pictures never ask ahead")
        model.preloadsImportant = true
        model.apply(snapshot)
        model.apply(snapshot)
        #expect(await waitFor { model.importantState == .done && model.starredState == .done && model.sentState == .done && model.archivedMailState == .done })
        #expect(spy.count("search") == 4, "Important, Starred, Sent and Archived, once each")
        model.filter = .important
        try? await Task.sleep(for: .milliseconds(40))
        #expect(spy.count("search") == 4, "the click finds it already there")
    }
}
