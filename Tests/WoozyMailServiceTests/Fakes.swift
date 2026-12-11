// In-memory fakes for the service tests: a mail provider, a Claude engine and a Woozy Todo bridge that record every call, plus a movable clock.
import Foundation
import WoozyMailCore

let personal = MailAccount(email: "alex@example.com", kind: .gmail, label: "Personal", colorIndex: 0)
let freelance = MailAccount(email: "studio@example.com", kind: .gmail, label: "Freelance", colorIndex: 1)
let base = Date(timeIntervalSince1970: 1_800_000_000)

func message(_ id: String, thread: String, from: String = "nadia@example.com", at minutes: Double, mine: Bool = false,
             body: String = "Can you send the posts by Friday?") -> MailMessage {
    MailMessage(id: id, threadID: thread, from: MailAddress(name: mine ? "Alex" : "Nadia", email: mine ? personal.email : from),
                subject: "Posts", date: base.addingTimeInterval(minutes * 60), bodyText: body, isFromMe: mine)
}

func thread(_ id: String, account: MailAccount = personal, _ messages: [MailMessage], bulk: Bool = false, unread: Bool = true) -> MailThread {
    MailThread(id: id, accountID: account.id, subject: "Posts \(id)", messages: messages, isUnread: unread, isBulk: bulk)
}

/// A fresh store path under the system temp folder. Never the real ~/.woozy-mail.
func tempStore() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("woozy-mail-service-tests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("mail.db")
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ start: Date = base.addingTimeInterval(24 * 3600)) { current = start }
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock() }
}

actor FakeProvider: MailProvider {
    nonisolated let account: MailAccount
    private(set) var inbox: [MailThread]
    var fetchError: MailError?
    var sendError: MailError?
    var fetchThreadError: MailError?
    var markReadError: MailError?
    private(set) var calls: [String] = []
    private var sent = 0
    /// When true, fetchInbox takes its copy of the inbox, then waits until the test releases it, so it returns stale mail.
    var fetchGated = false
    private var fetchWaiters: [CheckedContinuation<Void, Never>] = []
    var fetchesWaiting: Int { fetchWaiters.count }
    func setFetchGated(_ value: Bool) { fetchGated = value }
    func releaseFetches() { let all = fetchWaiters; fetchWaiters = []; all.forEach { $0.resume() } }

    /// Threads fetchInbox reports as unreadable (thrown as PartialInboxFetch with the rest).
    var unreadable: Set<String> = []
    func setUnreadable(_ ids: Set<String>) { unreadable = ids }
    /// When true, sendReply waits until the test releases it, so a second send can arrive mid-send.
    var sendGated = false
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []
    var sendsWaiting: Int { sendWaiters.count }
    func setSendGated(_ value: Bool) { sendGated = value }
    func releaseSends() { let all = sendWaiters; sendWaiters = []; all.forEach { $0.resume() } }

    init(_ account: MailAccount, _ inbox: [MailThread] = []) {
        self.account = account
        self.inbox = inbox
    }

    func setInbox(_ threads: [MailThread]) { inbox = threads }
    func setFetchError(_ error: MailError?) { fetchError = error }
    func setSendError(_ error: MailError?) { sendError = error }
    func setFetchThreadError(_ error: MailError?) { fetchThreadError = error }
    func setMarkReadError(_ error: MailError?) { markReadError = error }

    func count(_ name: String) -> Int { calls.filter { $0.hasPrefix(name) }.count }
    /// Calls that change mail: the ones a sync pass must never make.
    var actionCalls: [String] {
        calls.filter { ["sendReply", "sendNew", "archive", "unarchive", "markRead", "markUnread", "setStarred"].contains(where: $0.hasPrefix) }
    }

    func fetchInbox(limit: Int) async throws -> [MailThread] {
        calls.append("fetchInbox:\(limit)")
        if let fetchError { throw fetchError }
        let copy = Array(inbox.prefix(limit))
        if fetchGated { await withCheckedContinuation { fetchWaiters.append($0) } }
        if !unreadable.isEmpty {
            throw PartialInboxFetch(threads: copy.filter { !unreadable.contains($0.id) }, failedThreadIDs: unreadable.sorted(),
                                    message: "Couldn't read \(unreadable.count) emails: timed out")
        }
        return copy
    }

    func fetchThread(id: String) async throws -> MailThread {
        calls.append("fetchThread:\(id)")
        if let fetchThreadError { throw fetchThreadError }
        guard let found = inbox.first(where: { $0.id == id }) else { throw MailError("No such thread") }
        return found
    }

    /// The reply-all choice and files of each reply, in order.
    private(set) var replyOptions: [(replyAll: Bool, attachments: [URL])] = []

    /// The message each reply said it was answering, in order.
    private(set) var answered: [String?] = []
    /// What sendReply throws, when it is not a plain MailError (a SendFailure, a timeout).
    var sendFailure: (any Error)?
    func setSendFailure(_ error: (any Error)?) { sendFailure = error }

    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        calls.append("sendReply:\(threadID)")
        replyOptions.append((replyAll, attachments))
        answered.append(answering)
        if let sendFailure { throw sendFailure }
        if let answering, let newest = inbox.first(where: { $0.id == threadID })?.lastIncoming, newest.id != answering {
            throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
        }
        if sendGated { await withCheckedContinuation { sendWaiters.append($0) } }
        if let sendError { throw sendError }
        sent += 1
        let newID = "sent-\(sent)"
        if let index = inbox.firstIndex(where: { $0.id == threadID }) {
            let last = inbox[index].lastDate
            inbox[index].messages.append(MailMessage(
                id: newID, threadID: threadID, from: MailAddress(name: "Alex", email: account.email), subject: "Re",
                date: last.addingTimeInterval(60), bodyText: body, isFromMe: true))
        }
        return newID
    }

    private var archivedAway: [MailThread] = []
    private(set) var sentNew: [(to: [String], cc: [String], subject: String, body: String)] = []
    private(set) var sentNewExtras: [(bcc: [String], attachments: [URL])] = []

    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        calls.append("sendNew")
        if let sendError { throw sendError }
        sentNew.append((to, cc, subject, body))
        sentNewExtras.append((bcc, attachments))
        return "new-\(sentNew.count)"
    }

    func archive(threadID: String) async throws {
        calls.append("archive:\(threadID)")
        archivedAway += inbox.filter { $0.id == threadID }
        inbox.removeAll { $0.id == threadID }
    }

    func unarchive(threadID: String) async throws {
        calls.append("unarchive:\(threadID)")
        inbox += archivedAway.filter { $0.id == threadID }
        archivedAway.removeAll { $0.id == threadID }
    }

    func markRead(threadID: String) async throws {
        calls.append("markRead:\(threadID)")
        if let markReadError { throw markReadError }
    }

    /// When set, markUnread and setStarred throw it.
    var changeError: MailError?
    func setChangeError(_ error: MailError?) { changeError = error }

    func markUnread(threadID: String) async throws {
        calls.append("markUnread:\(threadID)")
        if let changeError { throw changeError }
    }

    func setStarred(threadID: String, _ on: Bool) async throws {
        calls.append("setStarred:\(threadID):\(on)")
        if let changeError { throw changeError }
    }

    /// What search hands back, whatever the query.
    var searchResults: [MailThread] = []
    func setSearchResults(_ threads: [MailThread]) { searchResults = threads }

    /// When set, a progressive search hands these over as separate batches, holding every batch after the first until released.
    var searchBatches: [[MailThread]]?
    private var batchWaiters: [CheckedContinuation<Void, Never>] = []
    private var batchesReleased = false
    func setSearchBatches(_ batches: [[MailThread]]?) { searchBatches = batches; batchesReleased = false }
    func releaseBatches() { batchesReleased = true; let all = batchWaiters; batchWaiters = []; all.forEach { $0.resume() } }
    private func plan(_ query: String) -> [[MailThread]]? {
        guard let searchBatches else { return nil }
        calls.append("searchProgressively:\(query)")
        return searchBatches
    }
    private func holdBatch() async {
        if batchesReleased { return }
        await withCheckedContinuation { batchWaiters.append($0) }
    }

    nonisolated func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                if let batches = await self.plan(query) {
                    for (index, batch) in batches.enumerated() {
                        if index > 0 { await self.holdBatch() }
                        continuation.yield(batch)
                    }
                    continuation.finish()
                } else {
                    do { continuation.yield(try await self.search(query, limit: limit)); continuation.finish() } catch { continuation.finish(throwing: error) }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func search(_ query: String, limit: Int) async throws -> [MailThread] {
        calls.append("search:\(query)")
        if let fetchError { throw fetchError }
        return Array(searchResults.prefix(limit))
    }

    /// Writes a small file for each fetch, as gog would.
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        calls.append("attachment:\(messageID):\(attachmentID)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-service-tests-files", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(AttachmentNames.safe(name))
        try Data("file".utf8).write(to: file)
        return file
    }
}

actor FakeEngine: BriefEngine {
    var currentStatus: EngineStatus = .ready
    /// Message ids whose brief throws.
    var failing: Set<String> = []
    /// When true, every brief call waits until the test releases it.
    var gated = false
    private(set) var briefCalls: [String] = []
    private(set) var draftCalls: [(threadKey: String, brief: Brief?, direction: String, voice: VoiceProfile)] = []
    private(set) var draftContexts: [DraftContext] = []
    private(set) var statusCalls = 0
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let clock: TestClock

    init(clock: TestClock) { self.clock = clock }

    func setStatus(_ status: EngineStatus) { currentStatus = status }
    func setFailing(_ ids: Set<String>) { failing = ids }
    func setGated(_ value: Bool) { gated = value }
    var waiting: Int { waiters.count }
    func releaseOne() { if !waiters.isEmpty { waiters.removeFirst().resume() } }
    func releaseAll() { let all = waiters; waiters = []; all.forEach { $0.resume() } }

    func status() async -> EngineStatus {
        statusCalls += 1
        return currentStatus
    }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        let incoming = thread.lastIncoming?.id ?? "none"
        briefCalls.append(incoming)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        if gated { await withCheckedContinuation { waiters.append($0) } }
        inFlight -= 1
        if failing.contains(incoming) { throw MailError("Claude returned something that was not a brief.") }
        return Brief(threadKey: thread.key, messageID: incoming, kind: .needsYou, ask: "Nadia wants the posts by Friday",
                     want: "Send the drafts.", deadline: BriefDeadline(date: "2027-01-15", quote: "by Friday"),
                     directions: ["Yes, Friday works", "Need till Monday"],
                     task: SuggestedTask(title: "Send Nadia the posts", project: "Juniper", priority: .high), generatedAt: clock.now)
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        draftCalls.append((thread.key, brief, direction, voice))
        return "Hi Nadia,\n\n\(direction).\n\nCheers,\nAlex C"
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        draftContexts.append(context)
        return try await draft(for: thread, brief: brief, direction: direction, voice: voice)
    }
}

actor FakeTodo: TodoBridge {
    private(set) var added: [NewTask] = []
    private(set) var completed: [Int] = []
    private var nextID = 100

    func isAvailable() async -> Bool { true }

    func addTask(_ task: NewTask) async throws -> CreatedTask {
        added.append(task)
        nextID += 1
        return CreatedTask(id: nextID, title: task.title, changeID: "change-\(nextID)")
    }

    func completeTask(id: Int) async throws { completed.append(id) }

    func projects() async -> [String] { ["Juniper", "Fernhill"] }

    private(set) var undone: [String] = []
    func undoChange(id: String) async throws { undone.append(id) }
}

/// Polls `condition` until it holds or about two seconds pass.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return await condition()
}

/// Records what it was asked to add or remove. Never touches a real calendar.
actor FakeCalendar: CalendarBridge {
    private(set) var added: [NewEvent] = []
    private(set) var removed: [CreatedEvent] = []

    func addEvent(_ event: NewEvent) async throws -> CreatedEvent {
        added.append(event)
        return CreatedEvent(id: "event-\(added.count)", calendarID: "primary", accountEmail: event.accountEmail)
    }

    func removeEvent(_ event: CreatedEvent) async throws { removed.append(event) }
}

/// Serves one canned page and records every address it was asked for. Never touches the network.
actor FakePages: EventPageReading {
    private(set) var asked: [URL] = []
    var page: EventPage

    init(_ page: EventPage) { self.page = page }

    func read(_ url: URL) async throws -> EventPage {
        asked.append(url)
        return page
    }
}
