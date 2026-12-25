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
    static let briefCircuitBreakerThreshold = 2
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
    private var autoApplyTasks: [UUID: Task<Void, Never>] = [:]
    private var briefRescanNeeded = false
    private var briefFailures: [String: BriefFailure] = [:]
    /// Threads with a reply out right now. A second send on one is refused until the first returns.
    private var sendingKeys: Set<String> = []
    /// New emails on their way out, by what they say, so a double Send goes once.
    private var sendingNew: Set<OutgoingEmail> = []
    /// Threads being read because they were opened, so opening one twice reads it once.
    private var readingNow: Set<String> = []
    /// Threads with a task creation out right now, so a double-click cannot create duplicate external tasks.
    private var makingTaskKeys: Set<String> = []
    /// Threads with a calendar event creation out right now, so a double-click cannot create duplicate events.
    private var addingEventKeys: Set<String> = []
    /// Bumped each time a user action writes a thread. A pass whose fetch began before an edit must not overwrite it with older mail.
    private var editGeneration = 0
    private var editedAt: [String: Int] = [:]
    /// Refcount of optimistic mutations currently awaiting a provider RPC, so overlapping syncs never clobber them.
    private var inFlightEdits: [String: Int] = [:]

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
            opened = try MailStore(url: storePath)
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
        let initialAccounts = unique.mapValues { $0.account }
        let initialSnapshot: InboxSnapshot
        do {
            initialSnapshot = try Self.makeSnapshot(store: opened, accounts: initialAccounts, meta: loaded, now: now())
        } catch {
            Log.failure("store", "initial snapshot read failed", error)
            initialSnapshot = InboxSnapshot(engine: loaded.engine, lastSync: loaded.lastSync,
                                            accountErrors: loaded.accountErrors.filter { initialAccounts[$0.key] != nil })
        }
        self.hub = SnapshotHub(initialSnapshot)
    }

    deinit {
        loopTask?.cancel()
        passTask?.cancel()
        briefTask?.cancel()
        for task in autoApplyTasks.values { task.cancel() }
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
        for task in autoApplyTasks.values { task.cancel() }
        autoApplyTasks.removeAll()
    }

    // MARK: Accounts changing while running

    /// Takes a new list of accounts without stopping. Accounts that stay keep their provider (its sync state and sign-in) unless
    /// listed in `renewing`; their label and colour are taken from the new list. Accounts that went are no longer read, their rows
    /// leave the inbox at once, and a pass still out for them writes nothing back. Those in `forgetting` also have their mail,
    /// briefs and snoozes taken out of the cache on this Mac; others keep it there, unseen, until they come back. Then a fresh
    /// pass runs, after any pass already out, so a new account is read now rather than at the next poll.
    public func replaceProviders(_ next: [MailProvider], renewing: Set<String> = [], forgetting: Set<String> = []) async {
        let hadNoProviders = providers.isEmpty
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
        if ordered.isEmpty || hadNoProviders {
            meta.lastSync = nil
        }
        for gone in forgetting where unique[gone] == nil {
            Log.attempt("store", "forgetAccount") { try store.forgetAccount(gone) }
            meta.accountErrors[gone] = nil
            let prefix = "\(gone)/"
            briefFailures = briefFailures.filter { !$0.key.hasPrefix(prefix) }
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

    /// Clears cached briefs for current inbox threads and immediately triggers a fresh scan pass with the active AI scanner.
    public func rebriefInbox() async {
        briefFailures.removeAll()
        let status = await engine.status()
        meta.engine = status
        Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
        Log.attempt("store", "clearInboxBriefs") { try store.clearInboxBriefs() }
        publish()
        if status == .ready {
            startBriefingIfIdle()
        }
    }

    /// Re-evaluates the active AI engine's status immediately (e.g. after saving an API key, signing into a CLI,
    /// or changing routing) so UI compose/reply controls unlock immediately without waiting for the next mail poll.
    public func refreshEngineStatus() async {
        let status = await engine.status()
        if status == .ready {
            briefFailures.removeAll()
        }
        let changed = meta.engine != status
        meta.engine = status
        if changed {
            Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
        }
        publish()
        if status == .ready {
            startBriefingIfIdle()
        }
    }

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
        try await draftWithOptions(
            threadKey: threadKey,
            direction: direction,
            facts: facts,
            voiceOverride: nil,
            engineOverride: nil,
            includeHistory: true,
            voiceSampleLimit: 3
        ).text
    }

    /// Full-control draft helper sharing SQLite-backed cross-thread history and sent-mail voice samples across macOS and Bridge callers.
    public func draftWithOptions(
        threadKey: String,
        direction: String,
        facts: [String],
        voiceOverride: VoiceProfile?,
        engineOverride: (any BriefEngine)?,
        includeHistory: Bool,
        voiceSampleLimit: Int
    ) async throws -> (text: String, crossThreadCount: Int, voiceSamplesUsed: Int) {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        var context = DraftContext(facts: facts)
        if let email = thread.lastIncoming?.from.email {
            let localHabits = DraftContext.habits(with: email, in: [thread])
            let localDate = thread.messages
                .filter { $0.isFromMe && $0.to.contains(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) }
                .map(\.date)
                .max()
            let stored = store.sentHabit(for: email)
            if let stored, localHabits.greeting == nil && localHabits.signOff == nil {
                context.greeting = stored.greeting
                context.signOff = stored.signOff
            } else if let stored, let localDate, stored.date > localDate {
                context.greeting = stored.greeting
                context.signOff = stored.signOff
            } else {
                context.greeting = localHabits.greeting
                context.signOff = localHabits.signOff
            }
            if includeHistory {
                context.history = store.recentHistory(with: email, excluding: threadKey, limit: 4)
            }
        }
        if voiceSampleLimit > 0 {
            context.voiceSamples = store.recentSentSamples(limit: voiceSampleLimit)
        }
        let activeEngine = engineOverride ?? engine
        let voice = voiceOverride ?? .current
        let text = try await activeEngine.draft(
            for: thread,
            brief: currentBrief(for: thread),
            direction: direction,
            voice: voice,
            context: context
        )
        return (text, context.history.count, context.voiceSamples.count)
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
        beginEdit(reply.threadKey)
        defer {
            sendingKeys.remove(reply.threadKey)
            endEdit(reply.threadKey)
        }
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
        Log.attempt("store", "upsert") { try store.upsertPreservingInbox(updated, defaultInInbox: true) }
        // A reply he sends is the nudge: the reminder that waited on the thread is done. The app offers a new one.
        Log.attempt("store", "deleteFollowUp") { try store.deleteFollowUp(threadKey: thread.key) }
        publish()
    }

    public func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink {
        guard store.thread(key: threadKey) != nil else { throw Self.missingThread }
        if let existing = store.link(threadKey: threadKey) { return existing }
        guard !makingTaskKeys.contains(threadKey) else { throw MailError("A task is already being created for this email.") }
        makingTaskKeys.insert(threadKey)
        defer { makingTaskKeys.remove(threadKey) }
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
              store.briefedMessageID(threadKey: threadKey) != incoming.id, !readingNow.contains(threadKey) else { return }
        let job = BriefJob(thread: thread, account: account, messageID: incoming.id)
        if let failure = briefFailures[job.failureKey], failure.retryAt > now() { return }
        readingNow.insert(threadKey)
        defer { readingNow.remove(threadKey) }
        guard await engine.status() == .ready else { return }
        let accountLabels = (try? store.labelsThrowing(for: account.id)) ?? []
        do {
            _ = land(job, .success(try await engine.brief(for: thread, account: account, today: now(), userLabels: accountLabels)))
        } catch {
            _ = land(job, .failure(error))
        }
    }

    // MARK: Calendar

    /// Only from an Add to calendar click. One event per thread: a second click returns the first event.
    public func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink {
        guard let thread = store.thread(key: threadKey) else { throw Self.missingThread }
        if let existing = store.eventLink(threadKey: threadKey) { return existing }
        guard !addingEventKeys.contains(threadKey) else { throw MailError("An event is already being added for this email.") }
        guard let calendar else { throw MailError("Add to calendar isn't set up on this Mac.") }
        guard let account = calendarAccount(for: thread) else {
            throw MailError("Add to calendar needs a Google account, and none is signed in.")
        }
        addingEventKeys.insert(threadKey)
        defer { addingEventKeys.remove(threadKey) }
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
        let mine = Set(providerList.map { $0.account.email.lowercased() })
        return store.contacts(excluding: mine, limit: 400)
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
        try await composeDraftWithOptions(
            to: to,
            subject: subject,
            direction: direction,
            voiceOverride: nil,
            engineOverride: nil
        )
    }

    /// Full-control compose helper sharing SQLite contact lookup (`known` and display name) across macOS and Bridge callers.
    public func composeDraftWithOptions(
        to: [String],
        subject: String,
        direction: String,
        voiceOverride: VoiceProfile?,
        engineOverride: (any BriefEngine)?
    ) async throws -> String {
        let rawFirst = to.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedAddress = Self.extractEmailAddress(from: rawFirst)
        let known = parsedAddress.isEmpty ? nil : store.contact(email: parsedAddress.lowercased())
        let fallbackName = Self.extractDisplayName(from: rawFirst)
        let name = known?.displayName ?? fallbackName
        let activeEngine = engineOverride ?? engine
        let voice = voiceOverride ?? .current
        return try await activeEngine.compose(
            to: name,
            subject: subject,
            direction: direction,
            known: known != nil,
            voice: voice
        )
    }

    private static func extractEmailAddress(from raw: String) -> String {
        if let lt = raw.firstIndex(of: "<"), let gt = raw[lt...].firstIndex(of: ">") {
            return String(raw[raw.index(after: lt)..<gt]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }

    private static func extractDisplayName(from raw: String) -> String {
        if let lt = raw.firstIndex(of: "<") {
            let prefix = raw[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
            if !prefix.isEmpty { return prefix }
        }
        return ""
    }

    /// How many archived threads the Archived list shows.
    static let archivedLimit = 400

    /// Archived mail still in the cache, newest first, with whatever was known about each (brief, task, event).
    public func archived() async -> [InboxRow] {
        let threads = store.archivedThreads(limit: Self.archivedLimit)
        guard !threads.isEmpty else { return [] }
        let keys = threads.map(\.key)
        let briefs = store.briefs(for: keys)
        let links = store.links(for: keys)
        let events = store.eventLinks(for: keys)
        return threads.compactMap { thread -> InboxRow? in
            guard let account = accounts[thread.accountID] else { return nil }
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            return InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
        }
    }

    /// Only from a Move to inbox click on an archived email.
    public func unarchive(threadKey: String) async throws {
        let (thread, provider) = try lookup(threadKey)
        beginEdit(threadKey)
        defer { endEdit(threadKey) }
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
        beginEdit(threadKey)
        defer { endEdit(threadKey) }
        do {
            try await provider.archive(threadID: thread.id)
        } catch {
            throw MailError("Couldn't archive: \(error.localizedDescription)")
        }
        noteEdit(threadKey)
        Log.attempt("store", "setInInbox") { try store.setInInbox(key: threadKey, false) }
        Log.attempt("store", "deleteSnooze") { try store.deleteSnooze(threadKey: threadKey) }
        // A reminder still waiting goes on waiting out of the inbox; one that has come back is done with.
        if let followUp = store.followUp(threadKey: threadKey), FollowingUp.isDue(followUp, now: now()) {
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
        beginEdit(threadKey)
        defer { endEdit(threadKey) }
        Log.attempt("store", "upsert") { try store.upsertPreservingInbox(changed, defaultInInbox: true) }
        publish()
        do {
            try await write(provider, thread.id)
        } catch {
            // Only the field this changed goes back, so anything else that landed meanwhile stays.
            if var current = store.thread(key: threadKey) {
                current.isUnread = changed.isUnread == thread.isUnread ? current.isUnread : thread.isUnread
                current.isStarred = changed.isStarred == thread.isStarred ? current.isStarred : thread.isStarred
                noteEdit(threadKey)
                Log.attempt("store", "upsert") { try store.upsertPreservingInbox(current, defaultInInbox: true) }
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
        noteEdit(threadKey)
        Log.attempt("store", "promoteOlderSnoozeToInbox") { try store.promoteOlderSnoozeToInbox(threadKey: threadKey) }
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

    // MARK: Labels

    public func labels() async -> [MailLabel] {
        hub.snapshot.labels
    }

    public func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let acct = accountID.lowercased()
        guard let provider = providers[acct] else {
            throw MailError("That account isn't set up any more.")
        }
        let existing = try store.labelsThrowing(for: acct)
        if existing.contains(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
            throw MailError("A label named \"\(cleanName)\" already exists.")
        }
        let normalizedColor = MailLabel.normalizedHex(colorHex)
        var created = try await provider.createLabel(name: cleanName, colorHex: normalizedColor)
        created.accountID = acct
        if created.colorHex == nil { created.colorHex = normalizedColor }
        try store.upsertLabel(created, now: now())
        publish()
        return created
    }

    public func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
        let trimmedID = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts labels.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot be changed.")
        }
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let acct = accountID.lowercased()
        guard let provider = providers[acct] else {
            throw MailError("That account isn't set up any more.")
        }
        let normalizedColor = MailLabel.normalizedHex(colorHex)
        let existingLabels = try store.labelsThrowing(for: acct)
        if existingLabels.contains(where: { $0.id != trimmedID && $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
            throw MailError("A label named \"\(cleanName)\" already exists.")
        }
        let existingLabel = existingLabels.first(where: { $0.id == trimmedID })
        if var existing = existingLabel, existing.isLocalOnly {
            existing.name = cleanName
            existing.colorHex = normalizedColor
            try store.upsertLabel(existing, now: now())
            publish()
            return existing
        }
        var updated = try await provider.updateLabel(id: trimmedID, name: cleanName, colorHex: normalizedColor)
        updated.accountID = acct
        if updated.colorHex == nil { updated.colorHex = normalizedColor }
        if let existingLabel {
            updated.autoApply = existingLabel.autoApply
            updated.aiRule = existingLabel.aiRule
        }
        try store.migrateLabel(accountID: acct, oldID: trimmedID, to: updated, now: now())
        publish()
        return updated
    }

    public func setLabelAIRule(accountID: String, labelID: String, autoApply: Bool, aiRule: String?) async throws -> MailLabel {
        let trimmedID = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot use AI label rules.")
        }
        let acct = accountID.lowercased()
        guard providers[acct] != nil else {
            throw MailError("That account isn't set up any more.")
        }
        let cleanRule = MailLabelAI.validateRule(aiRule)
        let updated = try store.setLabelAIRule(
            accountID: acct,
            labelID: trimmedID,
            autoApply: autoApply,
            aiRule: cleanRule,
            now: now()
        )
        publish()
        return updated
    }

    public func dismissSuggestedLabel(threadKey: String, labelID: String) async throws {
        let trimmedKey = threadKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedID = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw MailError("Thread key cannot be empty.") }
        guard !trimmedID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot be dismissed here.")
        }
        guard let thread = store.thread(key: trimmedKey) else { throw Self.missingThread }
        try store.dismissLabelSuggestion(threadKey: trimmedKey, accountID: thread.accountID, labelID: trimmedID, now: now())
        if var brief = store.brief(threadKey: trimmedKey), let existing = brief.suggestedLabels {
            let remaining = existing.filter { $0.labelID != trimmedID }
            if remaining.count != existing.count {
                brief.suggestedLabels = remaining.isEmpty ? nil : remaining
                Log.attempt("store", "save") { try store.save(brief) }
            }
        }
        publish()
    }

    @discardableResult
    public func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let (thread, provider) = try lookup(threadKey)
        let accountID = thread.accountID.lowercased()
        let cleanAdd = Set(add.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let cleanRemove = Set(remove.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let added = cleanAdd.subtracting(cleanRemove)
        let removed = cleanRemove
        guard !added.isEmpty || !removed.isEmpty else { return thread.labelIDs }

        let previousSet = Set(thread.labelIDs)
        let effectiveAdded = added.subtracting(previousSet)
        let effectiveRemoved = removed.intersection(previousSet)
        guard !effectiveAdded.isEmpty || !effectiveRemoved.isEmpty else { return thread.labelIDs }

        beginEdit(threadKey)
        defer { endEdit(threadKey) }

        let accountLabels = (try? store.labelsThrowing(for: accountID)) ?? []
        var localOnlySet = Set(accountLabels.filter(\.isLocalOnly).map(\.id))
        if let existingLocal = try? store.localOnlyLabelIDs(for: [threadKey])[threadKey] {
            localOnlySet.formUnion(existingLocal)
        }

        let previousBrief = store.brief(threadKey: threadKey)
        let previousDismissed = store.dismissedLabelIDs(for: threadKey)

        let nextIDs = MailLabelSafety.normalizeUserLabelIDs(
            Array(previousSet.union(effectiveAdded).subtracting(effectiveRemoved))
        )
        try store.setThreadLabels(
            threadKey: threadKey,
            accountID: accountID,
            labelIDs: nextIDs,
            localOnlyIDs: localOnlySet
        )
        let actionAt = now()
        for id in effectiveRemoved {
            Log.attempt("store", "dismissLabelSuggestion") {
                try store.dismissLabelSuggestion(threadKey: threadKey, accountID: accountID, labelID: id, now: actionAt)
            }
        }
        for id in effectiveAdded {
            Log.attempt("store", "clearDismissedLabelSuggestion") {
                try store.clearDismissedLabelSuggestion(threadKey: threadKey, labelID: id)
            }
        }
        let touchedSuggestions = effectiveAdded.union(effectiveRemoved)
        if var brief = previousBrief, let existing = brief.suggestedLabels {
            let remaining = existing.filter { !touchedSuggestions.contains($0.labelID) }
            if remaining.count != existing.count {
                brief.suggestedLabels = remaining.isEmpty ? nil : remaining
                Log.attempt("store", "save") { try store.save(brief) }
            }
        }
        publish()

        let remoteAdd = effectiveAdded.filter { !localOnlySet.contains($0) }.sorted()
        let remoteRemove = effectiveRemoved.filter { !localOnlySet.contains($0) }.sorted()
        if !remoteAdd.isEmpty || !remoteRemove.isEmpty {
            do {
                try await provider.modifyLabels(threadID: thread.id, add: remoteAdd, remove: remoteRemove)
            } catch {
                // Surgical rollback: revert ONLY the added/removed IDs on the latest cached thread
                // so concurrent star/unread/other-label edits are preserved.
                if let latest = try? store.threadsThrowing(keys: [threadKey])[threadKey] {
                    let reverted = MailLabelSafety.normalizeUserLabelIDs(
                        Array(Set(latest.labelIDs).subtracting(effectiveAdded).union(effectiveRemoved))
                    )
                    noteEdit(threadKey)
                    try? store.setThreadLabels(
                        threadKey: threadKey,
                        accountID: accountID,
                        labelIDs: reverted,
                        localOnlyIDs: localOnlySet
                    )
                    for id in effectiveRemoved where !previousDismissed.contains(id) {
                        try? store.clearDismissedLabelSuggestion(threadKey: threadKey, labelID: id)
                    }
                    for id in effectiveAdded where previousDismissed.contains(id) {
                        try? store.dismissLabelSuggestion(threadKey: threadKey, accountID: accountID, labelID: id, now: actionAt)
                    }
                    if let previousBrief, let prevSuggestions = previousBrief.suggestedLabels,
                       var currentBrief = store.brief(threadKey: threadKey),
                       currentBrief.messageID == previousBrief.messageID {
                        let restored = prevSuggestions.filter { touchedSuggestions.contains($0.labelID) }
                        if !restored.isEmpty {
                            let existingIDs = Set((currentBrief.suggestedLabels ?? []).map(\.labelID))
                            let merged = (currentBrief.suggestedLabels ?? []) + restored.filter { !existingIDs.contains($0.labelID) }
                            currentBrief.suggestedLabels = merged.isEmpty ? nil : merged
                            try? store.save(currentBrief)
                        }
                    }
                    publish()
                }
                throw error
            }
        }
        return nextIDs
    }

    public func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow] {
        let trimmedID = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never reads Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot be queried here.")
        }
        let acct = accountID.lowercased()
        let cappedLimit = max(1, min(limit, 200))
        guard accounts[acct] != nil else { return [] }

        let cachedThreads = try store.threadsWithLabelThrowing(accountID: acct, labelID: trimmedID, limit: cappedLimit)
        let accountLabels = (try? store.labelsThrowing(for: acct)) ?? []
        let labelRecord = accountLabels.first { $0.id == trimmedID }
        let isLocalOnly = labelRecord?.isLocalOnly ?? false

        var remoteUpserted: [MailThread] = []
        if let provider = providers[acct], provider.labelSyncMode == .remote, !isLocalOnly {
            let searchName = labelRecord?.name ?? trimmedID
            let escapedName = searchName.replacingOccurrences(of: "\"", with: "\\\"")
            do {
                let remote = try await provider.search("label:\"\(escapedName)\"", limit: cappedLimit)
                let clean = remote.filter { !$0.messages.isEmpty }.map { thread -> MailThread in
                    var copy = thread
                    copy.accountID = acct
                    return copy
                }
                if !clean.isEmpty, providers[acct] != nil {
                    remoteUpserted = (try? store.upsertSearchBatch(clean)) ?? clean.map(Self.stripBodyHTML)
                }
            } catch {
                Log.failure("mail", "remote label fetch fell back to cache", error)
            }
        }

        if !remoteUpserted.isEmpty { publish() }

        var mergedByKey: [String: MailThread] = [:]
        mergedByKey.reserveCapacity(cachedThreads.count + remoteUpserted.count)
        for thread in cachedThreads { mergedByKey[thread.key] = thread }
        for thread in remoteUpserted { mergedByKey[thread.key] = thread }
        return Array(enrichRows(Array(mergedByKey.values)).prefix(cappedLimit))
    }

    private func enrichRows(_ threads: [MailThread]) -> [InboxRow] {
        guard !threads.isEmpty else { return [] }
        let active = threads.compactMap { thread -> (MailThread, MailAccount)? in
            guard let account = accounts[thread.accountID] else { return nil }
            return (thread, account)
        }
        guard !active.isEmpty else { return [] }
        let keys = active.map { $0.0.key }
        let rules = store.senderRules()
        let briefs = store.briefs(for: keys)
        let links = store.links(for: keys)
        let events = store.eventLinks(for: keys)
        let snoozes = store.snoozes()
        let followUps = store.followUps()
        let at = now()
        let rows = active.map { stored, account -> InboxRow in
            let (thread, rule) = InboxRow.applying(rules, to: stored)
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            var row = InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            row.snooze = snoozes[thread.key]
            if let followUp = followUps[thread.key], FollowingUp.isDue(followUp, now: at) {
                row.followUp = followUp
            }
            return row
        }
        return Self.sorted(rows)
    }

    // MARK: Search and attachments

    /// Every account at once. What comes back is kept like archived mail, without ever moving a thread in or out of the inbox,
    /// so each result can be opened and answered. If every account fails, the first reason is thrown.
    public func search(_ query: String, limit: Int) async throws -> [InboxRow] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return [] }
        let providers = providerList
        struct ProviderThreadsOutcome: Sendable {
            let accountID: String
            let result: Result<[MailThread], Error>
        }
        let results = await withTaskGroup(of: ProviderThreadsOutcome.self) { group in
            for provider in providers {
                let accountID = provider.account.id
                group.addTask { [accountID, provider] in
                    do { return ProviderThreadsOutcome(accountID: accountID, result: .success(try await provider.search(words, limit: limit))) }
                    catch { return ProviderThreadsOutcome(accountID: accountID, result: .failure(error)) }
                }
            }
            var all: [ProviderThreadsOutcome] = []
            for await outcome in group { all.append(outcome) }
            return all
        }
        let local = localRows(words, limit: limit)
        var found: [MailThread] = []
        var firstError: Error?
        for outcome in results {
            let accountID = outcome.accountID
            switch outcome.result {
            case .success(let threads):
                found += threads.filter { !$0.messages.isEmpty }.map { thread in
                    var thread = thread
                    thread.accountID = accountID
                    return thread
                }
            case .failure(let error):
                Log.failure("search", "\(accounts[accountID]?.label ?? "an account") search failed", error)
                firstError = firstError ?? error
            }
        }
        if found.isEmpty, let firstError { throw MailError("Couldn't search: \(Self.short(firstError))") }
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
        guard !found.isEmpty else { return [] }
        // A search that began before its account was removed keeps nothing of it.
        let active = found.compactMap { thread -> (MailThread, MailAccount)? in
            guard let account = accounts[thread.accountID] else { return nil }
            return (thread, account)
        }
        guard !active.isEmpty else { return [] }
        let strippedThreads: [MailThread]
        if keeping {
            do {
                strippedThreads = try store.upsertSearchBatch(active.map(\.0))
            } catch {
                Log.failure("store", "upsertSearchBatch", error)
                strippedThreads = active.map { Self.stripBodyHTML($0.0) }
            }
        } else {
            strippedThreads = active.map { Self.stripBodyHTML($0.0) }
        }
        let keys = strippedThreads.map(\.key)
        let briefs = store.briefs(for: keys)
        let links = store.links(for: keys)
        let events = store.eventLinks(for: keys)
        var rows: [InboxRow] = []
        rows.reserveCapacity(strippedThreads.count)
        for (thread, (_, account)) in zip(strippedThreads, active) {
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            rows.append(InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key]))
        }
        return rows
    }

    private static func stripBodyHTML(_ thread: MailThread) -> MailThread {
        var copy = thread
        for index in copy.messages.indices { copy.messages[index].bodyHTML = nil }
        return copy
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
                if !local.isEmpty, !Task.isCancelled { continuation.yield(local) }
                await withTaskGroup(of: Void.self) { group in
                    let (stream, feed) = AsyncStream<(String, Result<[MailThread], Error>)>.makeStream()
                    var open = providers.count
                    for provider in providers {
                        group.addTask {
                            do {
                                for try await batch in provider.searchProgressively(words, limit: limit) {
                                    if !batch.isEmpty { feed.yield((provider.account.id, .success(batch))) }
                                }
                            } catch { feed.yield((provider.account.id, .failure(error))) }
                            feed.yield(("", .success([])))
                        }
                    }
                    if open == 0 { feed.finish() }
                    for await (accountID, result) in stream {
                        if Task.isCancelled { break }
                        if accountID.isEmpty { open -= 1; if open == 0 { feed.finish() }; continue }
                        switch result {
                        case .success(let threads):
                            let kept = threads.filter { !$0.messages.isEmpty }.map { thread -> MailThread in
                                var thread = thread
                                thread.accountID = accountID
                                return thread
                            }
                            guard !kept.isEmpty, !Task.isCancelled else { continue }
                            let rows = await keptRows(kept)
                            if !rows.isEmpty, !Task.isCancelled { delivered += rows.count; continuation.yield(Self.sorted(rows)) }
                        case .failure(let error):
                            let label = await self.accountLabel(for: accountID)
                            Log.failure("search", "\(label) search failed", error)
                            firstError = firstError ?? error
                        }
                    }
                    group.cancelAll()
                }
                if Task.isCancelled { continuation.finish(); return }
                // What was found on this Mac never stands in for a mailbox that couldn't be searched: that is still said.
                if delivered == 0, let firstError { continuation.finish(throwing: MailError("Couldn't search: \(Self.short(firstError))")) } else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func keptRows(_ found: [MailThread]) -> [InboxRow] { rows(kept: found) }

    // MARK: Anything left?

    /// Every account at once: its recent inbox (past the newest 50 the list holds), its recent sent mail and its unsent drafts.
    /// What it reads is kept like a search result, without moving a thread in or out of the inbox. An account that failed, or was
    /// read only in part, is named in `problems`, so the answer never passes for more than it saw.
    public func looseEnds() async -> LooseEndsCheck {
        let providers = providerList
        struct Look: Sendable {
            var accountID: String
            var threads: [MailThread] = []
            var inInbox: Set<String> = []
            var cutShort = false
            /// Nil when this mailbox's drafts can't be listed.
            var drafts: [UnsentDraft]? = []
            var problem: String?
            var readAny = false
        }
        let looks = await withTaskGroup(of: Look.self) { group in
            for provider in providers {
                group.addTask { [provider] in
                    var look = Look(accountID: provider.account.id)
                    for query in [LookingForLooseEnds.inboxQuery, LookingForLooseEnds.sentQuery] {
                        do {
                            let read = try await provider.searchReading(query, limit: LookingForLooseEnds.limit)
                            look.threads += read.threads
                            if query == LookingForLooseEnds.inboxQuery { look.inInbox = Set(read.threads.map(\.id)) }
                            look.readAny = true
                            if read.cutShort || read.threads.count + read.missed >= LookingForLooseEnds.limit { look.cutShort = true }
                            if read.missed > 0 { look.problem = look.problem ?? "\(read.missed) emails couldn't be read." }
                        } catch { look.problem = Self.short(error) }
                    }
                    do { look.drafts = try await provider.unsentDrafts(limit: LookingForLooseEnds.draftLimit) }
                    catch { look.problem = look.problem ?? Self.short(error) }
                    return look
                }
            }
            var all: [String: Look] = [:]
            for await look in group { all[look.accountID] = look }
            return all
        }
        var check = LooseEndsCheck(at: now())
        var found: [MailThread] = []
        var seen: Set<String> = []
        // An account removed while this was out is left out of it.
        for provider in providers {
            guard let look = looks[provider.account.id], let account = accounts[look.accountID] else { continue }
            if look.readAny { check.checked.append(account) }
            if let problem = look.problem {
                check.problems[look.accountID] = problem
                Log.failure("loose ends", "\(account.label) was not read whole: \(problem)")
            }
            if look.cutShort { check.cutShort.insert(look.accountID) }
            if let drafts = look.drafts { check.drafts += drafts } else { check.draftsUnread.insert(look.accountID) }
            for var thread in look.threads where !thread.messages.isEmpty {
                thread.accountID = look.accountID
                if look.inInbox.contains(thread.id) { check.inInbox.insert(thread.key) }
                if seen.insert(thread.key).inserted { found.append(thread) }
            }
        }
        let rules = store.senderRules()
        check.rows = rows(kept: found).map { row in
            var row = row
            (row.thread, row.senderRule) = InboxRow.applying(rules, to: row.thread)
            return row
        }
        check.letGo = store.letGo()
        return check
    }

    public func setLetGo(threadKey: String, messageID: String?) async throws {
        try store.setLetGo(threadKey: threadKey, messageID: messageID)
    }

    private func accountLabel(for accountID: String) -> String {
        accounts[accountID]?.label ?? "an account"
    }

    /// Files fetched this launch, by thread, message and attachment, so a second click opens the same file.
    private var fetchedFiles: [String: URL] = [:]

    /// Only from a click on the file. Fetched once per launch; the same file is handed back after that while it is still there.
    /// Gmail can hand out a new attachment id each time a message is fetched, so the file is found by its message and name, and
    /// the id the cache holds now is the one asked for.
    public func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        let key = "\(threadKey)#\(messageID)#\(name)"
        if let known = fetchedFiles[key], FileManager.default.fileExists(atPath: PortablePath.fileSystemPath(for: known)) { return known }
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
        if store.snooze(threadKey: threadKey)?.woke == true {
            noteEdit(threadKey)
            Log.attempt("store", "promoteOlderSnoozeToInbox") { try store.promoteOlderSnoozeToInbox(threadKey: threadKey) }
            Log.attempt("store", "deleteSnooze") { try store.deleteSnooze(threadKey: threadKey) }
            if !thread.isUnread { publish() }
        }
        let wasUnread = thread.isUnread
        if wasUnread {
            var read = thread
            read.isUnread = false
            beginEdit(threadKey)
            Log.attempt("store", "upsert") { try store.upsertPreservingInbox(read, defaultInInbox: true) }
            publish()
        }
        defer { if wasUnread { endEdit(threadKey) } }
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
        let engine = self.engine
        let providers = providerList
        var status: EngineStatus?
        var everyoneOK = true
        // Each account's mail lands when it arrives. One that is slow or can't be reached holds back only itself, and so does
        // the look at which model is ready.
        await withTaskGroup(of: PassResult.self) { group in
            group.addTask { .engine(await engine.status()) }
            for provider in providers {
                let accountID = provider.account.id
                let labelSyncMode = provider.labelSyncMode
                group.addTask { [accountID, labelSyncMode, provider] in
                    async let inboxFetch = Self.fetchInboxResult(from: provider, limit: Self.fetchLimit)
                    async let labelsFetch = Self.fetchLabelsResult(from: provider)
                    return .inbox(InboxFetchOutcome(
                        accountID: accountID,
                        labelSyncMode: labelSyncMode,
                        result: await inboxFetch,
                        labelsResult: await labelsFetch
                    ))
                }
            }
            var waitingFor = providers.count + 1
            for await result in group {
                if Task.isCancelled { return }
                waitingFor -= 1
                switch result {
                case .engine(let read): status = read
                case .inbox(let outcome):
                    if !applyFetched(outcome, startGeneration: startGeneration) { everyoneOK = false }
                    // The last one is shown below, with the time of the sync.
                    if waitingFor > 0 { publish() }
                }
            }
        }
        guard !Task.isCancelled, let status else { return }
        editedAt = editedAt.filter { $0.value > startGeneration }
        meta.engine = status
        if !providers.isEmpty && everyoneOK { meta.lastSync = now() }
        Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
        publish()

        if status == .ready { startBriefingIfIdle() }
    }

    private struct InboxFetchOutcome: Sendable {
        let accountID: String
        let labelSyncMode: MailLabelSyncMode
        let result: Result<[MailThread], Error>
        let labelsResult: Result<[MailLabel], Error>
    }

    /// What a sync pass waits for: every account's inbox, and which model is ready.
    private enum PassResult: Sendable {
        case inbox(InboxFetchOutcome)
        case engine(EngineStatus)
    }

    /// Writes one account's fetched mail and labels. False when any of it could not be read or kept.
    private func applyFetched(_ outcome: InboxFetchOutcome, startGeneration: Int) -> Bool {
        // An account removed while this fetch was out is not written back.
        guard self.providers[outcome.accountID] != nil else { return true }
        // Sends, archives and reads made while this fetch was out (or still awaiting their provider RPC) are newer than what it brought back.
        let protected = Set(editedAt.filter { $0.value > startGeneration }.keys).union(inFlightEdits.keys)
        let accountID = outcome.accountID
        let accountKind = accounts[accountID]?.kind
        var fetchedLabels: [MailLabel]?
        switch outcome.labelsResult {
        case .success(let labels):
            fetchedLabels = labels
            if outcome.labelSyncMode == .remote, !labels.isEmpty || accountKind != .outlook {
                Log.attempt("store", "replaceRemoteLabels") {
                    try store.replaceRemoteLabels(accountID: accountID, with: labels, now: now())
                }
            }
        case .failure(let error):
            // Non-fatal: retain cached labels without failing inbox sync.
            Log.failure("sync", "\(accounts[accountID]?.label ?? "an account") labels were not read", error)
        }

        let threads: [MailThread]
        var unread: [String] = []
        var partialError: Error?
        switch outcome.result {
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
            return false
        }
        let clean = threads.filter { !$0.messages.isEmpty }.map { thread -> MailThread in
            var thread = thread
            thread.accountID = accountID
            return thread
        }
        if let labels = fetchedLabels,
           (accountKind == .outlook || (labels.isEmpty && outcome.labelSyncMode != .localOnly && accountKind != .gmail)) {
            let discoveredIDs = clean.flatMap(\.labelIDs)
            if !discoveredIDs.isEmpty {
                Log.attempt("store", "ensureDiscoveredLabels") {
                    try store.ensureDiscoveredLabels(accountID: accountID, ids: discoveredIDs, isLocalOnly: false, now: now())
                }
            }
        }
        let keep = protected.union(unread.map { MailThread(id: $0, accountID: accountID, subject: "", messages: []).key })
        do {
            // A fetch that came back full only reached so far: older inbox mail was not asked about, so it is not archived.
            try store.replaceInbox(accountID: accountID, with: clean, protecting: keep, windowFull: threads.count + unread.count >= Self.fetchLimit)
            meta.accountErrors[accountID] = partialError.map(Self.short)
            if let partialError {
                Log.failure("sync", "\(accounts[accountID]?.label ?? "an account"): \(unread.count) threads were not read", partialError)
            }
        } catch {
            meta.accountErrors[accountID] = Self.short(error)
            Log.failure("store", "the fetched inbox was not kept", error)
            return false
        }
        return partialError == nil
    }

    // MARK: Brief queue

    private enum BriefOutcome { case succeeded, failed, cancelled }

    private func startBriefingIfIdle() {
        if briefTask != nil {
            briefRescanNeeded = true
            return
        }
        briefRescanNeeded = false
        briefTask = Task { await self.drainBriefs() }
    }

    /// Lets tests (and anything else that cares) wait for the briefs (and any opt-in auto-apply tasks) a pass queued.
    func waitForBriefs() async {
        await briefTask?.value
        while !autoApplyTasks.isEmpty {
            let pending = Array(autoApplyTasks.values)
            for task in pending { await task.value }
        }
    }

    /// Threads Claude should read next: in the inbox, not bulk, someone else wrote last, no brief for that message yet,
    /// and not waiting out a backoff. Newest first, at most `maxBriefsPerPass`.
    private func briefJobs() -> [BriefJob] {
        let inbox: [MailThread]
        let briefed: [String: String]
        let rules: [String: SenderRule]
        do {
            inbox = try store.inboxThreadsThrowing()
            briefed = try store.briefedMessageIDsThrowing(for: inbox.map(\.key))
            rules = try store.senderRulesThrowing()
        } catch {
            Log.failure("store", "could not read inbox for briefing", error)
            return []
        }
        // Prune stale backoff entries whose thread left the inbox or received a newer incoming message.
        let activeFailureKeys = Set(inbox.compactMap { thread -> String? in
            guard let incoming = thread.lastIncoming else { return nil }
            return "\(thread.key)#\(incoming.id)"
        })
        if !briefFailures.isEmpty {
            briefFailures = briefFailures.filter { activeFailureKeys.contains($0.key) }
        }
        let at = now()
        var jobs: [BriefJob] = []
        for stored in inbox {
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
        defer {
            briefTask = nil
            briefRescanNeeded = false
        }
        let engine = self.engine
        var trippedCircuit = false
        repeat {
            briefRescanNeeded = false
            var pending = briefJobs()[...]
            guard !pending.isEmpty else { break }
            let today = now()
            var consecutiveFailures = 0
            struct BriefOutcome: Sendable {
                let job: BriefJob
                let result: Result<Brief, Error>
            }
            await withTaskGroup(of: BriefOutcome.self) { group in
                func launch(_ job: BriefJob) {
                    let accountLabels = (try? store.labelsThrowing(for: job.account.id)) ?? []
                    group.addTask { [job, accountLabels] in
                        do {
                            return BriefOutcome(
                                job: job,
                                result: .success(try await engine.brief(for: job.thread, account: job.account, today: today, userLabels: accountLabels))
                            )
                        } catch {
                            return BriefOutcome(job: job, result: .failure(error))
                        }
                    }
                }
                for _ in 0..<Self.maxConcurrentBriefs {
                    guard let job = pending.popFirst() else { break }
                    launch(job)
                }
                while let outcome = await group.next() {
                    switch land(outcome.job, outcome.result) {
                    case .succeeded:
                        consecutiveFailures = 0
                    case .cancelled:
                        break
                    case .failed:
                        consecutiveFailures += 1
                        if consecutiveFailures >= Self.briefCircuitBreakerThreshold {
                            trippedCircuit = true
                            pending.removeAll()
                            let currentStatus = await engine.status()
                            if currentStatus != .ready {
                                meta.engine = currentStatus
                                Log.attempt("store", "saveSyncMeta") { try store.saveSyncMeta(meta) }
                                publish()
                                group.cancelAll()
                            }
                        }
                    }
                    if !trippedCircuit, !Task.isCancelled, let next = pending.popFirst() { launch(next) }
                }
            }
        } while briefRescanNeeded && !trippedCircuit && !Task.isCancelled
    }

    /// Stores a brief and publishes. When a label has explicit user opt-in (`autoApply == true`) and calibrated
    /// confidence >= `MailLabelAI.autoApplyThreshold` (and was never dismissed or removed by the user), spawns a safe
    /// async auto-apply task; otherwise suggestions stay UI-only chips.
    private func land(_ job: BriefJob, _ result: Result<Brief, Error>) -> BriefOutcome {
        switch result {
        case .success(var brief):
            brief.threadKey = job.thread.key
            brief.messageID = job.messageID
            // A newer message may have arrived while Claude was reading; then this brief is already stale. Drop it. So is a brief
            // whose account was removed while it was being written.
            guard accounts[job.thread.accountID] != nil, let stored = store.thread(key: job.thread.key), stored.lastIncoming?.id == job.messageID else {
                return .succeeded
            }
            let accountLabels = (try? store.labelsThrowing(for: job.account.id)) ?? []
            var labelsByID: [String: MailLabel] = [:]
            labelsByID.reserveCapacity(accountLabels.count)
            for label in accountLabels {
                guard label.kind == .user,
                      !MailLabelSafety.isSystemLabelID(label.id),
                      !MailLabelSafety.isForbiddenSafetyLabel(label.id) else { continue }
                labelsByID[label.id] = label
            }
            let dismissed = store.dismissedLabelIDs(for: job.thread.key)
            let alreadyApplied = Set(stored.labelIDs)
            let allowedIDs = Set(labelsByID.keys).subtracting(alreadyApplied).subtracting(dismissed)

            var filtered = MailLabelAI.sanitizeSuggestions(brief.suggestedLabels ?? [], allowedIDs: allowedIDs)
            var autoApplyIDs: [String] = []
            for idx in filtered.indices {
                let suggestion = filtered[idx]
                guard let label = labelsByID[suggestion.labelID],
                      label.autoApply,
                      suggestion.confidence >= MailLabelAI.autoApplyThreshold,
                      !MailLabelSafety.isSystemLabelID(label.id),
                      !MailLabelSafety.isForbiddenSafetyLabel(label.id) else {
                    filtered[idx].autoApplied = false
                    continue
                }
                filtered[idx].autoApplied = true
                autoApplyIDs.append(label.id)
            }
            brief.suggestedLabels = filtered.isEmpty ? nil : filtered

            briefFailures[job.failureKey] = nil
            Log.attempt("store", "save") { try store.save(brief) }
            publish()

            if !autoApplyIDs.isEmpty {
                let token = UUID()
                let threadKey = job.thread.key
                autoApplyTasks[token] = Task { [weak self] in
                    guard let self else { return }
                    await self.applyAutoLabels(threadKey: threadKey, labelIDs: autoApplyIDs)
                    await self.finishAutoApplyTask(token)
                }
            }
            return .succeeded
        case .failure(let error):
            if error is CancellationError || Task.isCancelled { return .cancelled }
            let attempts = (briefFailures[job.failureKey]?.attempts ?? 0) + 1
            // No subject or sender: only that a brief failed, how many times, and the engine's own reason.
            Log.failure("brief", "an email was not read (try \(attempts))", error)
            briefFailures[job.failureKey] = BriefFailure(attempts: attempts, retryAt: now().addingTimeInterval(Self.backoff(attempts: attempts)))
            return .failed
        }
    }

    private func finishAutoApplyTask(_ token: UUID) {
        autoApplyTasks.removeValue(forKey: token)
    }

    /// Applies opt-in AI auto-labels to a thread after double-checking user opt-in, dismissal history, existing labels,
    /// and hard safety invariants. Rolls back cleanly on provider failure and never throws into the background loop.
    private func applyAutoLabels(threadKey: String, labelIDs: [String]) async {
        guard !labelIDs.isEmpty, !Task.isCancelled else { return }
        guard let (thread, provider) = try? lookup(threadKey) else { return }
        let accountID = thread.accountID.lowercased()
        let dismissed = store.dismissedLabelIDs(for: threadKey)
        let accountLabels = (try? store.labelsThrowing(for: accountID)) ?? []
        let optedInIDs = Set(accountLabels.compactMap { label -> String? in
            guard label.kind == .user,
                  label.autoApply,
                  !MailLabelSafety.isSystemLabelID(label.id),
                  !MailLabelSafety.isForbiddenSafetyLabel(label.id) else { return nil }
            return label.id
        })
        let existingSet = Set(thread.labelIDs)
        let toApply = MailLabelSafety.normalizeUserLabelIDs(labelIDs).filter { id in
            optedInIDs.contains(id) && !dismissed.contains(id) && !existingSet.contains(id)
        }
        guard !toApply.isEmpty else { return }
        do {
            try MailLabelSafety.validateMutation(add: toApply, remove: [])
        } catch {
            Log.failure("mail", "auto-apply label blocked by safety guard", error)
            return
        }

        beginEdit(threadKey)
        defer { endEdit(threadKey) }

        var localOnlySet = Set(accountLabels.filter(\.isLocalOnly).map(\.id))
        if let existingLocal = try? store.localOnlyLabelIDs(for: [threadKey])[threadKey] {
            localOnlySet.formUnion(existingLocal)
        }
        let nextIDs = MailLabelSafety.normalizeUserLabelIDs(Array(existingSet.union(toApply)))
        do {
            try store.setThreadLabels(
                threadKey: threadKey,
                accountID: accountID,
                labelIDs: nextIDs,
                localOnlyIDs: localOnlySet
            )
        } catch {
            Log.failure("mail", "auto-apply label cache write failed", error)
            return
        }
        publish()

        let remoteAdd = toApply.filter { !localOnlySet.contains($0) }.sorted()
        guard !remoteAdd.isEmpty else { return }
        do {
            try await provider.modifyLabels(threadID: thread.id, add: remoteAdd, remove: [])
        } catch {
            Log.failure("mail", "auto-apply label provider call failed; rolling back", error)
            if let latest = try? store.threadsThrowing(keys: [threadKey])[threadKey] {
                let reverted = MailLabelSafety.normalizeUserLabelIDs(
                    Array(Set(latest.labelIDs).subtracting(toApply))
                )
                noteEdit(threadKey)
                try? store.setThreadLabels(
                    threadKey: threadKey,
                    accountID: accountID,
                    labelIDs: reverted,
                    localOnlyIDs: localOnlySet
                )
            }
            if var cachedBrief = store.brief(threadKey: threadKey), var suggestions = cachedBrief.suggestedLabels {
                let rolledSet = Set(toApply)
                for idx in suggestions.indices where rolledSet.contains(suggestions[idx].labelID) {
                    suggestions[idx].autoApplied = false
                }
                cachedBrief.suggestedLabels = suggestions
                try? store.save(cachedBrief)
            }
            publish()
        }
    }

    static func backoff(attempts: Int) -> TimeInterval {
        let exponent = min(max(attempts, 1) - 1, 30)
        return min(firstBriefBackoff * Double(Int64(1) << exponent), maxBriefBackoff)
    }

    // MARK: Snapshot

    /// The snapshot subscribers have most recently been given.
    var currentSnapshot: InboxSnapshot { hub.snapshot }

    private func publish() {
        do {
            let next = try Self.makeSnapshot(store: store, accounts: accounts, meta: meta, now: now())
            guard next != hub.snapshot else { return }
            hub.publish(next)
        } catch {
            Log.failure("store", "snapshot read failed", error)
        }
    }

    /// Publishes again if a snoozed thread's time has come or a follow-up newly became due.
    public func wakeDue() {
        let at = now()
        let snoozes = store.snoozes()
        let unWokenDue = snoozes.values.filter { !$0.woke && $0.until <= at }
        if !unWokenDue.isEmpty {
            let inboxKeys = store.inboxThreadKeys(withOlder: Set(unWokenDue.map(\.threadKey)))
            if unWokenDue.contains(where: { inboxKeys.contains($0.threadKey) }) {
                publish()
                return
            }
        }
        let followUps = store.followUps()
        let alreadyDueOnRows = Set(hub.snapshot.rows.compactMap { $0.followUp != nil ? $0.id : nil })
        if followUps.values.contains(where: { FollowingUp.isDue($0, now: at) && !alreadyDueOnRows.contains($0.threadKey) }) {
            publish()
        }
    }

    /// Snoozed threads leave `rows` for `snoozed` until they wake; one that has woken leads its group, unread on this Mac.
    static func makeSnapshot(store: MailStore, accounts: [String: MailAccount], meta: SyncMeta, now: Date) throws -> InboxSnapshot {
        let snoozes = try store.snoozesThrowing()
        let followUps = try store.followUpsThrowing()
        let rules = try store.senderRulesThrowing()
        let inbox = try store.inboxThreadsThrowing(withOlder: Set(snoozes.keys))

        let inboxActive = inbox.compactMap { stored -> (MailThread, MailAccount)? in
            guard let account = accounts[stored.accountID] else { return nil }
            return (stored, account)
        }
        let inboxKeys = inboxActive.map { $0.0.key }
        let inboxKeySet = Set(inboxKeys)

        let dueFollowUpKeys = followUps.values
            .filter { !inboxKeySet.contains($0.threadKey) && FollowingUp.isDue($0, now: now) }
            .map(\.threadKey)
        let dueFollowUpThreads = try store.threadsThrowing(keys: dueFollowUpKeys)

        let allActiveKeys = inboxKeys + Array(dueFollowUpThreads.keys)
        let briefs = try store.briefsThrowing(for: inboxKeys)
        let links = try store.linksThrowing(for: allActiveKeys)
        let events = try store.eventLinksThrowing(for: allActiveKeys)

        let rows = inboxActive.map { stored, account -> InboxRow in
            let (thread, rule) = InboxRow.applying(rules, to: stored)
            let brief = briefs[thread.key].flatMap { $0.messageID == thread.lastIncoming?.id ? AutomatedMail.guarded($0, for: thread) : nil }
            var row = InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }.sorted { left, right in
            left.thread.lastDate != right.thread.lastDate ? left.thread.lastDate > right.thread.lastDate : left.id < right.id
        }

        let split = Snoozing.apply(snoozes, to: rows, now: now)
        // Reminders that have come back: a thread out of the inbox (archived, Sent) shows again here, on this Mac only.
        let inRows = Set(split.rows.map(\.id)).union(split.snoozed.map(\.id))
        let kept = dueFollowUpKeys.compactMap { key -> InboxRow? in
            guard !inRows.contains(key), let stored = dueFollowUpThreads[key], let account = accounts[stored.accountID] else { return nil }
            let (thread, rule) = InboxRow.applying(rules, to: stored)
            var row = InboxRow(thread: thread, account: account, brief: nil, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }
        let waiting = FollowingUp.apply(followUps, to: split.rows, kept: kept, now: now)
        Log.attempt("store", "recordWakeAndAnswered") {
            try store.recordWakeAndAnswered(woke: split.woke, answeredFollowUps: waiting.answered)
        }
        let activeAccountIDs = Set(accounts.keys.map { $0.lowercased() })
        let activeLabels = try store.labelsThrowing().filter { activeAccountIDs.contains($0.accountID) }
        let labelCounts = try store.labelCountsThrowing().filter { key, _ in
            guard let slash = key.firstIndex(of: "/") else { return false }
            return activeAccountIDs.contains(String(key[..<slash]))
        }
        let labelUnreadCounts = try store.labelUnreadCountsThrowing().filter { key, _ in
            guard let slash = key.firstIndex(of: "/") else { return false }
            return activeAccountIDs.contains(String(key[..<slash]))
        }
        var snapshot = InboxSnapshot(
            rows: waiting.rows,
            engine: meta.engine,
            lastSync: meta.lastSync,
            readUpTo: rows.compactMap { $0.brief?.generatedAt }.max(),
            accountErrors: meta.accountErrors.filter { accounts[$0.key] != nil },
            snoozed: split.snoozed,
            olderNotFetched: try store.olderInboxCountThrowing(accounts: Set(accounts.keys)),
            labels: activeLabels,
            labelCounts: labelCounts,
            labelUnreadCounts: labelUnreadCounts
        )
        snapshot.followUps = followUps.filter { !waiting.answered.contains($0.key) }
        return snapshot
    }

    // MARK: Helpers

    private func noteEdit(_ key: String) {
        editGeneration += 1
        editedAt[key] = editGeneration
    }

    private func beginEdit(_ key: String) {
        inFlightEdits[key, default: 0] += 1
        noteEdit(key)
    }

    private func endEdit(_ key: String) {
        noteEdit(key)
        if let count = inFlightEdits[key] {
            if count <= 1 { inFlightEdits[key] = nil } else { inFlightEdits[key] = count - 1 }
        }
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

    private static func fetchInboxResult(from provider: MailProvider, limit: Int) async -> Result<[MailThread], Error> {
        do { return .success(try await provider.fetchInbox(limit: limit)) }
        catch { return .failure(error) }
    }

    private static func fetchLabelsResult(from provider: MailProvider) async -> Result<[MailLabel], Error> {
        do { return .success(try await provider.fetchLabels()) }
        catch { return .failure(error) }
    }

    private static let missingThread = MailError("That email isn't in the cache any more. Refresh and try again.")

    private static func short(_ error: Error) -> String {
        let text = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return line.count > 200 ? String(line.prefix(200)) + "…" : (line.isEmpty ? "Couldn't fetch mail." : line)
    }
}
