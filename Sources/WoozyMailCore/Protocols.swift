// The seams between Woozy Mail's parts: mail providers, the Claude engine, the Woozy Todo bridge, and the one service the app talks to.
import Foundation

public struct MailError: Error, LocalizedError, Hashable, Sendable {
    public var message: String
    /// True when the request may have reached the other side before it failed (a timeout, a connection lost part-way). For a
    /// read it changes nothing; for a send it means the email may have gone.
    public var noAnswer = false
    public init(_ message: String, noAnswer: Bool = false) { self.message = message; self.noAnswer = noAnswer }
    public var errorDescription: String? { message }
}

/// Why a send did not finish. The three are kept apart because what the app may offer next differs: only the first is safe to
/// send again without looking.
public enum SendFailure: Error, LocalizedError, Hashable, Sendable {
    /// Refused before anything went.
    case notSent(String)
    /// The provider gave no clear answer (no message id, a timeout, a dropped connection): the email may have gone.
    case unknown(String)
    /// Someone wrote on the thread after the reply was written, so it was held back. `id` is that newer message.
    case newerMessage(id: String, from: String?)

    public var errorDescription: String? {
        switch self {
        case .notSent(let why), .unknown(let why): why
        case .newerMessage(_, let from): "\(from ?? "Someone") wrote again on this thread after your reply was written."
        }
    }

    /// The failure a provider's error amounts to: its own verdict when it gave one, a timeout or a lost connection as unknown,
    /// anything else as not sent.
    public static func from(_ error: Error) -> SendFailure {
        if let failure = error as? SendFailure { return failure }
        if error is CommandTimedOut { return .unknown(error.localizedDescription) }
        if let mail = error as? MailError, mail.noAnswer { return .unknown(mail.message) }
        return .notSent(error.localizedDescription)
    }
}

/// Thrown by `fetchInbox` when the inbox list was read but some of its threads were not. `threads` are the ones that were read.
/// The service keeps its cached copies of `failedThreadIDs` as they are and states that the account's last sync failed, so a thread
/// that could not be read never silently drops out of the inbox.
public struct PartialInboxFetch: Error, LocalizedError, Sendable {
    public var threads: [MailThread]
    public var failedThreadIDs: [String]
    public var message: String
    public init(threads: [MailThread], failedThreadIDs: [String], message: String) {
        self.threads = threads; self.failedThreadIDs = failedThreadIDs; self.message = message
    }
    public var errorDescription: String? { message }
}

/// One mailbox backend (Gmail through the gog CLI, Outlook through Microsoft Graph).
public protocol MailProvider: Sendable {
    var account: MailAccount { get }
    /// The newest inbox threads, each with its full cleaned messages, newest thread first. Throws `PartialInboxFetch` when some
    /// threads could not be read, so they are never mistaken for archived.
    func fetchInbox(limit: Int) async throws -> [MailThread]
    func fetchThread(id: String) async throws -> MailThread
    /// Sends a plain-text reply on the thread: to everyone on its last incoming message when `replyAll`, else to its sender alone,
    /// with the files in `attachments`. Returns the new message id, or "" when the provider gives none back (Outlook).
    /// Called only from an explicit Send click.
    /// `answering` is the newest incoming message when the reply was written: if someone has written since, nothing is sent and
    /// `SendFailure.newerMessage` is thrown. Nil skips that check.
    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String
    /// Sends a new plain-text email, not a reply, with the files in `attachments`. Returns the new message id, or "" when the
    /// provider gives none back. Called only from an explicit Send click.
    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String
    /// Takes the thread out of the inbox. Never deletes.
    func archive(threadID: String) async throws
    /// Puts an archived thread back in the inbox.
    func unarchive(threadID: String) async throws
    func markRead(threadID: String) async throws
    /// Only from a Mark as unread click or key.
    func markUnread(threadID: String) async throws
    /// Stars (Gmail) or flags (Outlook) the thread, or takes that off. Only from a click or key.
    func setStarred(threadID: String, _ on: Bool) async throws
    /// Threads anywhere in the mailbox matching the query, newest first, each with its full cleaned messages. Reads only.
    func search(_ query: String, limit: Int) async throws -> [MailThread]
    /// The same search, delivered in batches as threads are read: the first batch holds the first 10 to 12 hits, newest first,
    /// then later ones follow in order. The stream ends when the last batch has gone, or throws when nothing could be read.
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error>
    /// Fetches one attached file to a file on this Mac and returns where it is. Only from a click on the file, or, for a calendar
    /// file of a few kilobytes, when its email is opened, so its invitation can be read (it is parsed as text, never opened).
    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL
    /// How this provider syncs user labels (remote API, IMAP keywords, or local-only).
    var labelSyncMode: MailLabelSyncMode { get }
    /// Lists all user-managed labels on this account. Read-only.
    func fetchLabels() async throws -> [MailLabel]
    /// Creates a new user label on this account. Only from explicit user action.
    func createLabel(name: String, colorHex: String?) async throws -> MailLabel
    /// Renames and/or recolors an existing user label. Only from explicit user action.
    func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel
    /// Adds and/or removes user labels on a thread. Must reject TRASH/SPAM/DRAFT via `MailLabelSafety.validateMutation`.
    func modifyLabels(threadID: String, add: [String], remove: [String]) async throws
    /// Like `search`, and says how many of the threads found could not be read. For lists that must not pass for whole.
    func searchReading(_ query: String, limit: Int) async throws -> SearchReading
    /// Emails started in the mailbox and never sent, newest first, or nil when this mailbox's drafts can't be listed. Reads only.
    func unsentDrafts(limit: Int) async throws -> [UnsentDraft]?
}

public extension MailProvider {
    func searchReading(_ query: String, limit: Int) async throws -> SearchReading {
        SearchReading(threads: try await search(query, limit: limit))
    }
    func unsentDrafts(limit: Int) async throws -> [UnsentDraft]? { nil }
    /// A provider with no progressive read delivers its whole search as one batch.
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await search(query, limit: limit))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    /// Reply all with no files: what a reply was before the reply pane could choose.
    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL]) async throws -> String {
        try await sendReply(threadID: threadID, body: body, replyAll: replyAll, attachments: attachments, answering: nil)
    }
    func sendReply(threadID: String, body: String) async throws -> String {
        try await sendReply(threadID: threadID, body: body, replyAll: true, attachments: [])
    }
    func sendNew(to: [String], cc: [String], subject: String, body: String) async throws -> String {
        try await sendNew(to: to, cc: cc, bcc: [], subject: subject, body: body, attachments: [])
    }
    var labelSyncMode: MailLabelSyncMode { .localOnly }
    func fetchLabels() async throws -> [MailLabel] { [] }
    func createLabel(name: String, colorHex: String?) async throws -> MailLabel {
        throw MailError("Creating labels isn't supported for \(account.label).")
    }
    func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel {
        throw MailError("Editing labels isn't supported for \(account.label).")
    }
    func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
    }
}

/// Claude, run with no tools at all over untrusted email text.
public protocol BriefEngine: Sendable {
    func status() async -> EngineStatus
    /// `today` anchors relative dates ("by Friday"). A deadline is returned only when its quote is in the thread and names a date.
    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief
    /// Same as `brief(for:account:today:)`, also evaluating the account's user labels for AI suggestions / opt-in auto-apply.
    func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief
    /// Writes reply text. Called only after the user clicks Draft reply and picks or types a direction.
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String
    /// The same, with what the app worked out for it: calendar facts, and how he greets and signs off to this person.
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String
    /// Changes a reply already in the box as `instruction` says ("shorter", "add that I'll bring the laptop") and leaves the
    /// rest alone. Called only when the user asks for the change.
    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String
    /// Reads the visible words of an event page the user asked to have read, and returns the event they state, or nil. The
    /// words are untrusted. `today` anchors relative dates.
    func event(in page: EventPage, today: Date) async throws -> BriefEvent?
    /// Writes the body of a new email from what the user said it should say. `known` is true when the user has written to
    /// this person before, which sets how formal the sign-off is. Called only from the compose pane's Write button.
    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String
    /// Looks through one thread for the event it is about, because the user clicked Add to calendar on it. Nil when the
    /// thread states no day for anything.
    func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent?
}

public extension BriefEngine {
    /// An engine that does not evaluate user labels falls back to standard briefing.
    func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        try await brief(for: thread, account: account, today: today)
    }
    /// An engine that only briefs and drafts finds no events in pages.
    func event(in page: EventPage, today: Date) async throws -> BriefEvent? { nil }
    func event(for thread: MailThread, account: MailAccount, today: Date) async throws -> BriefEvent? { nil }
    func compose(to name: String, subject: String, direction: String, known: Bool, voice: VoiceProfile) async throws -> String {
        throw MailError("Nothing on this Mac can write that email for you right now. You can still type it.")
    }
    /// An engine that takes no context drafts without it.
    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile, context: DraftContext) async throws -> String {
        try await draft(for: thread, brief: brief, direction: direction, voice: voice)
    }
    func adjust(draft: String, instruction: String, for thread: MailThread, voice: VoiceProfile) async throws -> String {
        throw MailError("Nothing on this Mac can change the reply for you right now. You can still edit it yourself.")
    }
}

/// Writes to the user's calendar. Nothing here runs except from a click.
public protocol CalendarBridge: Sendable {
    /// Adds the event to the main calendar of `event.accountEmail`. Only ever called from an Add to calendar click. Invites nobody.
    func addEvent(_ event: NewEvent) async throws -> CreatedEvent
    /// Takes back out an event this app added, for Undo. Never called for any other event.
    func removeEvent(_ event: CreatedEvent) async throws
}

/// Fetches one web page an email links to, on the user's click, and reads what it says about an event.
public protocol EventPageReading: Sendable {
    /// Throws a `MailError` in plain words when the page cannot be fetched or is not a page it is willing to fetch.
    func read(_ url: URL) async throws -> EventPage
}

/// Writes to Woozy Todo through its engine (`woozyctl`), never to its database directly.
public protocol TodoBridge: Sendable {
    func isAvailable() async -> Bool
    func addTask(_ task: NewTask) async throws -> CreatedTask
    /// Only after the user clicks "Mark done". Completion is never inferred.
    func completeTask(id: Int) async throws
    /// Known project names for the Make task picker. Empty when they cannot be read.
    func projects() async -> [String]
    /// Reverses the change that made a task, for Undo right after Make task. Woozy Todo refuses if the task changed since.
    func undoChange(id: String) async throws
}

/// The app's single door. The live one polls providers, caches to SQLite and asks Claude for briefs; the sample one serves made-up mail.
public protocol MailService: AnyObject, Sendable {
    /// Emits the current snapshot at once, then a new one after every change.
    func snapshots() -> AsyncStream<InboxSnapshot>
    func refreshNow() async
    /// Writes reply text for the thread. Only ever called from the Draft reply pane.
    func draft(threadKey: String, direction: String) async throws -> String
    /// The same, with facts the app worked out for the reply (what the calendar says about the day the email names).
    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String
    /// Changes the reply in the box as the user asked. Writes nothing anywhere and sends nothing.
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String
    func send(_ reply: OutgoingReply) async throws
    /// Sends a new email. Only ever called from the compose pane's Send.
    func sendNew(_ email: OutgoingEmail) async throws
    /// Writes the body of a new email from one line saying what it should say. Only from the compose pane's Write button.
    func composeDraft(to: [String], subject: String, direction: String) async throws -> String
    /// The accounts a new email can be sent from.
    func accounts() async -> [MailAccount]
    /// People who have written to the user, most recent first, for filling in To and Cc.
    func contacts() async -> [MailAddress]
    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink
    func completeTask(threadKey: String) async throws
    func archive(threadKey: String) async throws
    /// Mail that has left the inbox and is still kept on this Mac, newest first. Each can be opened, answered and moved back.
    func archived() async -> [InboxRow]
    /// Puts an archived thread back in the inbox. Only from a Move to inbox click.
    func unarchive(threadKey: String) async throws
    func markRead(threadKey: String) async
    /// Only from Mark as unread. Shows at once; throws, with the change taken back, when the mailbox refuses it.
    func markUnread(threadKey: String) async throws
    /// Only from Star or Remove star. Shows at once; throws, with the change taken back, when the mailbox refuses it.
    func setStarred(threadKey: String, _ on: Bool) async throws
    /// Searches the whole mailbox of every account, not just the inbox, and keeps what it finds on this Mac so each can be
    /// opened and answered. Reads only.
    func search(_ query: String, limit: Int) async throws -> [InboxRow]
    /// The same search, delivered as rows arrive: the first batch is the first 10 to 12 hits, newest first, then later ones.
    /// Each batch is already kept on this Mac like a search result. The stream throws when nothing could be read.
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error>
    /// The attached file on this Mac, fetched on the first click and reused after. Only from a click on the file, or, for a
    /// calendar file of a few kilobytes, when its email is opened, so its invitation can be read (parsed as text, never opened).
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL
    /// Hides the thread from the inbox on this Mac until `until`. Nothing is sent to the mailbox.
    func snooze(threadKey: String, until: Date) async throws
    /// Brings a snoozed thread back now (Wake now), or takes back a snooze just made (Undo). Nothing is sent to the mailbox.
    func unsnooze(threadKey: String) async
    /// Remind me if no reply: keeps the reminder on this Mac (replacing any on the thread). Nothing is sent and nothing moves in
    /// the mailbox; when it is due and nobody has answered, the thread comes back on this Mac under No reply yet.
    func setFollowUp(_ followUp: FollowUp) async throws
    /// Done waiting, or Undo of a reminder just set. Nothing is sent.
    func clearFollowUp(threadKey: String) async
    func projects() async -> [String]
    /// Always show, or always fold, mail from this address. Nil clears the rule. Changes nothing in the mailbox itself.
    func setSenderRule(_ rule: SenderRule?, for address: String) async
    /// The message's original HTML, or nil when it had none or it was not kept. Untrusted: show it only through `BodyHTML.document`.
    func bodyHTML(threadKey: String, messageID: String) async -> String?
    /// Reads one thread now if nothing has read its newest message yet. Called when such a thread is opened: receipts,
    /// newsletters and threads already answered are never read ahead of time, but one of them may still state an event.
    func readNow(threadKey: String) async
    /// Takes a task this app just made back out of Woozy Todo, for Undo.
    func undoTask(threadKey: String) async throws
    /// Adds the event to the calendar and links it to the thread. Only ever called from an Add to calendar click.
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink
    /// Works out what Add to calendar should add for this thread, from its click: the event its brief found, else one the
    /// engine finds on a closer look, else the event on the page it links to, else its due day as an all-day entry. Nil when
    /// the thread gives no day at all. Adds nothing itself.
    func findEvent(threadKey: String) async throws -> BriefEvent?
    /// Takes the thread's event back out of the calendar, for Undo.
    func removeEvent(threadKey: String) async throws
    /// Fetches one link of the thread, on the user's click, and returns the event its page states, or nil when it states none.
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent?
    /// Finds the accounts again after one was added, removed or renamed in Mail Accounts, and reads them without a relaunch.
    /// `renewing` are accounts whose sign-in or servers just changed; `forgetting` are removed ones whose cached mail goes too.
    func reloadAccounts(renewing: Set<String>, forgetting: Set<String>) async
    /// Clears cached briefs for current inbox threads and immediately rescans them with the active AI scanner.
    func rebriefInbox() async
    /// Re-evaluates the active AI engine's status immediately (e.g. after AI settings or credentials change) and publishes an updated snapshot.
    func refreshEngineStatus() async
    /// All user labels known across connected accounts, sorted by name.
    func labels() async -> [MailLabel]
    /// Creates a new user label on `accountID`. Explicit user action only.
    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel
    /// Renames or recolors an existing user label. Explicit user action only.
    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel
    /// Optimistically applies and/or removes user labels on `threadKey`, rolling back on provider failure.
    /// Rejects TRASH/SPAM/DRAFT with `MailLabelSafetyError` (-32022). Returns resulting sorted `labelIDs`.
    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String]
    /// Returns cached + remotely fetched threads carrying `labelID` on `accountID`, newest first. Read-only.
    func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow]
    /// Updates AI auto-apply and optional matching rule for a user label. Explicit user action only.
    func setLabelAIRule(accountID: String, labelID: String, autoApply: Bool, aiRule: String?) async throws -> MailLabel
    /// Persists dismissal of a suggested user label on `threadKey` so it is never re-suggested or auto-applied.
    func dismissSuggestedLabel(threadKey: String, labelID: String) async throws
    /// "Anything left?": looks through every account's recent inbox and sent mail and its unsent drafts, and says which it could
    /// not read. Only when he opens or refreshes that list. Reads only.
    func looseEnds() async -> LooseEndsCheck
    /// Done waiting or Nothing needed on a thread, up to `messageID`; nil takes it back. Kept on this Mac, nothing is sent.
    func setLetGo(threadKey: String, messageID: String?) async throws
}

public extension MailService {
    func rebriefInbox() async {}
    func refreshEngineStatus() async {}
    func labels() async -> [MailLabel] { [] }
    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        throw MailError("Labels aren't supported here right now.")
    }
    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
        throw MailError("Labels aren't supported here right now.")
    }
    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        throw MailError("Labels aren't supported here right now.")
    }
    func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow] { [] }
    func setLabelAIRule(accountID: String, labelID: String, autoApply: Bool, aiRule: String?) async throws -> MailLabel {
        if MailLabelSafety.isForbiddenSafetyLabel(labelID) {
            throw MailLabelSafetyError(
                "Woozy Mail never modifies Trash, Spam, or Drafts via labels.",
                forbiddenLabelID: labelID
            )
        }
        if MailLabelSafety.isSystemLabelID(labelID) {
            throw MailError("System label '\(labelID)' cannot use AI label rules.")
        }
        throw MailError("AI label rules aren't supported here right now.")
    }
    func dismissSuggestedLabel(threadKey: String, labelID: String) async throws {}
    /// A stand-in that can't look says it checked nothing, so no list is ever called finished by it.
    func looseEnds() async -> LooseEndsCheck { LooseEndsCheck(at: Date()) }
    func setLetGo(threadKey: String, messageID: String?) async throws {
        throw MailError("That can't be kept here right now.")
    }
    /// A service that keeps no reminders (stand-ins in tests) says so in plain words.
    func setFollowUp(_ followUp: FollowUp) async throws {
        throw MailError("Reminders can't be kept here right now.")
    }
    func clearFollowUp(threadKey: String) async {}
    /// A service whose accounts never change (stand-ins in tests) has nothing to find again.
    func reloadAccounts(renewing: Set<String>, forgetting: Set<String>) async {}
    /// A service that takes no facts drafts without them.
    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        try await draft(threadKey: threadKey, direction: direction)
    }
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        throw MailError("Nothing on this Mac can change the reply for you right now. You can still edit it yourself.")
    }
    /// A service with no progressive read delivers its whole search as one batch.
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await search(query, limit: limit))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
