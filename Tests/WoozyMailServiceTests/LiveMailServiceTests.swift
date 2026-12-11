// Tests for LiveMailService with fake providers, engine and todo bridge: cache-first launch, sync errors, the brief queue, and user-only actions.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

private struct Harness {
    let clock = TestClock()
    let engine: FakeEngine
    let todo = FakeTodo()
    let store: URL

    init(store: URL = tempStore()) {
        self.store = store
        engine = FakeEngine(clock: clock)
    }

    let calendar = FakeCalendar()

    func service(_ providers: [MailProvider], pages: EventPageReading? = nil) -> LiveMailService {
        LiveMailService(providers: providers, engine: engine, todo: todo, calendar: calendar, pages: pages, storePath: store, pollInterval: 30,
                        now: { [clock] in clock.now })
    }

    /// One whole pass: mail fetched, then every brief it queued has landed.
    func pass(_ service: LiveMailService) async {
        await service.refreshNow()
        await service.waitForBriefs()
    }
}

private func first(_ stream: AsyncStream<InboxSnapshot>) async -> InboxSnapshot? {
    var iterator = stream.makeAsyncIterator()
    return await iterator.next()
}

@Suite("LiveMailService")
struct LiveMailServiceTests {

    @Test("A new launch shows the cached inbox before any fetch")
    func cacheFirstLaunch() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 5)]),
        ])
        let firstRun = harness.service([provider])
        await harness.pass(firstRun)
        let synced = await firstRun.currentSnapshot
        #expect(synced.rows.map(\.id) == ["\(personal.id)/b", "\(personal.id)/a"])
        await firstRun.stop()

        let offline = FakeProvider(personal)
        await offline.setFetchError(MailError("offline"))
        let secondRun = harness.service([offline])
        let launch = try #require(await first(secondRun.snapshots()))
        #expect(await offline.calls.isEmpty)
        #expect(launch.rows.map(\.id) == synced.rows.map(\.id))
        #expect(launch.rows.map(\.thread) == synced.rows.map(\.thread))
        #expect(launch.rows.allSatisfy { $0.brief != nil })
        #expect(launch.lastSync == synced.lastSync)
        #expect(launch.readUpTo == synced.readUpTo)
    }

    @Test("Every subscriber gets the current snapshot at once")
    func subscribersGetCurrent() async throws {
        let harness = Harness()
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        let one = try #require(await first(service.snapshots()))
        let two = try #require(await first(service.snapshots()))
        #expect(one.rows.count == 1)
        #expect(one == two)
    }

    @Test("A failing account keeps its rows, reports the error, and clears it on success")
    func failingProviderKeepsRows() async throws {
        let harness = Harness()
        let gmail = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let studio = FakeProvider(freelance, [thread("s", account: freelance, [message("s1", thread: "s", at: 2)])])
        let service = harness.service([gmail, studio])
        await harness.pass(service)
        let firstSync = try #require(await service.currentSnapshot.lastSync)
        #expect(await service.currentSnapshot.rows.count == 2)

        harness.clock.advance(60)
        await gmail.setFetchError(MailError("Token expired"))
        await harness.pass(service)
        var snapshot = await service.currentSnapshot
        #expect(snapshot.rows.count == 2)
        #expect(snapshot.rows.contains { $0.id == "\(personal.id)/a" })
        #expect(snapshot.accountErrors[personal.id] == "Token expired")
        #expect(snapshot.accountErrors[freelance.id] == nil)
        #expect(snapshot.lastSync == firstSync)

        harness.clock.advance(60)
        await gmail.setFetchError(nil)
        await harness.pass(service)
        snapshot = await service.currentSnapshot
        #expect(snapshot.accountErrors.isEmpty)
        #expect(snapshot.lastSync == harness.clock.now)
    }

    @Test("lastSync stays nil until every account has fetched once")
    func lastSyncNeedsEveryone() async {
        let harness = Harness()
        let broken = FakeProvider(freelance)
        await broken.setFetchError(MailError("no network"))
        let service = harness.service([FakeProvider(personal), broken])
        await harness.pass(service)
        #expect(await service.currentSnapshot.lastSync == nil)
        #expect(await service.currentSnapshot.accountErrors[freelance.id] == "no network")
    }

    @Test("Original HTML is kept beside the thread, never inside a snapshot, and dropped once the mail leaves the inbox")
    func originalHTMLIsKeptApart() async {
        let harness = Harness()
        var designed = message("n1", thread: "news", from: "news@shop.com", at: 3)
        designed.bodyHTML = "<table><tr><td>Sale</td></tr></table>"
        let provider = FakeProvider(personal, [
            thread("news", [designed], bulk: true),
            thread("plain", [message("p1", thread: "plain", at: 2)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)
        let key = "\(personal.id)/news"
        #expect(await service.bodyHTML(threadKey: key, messageID: "n1") == "<table><tr><td>Sale</td></tr></table>")
        #expect(await service.bodyHTML(threadKey: "\(personal.id)/plain", messageID: "p1") == nil)
        #expect(await service.currentSnapshot.rows.allSatisfy { $0.thread.messages.allSatisfy { $0.bodyHTML == nil } })
        // A second service on the same cache still has it.
        #expect(await harness.service([provider]).bodyHTML(threadKey: key, messageID: "n1") != nil)
        await provider.setInbox([thread("plain", [message("p1", thread: "plain", at: 2)])])
        await harness.pass(service)
        #expect(await service.bodyHTML(threadKey: key, messageID: "n1") == nil)
    }

    @Test("Threads no longer returned leave the inbox but stay cached")
    func droppedThreadsLeaveInbox() async {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 2)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)
        await provider.setInbox([thread("b", [message("b1", thread: "b", at: 2)])])
        await harness.pass(service)
        #expect(await service.currentSnapshot.rows.map(\.thread.id) == ["b"])
        let briefCalls = await harness.engine.briefCalls
        #expect(briefCalls.sorted() == ["a1", "b1"])
    }

    @Test("Briefs are asked for eligible threads only, once per message, and again for a new incoming message")
    func briefEligibility() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("ask", [message("ask1", thread: "ask", at: 10)]),
            thread("bulk", [message("bulk1", thread: "bulk", from: "noreply@shop.com", at: 9)], bulk: true),
            thread("replied", [message("r1", thread: "replied", at: 8), message("r2", thread: "replied", at: 8.5, mine: true)]),
            thread("mine", [message("m1", thread: "mine", at: 7, mine: true)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)
        #expect(await harness.engine.briefCalls == ["ask1"])

        await harness.pass(service)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls == ["ask1"])

        var snapshot = await service.currentSnapshot
        let askRow = try #require(snapshot.rows.first { $0.thread.id == "ask" })
        #expect(askRow.brief?.messageID == "ask1")
        #expect(snapshot.rows.filter { $0.thread.id != "ask" }.allSatisfy { $0.brief == nil })
        #expect(snapshot.readUpTo == askRow.brief?.generatedAt)

        // A new incoming message makes the old brief stale: the row hides it and Claude reads the thread again.
        await provider.setInbox([
            thread("ask", [message("ask1", thread: "ask", at: 10), message("ask2", thread: "ask", at: 20, body: "Also the caption?")]),
        ])
        await service.refreshNow()
        snapshot = await service.currentSnapshot
        #expect(snapshot.rows.first?.brief == nil)
        await service.waitForBriefs()
        #expect(await harness.engine.briefCalls == ["ask1", "ask2"])
        #expect(await service.currentSnapshot.rows.first?.brief?.messageID == "ask2")
    }

    @Test("Signed out Claude means no brief calls, and the snapshot says so")
    func signedOutSkipsBriefs() async throws {
        let harness = Harness()
        await harness.engine.setStatus(.signedOut(fix: "claude auth login"))
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        await harness.pass(service)
        let snapshot = await service.currentSnapshot
        #expect(await harness.engine.briefCalls.isEmpty)
        #expect(snapshot.engine == .signedOut(fix: "claude auth login"))
        #expect(snapshot.rows.count == 1)
        #expect(snapshot.readUpTo == nil)

        // The next launch states the same thing before it has checked again.
        let relaunch = harness.service([provider])
        #expect(try #require(await first(relaunch.snapshots())).engine == .signedOut(fix: "claude auth login"))

        await harness.engine.setStatus(.ready)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls == ["a1"])
        #expect(await service.currentSnapshot.engine == .ready)
    }

    @Test("At most two briefs run at once, newest first, and each one is published as it lands")
    func briefConcurrencyAndOrder() async throws {
        let harness = Harness()
        await harness.engine.setGated(true)
        let provider = FakeProvider(personal, (1...5).map { index in
            thread("t\(index)", [message("m\(index)", thread: "t\(index)", at: Double(index))])
        })
        let service = harness.service([provider])

        // refreshNow returns once mail is in, without waiting for Claude.
        await service.refreshNow()
        #expect(await service.currentSnapshot.rows.count == 5)
        #expect(await eventually { await harness.engine.waiting == 2 })
        // The two newest start together; which reaches the engine first is up to the scheduler.
        #expect(Set(await harness.engine.briefCalls) == ["m5", "m4"])

        await harness.engine.releaseOne()
        #expect(await eventually { await service.currentSnapshot.rows.contains { $0.brief != nil } })
        // One brief has landed and is on screen while the other is still with Claude.
        #expect(await service.currentSnapshot.rows.filter { $0.brief != nil }.map(\.thread.id).allSatisfy { ["t5", "t4"].contains($0) })
        #expect(await service.currentSnapshot.rows.filter { $0.brief != nil }.count == 1)
        #expect(await eventually { await harness.engine.waiting == 2 })

        await harness.engine.setGated(false)
        await harness.engine.releaseAll()
        await service.waitForBriefs()
        #expect(await harness.engine.maxInFlight == 2)
        let calls = await harness.engine.briefCalls
        #expect(calls.count == 5)
        #expect(Set(calls.prefix(2)) == ["m5", "m4"])
        #expect(Set(calls) == ["m5", "m4", "m3", "m2", "m1"])
        #expect(await service.currentSnapshot.rows.allSatisfy { $0.brief != nil })
    }

    @Test("A pass asks for at most 30 briefs")
    func briefCapPerPass() async {
        let harness = Harness()
        let provider = FakeProvider(personal, (1...45).map { index in
            thread("t\(index)", [message("m\(index)", thread: "t\(index)", at: Double(index))])
        })
        let service = harness.service([provider])
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 30)
        #expect(Set(await harness.engine.briefCalls) == Set((16...45).map { "m\($0)" }), "the 30 newest")
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 45)
    }

    @Test("A failed brief waits out a growing backoff before it is tried again")
    func failedBriefBacksOff() async {
        let harness = Harness()
        await harness.engine.setFailing(["a1"])
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        #expect(await harness.engine.briefCalls == ["a1"])

        harness.clock.advance(30)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 1)

        harness.clock.advance(LiveMailService.firstBriefBackoff)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 2)

        harness.clock.advance(LiveMailService.firstBriefBackoff + 1)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 2, "the second wait is twice as long")

        await harness.engine.setFailing([])
        harness.clock.advance(LiveMailService.firstBriefBackoff * 2)
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.count == 3)
        #expect(await service.currentSnapshot.rows.first?.brief != nil)
        #expect(LiveMailService.backoff(attempts: 30) == LiveMailService.maxBriefBackoff)
    }

    @Test("Send calls the provider once and the row shows replied after the refetch")
    func sendOnceThenReplied() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        let key = "\(personal.id)/a"

        try await service.send(OutgoingReply(threadKey: key, body: "Hi Nadia,\n\nYes, Friday works.\n\nCheers,\nAlex C"))
        #expect(await provider.count("sendReply") == 1)
        #expect(await provider.count("fetchThread") == 1)
        let row = try #require(await service.currentSnapshot.rows.first { $0.id == key })
        #expect(row.thread.isReplied)
        #expect(row.thread.messages.last?.id == "sent-1")

        // A replied thread is not briefed again, and later passes never send.
        await harness.pass(service)
        #expect(await provider.count("sendReply") == 1)
        #expect(await harness.engine.briefCalls == ["a1"])
    }

    @Test("A fetch that began before a send or archive does not undo it when it lands")
    func staleFetchKeepsUserEdits() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 2)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)

        await provider.setFetchGated(true)
        let pass = Task { await service.refreshNow() }
        #expect(await eventually { await provider.fetchesWaiting == 1 })
        try await service.send(OutgoingReply(threadKey: "\(personal.id)/a", body: "Yes, Friday works."))
        try await service.archive(threadKey: "\(personal.id)/b")
        await provider.setFetchGated(false)
        await provider.releaseFetches()
        await pass.value

        let rows = await service.currentSnapshot.rows
        #expect(rows.map(\.thread.id) == ["a"])
        #expect(rows.first?.thread.isReplied == true)
        #expect(await provider.count("sendReply") == 1)

        // The next fetch is newer than both edits and is taken as it is.
        await harness.pass(service)
        #expect(await service.currentSnapshot.rows.map(\.thread.id) == ["a"])
        #expect(await service.currentSnapshot.rows.first?.thread.isReplied == true)
    }

    @Test("A failed send throws a clear message and is never retried")
    func failedSendNotRetried() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        await provider.setSendError(MailError("Gmail said no."))
        let service = harness.service([provider])
        await harness.pass(service)

        // A refusal comes through as "not sent" with the provider's own words; the app adds the rest.
        await #expect(throws: SendFailure.notSent("Gmail said no.")) {
            try await service.send(OutgoingReply(threadKey: "\(personal.id)/a", body: "Yes"))
        }
        await harness.pass(service)
        await harness.pass(service)
        #expect(await provider.count("sendReply") == 1)
        #expect(await service.currentSnapshot.rows.first?.thread.isReplied == false)
    }

    @Test("When the refetch after a send fails, the row still shows replied and send does not throw")
    func sendSurvivesRefetchFailure() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        await provider.setFetchThreadError(MailError("timeout"))
        try await service.send(OutgoingReply(threadKey: "\(personal.id)/a", body: "Yes, Friday works."))
        #expect(await provider.count("sendReply") == 1)
        #expect(await service.currentSnapshot.rows.first?.thread.isReplied == true)
    }

    @Test("Make task stores the link with the deadline as due date and publishes it; Mark done completes it")
    func makeTaskStoresLink() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        let key = "\(personal.id)/a"
        let deadline = BriefDeadline(date: "2027-01-15", quote: "by Friday")

        let link = try await service.makeTask(threadKey: key, task: NewTask(title: "Send Nadia the posts", project: "Juniper",
                                                                            priority: .high, deadline: deadline))
        #expect(await harness.todo.added.count == 1)
        #expect(link.taskID == 101)
        #expect(link.title == "Send Nadia the posts")
        #expect(link.project == "Juniper")
        #expect(link.dueDate == "2027-01-15")
        #expect(link.done == false)
        #expect(await service.currentSnapshot.rows.first { $0.id == key }?.link == link)

        // The link survives a relaunch, because it lives in the cache.
        let relaunch = harness.service([provider])
        #expect(try #require(await first(relaunch.snapshots())).rows.first?.link == link)

        try await service.completeTask(threadKey: key)
        #expect(await harness.todo.completed == [101])
        #expect(await service.currentSnapshot.rows.first?.link?.done == true)
        try await service.completeTask(threadKey: key)
        #expect(await harness.todo.completed == [101], "a done link is not completed twice")
    }

    @Test("A task without a deadline gets no due date")
    func taskWithoutDeadline() async throws {
        let harness = Harness()
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        let link = try await service.makeTask(threadKey: "\(personal.id)/a", task: NewTask(title: "Reply to Nadia"))
        #expect(link.dueDate == nil)
    }

    @Test("Archive removes the row; mark read updates it locally even when the provider fails")
    func archiveAndMarkRead() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 2)]),
        ])
        await provider.setMarkReadError(MailError("offline"))
        let service = harness.service([provider])
        await harness.pass(service)

        await service.markRead(threadKey: "\(personal.id)/b")
        #expect(await provider.count("markRead") == 1)
        #expect(await service.currentSnapshot.rows.first { $0.thread.id == "b" }?.thread.isUnread == false)

        try await service.archive(threadKey: "\(personal.id)/a")
        #expect(await provider.count("archive") == 1)
        #expect(await service.currentSnapshot.rows.map(\.thread.id) == ["b"])
    }

    @Test("Draft passes the stored thread, its current brief and Alex's voice, and stores nothing")
    func draftUsesBrief() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        let before = await service.currentSnapshot

        let text = try await service.draft(threadKey: "\(personal.id)/a", direction: "Yes, Friday works")
        #expect(text.contains("Yes, Friday works"))
        let call = try #require(await harness.engine.draftCalls.first)
        #expect(call.threadKey == "\(personal.id)/a")
        #expect(call.brief?.messageID == "a1")
        #expect(call.voice == .sample)
        #expect(await service.currentSnapshot == before)
        #expect(await provider.count("sendReply") == 0)
        #expect(await service.projects() == ["Juniper", "Fernhill"])
    }

    @Test("Sync passes and briefs on their own never send, archive, mark read or touch tasks")
    func syncNeverActs() async {
        let harness = Harness()
        let gmail = FakeProvider(personal, (1...6).map { index in
            thread("t\(index)", [message("m\(index)", thread: "t\(index)", at: Double(index))])
        })
        let studio = FakeProvider(freelance, [thread("s", account: freelance, [message("s1", thread: "s", at: 3)])])
        let service = harness.service([gmail, studio])

        await service.start()
        await service.waitForBriefs()
        for round in 0..<4 {
            harness.clock.advance(600)
            await gmail.setInbox((1...(6 + round)).map { index in
                thread("t\(index)", [message("m\(index)", thread: "t\(index)", at: Double(index))])
            })
            await harness.pass(service)
        }
        await service.stop()

        #expect(await harness.engine.briefCalls.count == 10)
        #expect(await service.currentSnapshot.rows.allSatisfy { $0.brief?.task.title == "Send Nadia the posts" })
        #expect(await gmail.actionCalls.isEmpty)
        #expect(await studio.actionCalls.isEmpty)
        #expect(await gmail.count("fetchThread") == 0)
        #expect(await harness.todo.added.isEmpty)
        #expect(await harness.todo.completed.isEmpty)
        #expect(await harness.engine.draftCalls.isEmpty)
    }

    @Test("start polls on its own and stop ends it")
    func startAndStop() async {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = LiveMailService(providers: [provider], engine: harness.engine, todo: harness.todo,
                                      storePath: harness.store, pollInterval: 1, now: { [clock = harness.clock] in clock.now })
        await service.start()
        await service.start()
        #expect(await eventually { await provider.count("fetchInbox") >= 1 })
        await service.stop()
        let afterStop = await provider.count("fetchInbox")
        try? await Task.sleep(nanoseconds: 1_300_000_000)
        #expect(await provider.count("fetchInbox") == afterStop)
    }

    @Test("A second send on a thread while the first is still out is refused")
    func secondSendMidSendIsRefused() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        let key = "\(personal.id)/a"
        await provider.setSendGated(true)
        let first = Task { try await service.send(OutgoingReply(threadKey: key, body: "Yes, Friday works.")) }
        #expect(await eventually { await provider.sendsWaiting == 1 })
        await #expect(throws: MailError("That reply is still sending.")) {
            try await service.send(OutgoingReply(threadKey: key, body: "Yes, Friday works."))
        }
        #expect(await provider.count("sendReply") == 1)
        await provider.releaseSends()
        try await first.value

        // Once the first has returned (sent or failed), sending on the thread works again.
        await provider.setSendGated(false)
        await provider.setSendError(MailError("boom"))
        await #expect(throws: SendFailure.notSent("boom")) { try await service.send(OutgoingReply(threadKey: key, body: "Again")) }
        await provider.setSendError(nil)
        try await service.send(OutgoingReply(threadKey: key, body: "Again"))
        #expect(await provider.count("sendReply") == 3)
    }

    @Test("A thread that can't be read keeps its cached row and the sync is shown as failed")
    func unreadableThreadStaysAndIsStated() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 5)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)
        let synced = await service.currentSnapshot
        #expect(synced.rows.count == 2)
        let syncedAt = try #require(synced.lastSync)

        harness.clock.advance(600)
        await provider.setInbox([
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 5)]),
            thread("c", [message("c1", thread: "c", at: 9)]),
        ])
        await provider.setUnreadable(["b"])
        await harness.pass(service)
        let partial = await service.currentSnapshot
        #expect(Set(partial.rows.map(\.thread.id)) == ["a", "b", "c"], "b is not mistaken for archived, and new mail still lands")
        #expect(partial.accountErrors[personal.id]?.contains("Couldn't read 1") == true)
        #expect(partial.lastSync == syncedAt, "a partial sync is not passed off as current")

        await provider.setUnreadable([])
        await harness.pass(service)
        #expect(await service.currentSnapshot.accountErrors[personal.id] == nil)
    }

    @Test("A store path that cannot be opened falls back to memory and says why")
    func unusableStorePath() async {
        let blocker = tempStore().deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: blocker.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: PortablePath.fileSystemPath(for: blocker), contents: Data("not a folder".utf8))
        let harness = Harness(store: blocker.appendingPathComponent("mail.db"))
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        #expect(service.storeProblem != nil)
        await harness.pass(service)
        #expect(await service.currentSnapshot.rows.count == 1)
    }

    @Test("Undo after Make task hands Woozy Todo its own change id and drops the link")
    func undoTaskReversesTheChange() async throws {
        let harness = Harness()
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        let key = "\(personal.id)/a"
        let link = try await service.makeTask(threadKey: key, task: NewTask(title: "Send Nadia the posts"))
        #expect(link.changeID == "change-101")
        try await service.undoTask(threadKey: key)
        #expect(await harness.todo.undone == ["change-101"])
        #expect(await service.currentSnapshot.rows.first?.link == nil)
    }

    @Test("Add to calendar writes one event to the email's own Google account, links it, and Undo removes that event only")
    func addEventLinksAndUndoRemoves() async throws {
        let harness = Harness()
        let service = harness.service([FakeProvider(freelance, [thread("a", account: freelance, [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        let key = "\(freelance.id)/a"
        let event = BriefEvent(title: "Site walk", date: "2027-01-19", time: "10:30", place: "Marrickville centre", quote: "Tuesday 19 January at 10:30am")

        let link = try await service.addEvent(threadKey: key, event: event)
        let again = try await service.addEvent(threadKey: key, event: event)
        #expect(again == link, "a second click returns the first event")
        let added = await harness.calendar.added
        #expect(added.count == 1)
        #expect(added.first?.accountEmail == freelance.email)
        #expect(added.first?.notes.contains("From an email from Nadia") == true)
        #expect(await service.currentSnapshot.rows.first?.event == link)

        // The link survives a relaunch, because it lives in the cache.
        let relaunch = harness.service([FakeProvider(freelance, [])])
        #expect(try #require(await first(relaunch.snapshots())).rows.first?.event == link)

        try await service.removeEvent(threadKey: key)
        #expect(await harness.calendar.removed == [link.created])
        #expect(await service.currentSnapshot.rows.first?.event == nil)
    }

    @Test("Only a link the email really offers as an event page can be fetched, and a page's own event wins over the model")
    func readEventPageOnlyFetchesOfferedLinks() async throws {
        let harness = Harness()
        let offered = URL(string: "https://www.eventbrite.com/e/welcome-123")!
        let body = "Come along: [Register for the welcome night](\(offered.absoluteString)). Or [unsubscribe](https://news.example/unsubscribe?u=1)."
        let stated = BriefEvent(title: "Welcome night", date: "2027-01-21", time: "18:00", quote: "Thursday 21 January 2027, 6:00 pm", source: offered)
        let pages = FakePages(EventPage(url: offered, event: stated, title: "Welcome night", text: "Welcome night"))
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1, body: body)])])], pages: pages)
        await harness.pass(service)
        let key = "\(personal.id)/a"

        await #expect(throws: MailError.self) {
            _ = try await service.readEventPage(threadKey: key, url: URL(string: "https://news.example/unsubscribe?u=1")!)
        }
        await #expect(throws: MailError.self) {
            _ = try await service.readEventPage(threadKey: key, url: URL(string: "https://elsewhere.example/event")!)
        }
        #expect(await pages.asked.isEmpty, "nothing was fetched for a link the email does not offer")

        #expect(try await service.readEventPage(threadKey: key, url: offered) == stated)
        #expect(await pages.asked == [offered])
        #expect(await harness.calendar.added.isEmpty, "reading a page adds nothing to the calendar")
    }

    @Test("Opening a receipt or newsletter reads it once; the queue never reads it on its own")
    func readNowBriefsWhatTheQueueSkips() async throws {
        let harness = Harness()
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)], bulk: true)])])
        await harness.pass(service)
        #expect(await harness.engine.briefCalls.isEmpty, "bulk mail is not read ahead of time")
        let key = "\(personal.id)/a"
        await service.readNow(threadKey: key)
        await service.readNow(threadKey: key)
        #expect(await harness.engine.briefCalls == ["a1"], "read once, on opening")
        #expect(await service.currentSnapshot.rows.first?.brief?.messageID == "a1")
    }

    @Test("Add to calendar on an email with only a due day offers that day as an all-day entry named after the task, and adds nothing itself")
    func findEventFallsBackToTheDueDay() async throws {
        let harness = Harness()
        // Back to the due day itself (15 January): a due day already past is never offered.
        harness.clock.advance(-24 * 3600)
        let service = harness.service([FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])])
        await harness.pass(service)
        let found = try await service.findEvent(threadKey: "\(personal.id)/a")
        #expect(found?.title == "Send Nadia the posts")
        #expect(found?.date == "2027-01-15")
        #expect(found?.time == nil)
        #expect(await harness.calendar.added.isEmpty)

        harness.clock.advance(48 * 3600)
        #expect(try await service.findEvent(threadKey: "\(personal.id)/a") == nil, "a due day already past is not put in the calendar")
    }

    @Test("Archived mail stays in the cache with its brief, and Move to inbox puts it back")
    func archivedListAndUnarchive() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [
            thread("a", [message("a1", thread: "a", at: 1)]),
            thread("b", [message("b1", thread: "b", at: 2)]),
        ])
        let service = harness.service([provider])
        await harness.pass(service)
        let key = "\(personal.id)/a"
        #expect(await service.archived().isEmpty)
        try await service.archive(threadKey: key)
        let kept = await service.archived()
        #expect(kept.map(\.id) == [key])
        #expect(kept.first?.brief != nil, "what was known about it is kept")
        #expect(await service.currentSnapshot.rows.map(\.id) == ["\(personal.id)/b"])

        try await service.unarchive(threadKey: key)
        #expect(await provider.count("unarchive") == 1)
        #expect(await service.archived().isEmpty)
        #expect(await service.currentSnapshot.rows.count == 2)
    }

    @Test("A new email goes out once through the chosen account, and an incomplete one is refused before anything is sent")
    func sendNewChecksAndSendsOnce() async throws {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = harness.service([provider])
        await harness.pass(service)
        await #expect(throws: MailError.self) { try await service.sendNew(OutgoingEmail(accountID: personal.id, to: [], subject: "Hi", body: "Hello")) }
        await #expect(throws: MailError.self) { try await service.sendNew(OutgoingEmail(accountID: personal.id, to: ["x@y.example"], subject: " ", body: "Hello")) }
        await #expect(throws: MailError.self) { try await service.sendNew(OutgoingEmail(accountID: "nobody", to: ["x@y.example"], subject: "Hi", body: "Hello")) }
        #expect(await provider.count("sendNew") == 0)

        try await service.sendNew(OutgoingEmail(accountID: personal.id, to: ["x@y.example"], cc: ["z@y.example"], subject: "Hi", body: "Hello"))
        let sent = await provider.sentNew
        #expect(sent.count == 1)
        #expect(sent.first?.to == ["x@y.example"])
        #expect(sent.first?.cc == ["z@y.example"])
        #expect(await service.accounts().map(\.id) == [personal.id])
        #expect(await service.contacts().map(\.email) == ["nadia@example.com"], "people who have written are offered for To")
    }

    @Test("Cross-thread history, sent-mail voice samples, and rebriefInbox work end to end")
    func crossThreadHistoryVoiceSamplesAndRebrief() async throws {
        let harness = Harness()
        let priorSentBody = "Hey Nadia,\r\n\r\n\r\nSounds great — I'll send the updated deck over by Thursday afternoon.\r\n\r\nCheers,\r\nAlex"
        let priorThread = MailThread(
            id: "prior",
            accountID: personal.id,
            subject: "Q4 Deck",
            messages: [
                MailMessage(id: "p1", threadID: "prior", from: MailAddress(name: "Nadia", email: "NADIA@example.com"),
                            to: [MailAddress(email: personal.email)], subject: "Q4 Deck",
                            date: base.addingTimeInterval(10), bodyText: "Line one\r\nLine two", snippet: "Line one\r\nLine two", isFromMe: false),
                MailMessage(id: "p2", threadID: "prior", from: MailAddress(name: "Alex", email: personal.email),
                            to: [MailAddress(email: "nadia@example.com")], subject: "Re: Q4 Deck",
                            date: base.addingTimeInterval(20), bodyText: priorSentBody, isFromMe: true),
            ]
        )
        let forwardedSent = MailThread(
            id: "fwd",
            accountID: personal.id,
            subject: "Fwd: Notes",
            messages: [
                MailMessage(id: "f1", threadID: "fwd", from: MailAddress(name: "Alex", email: personal.email),
                            to: [MailAddress(email: "sam@example.com")], subject: "Fwd: Notes",
                            date: base.addingTimeInterval(25),
                            bodyText: "Sharing this along for review:\n---------- Forwarded message ---------\nDetails here.",
                            isFromMe: true),
            ]
        )
        let currentThread = MailThread(
            id: "current",
            accountID: personal.id,
            subject: "Friday Follow-up",
            messages: [
                MailMessage(id: "c1", threadID: "current", from: MailAddress(name: "Nadia", email: "nadia@example.com"),
                            to: [MailAddress(email: personal.email)], subject: "Friday Follow-up",
                            date: base.addingTimeInterval(60), bodyText: "Still good for Friday?", isFromMe: false),
            ]
        )
        let provider = FakeProvider(personal, [currentThread, priorThread, forwardedSent])
        let service = harness.service([provider])
        await harness.pass(service)

        _ = try await service.draft(threadKey: "\(personal.id)/current", direction: "Confirm Friday")
        let ctx = try #require(await harness.engine.draftContexts.last)
        #expect(ctx.history.count == 1)
        #expect(ctx.history[0].contains("Q4 Deck"))
        #expect(!ctx.history[0].contains("\r"))
        #expect(ctx.voiceSamples.count == 1)
        #expect(ctx.voiceSamples[0].contains("updated deck"))
        #expect(!ctx.voiceSamples[0].contains("\r"))
        #expect(!ctx.voiceSamples[0].contains("\n\n\n"))

        // rebriefInbox clears inbox briefs and rescans inbox threads immediately.
        let callsBefore = await harness.engine.briefCalls.count
        await service.rebriefInbox()
        await service.waitForBriefs()
        let callsAfter = await harness.engine.briefCalls.count
        #expect(callsAfter > callsBefore)
        #expect(await service.currentSnapshot.rows.first { $0.thread.id == "current" }?.brief != nil)
    }
}

@Suite("LiveMailService's poll interval")
struct PollIntervalTests {
    @Test("A new interval is taken while running, with no extra pass, and the next pass comes on the new time")
    func aNewIntervalAppliesWithoutARelaunch() async {
        let harness = Harness()
        let provider = FakeProvider(personal, [thread("a", [message("a1", thread: "a", at: 1)])])
        let service = LiveMailService(providers: [provider], engine: harness.engine, todo: harness.todo,
                                      storePath: harness.store, pollInterval: 3600, now: { [clock = harness.clock] in clock.now })
        #expect(await service.pollInterval == 3600)
        await service.start()
        #expect(await eventually { await provider.count("fetchInbox") == 1 })
        await service.setPollInterval(1)
        #expect(await service.pollInterval == 1)
        #expect(await provider.count("fetchInbox") == 1, "changing the time is no pass of its own")
        // An hour's wait was under way; the next pass comes a second from the change.
        #expect(await eventually { await provider.count("fetchInbox") >= 2 })
        await service.stop()
    }

    @Test("Stopped, a new interval is kept for the next start and nothing is fetched")
    func stoppedItIsKept() async {
        let harness = Harness()
        let provider = FakeProvider(personal, [])
        let service = harness.service([provider])
        await service.setPollInterval(900)
        await service.setPollInterval(0.2)
        #expect(await service.pollInterval == 1, "under a second reads as one")
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(await provider.count("fetchInbox") == 0)
    }
}
