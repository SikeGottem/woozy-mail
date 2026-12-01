// Tests the mail flow: rows that arrive in batches, one loader for the label lists, failures that stay visible, Archived from Gmail, and search that needs no Return.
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

/// A search the test answers by hand: batches go in with `send`, and the search ends with `finish` or `fail`.
private final class Feed: @unchecked Sendable {
    let stream: AsyncThrowingStream<[InboxRow], Error>
    private let continuation: AsyncThrowingStream<[InboxRow], Error>.Continuation
    init() { (stream, continuation) = AsyncThrowingStream<[InboxRow], Error>.makeStream() }
    func send(_ rows: [InboxRow]) { continuation.yield(rows) }
    func finish() { continuation.finish() }
    func fail(_ words: String) { continuation.finish(throwing: MailError(words)) }
}

@MainActor
@Suite struct MailFlow {
    // MARK: Rows arrive in batches

    @Test func theFirstBatchShowsBeforeTheLastIsRead() async {
        let (model, spy, sample) = makeModel()
        let rows = sample.current.rows
        let feed = Feed()
        spy.progressive = { _, _ in feed.stream }
        model.filter = .sent
        #expect(await waitFor { model.sentState == .looking })
        #expect(model.navigable.isEmpty && !model.isLoadingMore(.sent))
        feed.send(Array(rows.prefix(2)))
        #expect(await waitFor { model.sentRows.count == 2 })
        #expect(model.sentState == .looking, "still being read")
        #expect(model.isLoadingMore(.sent), "a Loading more row ends the list")
        #expect(model.navigable.map(\.id) == rows.prefix(2).map(\.id))
        feed.send(Array(rows.dropFirst(2).prefix(2)))
        #expect(await waitFor { model.sentRows.count == 4 })
        #expect(model.sentRows.map(\.id) == rows.prefix(4).map(\.id), "later batches land below and never move the ones above")
        feed.finish()
        #expect(await waitFor { model.sentState == .done })
        #expect(!model.isLoadingMore(.sent))
        #expect(model.labelLoadedAt[.sent] != nil)
    }

    @Test func searchResultsArriveInBatchesToo() async {
        let (model, spy, sample) = makeModel()
        let rows = sample.current.rows
        let feed = Feed()
        spy.progressive = { _, _ in feed.stream }
        model.listQuery = "report"
        model.searchAllMail()
        feed.send(Array(rows.prefix(1)))
        #expect(await waitFor { model.searchResults.count == 1 })
        #expect(model.allMailState == .looking)
        feed.send(Array(rows.dropFirst().prefix(1)))
        #expect(await waitFor { model.searchResults.count == 2 })
        feed.finish()
        #expect(await waitFor { model.allMailState == .done })
    }

    // MARK: One loader for the four lists

    @Test func everyListSharesTheTwoMinuteRule() async {
        for list in AppModel.LabelList.allCases {
            let (model, spy, _) = makeModel()
            await model.loadLabel(list)
            #expect(model.labelState(list) == .done)
            let asked = spy.count("search")
            await model.loadLabel(list)
            #expect(spy.count("search") == asked, "\(list.name) is not asked again inside two minutes")
            await model.loadLabel(list, force: true)
            #expect(spy.count("search") == asked + 1, "\(list.name): force asks anyway")
        }
    }

    @Test func eachListAsksGmailForItsOwnWords() async {
        let (model, spy, _) = makeModel()
        for list in AppModel.LabelList.allCases { await model.loadLabel(list) }
        #expect(spy.queries.withLock { $0 } == [AppModel.importantQuery, AppModel.starredQuery, AppModel.sentQuery, AppModel.archivedQuery])
    }

    @Test func refreshOnTheArchivedListReloadsArchivedAndCmdRForcesTheShownList() async {
        let (model, spy, _) = makeModel()
        model.filter = .archived
        #expect(await waitFor { model.archivedMailState == .done })
        let asked = spy.count("search")
        await model.refresh()
        #expect(spy.count("search") == asked + 1)
        #expect(spy.queries.withLock { $0.last } == AppModel.archivedQuery)
    }

    @Test func theTabShowsARefreshOnlyWhenRowsAreAlreadyThere() async {
        let (model, spy, sample) = makeModel()
        let feed = Feed()
        spy.progressive = { _, _ in feed.stream }
        model.filter = .sent
        #expect(await waitFor { model.sentState == .looking })
        #expect(!model.isRefreshing(.sent), "nothing to keep on show yet: the list says it is loading")
        feed.send(Array(sample.current.rows.prefix(2)))
        feed.finish()
        #expect(await waitFor { model.sentState == .done })
        model.labelLoadedAt[.sent] = nil
        let again = Feed()
        spy.progressive = { _, _ in again.stream }
        let reload = Task { await model.loadLabel(.sent) }
        #expect(await waitFor { model.sentState == .looking })
        #expect(model.isRefreshing(.sent) && !model.isLoadingMore(.sent), "old rows stay; a dot sits beside the tab")
        #expect(model.sentRows.count == 2)
        again.finish()
        await reload.value
    }

    // MARK: Failures

    @Test func aFailedRefreshOverRowsOnShowIsABannerWithTheTime() async {
        let (model, spy, _) = makeModel()
        await model.loadLabel(.sent)
        #expect(model.labelBanner(.sent) == nil)
        let loaded = model.labelLoadedAt[.sent]
        let feed = Feed()
        spy.progressive = { _, _ in feed.stream }
        let reload = Task { await model.loadLabel(.sent, force: true) }
        #expect(await waitFor { model.sentState == .looking })
        feed.fail("offline")
        await reload.value
        #expect(!model.sentRows.isEmpty, "what was loaded stays on show")
        #expect(loaded != nil)
        #expect(model.labelBanner(.sent) == "Couldn't refresh Sent. Showing what was loaded at \(Words.clock(loaded!)).")
    }

    @Test func aFailedFirstLoadHasNoBannerBecauseTheListSaysItInstead() async {
        let (model, spy, _) = makeModel()
        let feed = Feed()
        spy.progressive = { _, _ in feed.stream }
        let load = Task { await model.loadLabel(.starred) }
        #expect(await waitFor { model.starredState == .looking })
        feed.fail("no network")
        await load.value
        if case .failed(let why) = model.starredState { #expect(why.contains("Couldn't load Starred")) } else { Issue.record("should have failed") }
        #expect(model.labelBanner(.starred) == nil)
    }

    // MARK: Archived from Gmail

    @Test func archivedAsksGmailForWhatLeftTheInboxAndKeepsLocalRowsFirst() async {
        let (model, spy, sample) = makeModel()
        let local = await sample.archived()
        let rows = sample.current.rows
        let extra = Array(rows.prefix(1))
        let feed = Feed()
        let box = OSBox()
        spy.progressive = { query, lim in box.set(query, lim); return feed.stream }
        model.filter = .archived
        #expect(await waitFor { model.archivedRows.count == local.count && box.query != nil })
        #expect(box.query == "-in:inbox -in:sent -in:drafts -in:spam -in:trash")
        #expect(box.limit == 50)
        feed.send(extra + Array(local.prefix(1)))
        feed.finish()
        #expect(await waitFor { model.archivedMailState == .done })
        let listed = model.groups.fyi.map(\.id)
        #expect(Array(listed.prefix(local.count)) == local.map(\.id), "the mail kept here leads")
        #expect(listed.filter { $0 == local.first?.id }.count <= 1, "no row twice")
    }

    // MARK: Search without Return

    @Test func searchRunsAfterAPauseWithThreeCharactersAndNotBefore() async {
        let (model, spy, _) = makeModel()
        model.searchesAsYouType = true
        model.searchPause = .milliseconds(40)
        model.listQuery = "ab"
        try? await Task.sleep(for: .milliseconds(120))
        #expect(spy.count("search") == 0, "two characters wait")
        model.listQuery = "abc"
        model.listQuery = "abcd"
        #expect(await waitFor { model.allMailState == .done })
        #expect(spy.queries.withLock { $0 } == ["abcd"], "typing on calls the earlier search off")
    }

    @Test func returnSearchesAtOnceEvenOnTwoCharacters() async {
        let (model, spy, _) = makeModel()
        model.searchesAsYouType = true
        model.listQuery = "ab"
        model.submitSearch()
        #expect(await waitFor { model.allMailState == .done })
        #expect(spy.queries.withLock { $0 } == ["ab"])
    }

    @Test func insideAFilterTheQueryIsPrefixedAndTheGroupSaysSo() async {
        let cases: [(AppModel.ListFilter, String, String)] = [
            (.starred, "is:starred ", "From all starred mail"), (.sent, "in:sent ", "From all sent mail"),
            (.important, "is:important ", "From all important mail"), (.unread, "is:unread ", "From all unread mail"),
            (.archived, AppModel.archivedQuery + " ", "From all archived mail"), (.all, "", "From all mail"),
        ]
        for (filter, prefix, heading) in cases {
            let (model, spy, _) = makeModel()
            model.filter = filter
            model.listQuery = "invoice"
            model.searchAllMail()
            #expect(await waitFor { model.allMailState == .done })
            // The filter also loads its own list, and that query can land after the search, so the search is looked for, not assumed last.
            #expect(spy.queries.withLock { $0.contains(prefix + "invoice") })
            #expect(model.allMailHeading == heading)
        }
    }

    @Test func allMailResultsLeadTheListAndChangingFilterHidesStaleOnes() async {
        let (model, _, _) = makeModel()
        model.listQuery = "a"
        model.searchAllMail()
        #expect(await waitFor { model.allMailState == .done })
        if let first = model.allMailResults.first { #expect(model.navigable.first?.id == first.id, "results come first, under the search field") }
        model.filter = .starred
        #expect(model.allMailState == .idle, "results for another filter are not shown")
    }
}

/// Holds the last query and limit a hook saw.
private final class OSBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _query: String?
    private var _limit = 0
    var query: String? { lock.withLock { _query } }
    var limit: Int { lock.withLock { _limit } }
    func set(_ query: String, _ limit: Int) { lock.withLock { _query = query; _limit = limit } }
}
