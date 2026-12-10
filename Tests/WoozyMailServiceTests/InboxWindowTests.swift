// Tests the inbox window: mail older than the fetch reaches is not passed off as archived, a snooze on it still wakes, and a send says how it ended.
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

/// `count` threads newer than the three old ones, newest first, the way a provider lists an inbox.
private func newer(_ count: Int) -> [MailThread] {
    (0..<count).map { index in thread("n\(index)", [message("n\(index)-1", thread: "n\(index)", at: Double(1000 - index))], unread: false) }
}

private let old = [
    thread("o1", [message("o1-1", thread: "o1", at: 3)], unread: false),
    thread("o2", [message("o2-1", thread: "o2", at: 2)], unread: false),
    thread("o3", [message("o3-1", thread: "o3", at: 1)], unread: false),
]

@Suite("The inbox window")
struct InboxWindowTests {
    @Test("Mail older than a full fetch reaches is neither inbox nor archived, and the list says how many")
    func olderMailIsNotArchived() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, old)
        let service = bench.service([provider])
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.count == 3)

        // Fifty newer threads arrive. The fetch comes back full, so the three old ones were simply not asked about.
        await provider.setInbox(newer(LiveMailService.fetchLimit) + old)
        await service.refreshNow()
        let snapshot = await service.currentSnapshot
        #expect(snapshot.rows.count == LiveMailService.fetchLimit)
        #expect(!snapshot.rows.contains { $0.thread.id.hasPrefix("o") })
        #expect(snapshot.olderNotFetched == 3)
        #expect(await service.archived().isEmpty, "not seen is not the same as archived")

        // The inbox shrinks below the limit: now the whole of it is read, and what is missing really has left.
        await provider.setInbox(Array(newer(10)) + [old[0]])
        await service.refreshNow()
        let later = await service.currentSnapshot
        #expect(later.rows.map(\.thread.id).contains("o1"), "one that is back inside the window is inbox mail again")
        #expect(later.olderNotFetched == 0)
        #expect(Set(await service.archived().map(\.thread.id)).isSuperset(of: ["o2", "o3"]))
    }

    @Test("A fetch that is not full still archives what left, as before")
    func aShortFetchArchives() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, old)
        let service = bench.service([provider])
        await service.refreshNow()
        await provider.setInbox([old[0]])
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.map(\.thread.id) == ["o1"])
        #expect(await service.currentSnapshot.olderNotFetched == 0)
        #expect(Set(await service.archived().map(\.thread.id)) == ["o2", "o3"])
    }

    @Test("A snoozed thread still wakes after fifty newer emails have pushed it out of the fetch")
    func aSnoozeOutlivesTheWindow() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, old)
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/o1"
        try await service.snooze(threadKey: key, until: bench.clock.now.addingTimeInterval(7 * 86_400))

        await provider.setInbox(newer(LiveMailService.fetchLimit) + old)
        await service.refreshNow()
        var snapshot = await service.currentSnapshot
        #expect(snapshot.snoozed.map(\.thread.id) == ["o1"], "still asleep, still listed")
        #expect(!snapshot.rows.contains { $0.thread.id == "o1" })

        bench.clock.advance(7 * 86_400 + 1)
        await service.wakeDue()
        snapshot = await service.currentSnapshot
        #expect(snapshot.rows.first?.thread.id == "o1", "it wakes at the top of the list")
        #expect(snapshot.snoozed.isEmpty)

        // And it can be put back to sleep, although the fetch still does not reach it.
        try await service.snooze(threadKey: key, until: bench.clock.now.addingTimeInterval(3600))
        #expect(await service.currentSnapshot.snoozed.map(\.thread.id) == ["o1"])
    }

    @Test("A search result does not turn older inbox mail into archived mail")
    func aSearchLeavesOlderMailAlone() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, old)
        let service = bench.service([provider])
        await service.refreshNow()
        await provider.setInbox(newer(LiveMailService.fetchLimit) + old)
        await service.refreshNow()
        await provider.setSearchResults(old)
        // A word no kept thread holds, so only what the mailbox sends back is found.
        let found = try await service.search("tiramisu", limit: 20)
        #expect(found.count == 3, "the search did find the older threads")
        #expect(await service.archived().isEmpty)
        #expect(await service.currentSnapshot.olderNotFetched == 3)
    }

    @Test("A send says how it ended: refused, held back for a newer message, or no clear answer")
    func aSendSaysHowItEnded() async throws {
        let bench = Bench()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1), message("a2", thread: "a", from: "bob@example.com", at: 2)])])
        let service = bench.service([provider])
        await service.refreshNow()
        let key = "\(personal.id)/a"

        // Written to a1; a2 has arrived since.
        await #expect(throws: SendFailure.newerMessage(id: "a2", from: "Nadia")) {
            try await service.send(OutgoingReply(threadKey: key, body: "Yes", answering: "a1"))
        }
        #expect(await provider.answered == ["a1"], "the service hands on which message the reply was written to")

        await provider.setSendFailure(CommandTimedOut(tool: "gog", seconds: 90))
        await #expect(throws: SendFailure.unknown("gog took longer than 90 seconds.")) {
            try await service.send(OutgoingReply(threadKey: key, body: "Yes", answering: "a2"))
        }
        await provider.setSendFailure(nil)
        try await service.send(OutgoingReply(threadKey: key, body: "Yes", answering: "a2"))
        #expect(await provider.count("sendReply") == 3)
    }
}
