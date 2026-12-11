// Tests the search of mail already kept on this Mac: it comes first and at once, the mailboxes' answers follow, operators narrow it, it works offline, and lists asked for by flags alone never fill from it.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private struct Bench {
    let clock = TestClock()
    let store = tempStore()

    func service(_ providers: [MailProvider]) -> LiveMailService {
        LiveMailService(providers: providers, engine: FakeEngine(clock: clock), todo: FakeTodo(), storePath: store, pollInterval: 30,
                        now: { [clock] in clock.now })
    }
}

private func kept(_ id: String, from: String = "nadia@example.com", body: String, at minutes: Double, unread: Bool = false) -> MailThread {
    thread(id, [message("\(id)-1", thread: id, from: from, at: minutes, body: body)], unread: unread)
}

private let invoice = kept("inv", from: "billing@example.net", body: "Invoice 42 for the tiles, 50% now and the rest on delivery.", at: 30)
private let lunch = kept("lunch", body: "Lunch at the café on Thursday?", at: 20, unread: true)
private let plan = kept("plan", body: "The plan is at plans/site_v2 on the drive.", at: 10)

private func collect(_ stream: AsyncThrowingStream<[InboxRow], Error>) async throws -> [[String]] {
    var batches: [[String]] = []
    for try await batch in stream { batches.append(batch.map(\.thread.id)) }
    return batches
}

@Suite("Searching mail kept on this Mac")
struct LocalSearchTests {
    @Test("What this Mac keeps comes first, then the mailbox's answer, without the same thread twice in a batch")
    func keptMailComesFirst() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [invoice, lunch, plan])
        let service = bench.service([provider])
        await service.refreshNow()
        // Lunch leaves the inbox: it is still kept here.
        await provider.setInbox([invoice, plan])
        await service.refreshNow()

        let fresh = kept("new", body: "Lunch again next week?", at: 40)
        await provider.setSearchBatches([[fresh, lunch]])
        let batches = try await collect(service.searchProgressively("lunch", limit: 30))
        #expect(batches == [["lunch"], ["new", "lunch"]])
        #expect(await provider.calls.contains("searchProgressively:lunch"), "the mailbox is still asked, with the words as typed")
    }

    @Test("Offline, kept mail is still found, and the mailbox that couldn't be searched is still said")
    func offlineStillFindsKeptMail() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [invoice, lunch, plan])
        let service = bench.service([provider])
        await service.refreshNow()
        await provider.setFetchError(MailError("The network is down."))

        var batches: [[String]] = []
        await #expect(throws: MailError.self) {
            for try await batch in service.searchProgressively("tiles", limit: 30) { batches.append(batch.map(\.thread.id)) }
        }
        #expect(batches == [["inv"]], "what this Mac keeps arrives before the failure")
        // Non-progressive search throws whenever remote providers fail and return nothing, even if local cache matched.
        await #expect(throws: MailError.self) { _ = try await service.search("tiles", limit: 30) }
        // With nothing kept to show, the failure is still said.
        await #expect(throws: MailError.self) { _ = try await service.search("tiramisu", limit: 30) }
    }

    @Test("Operators narrow kept mail the way they narrow Gmail")
    func operatorsNarrowKeptMail() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [invoice, lunch, plan])
        let service = bench.service([provider])
        await service.refreshNow()

        func local(_ query: String) async throws -> [String] { try await collect(service.searchProgressively(query, limit: 30)).first ?? [] }
        #expect(try await local("from:billing") == ["inv"])
        #expect(try await local("from:nadia@example.com") == ["lunch", "plan"])
        #expect(try await local("from:nadia@example.com is:unread") == ["lunch"])
        #expect(try await local("\"on Thursday\"") == ["lunch"])
        #expect(try await local("posts -tiles -café") == ["plan"])
        #expect(try await local("cafe") == ["lunch"], "accents don't matter")
        // Every kept message was written on the same Sydney day.
        let day = MailQuery.Day.of(base.addingTimeInterval(15 * 60))
        #expect(try await local("before:\(day.year)-\(day.month)-\(day.day) posts").isEmpty)
        #expect(try await local("after:\(day.year)-\(day.month)-\(day.day) posts") == ["inv", "lunch", "plan"])
        #expect(try await local("label:work tiles").isEmpty, "an operator this can't check finds nothing here")
    }

    @Test("Signs the cache stores escaped, and LIKE's own wildcards, are matched as typed")
    func signsAreMatchedAsTyped() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [invoice, lunch, plan])
        let service = bench.service([provider])
        await service.refreshNow()

        func local(_ query: String) async throws -> [String] { try await collect(service.searchProgressively(query, limit: 30)).first ?? [] }
        #expect(try await local("50%") == ["inv"])
        #expect(try await local("5%").isEmpty, "% is not a wildcard")
        #expect(try await local("site_v2") == ["plan"])
        #expect(try await local("site_v") == ["plan"])
        #expect(try await local("sitexv2").isEmpty, "_ is not a wildcard")
        #expect(try await local("plans/site") == ["plan"], "a slash, which the stored JSON escapes, is still found")
    }

    @Test("Old kept mail is found however much newer mail is kept")
    func oldMailIsFoundPastTheCandidateCap() throws {
        let store = try MailStore(path: tempStore().path)
        let count = LocalSearch.candidateLimit + 50
        for index in 0..<count {
            let body = index == 0 ? "Tickets for the Zanzibar trip are attached." : "Can you send the posts by Friday?"
            try store.upsert(kept("t\(index)", body: body, at: Double(index)), inInbox: false)
        }
        let found = LocalSearch.threads(in: store, query: MailQuery("zanzibar"), accounts: [personal.id], limit: 30, now: base)
        #expect(found.map(\.id) == ["t0"], "the oldest of \(count) is the only match")
        #expect(LocalSearch.threads(in: store, query: MailQuery("café zanzibar"), accounts: [personal.id], limit: 30, now: base).isEmpty)
    }

    @Test("A list asked for by flags alone, like Starred or Sent, never fills from the cache")
    func flagOnlyListsAreLeftToTheMailbox() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [invoice, lunch, plan])
        let service = bench.service([provider])
        await service.refreshNow()
        await provider.setSearchResults([])
        for query in ["is:unread", "in:sent newer_than:60d", "-in:inbox -in:sent -in:drafts -in:spam -in:trash", "is:starred"] {
            #expect(try await collect(service.searchProgressively(query, limit: 30)).isEmpty, "\(query)")
        }
    }

    @Test("A removed account's kept mail is never found")
    func onlyCurrentAccounts() async throws {
        let bench = Bench()
        let other = FakeProvider(freelance, [kept("f1", body: "Tiles for the studio", at: 5)].map { var t = $0; t.accountID = freelance.id; return t })
        let provider = FakeProvider(personal, [invoice])
        let both = bench.service([provider, other])
        await both.refreshNow()
        #expect(Set(try await collect(both.searchProgressively("tiles", limit: 30)).first ?? []) == ["inv", "f1"])

        let one = bench.service([provider])
        #expect(try await collect(one.searchProgressively("tiles", limit: 30)) == [["inv"]])
    }
}
