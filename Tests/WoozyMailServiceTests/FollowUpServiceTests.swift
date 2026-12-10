// Tests "Remind me if no reply" in LiveMailService with fakes: kept on this Mac, back at its time with no mailbox call, ended by a reply, kept through archive, and an old cache gaining its table.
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

/// A thread Nadia started and Alex answered last, so it waits on her.
private func waiting(_ id: String, at minutes: Double = 10) -> MailThread {
    thread(id, [message("\(id)1", thread: id, at: 1), message("\(id)2", thread: id, at: minutes, mine: true)], unread: false)
}

@Suite("Remind me if no reply in the service")
struct FollowUpServiceTests {
    @Test("A reminder waits, comes back first at its time with no mailbox call, and is kept across launches")
    func comesBackOnTime() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [waiting("a"), thread("b", [message("b1", thread: "b", at: 20)])])
        let service = bench.service([provider])
        await service.refreshNow()
        let before = await provider.calls
        let key = "\(personal.id)/a"
        let stored = try #require(await service.currentSnapshot.rows.first { $0.id == key })
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: bench.clock.now.addingTimeInterval(3 * 86_400), now: bench.clock.now))

        var snapshot = await service.currentSnapshot
        #expect(snapshot.rows.map(\.thread.id) == ["b", "a"], "still waiting: the list is as it was")
        #expect(snapshot.rows.allSatisfy { $0.followUp == nil })
        #expect(snapshot.followUps[key] != nil)

        let relaunch = bench.service([FakeProvider(personal)])
        #expect(await relaunch.currentSnapshot.followUps[key] != nil, "kept on this Mac")

        bench.clock.advance(3 * 86_400 + 1)
        await service.wakeDue()
        snapshot = await service.currentSnapshot
        #expect(snapshot.rows.map(\.thread.id) == ["a", "b"], "back at the top")
        #expect(snapshot.rows[0].followUp?.threadKey == key)
        #expect(await provider.calls == before, "setting and coming back never reach the mailbox")
        #expect(await provider.actionCalls.isEmpty)
    }

    @Test("A reply from them ends the reminder by itself; his own later message does not")
    func replyEndsIt() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [waiting("a")])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        let stored = try #require(await service.currentSnapshot.rows.first)
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: bench.clock.now.addingTimeInterval(86_400), now: bench.clock.now))

        // He adds another line: still waiting.
        await provider.setInbox([thread("a", waiting("a").messages + [message("a3", thread: "a", at: 30, mine: true)], unread: false)])
        await service.refreshNow()
        #expect(await service.currentSnapshot.followUps[key] != nil)

        // She answers: the reminder goes, and never comes back.
        let minutes = bench.clock.now.timeIntervalSince(base) / 60
        await provider.setInbox([thread("a", waiting("a").messages + [message("a4", thread: "a", at: minutes)])])
        await service.refreshNow()
        #expect(await service.currentSnapshot.followUps[key] == nil)
        bench.clock.advance(2 * 86_400)
        await service.wakeDue()
        #expect(await service.currentSnapshot.rows.allSatisfy { $0.followUp == nil })
        #expect(try MailStore(path: bench.store.path).followUps()[key] == nil, "cleared from the cache too")
    }

    @Test("Archiving keeps a waiting reminder; the thread comes back here at its time; archiving it then ends it")
    func survivesArchive() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [waiting("a")])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        let stored = try #require(await service.currentSnapshot.rows.first)
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: bench.clock.now.addingTimeInterval(86_400), now: bench.clock.now))
        try await service.archive(threadKey: key)
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.isEmpty)
        #expect(await service.currentSnapshot.followUps[key] != nil, "reply, remind, archive is the point")

        bench.clock.advance(86_401)
        await service.wakeDue()
        let back = await service.currentSnapshot
        #expect(back.rows.map(\.id) == [key] && back.rows[0].followUp != nil)
        #expect(await provider.count("unarchive") == 0, "nothing moves in the mailbox")

        try await service.archive(threadKey: key)
        #expect(await service.currentSnapshot.rows.isEmpty)
        #expect(await service.currentSnapshot.followUps[key] == nil)
    }

    @Test("Sending a reply on the thread is the nudge: its reminder ends")
    func sendEndsIt() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [waiting("a")])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        let stored = try #require(await service.currentSnapshot.rows.first)
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: bench.clock.now.addingTimeInterval(-60), now: bench.clock.now))
        #expect(await service.currentSnapshot.rows.first?.followUp != nil, "a time already passed is allowed, for Undo")
        try await service.send(OutgoingReply(threadKey: key, body: "Just checking in on this."))
        #expect(await service.currentSnapshot.followUps[key] == nil)
        #expect(await service.currentSnapshot.rows.first?.followUp == nil)
    }

    @Test("Clearing a reminder brings the list back as it was; forgetting the account takes its reminders")
    func clearAndForget() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [waiting("a")])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"
        let stored = try #require(await service.currentSnapshot.rows.first)
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: bench.clock.now.addingTimeInterval(-60), now: bench.clock.now))
        await service.clearFollowUp(threadKey: key)
        #expect(await service.currentSnapshot.followUps.isEmpty)
        #expect(await service.currentSnapshot.rows.first?.followUp == nil)

        let store = try MailStore(path: bench.store.path)
        try store.save(FollowUp(threadKey: key, due: base, since: base))
        try store.forgetAccount(personal.id)
        #expect(store.followUps().isEmpty)
    }

    @Test("A cache made before reminders existed opens, keeps its snoozes and gains the table")
    func oldCacheGainsTable() throws {
        let path = tempStore()
        do {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            let db = try SQLiteConnection(path: path.path)
            try db.execute("""
            CREATE TABLE snoozes (thread_key TEXT PRIMARY KEY, until REAL NOT NULL, snoozed_at REAL NOT NULL, woke INTEGER NOT NULL DEFAULT 0);
            INSERT INTO snoozes VALUES ('k', 1800000000, 1800000000, 0);
            """)
        }
        let store = try MailStore(path: path.path)
        #expect(store.snoozes()["k"] != nil)
        try store.save(FollowUp(threadKey: "k", due: base, since: base))
        #expect(store.followUps()["k"]?.due == base)
    }
}
