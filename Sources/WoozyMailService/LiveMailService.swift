// The app's one door to mail: polls every account, caches to SQLite, queues briefs, and runs send, archive, task, calendar and page-reading actions only when asked.
import Foundation
import WoozyMailCore

/// The live `MailService`. An actor, so the cache, the sync pass and the brief queue never race.
///
/// Safety: the sync loop and the brief queue only read mail and write briefs. Sending, archiving, making and completing
/// tasks happen only inside the matching `MailService` methods, which the app calls from an explicit click or key press.
public actor LiveMailService: MailService {
    static let fetchLimit = 50
    static let maxConcurrentBriefs = 2
    static let maxBriefsPerPass = 30
    /// First retry of a failed brief waits this long; each further failure doubles it, up to `maxBriefBackoff`.
    static let firstBriefBackoff: TimeInterval = 120
    static let maxBriefBackoff: TimeInterval = 6 * 3600

    /// Seconds between passes. Changed while running by `setPollInterval` (Settings' "Check for new mail every").
    public private(set) var pollInterval: TimeInterval
    /// Set when the cache file could not be opened and the service is running on a throwaway in-memory cache instead.
    public nonisolated let storeProblem: String?

    /// The accounts being read. They change while running when an account is added, removed or renamed in Mail Accounts
    /// (`replaceProviders`); every pass and action takes the list as it is when it starts.
    private var providerList: [MailProvider]
    private var providers: [String: MailProvider]
    /// Each account's label and colour as they are now. A kept provider can hold an older label, so rows read this map.
    private var accounts: [String: MailAccount]
    private let engine: BriefEngine
    private let todo: TodoBridge
    private let calendar: CalendarBridge?
    private let pages: EventPageReading?
    private let store: MailStore
    private let hub: SnapshotHub
    private let now: @Sendable () -> Date

    private var meta: SyncMeta
    private var loopTask: Task<Void, Never>?
    private var passTask: Task<Void, Never>?
    private var briefTask: Task<Void, Never>?
    private var briefFailures: [String: BriefFailure] = [:]
    /// Threads with a reply out right now. A second send on one is refused until the first returns.
    private var sendingKeys: Set<String> = []
    /// New emails on their way out, by what they say, so a double Send goes once.
    private var sendingNew: Set<OutgoingEmail> = []
    /// Threads being read because they were opened, so opening one twice reads it once.
    private var readingNow: Set<String> = []
    /// Bumped each time a user action writes a thread. A pass whose fetch began before an edit must not overwrite it with older mail.
    private var editGeneration = 0
    private var editedAt: [String: Int] = [:]

    struct BriefFailure: Equatable {
        var attempts: Int
        var retryAt: Date
    }

    private struct BriefJob: Sendable {
        var thread: MailThread
        var account: MailAccount
        var messageID: String
        var failureKey: String { "\(thread.key)#\(messageID)" }
    }

    public init(providers: [MailProvider], engine: BriefEngine, todo: TodoBridge, calendar: CalendarBridge? = nil, pages: EventPageReading? = nil,
                storePath: URL, pollInterval: TimeInterval = 30) {
        self.init(providers: providers, engine: engine, todo: todo, calendar: calendar, pages: pages, storePath: storePath,
                  pollInterval: pollInterval, now: { Date() })
    }

    /// `now` is the clock for lastSync, brief backoff and task link times; tests move it forward.
    init(providers: [MailProvider], engine: BriefEngine, todo: TodoBridge, calendar: CalendarBridge? = nil, pages: EventPageReading? = nil,
         storePath: URL, pollInterval: TimeInterval, now: @escaping @Sendable () -> Date) {
        var unique: [String: MailProvider] = [:]
        var ordered: [MailProvider] = []
        for provider in providers where unique[provider.account.id] == nil {
            unique[provider.account.id] = provider
            ordered.append(provider)
        }
        self.providerList = ordered
        self.providers = unique
        self.accounts = unique.mapValues { $0.account }
        self.engine = engine
        self.todo = todo
        self.calendar = calendar
        self.pages = pages
        self.pollInterval = max(pollInterval, 1)
        self.now = now

        let opened: MailStore
        var problem: String?
        do {
            opened = try MailStore(path: storePath.path)
        } catch {
            problem = error.localizedDescription
            // An in-memory SQLite database cannot fail to open short of the process being out of memory.
            opened = try! MailStore(path: ":memory:")
        }
        self.store = opened
        self.storeProblem = problem
        let loaded = opened.loadSyncMeta()
        self.meta = loaded
        // The first snapshot is the last known inbox, so the app opens instantly; staleness is stated by lastSync and accountErrors.
        self.hub = SnapshotHub(Self.makeSnapshot(store: opened, accounts: unique.mapValues { $0.account }, meta: loaded, now: now()))
    }

    deinit {
        loopTask?.cancel()
        passTask?.cancel()
        briefTask?.cancel()
        hub.finishAll()
    }

    // MARK: Lifecycle

    /// Starts polling: one pass now, then one every `pollInterval`. Calling it again does nothing.
    public func start() {
        guard loopTask == nil else { return }
        loopTask = pollLoop(passFirst: true)
    }

    /// Takes a new time between passes at once, without a relaunch. While polling, the wait under way is dropped and the next
    /// pass comes one new interval from now (no extra pass now); stopped, it is kept for `start()`. Under a second reads as one.
    public func setPollInterval(_ seconds: TimeInterval) {
        let next = max(seconds, 1)
        guard next != pollInterval else { return }
        pollInterval = next
        guard let running = loopTask else { return }
        running.cancel()
        loopTask = pollLoop(passFirst: false)
    }

    /// A pass, then a wait of `pollInterval` as it is at that moment, until cancelled.
    private func pollLoop(passFirst: Bool) -> Task<Void, Never> {
        Task { [weak self] in
            var pass = passFirst
            while !Task.isCancelled {
                if pass {
                    if let service = self { await service.refreshNow() } else { return }
                }
                pass = true
                guard let interval = await self?.pollInterval else { return }
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    /// Stops polling and briefing. Snapshots keep flowing from user actions; `start()` resumes.
    public func stop() {
        loopTask?.cancel()
        loopTask = nil
        passTask?.cancel()
        briefTask?.cancel()
    }

    // MARK: Accounts changing while running

    /// Takes a new list of accounts without stopping. Accounts that stay keep their provider (its sync state and sign-in) unless
    /// listed in `renewing`; their label and colour are taken from the new list. Accounts that went are no longer read, their rows
    /// leave the inbox at once, and a pass still out for them writes nothing back. Those in `forgetting` also have their mail,
    /// briefs and snoozes taken out of the cache on this Mac; others keep it there, unseen, until they come back. Then a fresh
    /// pass runs, after any pass already out, so a new account is read now rather than at the next poll.
    public func replaceProviders(_ next: [MailProvider], renewing: Set<String> = [], forgetting: Set<String> = []) async {
        var unique: [String: MailProvider] = [:]
        var ordered: [MailProvider] = []
        var labels: [String: MailAccount] = [:]
        for candidate in next where unique[candidate.account.id] == nil {
            let id = candidate.account.id
            let kept = providers[id].flatMap { old in old.account.kind == candidate.account.kind && !renewing.contains(id) ? old : nil }
            let provider = kept ?? candidate
            unique[id] = provider
            ordered.append(provider)
            labels[id] = candidate.account
        }
        providerList = ordered
        providers = unique
        accounts = labels
        for gone in forgetting where unique[gone] == nil {
            Log.attempt("store", "forgetAccount") { try store.forgetAccount(gone) }
            meta.accountErrors[gone] = nil
        }
        meta.accountErrors = meta.accountErrors.filter { unique[$0.key] != nil }
        Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
        publish()
        guard loopTask != nil else { return }
        if let running = passTask { await running.value }
        await refreshNow()
    }

    // MARK: MailService

    public nonisolated func snapshots() -> AsyncStream<InboxSnapshot> { hub.subscribe() }

    /// Fetches every account now and publishes. Returns once mail is in; briefs keep landing afterwards.
    public func refreshNow() async {
        if let running = passTask {
            await running.value
            return
        }
        let task = Task { await self.syncPass() }
        passTask = task
        await task.value
    }

    public func draft(threadKey: String, direction: String) async throws -> String {
        try await draft(threadKey: threadKey, direction: direction, facts: [])
    }

    /// The facts come from the app (the calendar). How he greets and signs off to this person is read here, from the newest
    /// email he sent them that this Mac holds.
    public func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        var context = DraftContext(facts: facts)
        if let email = thread.lastIncoming?.from.email {
            let habits = DraftContext.habits(with: email, in: [thread] + store.recentThreads(limit: 600))
            context.greeting = habits.greeting
            context.signOff = habits.signOff
        }
        return try await engine.draft(for: thread, brief: currentBrief(for: thread), direction: direction, voice: .current, context: context)
    }

    public func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        return try await engine.adjust(draft: draft, instruction: instruction, for: thread, voice: .current)
    }

    /// Sends once. Never retried: a retry after a timeout could send the same reply twice. While one reply on a thread is out,
    /// another send on it is refused, because the actor is re-entered at the provider call.
    public func send(_ reply: OutgoingReply) async throws {
        let (thread, provider) = try lookup(reply.threadKey)
        guard !reply.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MailError("Write something before sending.")
        }
        guard !sendingKeys.contains(reply.threadKey) else { throw MailError("That reply is still sending.") }
        sendingKeys.insert(reply.threadKey)
        defer { sendingKeys.remove(reply.threadKey) }
        let sentID: String
        do {
            sentID = try await provider.sendReply(threadID: thread.id, body: reply.body, replyAll: reply.replyAll, attachments: reply.attachments,
                                                  answering: reply.answering)
        } catch {
            // Says which it was: refused before anything went, held back for a newer message, or no clear answer.
            let failure = SendFailure.from(error)
            Log.failure("send", "reply " + Self.kind(failure), failure)
            throw failure
        }

        // The reply is out. From here nothing throws, so the app never suggests sending it again.
        let accountID = provider.account.id
        var updated: MailThread
        if var fresh = try? await provider.fetchThread(id: thread.id), !fresh.messages.isEmpty {
            fresh.accountID = accountID
            updated = fresh
        } else {
            updated = store.thread(key: thread.key) ?? thread
        }
        if !updated.messages.contains(where: { $0.id == sentID }) && !updated.isReplied {
            updated.messages.append(MailMessage(
                id: sentID, threadID: thread.id, from: MailAddress(email: provider.account.email),
                to: thread.lastIncoming.map { [$0.from] } ?? [], subject: thread.subject, date: now(),
                bodyText: reply.body, snippet: String(reply.body.prefix(140)), isFromMe: true))
        }
        // The account may have been removed while the reply was on its way: its mail is not written back into the cache.
        guard providers[accountID] != nil else { return }
        noteEdit(thread.key)
        Log.attempt("store", "upsert") { try store.upsert(updated, inInbox: store.isInInbox(key: thread.key)) }
        // A reply he sends is the nudge: the reminder that waited on the thread is done. The app offers a new one.
        Log.attempt("store", "deleteFollowUp") { try store.deleteFollowUp(threadKey: thread.key) }
        publish()
    }

    public func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink {
        guard store.thread(key: threadKey) != nil else { throw Self.missingThread }
        let created = try await todo.addTask(task)
        let link = TaskLink(threadKey: threadKey, taskID: created.id, title: created.title.isEmpty ? task.title : created.title,
                            project: task.project, dueDate: task.deadline?.date, done: false, createdAt: now(), changeID: created.changeID)
        do {
            try store.save(link)
        } catch {
            throw MailError("The task is in Woozy Todo, but its link to this email couldn't be saved.")
        }
        publish()
        return link
    }

    /// Only from the Undo offered straight after Make task. Woozy Todo reverses its own change, and refuses if the task changed since.
    public func undoTask(threadKey: String) async throws {
        guard let link = store.link(threadKey: threadKey) else { return }
        guard let change = link.changeID else { throw MailError("That task can't be taken back from here. Remove it in Woozy Todo.") }
        try await todo.undoChange(id: change)
        Log.attempt("store", "deleteLink") { try store.deleteLink(threadKey: threadKey) }
        publish()
    }

    /// Reads one thread the queue leaves alone (a receipt or newsletter, or one already answered) because it was opened.
    /// Like every brief, the result only becomes data on the row.
    public func readNow(threadKey: String) async {
        guard let thread = store.thread(key: threadKey), let incoming = thread.lastIncoming, let account = accounts[thread.accountID],
              store.briefedMessageIDs()[threadKey] != incoming.id, !readingNow.contains(threadKey) else { return }
        let job = BriefJob(thread: thread, account: account, messageID: incoming.id)
        if let failure = briefFailures[job.failureKey], failure.retryAt > now() { return }
        readingNow.insert(threadKey)
        defer { readingNow.remove(threadKey) }
        guard await engine.status() == .ready else { return }
        do {
            land(job, .success(try await engine.brief(for: thread, account: account, today: now())))
        } catch {
            land(job, .failure(error))
        }
    }

    // MARK: Calendar

    /// Only from an Add to calendar click. One event per thread: a second click returns the first event.
    public func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        if let existing = store.eventLink(threadKey: threadKey) { return existing }
        guard let calendar else { throw MailError("Add to calendar isn't set up on this Mac.") }
        guard let account = calendarAccount(for: thread) else {
            throw MailError("Add to calendar needs a Google account, and none is signed in.")
        }
        let created = try await calendar.addEvent(NewEvent(event: event, accountEmail: account.email, notes: Self.eventNotes(thread, event: event)))
        let link = EventLink(threadKey: threadKey, created: created, event: event, createdAt: now())
        do {
            try store.save(link)
        } catch {
            throw MailError("The event is in your calendar, but its link to this email couldn't be saved.")
        }
        publish()
        return link
    }

    /// Only from an Add to calendar click. Tries, in order: the event the brief found, a closer look by the engine, the page
    /// the email offers as an event page (fetched here, because the click asked for the event), and last the brief's due day
    /// as an all-day entry named after its task. A failure of one step falls through to the next.
    public func findEvent(threadKey: String) async throws -> BriefEvent? {
        guard let thread = store.thread(key: threadKey), let account = accounts[thread.accountID] else { throw Self.missingThread }
        let brief = currentBrief(for: thread)
        if let event = brief?.event { return event }
        let due = brief.flatMap { brief in
            brief.deadline.flatMap { $0.date >= LocalTime.dayString(now()) ? BriefEvent(title: brief.task.title, date: $0.date, time: $0.time, quote: $0.quote) : nil }
        }
        if await engine.status() == .ready, let found = try? await engine.event(for: thread, account: account, today: now()) {
            // The closer look landed on the due day itself: that is the deadline, not a meeting, so it is named after the task.
            if let due, found.date == due.date, found.time == nil || found.time == due.time { return due }
            return found
        }
        if pages != nil, let candidate = EventLinks.candidate(in: thread),
           let found = try? await readEventPage(threadKey: threadKey, url: candidate.url) { return found }
        return due
    }

    /// Only from the Undo offered straight after Add to calendar. Removes the event this app added and nothing else.
    public func removeEvent(threadKey: String) async throws {
        guard let link = store.eventLink(threadKey: threadKey) else { return }
        guard let calendar else { throw MailError("Add to calendar isn't set up on this Mac.") }
        try await calendar.removeEvent(link.created)
        Log.attempt("store", "deleteEventLink") { try store.deleteEventLink(threadKey: threadKey) }
        publish()
    }

    /// Only from a Read page click, and only for a link that is really in the thread: nothing else can make the app fetch a page.
    public func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        let offered = thread.messages.flatMap { EventLinks.candidates(in: $0.bodyText) }.map(\.url)
        guard offered.contains(url) else { throw MailError("That link isn't one this email offers as an event page.") }
        guard let pages else { throw MailError("Reading event pages isn't set up on this Mac.") }
        let page = try await pages.read(url)
        if let event = page.event { return event }
        return try await engine.event(in: page, today: now())
    }

    /// The email's own account when it is a Google one, else the first Google account: Outlook mail still gets a calendar.
    private func calendarAccount(for thread: MailThread) -> MailAccount? {
        if let own = accounts[thread.accountID], own.kind == .gmail { return own }
        return providerList.map(\.account).first { $0.kind == .gmail }
    }

    /// The event's description: who the email was from, its subject and a way back to it.
    static func eventNotes(_ thread: MailThread, event: BriefEvent) -> String {
        var lines: [String] = []
        if let from = (thread.lastIncoming ?? thread.messages.first)?.from {
            lines.append("From an email from \(from.displayName): \(String(thread.subject.prefix(200)))")
        }
        if let url = thread.webURL { lines.append(url.absoluteString) }
        if let source = event.source { lines.append("Event page: \(source.absoluteString)") }
        lines.append("Added by Woozy Mail.")
        return lines.joined(separator: "\n")
    }

    /// Only after "Mark done" is clicked. Completion is never inferred.
    public func completeTask(threadKey: String) async throws {
        guard var link = store.link(threadKey: threadKey) else { throw MailError("This email has no linked task.") }
        guard !link.done else { return }
        try await todo.completeTask(id: link.taskID)
        link.done = true
        Log.attempt("store", "save") { try store.save(link) }
        publish()
    }

    // MARK: New email

    public func accounts() async -> [MailAccount] { providerList.compactMap { accounts[$0.account.id] } }

    /// People, not mailing lists: senders of mail that is not a receipt or newsletter come first, then the rest, each newest first.
    public func contacts() async -> [MailAddress] {
        var people: [MailAddress] = []
        var bulk: [MailAddress] = []
        var seen: Set<String> = []
        let mine = Set(providerList.map { $0.account.email.lowercased() })
        for thread in store.recentThreads(limit: 600) {
            for message in thread.messages.reversed() where !message.isFromMe {
                let key = message.from.email.lowercased()
                guard !key.isEmpty, !mine.contains(key), seen.insert(key).inserted else { continue }
                if thread.isBulk { bulk.append(message.from) } else { people.append(message.from) }
            }
        }
        return Array((people + bulk).prefix(400))
    }

    /// Only from the compose pane's Send. Sends once: the same email asked for twice while the first is still going is refused.
    public func sendNew(_ email: OutgoingEmail) async throws {
        guard let provider = providers[email.accountID] else { throw MailError("The account to send from isn't set up any more.") }
        guard !email.to.isEmpty else { throw MailError("Add who it is going to before sending.") }
        guard !email.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("Give it a subject before sending.") }
        guard !email.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw MailError("Write something before sending.") }
        guard !sendingNew.contains(email) else { throw MailError("That email is still sending.") }
        sendingNew.insert(email)
        defer { sendingNew.remove(email) }
        do {
            _ = try await provider.sendNew(to: email.to, cc: email.cc, bcc: email.bcc, subject: String(email.subject.prefix(400)), body: email.body,
                                           attachments: email.attachments)
        } catch {
            let failure = SendFailure.from(error)
            Log.failure("send", "new email " + Self.kind(failure), failure)
            throw failure
        }
    }

    /// A send's ending in the log's words.
    private static func kind(_ failure: SendFailure) -> String {
        switch failure {
        case .notSent: "not sent"
        case .unknown: "ended with no clear answer"
        case .newerMessage: "held back for a newer message"
        }
    }

    /// Only from the compose pane's Write button.
    public func composeDraft(to: [String], subject: String, direction: String) async throws -> String {
        let first = to.first?.lowercased() ?? ""
        let known = store.recentThreads(limit: 600).first { thread in thread.messages.contains { $0.from.email.lowercased() == first } }
        let name = known?.messages.first { $0.from.email.lowercased() == first }?.from.displayName ?? ""
        return try await engine.compose(to: name, subject: subject, direction: direction, known: known != nil, voice: .current)
    }

    /// How many archived threads the Archived list shows.
    static let archivedLimit = 400

    /// Archived mail still in the cache, newest first, with whatever was known about each (brief, task, event).
    public func archived() async -> [InboxRow] {
        let briefs = store.allBriefs()
        let links = store.allLinks()
        let events = store.allEventLinks()
        return store.archivedThreads(limit: Self.archivedLimit).compactMap { thread -> InboxRow? in
            guard let account = accounts[thread.accountID] else { return nil }
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            return InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
        }
    }

    /// Only from a Move to inbox click on an archived email.
    public func unarchive(threadKey: String) async throws {
        let (thread, provider) = try lookup(threadKey)
        do {
            try await provider.unarchive(threadID: thread.id)
        } catch {
            throw MailError("Couldn't move it back: \(error.localizedDescription)")
        }
        noteEdit(threadKey)
        Log.attempt("store", "setInInbox") { try store.setInInbox(key: threadKey, true) }
        publish()
    }

    /// Removes the inbox label. Never deletes.
    public func archive(threadKey: String) async throws {
        let (thread, provider) = try lookup(threadKey)
        do {
            try await provider.archive(threadID: thread.id)
        } catch {
            throw MailError("Couldn't archive: \(error.localizedDescription)")
        }
        noteEdit(threadKey)
        Log.attempt("store", "setInInbox") { try store.setInInbox(key: threadKey, false) }
        Log.attempt("store", "deleteSnooze") { try store.deleteSnooze(threadKey: threadKey) }
        // A reminder still waiting goes on waiting out of the inbox; one that has come back is done with.
        if let followUp = store.followUps()[threadKey], FollowingUp.isDue(followUp, now: now()) {
            Log.attempt("store", "deleteFollowUp") { try store.deleteFollowUp(threadKey: threadKey) }
        }
        publish()
    }

    // MARK: Star, unread, snooze

    /// Only from Mark as unread. The cache changes first, so the row shows unread at once; if the mailbox refuses, it is put back.
    public func markUnread(threadKey: String) async throws {
        try await change(threadKey, failure: "Couldn't mark it unread. Try again.", { $0.isUnread = true }, { try await $0.markUnread(threadID: $1) })
    }

    /// Only from Star or Remove star. The cache changes first; if the mailbox refuses, it is put back.
    public func setStarred(threadKey: String, _ on: Bool) async throws {
        try await change(threadKey, failure: on ? "Couldn't star it. Try again." : "Couldn't remove the star. Try again.",
                         { $0.isStarred = on }, { try await $0.setStarred(threadID: $1, on) })
    }

    /// Writes `edit` to the cached thread and publishes, then asks the provider. On a refusal the thread as it was goes back.
    private func change(_ threadKey: String, failure: String, _ edit: (inout MailThread) -> Void,
                        _ write: (MailProvider, String) async throws -> Void) async throws {
        let (thread, provider) = try lookup(threadKey)
        var changed = thread
        edit(&changed)
        noteEdit(threadKey)
        Log.attempt("store", "upsert") { try store.upsert(changed, inInbox: store.isInInbox(key: threadKey)) }
        publish()
        do {
            try await write(provider, thread.id)
        } catch {
            // Only the field this changed goes back, so anything else that landed meanwhile stays.
            if var now = store.thread(key: threadKey) {
                now.isUnread = changed.isUnread == thread.isUnread ? now.isUnread : thread.isUnread
                now.isStarred = changed.isStarred == thread.isStarred ? now.isStarred : thread.isStarred
                noteEdit(threadKey)
                Log.attempt("store", "upsert") { try store.upsert(now, inInbox: store.isInInbox(key: threadKey)) }
                publish()
            }
            throw MailError(failure)
        }
    }

    /// Kept on this Mac only: the mailbox is never told, so waking can never move mail by itself.
    public func snooze(threadKey: String, until: Date) async throws {
        // A woken thread older than the fetch reaches can be snoozed again.
        guard store.thread(key: threadKey) != nil, store.hasNotLeftInbox(key: threadKey) else { throw Self.missingThread }
        guard until > now() else { throw MailError("Pick a time that hasn't passed yet.") }
        try store.save(Snooze(threadKey: threadKey, until: until, snoozedAt: now()))
        publish()
    }

    public func unsnooze(threadKey: String) async {
        Log.attempt("store", "deleteSnooze") { try store.deleteSnooze(threadKey: threadKey) }
        publish()
    }

    /// Kept on this Mac only. Any kept thread can wait on a reply, in the inbox or not; a time already passed is allowed, so
    /// Undo of Done waiting can put back a reminder that had come back.
    public func setFollowUp(_ followUp: FollowUp) async throws {
        guard store.thread(key: followUp.threadKey) != nil else { throw Self.missingThread }
        try store.save(followUp)
        publish()
    }

    public func clearFollowUp(threadKey: String) async {
        Log.attempt("store", "deleteFollowUp") { try store.deleteFollowUp(threadKey: threadKey) }
        publish()
    }

    // MARK: Search and attachments

    /// Every account at once. What comes back is kept like archived mail, without ever moving a thread in or out of the inbox,
    /// so each result can be opened and answered. If every account fails, the first reason is thrown.
    public func search(_ query: String, limit: Int) async throws -> [InboxRow] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return [] }
        let providers = providerList
        let results = await withTaskGroup(of: (String, Result<[MailThread], Error>).self) { group in
            for provider in providers {
                group.addTask {
                    do { return (provider.account.id, .success(try await provider.search(words, limit: limit))) }
                    catch { return (provider.account.id, .failure(error)) }
                }
            }
            var all: [(String, Result<[MailThread], Error>)] = []
            for await result in group { all.append(result) }
            return all
        }
        let local = localRows(words, limit: limit)
        var found: [MailThread] = []
        var firstError: Error?
        for (accountID, result) in results {
            switch result {
            case .success(let threads):
                found += threads.filter { !$0.messages.isEmpty }.map { thread in
                    var thread = thread
                    thread.accountID = accountID
                    return thread
                }
            case .failure(let error): firstError = firstError ?? error
            }
        }
        if found.isEmpty, local.isEmpty, let firstError { throw MailError("Couldn't search: \(Self.short(firstError))") }
        // What the mailboxes sent is fresher than the cached copy of the same thread.
        let fetched = rows(kept: found)
        let keys = Set(fetched.map(\.id))
        return Self.sorted(fetched + local.filter { !keys.contains($0.id) })
    }

    /// Mail already kept on this Mac that matches, as rows, newest first. Nothing is written. See `LocalSearch`.
    private func localRows(_ words: String, limit: Int) -> [InboxRow] {
        let threads = LocalSearch.threads(in: store, query: MailQuery(words), accounts: Set(accounts.keys), limit: limit, now: now())
        return rows(kept: threads, keeping: false)
    }

    private static func sorted(_ rows: [InboxRow]) -> [InboxRow] {
        rows.sorted { $0.thread.lastDate != $1.thread.lastDate ? $0.thread.lastDate > $1.thread.lastDate : $0.id < $1.id }
    }

    /// Keeps found threads on this Mac as search results, without moving any in or out of the inbox, and returns them as rows.
    /// `keeping` false only makes rows of threads the cache already holds.
    private func rows(kept found: [MailThread], keeping: Bool = true) -> [InboxRow] {
        let briefs = store.allBriefs()
        let links = store.allLinks()
        let events = store.allEventLinks()
        var rows: [InboxRow] = []
        for thread in found {
            // A search that began before its account was removed keeps nothing of it.
            guard let account = accounts[thread.accountID] else { continue }
            if keeping { Log.attempt("store", "upsert") { try store.upsert(thread, inInbox: store.isInInbox(key: thread.key), fromSearch: true) } }
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            rows.append(InboxRow(thread: store.thread(key: thread.key) ?? thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key]))
        }
        return rows
    }

    /// Every account at once, each handing over its threads in batches as they are read. A batch is kept on this Mac and
    /// delivered as rows the moment it lands, so the list can show the first ones while the rest are still being read. If every
    /// account fails and nothing arrived from a mailbox (rows from this Mac's cache don't count), the first reason is thrown.
    public nonisolated func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error> {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return AsyncThrowingStream { continuation in
            guard !words.isEmpty else { continuation.finish(); return }
            let task = Task { [self] in
                let providers = await providerList
                var delivered = 0
                var firstError: Error?
                // What this Mac already keeps comes first, at once; the mailboxes' answers land under it.
                let local = await localRows(words, limit: limit)
                if !local.isEmpty { continuation.yield(local) }
                await withTaskGroup(of: Void.self) { group in
                    let (stream, feed) = AsyncStream<(String, Result<[MailThread], Error>)>.makeStream()
                    var open = providers.count
                    for provider in providers {
                        group.addTask {
                            do {
                                for try await batch in provider.searchProgressively(words, limit: limit) { feed.yield((provider.account.id, .success(batch))) }
                                feed.yield((provider.account.id, .success([])))
                            } catch { feed.yield((provider.account.id, .failure(error))) }
                            feed.yield(("", .success([])))
                        }
                    }
                    if open == 0 { feed.finish() }
                    for await (accountID, result) in stream {
                        if accountID.isEmpty { open -= 1; if open == 0 { feed.finish() }; continue }
                        switch result {
                        case .success(let threads):
                            let kept = threads.filter { !$0.messages.isEmpty }.map { thread -> MailThread in
                                var thread = thread
                                thread.accountID = accountID
                                return thread
                            }
                            let rows = await keptRows(kept)
                            if !rows.isEmpty { delivered += rows.count; continuation.yield(Self.sorted(rows)) }
                        case .failure(let error): firstError = firstError ?? error
                        }
                    }
                }
                // What was found on this Mac never stands in for a mailbox that couldn't be searched: that is still said.
                if delivered == 0, let firstError { continuation.finish(throwing: MailError("Couldn't search: \(Self.short(firstError))")) } else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func keptRows(_ found: [MailThread]) -> [InboxRow] { rows(kept: found) }

    /// Files fetched this launch, by thread, message and attachment, so a second click opens the same file.
    private var fetchedFiles: [String: URL] = [:]

    /// Only from a click on the file. Fetched once per launch; the same file is handed back after that while it is still there.
    /// Gmail can hand out a new attachment id each time a message is fetched, so the file is found by its message and name, and
    /// the id the cache holds now is the one asked for.
    public func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        let key = "\(threadKey)#\(messageID)#\(name)"
        if let known = fetchedFiles[key], FileManager.default.fileExists(atPath: known.path) { return known }
        let (thread, provider) = try lookup(threadKey)
        let files = thread.messages.first { $0.id == messageID }?.attachments ?? []
        guard let current = files.first(where: { $0.id == attachmentID }) ?? files.first(where: { $0.name == name }) else {
            throw MailError("That file isn't on this email.")
        }
        do {
            let url = try await provider.attachment(messageID: messageID, attachmentID: current.id, name: current.name)
            fetchedFiles[key] = url
            return url
        } catch {
            throw MailError(provider.account.kind == .outlook ? "Couldn't get the file. \(error.localizedDescription)" : "Couldn't get the file. Try again.")
        }
    }

    /// Remembers the rule, redraws at once, and lets Claude read mail the rule just brought into the main list.
    public func setSenderRule(_ rule: SenderRule?, for address: String) async {
        Log.attempt("store", "setSenderRule") { try store.setSenderRule(rule, for: address) }
        publish()
        startBriefingIfIdle()
    }

    public func bodyHTML(threadKey: String, messageID: String) async -> String? {
        store.bodyHTML(threadKey: threadKey, messageID: messageID)
    }

    public func markRead(threadKey: String) async {
        guard let (thread, provider) = try? lookup(threadKey) else { return }
        // Opening a row that came back from snooze is the end of that snooze.
        if store.snoozes()[threadKey]?.woke == true {
            Log.attempt("store", "deleteSnooze") { try store.deleteSnooze(threadKey: threadKey) }
            if !thread.isUnread { publish() }
        }
        if thread.isUnread {
            var read = thread
            read.isUnread = false
            noteEdit(threadKey)
            Log.attempt("store", "upsert") { try store.upsert(read, inInbox: store.isInInbox(key: threadKey)) }
            publish()
        }
        // Shown as read here either way; if the mailbox was not told, the next sync shows it unread again, and the log says why.
        do { try await provider.markRead(threadID: thread.id) } catch { Log.failure("mail", "mark read did not reach the mailbox", error) }
    }

    public func projects() async -> [String] {
        await todo.projects()
    }

    // MARK: Sync

    /// One pass: fetch every account at once, cache, publish, then hand eligible threads to the brief queue.
    /// Reads mail and writes the cache only. It never sends, archives or touches tasks.
    private func syncPass() async {
        defer { passTask = nil }
        let startGeneration = editGeneration
        async let statusRead = engine.status()
        let providers = providerList
        let results = await withTaskGroup(of: (String, Result<[MailThread], Error>).self) { group in
            for provider in providers {
                group.addTask {
                    do { return (provider.account.id, .success(try await provider.fetchInbox(limit: Self.fetchLimit))) }
                    catch { return (provider.account.id, .failure(error)) }
                }
            }
            var all: [(String, Result<[MailThread], Error>)] = []
            for await result in group { all.append(result) }
            return all
        }
        let status = await statusRead
        if Task.isCancelled { return }
        // Sends, archives and reads made while this fetch was out are newer than what it brought back.
        let protected = Set(editedAt.filter { $0.value > startGeneration }.keys)
        editedAt = editedAt.filter { $0.value > startGeneration }

        var everyoneOK = true
        // An account removed while this fetch was out is not written back.
        for (accountID, result) in results where self.providers[accountID] != nil {
            let threads: [MailThread]
            var unread: [String] = []
            var partialError: Error?
            switch result {
            case .success(let fetched):
                threads = fetched
            case .failure(let partial as PartialInboxFetch):
                // Some threads couldn't be read. The rest land; the cached copies of the failed ones stay as they were, and the
                // top line says the sync failed, so nothing silently drops out of the inbox or passes as current.
                threads = partial.threads
                unread = partial.failedThreadIDs
                partialError = partial
            case .failure(let error):
                meta.accountErrors[accountID] = Self.short(error)
                Log.failure("sync", "\(accounts[accountID]?.label ?? "an account") was not read", error)
                everyoneOK = false
                continue
            }
            let clean = threads.filter { !$0.messages.isEmpty }.map { thread -> MailThread in
                var thread = thread
                thread.accountID = accountID
                return thread
            }
            let keep = protected.union(unread.map { MailThread(id: $0, accountID: accountID, subject: "", messages: []).key })
            do {
                // A fetch that came back full only reached so far: older inbox mail was not asked about, so it is not archived.
                try store.replaceInbox(accountID: accountID, with: clean, protecting: keep, windowFull: threads.count + unread.count >= Self.fetchLimit)
                meta.accountErrors[accountID] = partialError.map(Self.short)
                if let partialError {
                    everyoneOK = false
                    Log.failure("sync", "\(accounts[accountID]?.label ?? "an account"): \(unread.count) threads were not read", partialError)
                }
            } catch {
                meta.accountErrors[accountID] = Self.short(error)
                Log.failure("store", "the fetched inbox was not kept", error)
                everyoneOK = false
            }
        }
        meta.engine = status
        if everyoneOK { meta.lastSync = now() }
        Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
        publish()

        if status == .ready { startBriefingIfIdle() }
    }

    // MARK: Brief queue

    private func startBriefingIfIdle() {
        guard briefTask == nil else { return }
        briefTask = Task { await self.drainBriefs() }
    }

    /// Lets tests (and anything else that cares) wait for the briefs a pass queued.
    func waitForBriefs() async {
        await briefTask?.value
    }

    /// Threads Claude should read next: in the inbox, not bulk, someone else wrote last, no brief for that message yet,
    /// and not waiting out a backoff. Newest first, at most `maxBriefsPerPass`.
    private func briefJobs() -> [BriefJob] {
        let briefed = store.briefedMessageIDs()
        let at = now()
        var jobs: [BriefJob] = []
        let rules = store.senderRules()
        for stored in store.inboxThreads() {
            let thread = InboxRow.applying(rules, to: stored).0
            guard !thread.isBulk, !thread.isReplied, let incoming = thread.lastIncoming,
                  let account = accounts[thread.accountID], briefed[thread.key] != incoming.id else { continue }
            let job = BriefJob(thread: thread, account: account, messageID: incoming.id)
            if let failure = briefFailures[job.failureKey], failure.retryAt > at { continue }
            jobs.append(job)
            if jobs.count == Self.maxBriefsPerPass { break }
        }
        return jobs
    }

    private func drainBriefs() async {
        defer { briefTask = nil }
        var pending = briefJobs()[...]
        guard !pending.isEmpty else { return }
        let engine = self.engine
        let today = now()
        await withTaskGroup(of: (BriefJob, Result<Brief, Error>).self) { group in
            func launch(_ job: BriefJob) {
                group.addTask {
                    do { return (job, .success(try await engine.brief(for: job.thread, account: job.account, today: today))) }
                    catch { return (job, .failure(error)) }
                }
            }
            for _ in 0..<Self.maxConcurrentBriefs {
                guard let job = pending.popFirst() else { break }
                launch(job)
            }
            while let (job, result) = await group.next() {
                land(job, result)
                if !Task.isCancelled, let next = pending.popFirst() { launch(next) }
            }
        }
    }

    /// Stores a brief and publishes. A brief only ever becomes data on a row; it never triggers an action.
    private func land(_ job: BriefJob, _ result: Result<Brief, Error>) {
        switch result {
        case .success(var brief):
            brief.threadKey = job.thread.key
            brief.messageID = job.messageID
            // A newer message may have arrived while Claude was reading; then this brief is already stale. Drop it. So is a brief
            // whose account was removed while it was being written.
            guard accounts[job.thread.accountID] != nil, let stored = store.thread(key: job.thread.key), stored.lastIncoming?.id == job.messageID else { return }
            briefFailures[job.failureKey] = nil
            Log.attempt("store", "save") { try store.save(brief) }
            publish()
        case .failure(let error):
            if error is CancellationError || Task.isCancelled { return }
            let attempts = (briefFailures[job.failureKey]?.attempts ?? 0) + 1
            // No subject or sender: only that a brief failed, how many times, and the engine's own reason.
            Log.failure("brief", "an email was not read (try \(attempts))", error)
            briefFailures[job.failureKey] = BriefFailure(attempts: attempts, retryAt: now().addingTimeInterval(Self.backoff(attempts: attempts)))
        }
    }

    static func backoff(attempts: Int) -> TimeInterval {
        min(firstBriefBackoff * pow(2, Double(max(attempts, 1) - 1)), maxBriefBackoff)
    }

    // MARK: Snapshot

    /// The snapshot subscribers have most recently been given.
    var currentSnapshot: InboxSnapshot { hub.snapshot }

    private func publish() {
        hub.publish(Self.makeSnapshot(store: store, accounts: accounts, meta: meta, now: now()))
    }

    /// Publishes again if a snoozed thread's time has come. The poll loop publishes on every pass, which wakes them too.
    public func wakeDue() {
        let at = now()
        let inbox = Set(store.inboxThreads(withOlder: Set(store.snoozes().keys)).map(\.key))
        if store.snoozes().values.contains(where: { !$0.woke && $0.until <= at && inbox.contains($0.threadKey) }) { publish() }
        else if store.followUps().values.contains(where: { FollowingUp.isDue($0, now: at) }) { publish() }
    }

    /// Snoozed threads leave `rows` for `snoozed` until they wake; one that has woken leads its group, unread on this Mac.
    static func makeSnapshot(store: MailStore, accounts: [String: MailAccount], meta: SyncMeta, now: Date) -> InboxSnapshot {
        let briefs = store.allBriefs()
        let links = store.allLinks()
        let events = store.allEventLinks()
        let rules = store.senderRules()
        let rows = store.inboxThreads(withOlder: Set(store.snoozes().keys)).compactMap { stored -> InboxRow? in
            guard let account = accounts[stored.accountID] else { return nil }
            let (thread, rule) = InboxRow.applying(rules, to: stored)
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            var row = InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }.sorted { left, right in
            left.thread.lastDate != right.thread.lastDate ? left.thread.lastDate > right.thread.lastDate : left.id < right.id
        }
        let split = Snoozing.apply(store.snoozes(), to: rows, now: now)
        for woke in split.woke { Log.attempt("store", "save") { try store.save(woke) } }
        // Reminders that have come back: a thread out of the inbox (archived, Sent) shows again here, on this Mac only.
        let followUps = store.followUps()
        let inRows = Set(split.rows.map(\.id)).union(split.snoozed.map(\.id))
        let kept = followUps.values.filter { !inRows.contains($0.threadKey) && FollowingUp.isDue($0, now: now) }.compactMap { followUp -> InboxRow? in
            guard let stored = store.thread(key: followUp.threadKey), let account = accounts[stored.accountID] else { return nil }
            let (thread, rule) = InboxRow.applying(rules, to: stored)
            var row = InboxRow(thread: thread, account: account, brief: nil, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }
        let waiting = FollowingUp.apply(followUps, to: split.rows, kept: kept, now: now)
        for key in waiting.answered { Log.attempt("store", "deleteFollowUp") { try store.deleteFollowUp(threadKey: key) } }
        var snapshot = InboxSnapshot(
            rows: waiting.rows,
            engine: meta.engine,
            lastSync: meta.lastSync,
            readUpTo: rows.compactMap { $0.brief?.generatedAt }.max(),
            accountErrors: meta.accountErrors.filter { accounts[$0.key] != nil },
            snoozed: split.snoozed,
            olderNotFetched: store.olderInboxCount()
        )
        snapshot.followUps = followUps.filter { !waiting.answered.contains($0.key) }
        return snapshot
    }

    // MARK: Helpers

    private func noteEdit(_ key: String) {
        editGeneration += 1
        editedAt[key] = editGeneration
    }

    private func currentBrief(for thread: MailThread) -> Brief? {
        guard let brief = store.brief(threadKey: thread.key), brief.messageID == thread.lastIncoming?.id else { return nil }
        return AutomatedMail.guarded(brief, for: thread)
    }

    private func lookup(_ threadKey: String) throws -> (MailThread, MailProvider) {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        guard let provider = providers[thread.accountID] else { throw MailError("The account for that email isn't set up any more.") }
        return (thread, provider)
    }

    private static let missingThread = MailError("That email isn't in the cache any more. Refresh and try again.")

    private static func short(_ error: Error) -> String {
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.count > 200 ? String(line.prefix(200)) + "…" : (line.isEmpty ? "Couldn't fetch mail." : line)
    }
}
