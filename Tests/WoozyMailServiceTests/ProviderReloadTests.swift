// Tests the mail service taking a new list of accounts while it runs: a new account is read at once, a removed one's rows and cache go, a fetch still out for it writes nothing back, renames reach the rows, kept accounts keep their provider, and a reply goes from the account its thread came to.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private let uni = MailAccount(email: "kim@uni.example.edu", kind: .outlook, label: "Uni", colorIndex: 2)

private func service(_ providers: [MailProvider], store: URL = tempStore(), clock: TestClock = TestClock()) -> LiveMailService {
    LiveMailService(providers: providers, engine: FakeEngine(clock: clock), todo: FakeTodo(), storePath: store, pollInterval: 3600, now: { clock.now })
}

@Suite("Accounts changing while running")
struct ProviderReloadTests {
    @Test func anAddedAccountIsReadAtOnceAndARemovedOnesRowsGo() async throws {
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let outlook = FakeProvider(uni, [thread("u", account: uni, [message("u1", thread: "u", at: 2)])])
        let live = service([gmail])
        await live.start()
        await live.refreshNow()
        #expect(await live.currentSnapshot.rows.map(\.account.id) == [personal.id])

        await live.replaceProviders([gmail, outlook], renewing: [uni.id])
        let both = await live.currentSnapshot.rows
        #expect(Set(both.map(\.account.id)) == [personal.id, uni.id])
        #expect(await outlook.count("fetchInbox") >= 1)
        #expect(await live.accounts().map(\.id) == [personal.id, uni.id])

        await live.replaceProviders([gmail], forgetting: [uni.id])
        #expect(await live.currentSnapshot.rows.map(\.account.id) == [personal.id])
        #expect(await live.accounts().map(\.id) == [personal.id])
        // Removed means not read again.
        let fetchesBefore = await outlook.count("fetchInbox")
        await live.refreshNow()
        #expect(await outlook.count("fetchInbox") == fetchesBefore)
        await live.stop()
    }

    @Test func aRemovedAccountsCacheIsForgottenOnlyWhenAsked() async throws {
        let store = tempStore()
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let studio = FakeProvider(freelance, [thread("s", account: freelance, [message("s1", thread: "s", at: 2)])])
        let first = service([gmail, studio], store: store)
        await first.refreshNow()
        // Dropped without forgetting (a gog that couldn't be asked): its mail stays on disk, unseen, and comes back with it.
        await first.replaceProviders([gmail])
        #expect(await first.currentSnapshot.rows.count == 1)
        await first.replaceProviders([gmail, studio])
        #expect(await first.currentSnapshot.rows.count == 2)
        // Removed in Mail Accounts: gone from the cache, so a later launch with it back starts empty until it is read.
        await first.replaceProviders([gmail], forgetting: [freelance.id])
        await first.stop()
        let offline = FakeProvider(freelance)
        await offline.setFetchError(MailError("offline"))
        let second = service([gmail, offline], store: store)
        #expect(await second.currentSnapshot.rows.map(\.account.id) == [personal.id])
    }

    @Test func aFetchStillOutForARemovedAccountWritesNothingBack() async throws {
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let studio = FakeProvider(freelance, [thread("s", account: freelance, [message("s1", thread: "s", at: 2)])])
        await studio.setFetchGated(true)
        let live = service([gmail, studio])
        let pass = Task { await live.refreshNow() }
        while await studio.fetchesWaiting == 0 { try await Task.sleep(for: .milliseconds(2)) }
        // Removed while its fetch is out. Not started, so no fresh pass follows.
        await live.replaceProviders([gmail], forgetting: [freelance.id])
        await studio.releaseFetches()
        await pass.value
        #expect(await live.currentSnapshot.rows.map(\.account.id) == [personal.id])
        await live.replaceProviders([gmail, studio])
        // Nothing of the removed account was kept from the late fetch: it shows only once it is read again.
        #expect(await live.currentSnapshot.rows.map(\.account.id) == [personal.id])
    }

    @Test func aRenameReachesTheRowsAndAKeptAccountKeepsItsProvider() async throws {
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let live = service([gmail])
        await live.refreshNow()
        var renamed = personal
        renamed.label = "Uni Gmail"
        renamed.colorIndex = 5
        let stand = FakeProvider(renamed)
        await live.replaceProviders([stand])
        let row = try #require(await live.currentSnapshot.rows.first)
        #expect(row.account.label == "Uni Gmail" && row.account.colorIndex == 5)
        #expect(await live.accounts().first?.label == "Uni Gmail")
        // The old provider is still the one that reads and sends.
        try await live.send(OutgoingReply(threadKey: row.id, body: "Thanks"))
        #expect(await gmail.count("sendReply") == 1)
        #expect(await stand.calls.isEmpty)
    }

    @Test func aReplyGoesFromTheAccountItsThreadCameTo() async throws {
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let outlook = FakeProvider(uni, [thread("u", account: uni, [message("u1", thread: "u", at: 2)])])
        let live = service([gmail, outlook])
        await live.refreshNow()
        try await live.send(OutgoingReply(threadKey: "\(uni.id)/u", body: "On it"))
        #expect(await outlook.count("sendReply") == 1)
        #expect(await gmail.count("sendReply") == 0)
    }

    @Test func aNewEmailGoesFromThePickedAccountAndNotFromARemovedOne() async throws {
        let gmail = FakeProvider(personal)
        let outlook = FakeProvider(uni)
        let live = service([gmail, outlook])
        try await live.sendNew(OutgoingEmail(accountID: uni.id, to: ["nadia@example.com"], subject: "Hi", body: "Hello"))
        #expect(await outlook.count("sendNew") == 1)
        #expect(await gmail.count("sendNew") == 0)
        await live.replaceProviders([gmail], forgetting: [uni.id])
        await #expect(throws: (any Error).self) {
            try await live.sendNew(OutgoingEmail(accountID: uni.id, to: ["nadia@example.com"], subject: "Hi", body: "Again"))
        }
        #expect(await outlook.count("sendNew") == 1)
    }

    @Test("Zero accounts never records a fake lastSync, and 0 -> 1 clears any stale lastSync before the first fetch")
    func zeroAccountsLastSyncAndTransitionReset() async throws {
        let store = tempStore()
        let clock = TestClock()
        // 1. Fresh 0-account service: refreshNow must leave lastSync == nil.
        let empty = service([], store: store, clock: clock)
        await empty.refreshNow()
        #expect(await empty.currentSnapshot.lastSync == nil)

        // 2. Sync with 1 account -> lastSync gets set, then removing all accounts (1 -> 0) resets lastSync to nil.
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        await empty.replaceProviders([gmail])
        #expect(await empty.currentSnapshot.lastSync == nil, "0 -> 1 transition clears lastSync before a sync runs")
        await empty.refreshNow()
        #expect(await empty.currentSnapshot.lastSync == clock.now)

        await empty.replaceProviders([], forgetting: [personal.id])
        #expect(await empty.currentSnapshot.lastSync == nil, "dropping to 0 accounts clears lastSync")
        clock.advance(60)
        await empty.refreshNow()
        #expect(await empty.currentSnapshot.lastSync == nil, "subsequent 0-account syncPass keeps lastSync nil")

        // 3. Even if stale lastSync was persisted on disk before launching with 0 providers, 0 -> 1 resets it before polling completes.
        let persisted = try MailStore(url: store)
        try persisted.saveSyncMeta(SyncMeta(lastSync: clock.now))
        let relaunched = service([], store: store, clock: clock)
        #expect(await relaunched.currentSnapshot.lastSync == clock.now)
        await relaunched.replaceProviders([gmail])
        #expect(await relaunched.currentSnapshot.lastSync == nil, "0 -> 1 resets stale persisted lastSync before publishing")
        clock.advance(30)
        await relaunched.refreshNow()
        #expect(await relaunched.currentSnapshot.lastSync == clock.now)
    }
}
