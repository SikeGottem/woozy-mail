// Tests LiveMailService's mail-by-hand actions with fakes: star and unread shown at once and put back on a refusal, search kept like archived mail, attachments fetched once, and snoozes that never touch the mailbox.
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

private func row(_ snapshot: InboxSnapshot, _ id: String) -> InboxRow? { snapshot.rows.first { $0.thread.id == id } }

@Suite("Mail by hand in the service")
struct MailByHandServiceTests {
    @Test("Star and Mark as unread show at once and reach the provider")
    func starAndUnread() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)], unread: false)])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        try await service.setStarred(threadKey: key, true)
        #expect(row(await service.currentSnapshot, "a")?.thread.isStarred == true)
        try await service.markUnread(threadKey: key)
        #expect(row(await service.currentSnapshot, "a")?.thread.isUnread == true)
        #expect(await provider.calls.contains("setStarred:a:true"))
        #expect(await provider.calls.contains("markUnread:a"))
    }

    @Test("A refused star or unread is put back and said plainly")
    func rollback() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)], unread: false)])
        let service = bench.service([provider])
        await service.refreshNow()
        await provider.setChangeError(MailError("Gmail failed"))
        let key = "\(personal.id)/a"
        await #expect(throws: MailError("Couldn't star it. Try again.")) { try await service.setStarred(threadKey: key, true) }
        #expect(row(await service.currentSnapshot, "a")?.thread.isStarred == false)
        await #expect(throws: MailError("Couldn't mark it unread. Try again.")) { try await service.markUnread(threadKey: key) }
        #expect(row(await service.currentSnapshot, "a")?.thread.isUnread == false)
    }

    @Test("Search results are kept to open and answer, but stay out of the inbox and the Archived list")
    func searchCaches() async throws {
        let bench = Bench()
        let inbox = thread("a", [message("a1", thread: "a", at: 1)])
        let old = thread("old", [message("o1", thread: "old", at: -500, body: "Invoice 0142 paid")], unread: false)
        let provider = FakeProvider(personal, [inbox])
        await provider.setSearchResults([old, inbox])
        let service = bench.service([provider])
        await service.refreshNow()
        let found = try await service.search("invoice", limit: 30)
        #expect(found.map(\.thread.id) == ["a", "old"])
        #expect(await provider.calls.contains("search:invoice"))
        let snapshot = await service.currentSnapshot
        #expect(snapshot.rows.map(\.thread.id) == ["a"], "a search moves nothing in or out of the inbox")
        #expect(await service.archived().isEmpty, "found by search is not archived")
        // Kept, so a reply can go from the result.
        try await service.send(OutgoingReply(threadKey: "\(personal.id)/old", body: "Thanks"))
        #expect(await provider.calls.contains("sendReply:old"))
    }

    @Test("A progressive search delivers its first batch, kept and as rows, before the later ones are read")
    func progressiveSearch() async throws {
        let bench = Bench()
        let inbox = thread("a", [message("a1", thread: "a", at: 1)])
        let first = thread("o1", [message("m1", thread: "o1", at: -500)], unread: false)
        let second = thread("o2", [message("m2", thread: "o2", at: -900)], unread: false)
        let provider = FakeProvider(personal, [inbox])
        await provider.setSearchBatches([[first], [second]])
        let service = bench.service([provider])
        await service.refreshNow()
        var iterator = service.searchProgressively("is:starred", limit: 30).makeAsyncIterator()
        let batch = try await iterator.next()
        #expect(batch?.map(\.thread.id) == ["o1"], "the first batch is here while the provider still holds the second")
        #expect((await service.currentSnapshot).rows.map(\.thread.id) == ["a"], "kept as a search result, not moved into the inbox")
        await provider.releaseBatches()
        #expect(try await iterator.next()?.map(\.thread.id) == ["o2"])
        #expect(try await iterator.next() == nil)
        #expect(await provider.calls.contains("searchProgressively:is:starred"))
    }

    @Test("If every account fails and nothing arrived, a progressive search throws")
    func progressiveSearchFails() async {
        let bench = Bench()
        let provider = FakeProvider(personal, [])
        await provider.setFetchError(MailError("offline"))
        let service = bench.service([provider])
        do {
            for try await _ in service.searchProgressively("x", limit: 30) {}
            Issue.record("should have thrown")
        } catch { #expect(error.localizedDescription.contains("offline")) }
    }

    @Test("A reply carries who it goes to and its files")
    func replyOptions() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = bench.service([provider])
        await service.refreshNow()
        let file = URL(fileURLWithPath: "/tmp/proof.pdf")
        try await service.send(OutgoingReply(threadKey: "\(personal.id)/a", body: "Hi", replyAll: false, attachments: [file]))
        let options = await provider.replyOptions
        #expect(options.count == 1 && options[0].replyAll == false && options[0].attachments == [file])
        try await service.sendNew(OutgoingEmail(accountID: personal.id, to: ["x@y.example"], bcc: ["z@y.example"], subject: "Hi", body: "Hello", attachments: [file]))
        let extras = await provider.sentNewExtras
        #expect(extras.first?.bcc == ["z@y.example"] && extras.first?.attachments == [file])
    }

    @Test("An attachment is fetched once and the same file handed back after")
    func attachmentReuse() async throws {
        let bench = Bench()
        var first = message("a1", thread: "a", at: 1)
        first.attachments = [MailAttachment(id: "att", messageID: "a1", name: "proof.pdf", size: 10, mimeType: "application/pdf")]
        let provider = FakeProvider(personal, [thread("a", [first])])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        let url = try await service.attachment(threadKey: key, messageID: "a1", attachmentID: "att", name: "proof.pdf")
        let again = try await service.attachment(threadKey: key, messageID: "a1", attachmentID: "att", name: "proof.pdf")
        #expect(url == again)
        #expect(await provider.count("attachment") == 1)
        await #expect(throws: MailError.self) { _ = try await service.attachment(threadKey: key, messageID: "a1", attachmentID: "other", name: "x") }
    }

    @Test("A file is still found when Gmail gave it a new id since it was shown")
    func attachmentIDChanges() async throws {
        let bench = Bench()
        var first = message("a1", thread: "a", at: 1)
        first.attachments = [MailAttachment(id: "old-id", messageID: "a1", name: "proof.pdf", size: 10, mimeType: "application/pdf")]
        let provider = FakeProvider(personal, [thread("a", [first])])
        let service = bench.service([provider])
        await service.refreshNow()
        first.attachments[0].id = "new-id"
        await provider.setInbox([thread("a", [first])])
        await service.refreshNow()
        _ = try await service.attachment(threadKey: "\(personal.id)/a", messageID: "a1", attachmentID: "old-id", name: "proof.pdf")
        #expect(await provider.calls.contains("attachment:a1:new-id"), "the id asked for is the one the cache holds now")
    }

    @Test("Attachments and stars survive the cache")
    func cacheRoundTrip() async throws {
        let bench = Bench()
        var first = message("a1", thread: "a", at: 1)
        first.attachments = [MailAttachment(id: "att", messageID: "a1", name: "proof.pdf", size: 10, mimeType: "application/pdf")]
        var starred = thread("a", [first])
        starred.isStarred = true
        let provider = FakeProvider(personal, [starred])
        let firstRun = bench.service([provider])
        await firstRun.refreshNow()
        await firstRun.stop()
        let secondRun = bench.service([FakeProvider(personal)])
        let cached = row(await secondRun.currentSnapshot, "a")
        #expect(cached?.thread.isStarred == true)
        #expect(cached?.thread.messages.first?.attachments.first?.name == "proof.pdf")
    }

    @Test("A snooze hides the thread, wakes it at its time with no mailbox call, and is kept across launches")
    func snoozeWakesOnTime() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)], unread: false), thread("b", [message("b1", thread: "b", at: 2)])])
        let service = bench.service([provider])
        await service.refreshNow()
        let callsBefore = await provider.calls
        let key = "\(personal.id)/a"
        try await service.snooze(threadKey: key, until: bench.clock.now.addingTimeInterval(3600))
        var snapshot = await service.currentSnapshot
        #expect(snapshot.rows.map(\.thread.id) == ["b"])
        #expect(snapshot.snoozed.map(\.thread.id) == ["a"])

        // Kept on this Mac: a fresh launch still has it asleep.
        let relaunch = bench.service([FakeProvider(personal)])
        #expect(await relaunch.currentSnapshot.snoozed.map(\.thread.id) == ["a"])

        bench.clock.advance(3601)
        await service.wakeDue()
        snapshot = await service.currentSnapshot
        #expect(snapshot.rows.map(\.thread.id) == ["a", "b"], "a woken thread tops the list")
        #expect(snapshot.rows[0].thread.isUnread && snapshot.rows[0].snooze?.woke == true)
        #expect(snapshot.snoozed.isEmpty)
        #expect(await provider.calls == callsBefore, "snoozing and waking never reach the mailbox")

        await service.markRead(threadKey: key)
        #expect(row(await service.currentSnapshot, "a")?.snooze == nil, "opening it ends the snooze")
    }

    @Test("A new message wakes a snooze early, and unsnooze brings it straight back")
    func snoozeWakesEarly() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        try await service.snooze(threadKey: key, until: bench.clock.now.addingTimeInterval(86_400))
        bench.clock.advance(60)
        let minutes = bench.clock.now.timeIntervalSince(base) / 60
        await provider.setInbox([thread("a", [message("a1", thread: "a", at: 1), message("a2", thread: "a", at: minutes)])])
        await service.refreshNow()
        #expect(row(await service.currentSnapshot, "a")?.snooze?.woke == true)

        try await service.snooze(threadKey: key, until: bench.clock.now.addingTimeInterval(86_400))
        #expect(await service.currentSnapshot.rows.isEmpty)
        await service.unsnooze(threadKey: key)
        let back = await service.currentSnapshot
        #expect(back.rows.map(\.thread.id) == ["a"] && back.rows[0].snooze == nil && back.snoozed.isEmpty)
        #expect(await provider.actionCalls.isEmpty)
    }

    @Test("A cache made before search existed opens, keeps its threads and gains the new column")
    func oldCacheUpgrades() throws {
        let path = tempStore()
        do {
            let db = try SQLiteConnection(path: path.path)
            try db.execute("""
            CREATE TABLE threads (key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1);
            """)
            let inbox = thread("a", [message("a1", thread: "a", at: 1)])
            let away = thread("b", [message("b1", thread: "b", at: 2)])
            for (item, flag) in [(inbox, 1), (away, 0)] {
                let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
                try db.run("INSERT INTO threads (key, account_id, json, last_date, in_inbox) VALUES (?, ?, ?, ?, ?)",
                           [.text(item.key), .text(item.accountID), .text("{\"v\":1,\"value\":\(json)}"), .double(item.lastDate.timeIntervalSince1970), .int(Int64(flag))])
            }
        }
        let store = try MailStore(path: path.path)
        #expect(store.inboxThreads().map(\.id) == ["a"])
        #expect(store.archivedThreads(limit: 10).map(\.id) == ["b"])
        try store.upsert(thread("c", [message("c1", thread: "c", at: 3)]), inInbox: false, fromSearch: true)
        #expect(store.archivedThreads(limit: 10).map(\.id) == ["b"], "found by search is not archived")
        try store.save(Snooze(threadKey: "k", until: base, snoozedAt: base))
        #expect(store.snoozes()["k"]?.until == base)
    }
}
