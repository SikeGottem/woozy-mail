// Tests that the Gmail provider downloads only changed threads, stops after Gmail rate limits, and waits out a growing cooldown.
import Foundation
import Testing
@testable import WoozyMailCore
@testable import WoozyMailGmail

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_795_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

/// Inbox state the fake gog reads from, so a test can change one thread between passes.
final class FakeInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int]
    private var limited: Set<String> = []
    private var readsLeft: Int?
    let order: [String]

    init(ids: [String]) {
        order = ids
        counts = Dictionary(uniqueKeysWithValues: ids.map { ($0, 1) })
    }

    func addMessage(to id: String) { lock.withLock { counts[id, default: 1] += 1 } }
    func rateLimit(_ ids: Set<String>) { lock.withLock { limited = ids } }
    /// Answers this many more reads, whichever come first, then limits the rest. Reads run side by side, so no one thread is sure to be first.
    func rateLimit(afterReads count: Int) { lock.withLock { readsLeft = count } }

    var searchJSON: String {
        lock.withLock {
            Fixture.json(["threads": order.map { id in
                ["id": id, "date": "2026-11-26 10:00", "from": "x", "subject": "x", "labels": ["INBOX", "UNREAD"], "messageCount": counts[id] ?? 1] as [String: Any]
            }])
        }
    }

    func isLimited(_ id: String) -> Bool {
        lock.withLock {
            if let left = readsLeft {
                readsLeft = max(0, left - 1)
                return left == 0
            }
            return limited.contains(id)
        }
    }

    var runner: FakeRunner {
        FakeRunner { [self] args in
            if args.starts(with: ["gmail", "search"]) { return ok(searchJSON) }
            if args.starts(with: ["gmail", "thread", "get"]) {
                let id = args[3]
                if isLimited(id) { return fail("googleapi: Error 429: Too many concurrent requests for user., rateLimitExceeded") }
                let n = Int(id.dropFirst()) ?? 0
                return ok(Fixture.thread(id: id, messages: [Fixture.message(id: "m\(n)", thread: id, from: "sam@example.test", ms: 1_795_000_000_000 + n * 1000, plain: "Body \(n)")]))
            }
            return fail("unexpected \(args)")
        }
    }
}

struct RateLimitTests {
    func provider(_ runner: FakeRunner, clock: TestClock = TestClock()) -> GmailGogProvider {
        GmailGogProvider(account: testAccount, runner: runner, gogPath: ProviderTests.gogPath, now: { clock.now })
    }

    func gets(_ runner: FakeRunner) -> [String] {
        runner.calls.filter { $0.arguments.starts(with: ["gmail", "thread", "get"]) }.map { $0.arguments[3] }
    }

    @Test func anUnchangedInboxIsOneSearchAndStillComesBackWhole() async throws {
        let inbox = FakeInbox(ids: (1...12).map { "t\($0)" })
        let runner = inbox.runner
        let gmail = provider(runner)
        _ = try await gmail.fetchInbox(limit: 50)
        #expect(runner.calls.count == 13)

        let again = try await gmail.fetchInbox(limit: 50)
        #expect(runner.calls.count == 14)
        #expect(runner.calls.last?.arguments.starts(with: ["gmail", "search"]) == true)
        // Every thread is still there, so nothing looks archived.
        #expect(Set(again.map(\.id)) == Set(inbox.order))
    }

    @Test func onlyAChangedThreadIsDownloadedAgain() async throws {
        let inbox = FakeInbox(ids: ["t1", "t2", "t3"])
        let runner = inbox.runner
        let gmail = provider(runner)
        _ = try await gmail.fetchInbox(limit: 50)
        inbox.addMessage(to: "t2")
        let before = gets(runner).count
        let threads = try await gmail.fetchInbox(limit: 50)
        #expect(Array(gets(runner).dropFirst(before)) == ["t2"])
        #expect(threads.count == 3)
    }

    @Test func aRateLimitStopsTheRestAndNamesThemAsUnread() async throws {
        let ids = (1...20).map { "t\($0)" }
        let inbox = FakeInbox(ids: ids)
        inbox.rateLimit(Set(ids))
        let runner = inbox.runner
        do {
            _ = try await provider(runner).fetchInbox(limit: 50)
            Issue.record("a rate limited inbox must not pass as complete")
        } catch let error as MailError {
            // Every read failed, so the inbox itself is the problem.
            #expect(error.message.contains("rate limiting"))
        }
        // Only the first few, already out together, ever reach Gmail.
        #expect(gets(runner).count <= GmailGogProvider.concurrency)
    }

    @Test func somethingAlreadyReadStillLandsWhenTheRestAreHeldBack() async throws {
        let ids = (1...10).map { "t\($0)" }
        let inbox = FakeInbox(ids: ids)
        let runner = inbox.runner
        let clock = TestClock()
        let gmail = provider(runner, clock: clock)
        _ = try await gmail.fetchInbox(limit: 50)
        for id in ids { inbox.addMessage(to: id) }
        inbox.rateLimit(afterReads: 1)
        let before = gets(runner).count
        do {
            _ = try await gmail.fetchInbox(limit: 50)
            Issue.record("held back threads must be named")
        } catch let partial as PartialInboxFetch {
            #expect(!partial.threads.isEmpty)
            #expect(partial.threads.count + partial.failedThreadIDs.count == 10)
            #expect(partial.failedThreadIDs.count >= 6)
            #expect(partial.message.contains("rate limiting"))
        }
        #expect(gets(runner).count - before <= GmailGogProvider.concurrency)
    }

    @Test func aCooldownAsksGmailNothingThenGrowsWhenItHappensAgain() async throws {
        let inbox = FakeInbox(ids: ["t1"])
        inbox.rateLimit(["t1"])
        let runner = inbox.runner
        let clock = TestClock()
        let gmail = provider(runner, clock: clock)
        await #expect(throws: MailError.self) { try await gmail.fetchInbox(limit: 50) }
        let calls = runner.calls.count

        // Inside the first minute nothing is run, for the inbox or a search.
        clock.advance(30)
        await #expect(throws: MailError.self) { try await gmail.fetchInbox(limit: 50) }
        await #expect(throws: MailError.self) { try await gmail.search("lunch", limit: 5) }
        #expect(runner.calls.count == calls)

        // After it, Gmail is asked again; a second limit in a row waits two minutes.
        clock.advance(31)
        await #expect(throws: MailError.self) { try await gmail.fetchInbox(limit: 50) }
        #expect(runner.calls.count > calls)
        #expect(gmail.state.cooldownLeft(now: clock.now) == GmailSyncState.cooldown(strikes: 2))

        // Once Gmail answers, it starts over from one minute.
        clock.advance(121)
        inbox.rateLimit([])
        let threads = try await gmail.fetchInbox(limit: 50)
        #expect(threads.map(\.id) == ["t1"])
        #expect(gmail.state.cooldownLeft(now: clock.now) == nil)
    }

    @Test func aLateSuccessDoesNotCutACooldownShort() {
        let state = GmailSyncState()
        let start = Date(timeIntervalSince1970: 0)
        state.noteRateLimit(now: start)
        state.noteRateLimit(now: start.addingTimeInterval(1))
        state.noteSuccess(now: start.addingTimeInterval(2))
        #expect(state.cooldownLeft(now: start.addingTimeInterval(2)) == 58)
        #expect(GmailSyncState.cooldown(strikes: 1) == 60)
        #expect(GmailSyncState.cooldown(strikes: 30) == GmailSyncState.maxCooldown)
    }

    @Test func gmailsOwnRetryTimeIsWaitedOutInFull() async throws {
        let clock = TestClock()
        let until = clock.now.addingTimeInterval(15 * 60)
        let stamp = ISO8601DateFormatter().string(from: until)
        let runner = FakeRunner { _ in fail("Google API error (429 rateLimitExceeded): User-rate limit exceeded.  Retry after \(stamp)") }
        let gmail = provider(runner, clock: clock)
        await #expect(throws: MailError.self) { try await gmail.fetchInbox(limit: 50) }
        #expect(abs((gmail.state.cooldownLeft(now: clock.now) ?? 0) - 15 * 60) < 1)
        clock.advance(14 * 60)
        await #expect(throws: MailError.self) { try await gmail.fetchInbox(limit: 50) }
        #expect(runner.calls.count == 1)
        #expect(GmailGogProvider.retryAfter(fail("Retry after 2026-11-28T07:22:13.859Z")) != nil)
        #expect(GmailGogProvider.retryAfter(fail("rate limited")) == nil)
    }

    @Test func rateLimitWordsAreRecognisedButSignInTroubleIsNot() {
        #expect(GmailGogProvider.isRateLimit(fail("googleapi: Error 429: rateLimitExceeded")))
        #expect(GmailGogProvider.isRateLimit(fail("User-rate limit exceeded")))
        #expect(!GmailGogProvider.isRateLimit(fail("invalid_grant: token has been expired")))
    }

    @Test func searchHitsCarryAFingerprintThatChangesWithTheThread() throws {
        let a = try GmailParsing.decodeSearch(#"{"threads":[{"id":"t1","date":"d","messageCount":1,"labels":["UNREAD","INBOX"]}]}"#)
        let b = try GmailParsing.decodeSearch(#"{"threads":[{"id":"t1","date":"d","messageCount":1,"labels":["INBOX"]}]}"#)
        let bare = try GmailParsing.decodeSearch(#"{"threads":[{"id":"t1"}]}"#)
        #expect(a[0].fingerprint != b[0].fingerprint)
        #expect(bare[0].fingerprint.isEmpty)
    }

    @Test func syncStateBoundsEntryCountAndTotalBytesWithLRU() {
        func makeThread(id: String, htmlSize: Int) -> MailThread {
            let html = htmlSize > 0 ? String(repeating: "x", count: htmlSize) : nil
            let msg = MailMessage(id: "m-\(id)", threadID: id, from: MailAddress(email: "sam@example.test"),
                                  subject: "Sub \(id)", date: Date(timeIntervalSince1970: 0), bodyText: "hi", bodyHTML: html)
            return MailThread(id: id, accountID: testAccount.id, subject: "Sub \(id)", messages: [msg], isUnread: false)
        }

        // Entry cap evicts least-recently-used.
        let byEntries = GmailSyncState(entryLimit: 3, byteLimit: 1_000_000)
        for i in 1...3 { byEntries.remember(makeThread(id: "t\(i)", htmlSize: 100), fingerprint: "f\(i)") }
        // Touch t1 so t2 becomes least-recently-used.
        #expect(byEntries.cached(id: "t1", fingerprint: "f1") != nil)
        byEntries.remember(makeThread(id: "t4", htmlSize: 100), fingerprint: "f4")
        #expect(byEntries.cachedCount == 3)
        #expect(byEntries.cached(id: "t1", fingerprint: "f1") != nil)
        #expect(byEntries.cached(id: "t2", fingerprint: "f2") == nil)
        #expect(byEntries.cached(id: "t4", fingerprint: "f4") != nil)

        // Byte cap bounds total retained HTML bytes.
        let byBytes = GmailSyncState(entryLimit: 50, byteLimit: 5_000)
        for i in 1...6 { byBytes.remember(makeThread(id: "b\(i)", htmlSize: 1_500), fingerprint: "fb\(i)") }
        #expect(byBytes.cachedBytes <= 5_000)
        #expect(byBytes.cachedCount <= 3)
        #expect(byBytes.cached(id: "b6", fingerprint: "fb6") != nil)
        #expect(byBytes.cached(id: "b1", fingerprint: "fb1") == nil)

        // Oversized single thread is skipped instead of breaching the byte cap.
        byBytes.remember(makeThread(id: "huge", htmlSize: 10_000), fingerprint: "fh")
        #expect(byBytes.cached(id: "huge", fingerprint: "fh") == nil)
        #expect(byBytes.cachedBytes <= 5_000)
    }

    @Test func concurrencyGateCapsActiveSpawnsAndHandlesCancellation() async throws {
        let gate = GogConcurrencyGate(limit: 2)
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var active = 0
            private var peak = 0
            func enter() {
                lock.withLock {
                    active += 1
                    peak = max(peak, active)
                }
            }
            func leave() { lock.withLock { active -= 1 } }
            var maxObserved: Int { lock.withLock { peak } }
        }
        let counter = Counter()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try? await gate.withPermit {
                        counter.enter()
                        try await Task.sleep(nanoseconds: 15_000_000)
                        counter.leave()
                    }
                }
            }
        }
        #expect(counter.maxObserved <= 2)

        // Cancelling a waiter does not leak permits.
        let blocker1 = Task { try await gate.withPermit { try await Task.sleep(nanoseconds: 400_000_000) } }
        let blocker2 = Task { try await gate.withPermit { try await Task.sleep(nanoseconds: 400_000_000) } }
        try await Task.sleep(nanoseconds: 30_000_000)
        let waiter = Task { try await gate.withPermit { 42 } }
        try await Task.sleep(nanoseconds: 30_000_000)
        waiter.cancel()
        await #expect(throws: CancellationError.self) { _ = try await waiter.value }
        _ = try? await blocker1.value
        _ = try? await blocker2.value
        // Both permits are still available.
        let value = try await gate.withPermit { 99 }
        #expect(value == 99)
    }
}
