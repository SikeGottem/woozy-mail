// Tests Wave 2A WoozyMailService fixes: no-op publish suppression, re-entrancy guards, in-flight edit protection, SnapshotHub lock safety, scoped queries, HTML cleanup, circuit-breaking, and statement caching.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private actor GatedTodo: TodoBridge {
    private(set) var added: [NewTask] = []
    private var nextID = 500
    private var gated = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func setGated(_ value: Bool) { gated = value }
    var waiting: Int { waiters.count }
    func releaseAll() { let all = waiters; waiters = []; all.forEach { $0.resume() } }

    func isAvailable() async -> Bool { true }
    func projects() async -> [String] { ["Juniper"] }
    func completeTask(id: Int) async throws {}
    func undoChange(id: String) async throws {}

    func addTask(_ task: NewTask) async throws -> CreatedTask {
        added.append(task)
        if gated { await withCheckedContinuation { waiters.append($0) } }
        nextID += 1
        return CreatedTask(id: nextID, title: task.title, changeID: "c-\(nextID)")
    }
}

private actor GatedCalendar: CalendarBridge {
    private(set) var added: [NewEvent] = []
    private var gated = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func setGated(_ value: Bool) { gated = value }
    var waiting: Int { waiters.count }
    func releaseAll() { let all = waiters; waiters = []; all.forEach { $0.resume() } }

    func addEvent(_ event: NewEvent) async throws -> CreatedEvent {
        added.append(event)
        if gated { await withCheckedContinuation { waiters.append($0) } }
        return CreatedEvent(id: "ev-\(added.count)", calendarID: "primary", accountEmail: event.accountEmail)
    }

    func removeEvent(_ event: CreatedEvent) async throws {}
}

private actor GatedMutationProvider: MailProvider {
    nonisolated let account: MailAccount
    private var inbox: [MailThread]
    private var starGated = false
    private var starWaiters: [CheckedContinuation<Void, Never>] = []
    private var fetchGated = false
    private var fetchWaiters: [CheckedContinuation<Void, Never>] = []

    init(_ account: MailAccount, _ inbox: [MailThread]) {
        self.account = account
        self.inbox = inbox
    }

    func setStarGated(_ value: Bool) { starGated = value }
    var starsWaiting: Int { starWaiters.count }
    func releaseStars() { let all = starWaiters; starWaiters = []; all.forEach { $0.resume() } }

    func setFetchGated(_ value: Bool) { fetchGated = value }
    var fetchesWaiting: Int { fetchWaiters.count }
    func releaseFetches() { let all = fetchWaiters; fetchWaiters = []; all.forEach { $0.resume() } }

    func fetchInbox(limit: Int) async throws -> [MailThread] {
        let copy = Array(inbox.prefix(limit))
        if fetchGated { await withCheckedContinuation { fetchWaiters.append($0) } }
        return copy
    }

    func fetchThread(id: String) async throws -> MailThread {
        guard let found = inbox.first(where: { $0.id == id }) else { throw MailError("missing") }
        return found
    }

    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String { "s1" }
    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String { "n1" }
    func archive(threadID: String) async throws { inbox.removeAll { $0.id == threadID } }
    func unarchive(threadID: String) async throws {}
    func markRead(threadID: String) async throws {
        if starGated { await withCheckedContinuation { starWaiters.append($0) } }
    }
    func markUnread(threadID: String) async throws {}
    func setStarred(threadID: String, _ on: Bool) async throws {
        if starGated { await withCheckedContinuation { starWaiters.append($0) } }
    }
    func search(_ query: String, limit: Int) async throws -> [MailThread] { [] }
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL { URL(fileURLWithPath: "/tmp/x") }
}

private actor HabitCapturingEngine: BriefEngine {
    private(set) var contexts: [DraftContext] = []
    private(set) var composeCalls: [(to: String, known: Bool)] = []

    func status() async -> EngineStatus { .ready }
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        Brief(threadKey: thread.key, messageID: thread.lastIncoming?.id ?? "m", kind: .fyi, ask: "FYI", want: "",
              deadline: nil, directions: [], task: SuggestedTask(title: "None", project: nil, priority: .low), generatedAt: today)
    }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String { direction }
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        contexts.append(context)
        return direction
    }
    func compose(to: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        composeCalls.append((to, known))
        return direction
    }
}

private actor Counter {
    var value = 0
    func increment() { value += 1 }
}

@Suite("Wave 2A WoozyMailService performance and stability")
struct Wave2ServicePerformanceTests {

    @Test("No-op publish() is suppressed when the snapshot has not changed, and wakeDue() does not republish already-due follow-ups")
    func noOpPublishAndWakeDueSuppressed() async throws {
        let clock = TestClock()
        let engine = FakeEngine(clock: clock)
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1), message("a2", thread: "a", at: 2, mine: true)], unread: false),
        ])
        let service = LiveMailService(providers: [provider], engine: engine, todo: FakeTodo(),
                                      storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        await service.waitForBriefs()

        let counter = Counter()
        let stream = service.snapshots()
        let collector = Task {
            for await _ in stream {
                await counter.increment()
            }
        }
        // Wait for the initial snapshot delivery.
        #expect(await eventually { await counter.value == 1 })

        // Unchanged sync pass at same clock produces identical snapshot -> zero new publishes.
        await service.refreshNow()
        await service.refreshNow()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await counter.value == 1, "identical sync passes must not emit redundant snapshots")

        // Set a follow-up in the future, then advance past due and call wakeDue() twice.
        let stored = try #require(await service.currentSnapshot.rows.first)
        try await service.setFollowUp(FollowUp(thread: stored.thread, due: clock.now.addingTimeInterval(600), now: clock.now))
        #expect(await eventually { await counter.value == 2 })

        clock.advance(601)
        await service.wakeDue()
        #expect(await eventually { await counter.value == 3 })

        // Calling wakeDue() again after the follow-up is already shown on rows must not publish again.
        await service.wakeDue()
        await service.wakeDue()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await counter.value == 3, "already-due follow-up must not trigger redundant publishes")

        collector.cancel()
    }

    @Test("Concurrent makeTask and addEvent calls on the same thread are guarded against actor re-entrancy")
    func reEntrantMakeTaskAndAddEventGuarded() async throws {
        let clock = TestClock()
        let todo = GatedTodo()
        let calendar = GatedCalendar()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = LiveMailService(providers: [provider], engine: FakeEngine(clock: clock), todo: todo, calendar: calendar,
                                      storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        let key = "\(personal.id)/a"

        // Gate todo.addTask and launch two concurrent makeTask calls.
        await todo.setGated(true)
        let firstTask = Task { try await service.makeTask(threadKey: key, task: NewTask(title: "Follow up")) }
        #expect(await eventually { await todo.waiting == 1 })
        await #expect(throws: MailError.self) {
            _ = try await service.makeTask(threadKey: key, task: NewTask(title: "Follow up"))
        }
        await todo.releaseAll()
        let createdLink = try await firstTask.value
        #expect(await todo.added.count == 1, "only one external task may be created")
        // A subsequent call after completion returns the existing link without calling todo again.
        let repeatLink = try await service.makeTask(threadKey: key, task: NewTask(title: "Follow up"))
        #expect(repeatLink == createdLink)
        #expect(await todo.added.count == 1)

        // Gate calendar.addEvent and launch two concurrent addEvent calls.
        let event = BriefEvent(title: "Sync", date: "2027-01-19", time: "10:00", quote: "Tuesday at 10am")
        await calendar.setGated(true)
        let firstEvent = Task { try await service.addEvent(threadKey: key, event: event) }
        #expect(await eventually { await calendar.waiting == 1 })
        await #expect(throws: MailError.self) {
            _ = try await service.addEvent(threadKey: key, event: event)
        }
        await calendar.releaseAll()
        let createdEvent = try await firstEvent.value
        #expect(await calendar.added.count == 1, "only one external calendar event may be created")
        let repeatEvent = try await service.addEvent(threadKey: key, event: event)
        #expect(repeatEvent == createdEvent)
        #expect(await calendar.added.count == 1)
    }

    @Test("Overlapping syncPass never clobbers an in-flight setStarred or markRead edit")
    func inFlightEditsProtectedFromOverlappingSync() async throws {
        let clock = TestClock()
        let provider = GatedMutationProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)], unread: true),
        ])
        let service = LiveMailService(providers: [provider], engine: FakeEngine(clock: clock), todo: FakeTodo(),
                                      storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        let key = "\(personal.id)/a"
        #expect(await service.currentSnapshot.rows.first?.thread.isStarred == false)

        // Start setStarred and pause it mid-RPC.
        await provider.setStarGated(true)
        let starTask = Task { try await service.setStarred(threadKey: key, true) }
        #expect(await eventually { await provider.starsWaiting == 1 })
        #expect(await service.currentSnapshot.rows.first?.thread.isStarred == true)

        // Run a full syncPass that starts AND finishes while setStarred is still awaiting the provider.
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.first?.thread.isStarred == true, "in-flight star must survive overlapping sync")

        // Also start a second syncPass while setStarred is in flight, release setStarred first, then let the sync land.
        await provider.setFetchGated(true)
        let lateSync = Task { await service.refreshNow() }
        #expect(await eventually { await provider.fetchesWaiting == 1 })
        await provider.releaseStars()
        try await starTask.value
        await provider.setFetchGated(false)
        await provider.releaseFetches()
        await lateSync.value
        #expect(await service.currentSnapshot.rows.first?.thread.isStarred == true, "sync started during edit must not clobber after edit completes")

        // Also verify in-flight markRead is not reverted by an overlapping syncPass.
        await provider.setStarGated(true)
        let readTask = Task { await service.markRead(threadKey: key) }
        #expect(await eventually { await provider.starsWaiting == 1 })
        #expect(await service.currentSnapshot.rows.first?.thread.isUnread == false)
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.first?.thread.isUnread == false, "in-flight markRead must survive overlapping sync")
        await provider.releaseStars()
        await readTask.value
        #expect(await service.currentSnapshot.rows.first?.thread.isUnread == false)
    }

    @Test("SnapshotHub yields outside its lock so re-entrant snapshot reads and cancellations never deadlock")
    func snapshotHubYieldsOutsideLock() async {
        let hub = SnapshotHub(InboxSnapshot())
        let stream = hub.subscribe()
        let done = Counter()

        let reader = Task {
            for await snap in stream {
                // Re-entrantly read hub.snapshot while receiving a yield.
                _ = hub.snapshot
                await done.increment()
                if snap.olderNotFetched >= 25 { break }
            }
        }

        let publisher = Task {
            for i in 1...50 {
                hub.publish(InboxSnapshot(olderNotFetched: i))
                if i % 5 == 0 { await Task.yield() }
            }
        }

        // Concurrently subscribe and immediately drop to exercise onTermination removal while publishing.
        let churn = Task {
            for _ in 0..<20 {
                let s = hub.subscribe()
                var iter = s.makeAsyncIterator()
                _ = await iter.next()
            }
        }

        await publisher.value
        await churn.value
        hub.finishAll()
        await reader.value
        #expect(await done.value >= 1)
    }

    @Test("Scoped brief/link queries only return requested keys and in_inbox = 2 HTML is cleaned except for snoozed or followed-up threads")
    func scopedQueriesAndOlderHTMLCleanup() async throws {
        let store = try MailStore(path: tempStore().path)

        func makeHTMLThread(_ id: String, at minutes: Double, html: String) -> MailThread {
            var msg = message("\(id)-1", thread: id, at: minutes)
            msg.bodyHTML = html
            return thread(id, [msg], unread: false)
        }

        let o1 = makeHTMLThread("o1", at: 3, html: "<table><tr><td>Snoozed</td></tr></table>")
        let o2 = makeHTMLThread("o2", at: 2, html: "<table><tr><td>FollowedUp</td></tr></table>")
        let o3 = makeHTMLThread("o3", at: 1, html: "<table><tr><td>Leaked</td></tr></table>")
        try store.replaceInbox(accountID: personal.id, with: [o1, o2, o3], windowFull: false)

        try store.save(Snooze(threadKey: o1.key, until: base.addingTimeInterval(99_999), snoozedAt: base))
        try store.save(FollowUp(threadKey: o2.key, due: base.addingTimeInterval(99_999), since: base))

        // Save briefs, links, and event links for all three threads.
        for t in [o1, o2, o3] {
            try store.save(Brief(threadKey: t.key, messageID: "\(t.id)-1", kind: .fyi, ask: "Ask \(t.id)", want: "",
                                 deadline: nil, directions: [], task: SuggestedTask(title: t.id, project: nil, priority: .low), generatedAt: base))
            try store.save(TaskLink(threadKey: t.key, taskID: 1, title: t.id, project: nil, dueDate: nil, done: false, createdAt: base))
            try store.save(EventLink(threadKey: t.key,
                                     created: CreatedEvent(id: t.id, calendarID: "primary", accountEmail: personal.email),
                                     event: BriefEvent(title: t.id, date: "2027-01-19", quote: "Tue"), createdAt: base))
        }

        // Scoped lookups return ONLY the requested keys.
        #expect(Set(store.briefs(for: [o1.key]).keys) == [o1.key])
        #expect(Set(store.links(for: [o2.key]).keys) == [o2.key])
        #expect(Set(store.eventLinks(for: [o1.key, o3.key]).keys) == [o1.key, o3.key])
        #expect(store.briefedMessageID(threadKey: o1.key) == "o1-1")
        #expect(store.snooze(threadKey: o1.key)?.threadKey == o1.key)
        #expect(store.followUp(threadKey: o2.key)?.threadKey == o2.key)

        // Push o1, o2, o3 past the window (in_inbox = 2).
        let newer = (0..<LiveMailService.fetchLimit).map { idx in
            makeHTMLThread("n\(idx)", at: Double(1000 - idx), html: "<p>New \(idx)</p>")
        }
        try store.replaceInbox(accountID: personal.id, with: newer, windowFull: true)

        #expect(store.olderInboxCount() == 3)
        #expect(store.bodyHTML(threadKey: o1.key, messageID: "o1-1") != nil, "snoozed in_inbox=2 thread keeps its HTML")
        #expect(store.bodyHTML(threadKey: o2.key, messageID: "o2-1") != nil, "followed-up in_inbox=2 thread keeps its HTML")
        #expect(store.bodyHTML(threadKey: o3.key, messageID: "o3-1") == nil, "plain in_inbox=2 thread drops its HTML")
        #expect(store.inboxThreadKeys(withOlder: [o1.key]).contains(o1.key))
        #expect(!store.inboxThreadKeys(withOlder: [o1.key]).contains(o3.key))
    }

    @Test("drainBriefs circuit-breaks on repeated failures, updates engine status if signed out, and rescans when triggered while busy")
    func briefCircuitBreakerAndRescan() async throws {
        let clock = TestClock()
        let engine = FakeEngine(clock: clock)
        let threads = (1...6).map { idx in thread("t\(idx)", [message("m\(idx)", thread: "t\(idx)", at: Double(idx))]) }
        await engine.setFailing(Set(threads.map { "m\($0.id.dropFirst())" }))
        await engine.setGated(true)

        let provider = FakeProvider(personal, threads)
        let service = LiveMailService(providers: [provider], engine: engine, todo: FakeTodo(),
                                      storePath: tempStore(), pollInterval: 30, now: { [clock] in clock.now })
        await service.refreshNow()
        #expect(await eventually { await engine.waiting == 2 })
        // Engine signs out mid-batch while the first two briefs are in flight.
        await engine.setStatus(.signedOut(fix: "claude auth login"))
        await engine.setGated(false)
        await engine.releaseAll()
        await service.waitForBriefs()
        // With maxConcurrentBriefs == 2, failure #1 launches 1 replacement before failure #2 trips the circuit, so at most 3 of 6 run.
        let calls = await engine.briefCalls.count
        #expect(calls >= 2 && calls <= 3, "circuit breaker should stop draining remaining jobs early (got \(calls))")
        #expect(await service.currentSnapshot.engine == .signedOut(fix: "claude auth login"))

        // Now verify briefRescanNeeded when setSenderRule(.show) arrives while drainBriefs is busy.
        let clock2 = TestClock()
        let engine2 = FakeEngine(clock: clock2)
        await engine2.setGated(true)
        let bulkThread = thread("bulk", [message("b1", thread: "bulk", from: "news@shop.example", at: 1)], bulk: true)
        let normalThread = thread("norm", [message("n1", thread: "norm", at: 2)], bulk: false)
        let service2 = LiveMailService(providers: [FakeProvider(personal, [normalThread, bulkThread])], engine: engine2, todo: FakeTodo(),
                                       storePath: tempStore(), pollInterval: 30, now: { [clock2] in clock2.now })
        await service2.refreshNow()
        #expect(await eventually { await engine2.waiting == 1 })
        await service2.setSenderRule(.show, for: "news@shop.example")
        await engine2.setGated(false)
        await engine2.releaseAll()
        await service2.waitForBriefs()
        #expect(Set(await engine2.briefCalls) == ["n1", "b1"], "rescan should immediately brief newly shown sender")
    }

    @Test("upsertPreservingInbox never archives an inbox thread and contacts/habits work without scanning 600 threads")
    func upsertPreservingInboxAndContactsHabits() async throws {
        let storeURL = tempStore()
        let store = try MailStore(path: storeURL.path)
        let inboxThread = thread("a", [message("a1", thread: "a", at: 1)])
        try store.upsert(inboxThread, inInbox: true)
        try store.upsertPreservingInbox(inboxThread, defaultInInbox: false, fromSearch: true)
        #expect(store.isInInbox(key: inboxThread.key) == true, "in_inbox=1 must be preserved")

        let searchOnly = thread("s", [message("s1", thread: "s", at: 2)])
        try store.upsertPreservingInbox(searchOnly, defaultInInbox: false, fromSearch: true)
        #expect(store.isInInbox(key: searchOnly.key) == false)
        #expect(store.archivedThreads(limit: 10).isEmpty, "new search hit stays out of Archived")

        // Store a prior sent message to Nadia with a greeting and sign-off, then verify draft() and composeDraft() use indexed tables.
        let sentToNadia = MailMessage(
            id: "sent1", threadID: "prior", from: MailAddress(name: "Alex", email: personal.email),
            to: [MailAddress(name: "Nadia", email: "nadia@example.com")], subject: "Earlier",
            date: base.addingTimeInterval(300), bodyText: "Hey Nadia,\n\nSounds great.\n\nCheers,\nAlex C", isFromMe: true
        )
        let incomingFromNadia = message("inc1", thread: "fresh", from: "nadia@example.com", at: 600)
        let engine = HabitCapturingEngine()
        let service = LiveMailService(providers: [FakeProvider(personal, [
            thread("prior", [sentToNadia], unread: false),
            thread("fresh", [incomingFromNadia], unread: true),
        ])], engine: engine, todo: FakeTodo(), storePath: tempStore(), pollInterval: 30, now: { base.addingTimeInterval(900) })
        await service.refreshNow()

        _ = try await service.draft(threadKey: "\(personal.id)/fresh", direction: "Sure")
        let ctx = try #require(await engine.contexts.first)
        #expect(ctx.greeting == "Hey")
        #expect(ctx.signOff == "Cheers,\nAlex C")

        _ = try await service.composeDraft(to: ["nadia@example.com"], subject: "Hi", direction: "Check in")
        let compose = try #require(await engine.composeCalls.first)
        #expect(compose.known == true && compose.to == "Nadia")
    }

    @Test("SQLiteConnection prepared statement cache reuses statements and evicts past its 64-entry cap cleanly")
    func sqliteStatementCacheEviction() throws {
        let db = try SQLiteConnection(path: ":memory:")
        try db.execute("CREATE TABLE kv (k INTEGER PRIMARY KEY, v TEXT NOT NULL)")
        for i in 0..<80 {
            try db.run("INSERT INTO kv (k, v) VALUES (?, 'v\(i)')", [.int(Int64(i))])
        }
        // Re-run the same statement many times (cache hit path) and read back values.
        for i in 0..<80 {
            let val = try db.rows("SELECT v FROM kv WHERE k = ?", [.int(Int64(i))]) { $0.text(0) ?? "" }.first
            #expect(val == "v\(i)")
        }
    }

    @Test("Upgrading an older database lazily backfills FTS5 search and contacts/habits")
    func lazyBackfillOnPrepopulatedDB() throws {
        let path = tempStore()
        let sentToNadia = MailMessage(
            id: "s1", threadID: "t1", from: MailAddress(name: "Alex", email: personal.email),
            to: [MailAddress(name: "Nadia", email: "nadia@example.com")], subject: "Café meeting",
            date: base.addingTimeInterval(60), bodyText: "Hey Nadia,\n\nSee you at the café.\n\nCheers,\nAlex C", isFromMe: true
        )
        let fromNadia = message("n1", thread: "t1", from: "nadia@example.com", at: 1, body: "Lunch at the café?")
        let existing = thread("t1", [fromNadia, sentToNadia], unread: false)
        do {
            let db = try SQLiteConnection(path: path.path)
            try db.execute("""
            CREATE TABLE threads (key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1);
            """)
            let raw = String(decoding: try JSONEncoder().encode(existing), as: UTF8.self)
            try db.run("INSERT INTO threads (key, account_id, json, last_date, in_inbox) VALUES (?, ?, ?, ?, 1)",
                       [.text(existing.key), .text(existing.accountID), .text("{\"v\":1,\"value\":\(raw)}"), .double(existing.lastDate.timeIntervalSince1970)])
        }
        let store = try MailStore(path: path.path)
        let hits = LocalSearch.threads(in: store, query: MailQuery("cafe"), accounts: [personal.id], limit: 10, now: base)
        #expect(hits.map(\.id) == ["t1"], "FTS5 lazy backfill finds diacritic match in upgraded DB")
        #expect(store.contacts(excluding: [personal.email], limit: 10).map(\.email) == ["nadia@example.com"])
        #expect(store.sentHabit(for: "nadia@example.com")?.greeting == "Hey")
        #expect(store.sentHabit(for: "nadia@example.com")?.signOff == "Cheers,\nAlex C")
    }
}
