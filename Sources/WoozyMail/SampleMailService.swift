// An in-memory MailService with the prototype's made-up mail (Nadia at Juniper Skincare, Maren at Fernhill, Kofi, Jonah, Northfield, receipts), canned drafts per direction, and working make task, send, complete and archive. Used by --demo, --snapshot and the tests. Touches no real mail.
import Foundation
import WoozyMailCore

final class SampleMailService: MailService, @unchecked Sendable {
    enum Scenario: Sendable {
        /// The prototype's inbox, Claude up to date.
        case standard
        /// Claude signed out: earlier briefs stay, one new email has none.
        case signedOut
        /// The prototype's inbox plus two automated emails the reader wrongly took as asking for a reply: a sign-in check from a
        /// no-reply sender (an action, so it stays in Needs you) and an appointment notice that asks to reply (just for reading).
        case automated
        /// The prototype's inbox read as three accounts feeding one inbox: two Gmail (Freelance, Personal) and one Outlook
        /// (Northfield, a made-up university). The same mail as `standard`; named for the account pictures and tests.
        case threeAccounts
        /// The standard inbox plus a plain-text email with a link whose words name another site and a reply with its quoted mail
        /// kept, for the link and quoted-text pictures.
        case links
        /// The prototype's inbox plus three invitation emails: a Gmail one that clashes, an Outlook series, and a cancelled one
        /// (SampleInvites.swift).
        case invites
    }

    static let freelance = MailAccount(email: "studio@woozy.example", kind: .gmail, label: "Freelance", colorIndex: 0)
    static let personal = MailAccount(email: "alex@woozy.example", kind: .gmail, label: "Personal", colorIndex: 2)
    static let northfield = MailAccount(email: "student@northfield.example", kind: .outlook, label: "Northfield", colorIndex: 1)

    private let lock = NSLock()
    private let clock: @Sendable () -> Date
    private let draftDelay: Duration
    private var threads: [MailThread] = []
    private var briefs: [String: Brief] = [:]
    private var links: [String: TaskLink] = [:]
    private var events: [String: EventLink] = [:]
    /// Threads archived here, newest archive first, so the Archived list has something to show.
    private var archivedThreads: [MailThread] = []
    /// Older mail that was never in this inbox: only a search of all mail finds it.
    private var olderThreads: [MailThread] = []
    /// Mail the user wrote, for the Sent list. New emails sent here join it at the top.
    private var sentThreads: [MailThread] = []
    /// Snoozes by thread key, kept here like the live service keeps them on this Mac.
    private var snoozes: [String: Snooze] = [:]
    /// "Remind me if no reply" by thread key, kept here like the live service keeps them on this Mac.
    private var followUps: [String: FollowUp] = [:]
    /// What "Anything left?" was told needs nothing more, kept here like the live service keeps it on this Mac.
    private var letGo: [String: String] = [:]
    /// Accounts "Anything left?" can't reach, with why, for the pictures and tests of that.
    var looseEndProblems: [String: String] {
        get { lock.withLock { _looseEndProblems } }
        set { lock.withLock { _looseEndProblems = newValue } }
    }
    private var _looseEndProblems: [String: String] = [:]
    /// The replies sent here, newest last, so tests can see who each was meant for.
    private(set) var sentReplies: [OutgoingReply] {
        get { lock.withLock { _sentReplies } }
        set { lock.withLock { _sentReplies = newValue } }
    }
    private var _sentReplies: [OutgoingReply] = []
    private var accounts: [String: MailAccount] = [:]
    private var cannedDrafts: [String: [String: String]] = [:]
    private var engine: EngineStatus
    private var accountErrors: [String: String]
    private var readUpTo: Date?
    private var lastSync: Date?
    private var nextTaskID = 101
    private var userLabels: [MailLabel] = []
    private var nextLabelNumber = 1
    private var dismissedSuggestions: Set<String> = []
    private var senderRules: [String: SenderRule] = [:]
    /// Original HTML by "threadKey#messageID", for the sample newsletter.
    private var htmlBodies: [String: String] = [:]
    private var continuations: [UUID: AsyncStream<InboxSnapshot>.Continuation] = [:]

    /// When set, `draft` throws this instead of writing. For showing and testing the inline error.
    var draftFailure: String? {
        get { lock.withLock { _draftFailure } }
        set { lock.withLock { _draftFailure = newValue } }
    }
    private var _draftFailure: String?

    /// When set, `send` waits this long first. For testing what the app does while a send is out.
    var sendDelay: Duration {
        get { lock.withLock { _sendDelay } }
        set { lock.withLock { _sendDelay = newValue } }
    }
    private var _sendDelay: Duration = .zero

    /// When set, `send` throws this instead of sending.
    var sendFailure: String? {
        get { lock.withLock { _sendFailure } }
        set { lock.withLock { _sendFailure = newValue } }
    }
    private var _sendFailure: String?

    /// When set, `send` ends this way instead of sending: refused, held back for a newer message, or with no clear answer.
    var sendOutcome: SendFailure? {
        get { lock.withLock { _sendOutcome } }
        set { lock.withLock { _sendOutcome = newValue } }
    }
    private var _sendOutcome: SendFailure?

    /// The sender writes again on a thread, the way mail arrives while a reply is open or waiting.
    func receive(on key: String, body: String) {
        lock.withLock {
            guard let index = threads.firstIndex(where: { $0.key == key }), let from = threads[index].lastIncoming?.from else { return }
            let thread = threads[index]
            threads[index].messages.append(MailMessage(id: "\(thread.id)-in\(thread.messages.count)", threadID: thread.id, from: from,
                                                       subject: "Re: \(thread.subject)", date: clock(), bodyText: body, snippet: String(body.prefix(80))))
        }
        publish()
    }

    init(scenario: Scenario = .standard, now: Date? = nil, draftDelay: Duration = .milliseconds(650), accountErrors: [String: String] = [:]) {
        let fixed = now
        self.clock = { fixed ?? Date() }
        self.draftDelay = draftDelay
        self.accountErrors = accountErrors
        self.engine = scenario == .signedOut ? .signedOut(fix: "claude auth login") : .ready
        seed(scenario: scenario, now: clock())
    }

    /// What `snapshots()` would emit right now. Lets tests and the snapshot renderer apply state without waiting on the stream.
    var current: InboxSnapshot { lock.withLock { makeSnapshot() } }

    // MARK: MailService

    func snapshots() -> AsyncStream<InboxSnapshot> {
        AsyncStream { continuation in
            let id = UUID()
            let first: InboxSnapshot = lock.withLock {
                continuations[id] = continuation
                return makeSnapshot()
            }
            continuation.yield(first)
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock { _ = self.continuations.removeValue(forKey: id) }
            }
        }
    }

    func refreshNow() async {
        lock.withLock { lastSync = clock() }
        publish()
    }

    private func findThread(_ key: String) -> MailThread? {
        threads.first { $0.key == key }
            ?? archivedThreads.first { $0.key == key }
            ?? olderThreads.first { $0.key == key }
            ?? sentThreads.first { $0.key == key }
    }

    func draft(threadKey: String, direction: String) async throws -> String {
        if draftDelay > .zero { try await Task.sleep(for: draftDelay) }
        return try lock.withLock {
            if let failure = _draftFailure { throw MailError(failure) }
            guard let thread = findThread(threadKey) else { throw MailError("That email is no longer in the inbox.") }
            if let canned = cannedDrafts[threadKey]?[direction] { return canned }
            return lineDraft(thread: thread, line: direction)
        }
    }

    /// The facts a draft was last asked for with, so a test can read what the app gathered.
    private(set) var lastFacts: [String] = []

    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        lock.withLock { lastFacts = facts }
        return try await draft(threadKey: threadKey, direction: direction)
    }

    /// A stand-in for the model: "shorter" keeps the first sentence, anything else is added as a sentence of its own.
    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        if draftDelay > .zero { try await Task.sleep(for: draftDelay) }
        if let failure = lock.withLock({ _draftFailure }) { throw MailError(failure) }
        var lines = draft.components(separatedBy: "\n\n")
        guard lines.count >= 3 else { return draft }
        let middle = lines[1..<lines.count - 1].joined(separator: " ")
        if instruction.lowercased().contains("short") {
            let first = middle.split(separator: ".", maxSplits: 1).first.map { $0 + "." } ?? middle
            lines.replaceSubrange(1..<lines.count - 1, with: [String(first)])
        } else {
            var added = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = added.first { added = first.uppercased() + added.dropFirst() }
            if let last = added.last, !".?!".contains(last) { added += "." }
            lines.replaceSubrange(1..<lines.count - 1, with: [middle + " " + added])
        }
        return lines.joined(separator: "\n\n")
    }

    func send(_ reply: OutgoingReply) async throws {
        let body = reply.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw MailError("There is nothing to send yet.") }
        let delay = sendDelay
        if delay > .zero { try await Task.sleep(for: delay) }
        if let failure = sendFailure { throw SendFailure.notSent(failure) }
        if let outcome = sendOutcome { throw outcome }
        try lock.withLock {
            let pool: ReferenceWritableKeyPath<SampleMailService, [MailThread]>? = threads.contains { $0.key == reply.threadKey } ? \.threads
                : archivedThreads.contains { $0.key == reply.threadKey } ? \.archivedThreads
                : olderThreads.contains { $0.key == reply.threadKey } ? \.olderThreads
                : sentThreads.contains { $0.key == reply.threadKey } ? \.sentThreads : nil
            guard let pool, let index = self[keyPath: pool].firstIndex(where: { $0.key == reply.threadKey }) else { throw MailError("That email is no longer in the inbox.") }
            var thread = self[keyPath: pool][index]
            // As the live providers do: a reply written before someone wrote again is held back.
            if let answering = reply.answering, let newest = thread.lastIncoming, newest.id != answering {
                throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
            }
            _sentReplies.append(reply)
            let me = accounts[thread.accountID].map { MailAddress(name: "Alex Chen", email: $0.email) } ?? MailAddress(email: thread.accountID)
            let to = thread.lastIncoming.map { [$0.from] } ?? []
            let message = MailMessage(id: "\(thread.id)-r\(thread.messages.count)", threadID: thread.id, from: me, to: to,
                                      subject: "Re: \(thread.subject)", date: clock(), bodyText: body, snippet: String(body.prefix(80)), isFromMe: true)
            thread.messages.append(message)
            self[keyPath: pool][index] = thread
            // As the live service does: a reply sent is the nudge, so the reminder on the thread is done.
            followUps[reply.threadKey] = nil
        }
        publish()
    }

    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink {
        let link: TaskLink = try lock.withLock {
            guard findThread(threadKey) != nil else { throw MailError("That email is no longer in the inbox.") }
            if let existing = links[threadKey] { return existing }
            let link = TaskLink(threadKey: threadKey, taskID: nextTaskID, title: task.title, project: task.project,
                                dueDate: task.deadline?.date, done: false, createdAt: clock(), changeID: "sample-\(nextTaskID)")
            nextTaskID += 1
            links[threadKey] = link
            return link
        }
        publish()
        return link
    }

    func completeTask(threadKey: String) async throws {
        try lock.withLock {
            guard var link = links[threadKey] else { throw MailError("This email has no task.") }
            link.done = true
            links[threadKey] = link
        }
        publish()
    }

    func archive(threadKey: String) async throws {
        try lock.withLock {
            guard let index = threads.firstIndex(where: { $0.key == threadKey }) else { throw MailError("That email is no longer in the inbox.") }
            archivedThreads.insert(threads.remove(at: index), at: 0)
            if let followUp = followUps[threadKey], FollowingUp.isDue(followUp, now: clock()) { followUps[threadKey] = nil }
        }
        publish()
    }

    /// New emails "sent" from the sample compose pane. Nothing ever leaves the Mac.
    private(set) var sentNew: [OutgoingEmail] {
        get { lock.withLock { _sentNew } }
        set { lock.withLock { _sentNew = newValue } }
    }
    private var _sentNew: [OutgoingEmail] = []

    func sendNew(_ email: OutgoingEmail) async throws {
        if draftDelay > .zero { try await Task.sleep(for: draftDelay) }
        lock.withLock {
            _sentNew.append(email)
            let id = "sent-new-\(_sentNew.count)"
            let me = MailAddress(name: "Alex Chen", email: accounts[email.accountID]?.email ?? email.accountID)
            let message = MailMessage(id: "\(id)-1", threadID: id, from: me, to: email.to.map { MailAddress(email: $0) }, cc: email.cc.map { MailAddress(email: $0) },
                                      subject: email.subject, date: clock(), bodyText: email.body, snippet: String(email.body.prefix(80)), isFromMe: true)
            sentThreads.insert(MailThread(id: id, accountID: email.accountID, subject: email.subject, messages: [message]), at: 0)
        }
    }

    func composeDraft(to: [String], subject: String, direction: String) async throws -> String {
        if draftDelay > .zero { try await Task.sleep(for: draftDelay) }
        var sentence = direction.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = sentence.first { sentence = first.uppercased() + sentence.dropFirst() }
        if let last = sentence.last, !".?!".contains(last) { sentence += "." }
        let name = lock.withLock { threads.flatMap(\.messages).first { $0.from.email.lowercased() == to.first?.lowercased() }?.from.displayName }
        return "Hi \(name.map { String($0.split(separator: " ").first ?? "there") } ?? "there"),\n\n\(sentence)\n\n" + (name == nil ? "Kind Regards,\nAlex" : "Cheers,\nAlex C")
    }

    func accounts() async -> [MailAccount] { [Self.freelance, Self.personal, Self.northfield] }

    func contacts() async -> [MailAddress] {
        lock.withLock {
            var seen: Set<String> = []
            return threads.sorted { $0.lastDate > $1.lastDate }.filter { !$0.isBulk }.compactMap { $0.lastIncoming?.from }.filter { seen.insert($0.email.lowercased()).inserted }
        }
    }

    func archived() async -> [InboxRow] {
        lock.withLock {
            archivedThreads.sorted { $0.lastDate > $1.lastDate }.compactMap { thread in
                accounts[thread.accountID].map { InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key]) }
            }
        }
    }

    /// For the picture modes: archives these straight away, with no Undo wait.
    func setArchiveForStills(_ keys: [String]) async {
        for key in keys { try? await archive(threadKey: key) }
    }

    func unarchive(threadKey: String) async throws {
        try lock.withLock {
            guard let index = archivedThreads.firstIndex(where: { $0.key == threadKey }) else { throw MailError("That email isn't in the archive.") }
            threads.append(archivedThreads.remove(at: index))
        }
        publish()
    }

    func markRead(threadKey: String) async {
        let changed: Bool = lock.withLock {
            var changed = false
            if snoozes[threadKey]?.woke == true { snoozes[threadKey] = nil; changed = true }
            if let i = threads.firstIndex(where: { $0.key == threadKey }), threads[i].isUnread { threads[i].isUnread = false; return true }
            if let i = archivedThreads.firstIndex(where: { $0.key == threadKey }), archivedThreads[i].isUnread { archivedThreads[i].isUnread = false; return true }
            if let i = olderThreads.firstIndex(where: { $0.key == threadKey }), olderThreads[i].isUnread { olderThreads[i].isUnread = false; return true }
            if let i = sentThreads.firstIndex(where: { $0.key == threadKey }), sentThreads[i].isUnread { sentThreads[i].isUnread = false; return true }
            return changed
        }
        if changed { publish() }
    }

    /// When set, star and mark as unread throw this, for showing and testing the rollback.
    var changeFailure: String? {
        get { lock.withLock { _changeFailure } }
        set { lock.withLock { _changeFailure = newValue } }
    }
    private var _changeFailure: String?

    /// Changes a thread wherever it is kept here: the inbox, the archive, older mail or Sent.
    private func edit(_ threadKey: String, _ change: (inout MailThread) -> Void) throws {
        try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            if let i = threads.firstIndex(where: { $0.key == threadKey }) { change(&threads[i]); return }
            if let i = archivedThreads.firstIndex(where: { $0.key == threadKey }) { change(&archivedThreads[i]); return }
            if let i = olderThreads.firstIndex(where: { $0.key == threadKey }) { change(&olderThreads[i]); return }
            if let i = sentThreads.firstIndex(where: { $0.key == threadKey }) { change(&sentThreads[i]); return }
            throw MailError("That email isn't here any more.")
        }
        publish()
    }

    func markUnread(threadKey: String) async throws {
        try edit(threadKey) { $0.isUnread = true }
    }

    func setStarred(threadKey: String, _ on: Bool) async throws {
        do { try edit(threadKey) { $0.isStarred = on } } catch { throw MailError(on ? "Couldn't star it. Try again." : "Couldn't remove the star. Try again.") }
    }

    func labels() async -> [MailLabel] {
        lock.withLock { sortedLabels() }
    }

    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let acct = accountID.lowercased()
        let created: MailLabel = try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            guard let account = accounts[acct] else { throw MailError("That account isn't connected.") }
            if userLabels.contains(where: { $0.accountID == acct && $0.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame }) {
                throw MailError("A label named \"\(cleanName)\" already exists.")
            }
            let id: String
            if account.kind == .outlook {
                id = cleanName
            } else {
                id = "Label_custom_\(nextLabelNumber)"
                nextLabelNumber += 1
            }
            let label = MailLabel(id: id, accountID: acct, name: cleanName, colorHex: colorHex, kind: .user, isLocalOnly: false)
            userLabels.append(label)
            return label
        }
        publish()
        return created
    }

    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
        if MailLabelSafety.isForbiddenSafetyLabel(labelID) {
            throw MailLabelSafetyError("Woozy Mail never modifies Trash, Spam, or Drafts.", forbiddenLabelID: labelID)
        }
        if MailLabelSafety.isSystemLabelID(labelID) {
            throw MailError("System label '\(labelID)' cannot be edited.")
        }
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let acct = accountID.lowercased()
        let updated: MailLabel = try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            guard let index = userLabels.firstIndex(where: { $0.accountID == acct && $0.id == labelID }) else {
                throw MailError("That label no longer exists.")
            }
            if userLabels.enumerated().contains(where: { $0.offset != index && $0.element.accountID == acct && $0.element.name.localizedCaseInsensitiveCompare(cleanName) == .orderedSame }) {
                throw MailError("A label named \"\(cleanName)\" already exists.")
            }
            userLabels[index].name = cleanName
            userLabels[index].colorHex = MailLabel.normalizedHex(colorHex)
            return userLabels[index]
        }
        publish()
        return updated
    }

    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let added = Set(add.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let removed = Set(remove.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let effectiveAdded = added.subtracting(removed)
        var result: [String] = []
        try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            func mutate(_ thread: inout MailThread) {
                let next = MailLabelSafety.normalizeUserLabelIDs(Array(Set(thread.labelIDs).union(effectiveAdded).subtracting(removed)))
                thread.labelIDs = next
                result = next
            }
            if let i = threads.firstIndex(where: { $0.key == threadKey }) { mutate(&threads[i]) }
            else if let i = archivedThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&archivedThreads[i]) }
            else if let i = olderThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&olderThreads[i]) }
            else if let i = sentThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&sentThreads[i]) }
            else { throw MailError("That email isn't here any more.") }

            for id in removed { dismissedSuggestions.insert("\(threadKey)#\(id)") }
            for id in effectiveAdded { dismissedSuggestions.remove("\(threadKey)#\(id)") }
            let touched = effectiveAdded.union(removed)
            if var brief = briefs[threadKey], let existing = brief.suggestedLabels {
                let remaining = existing.filter { !touched.contains($0.labelID) }
                brief.suggestedLabels = remaining.isEmpty ? nil : remaining
                briefs[threadKey] = brief
            }
        }
        publish()
        return result
    }

    func setLabelAIRule(accountID: String, labelID: String, autoApply: Bool, aiRule: String?) async throws -> MailLabel {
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
        let cleanRule = MailLabelAI.validateRule(aiRule)
        let updated: MailLabel = try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            guard accounts[acct] != nil else { throw MailError("That account isn't connected.") }
            guard let index = userLabels.firstIndex(where: { $0.accountID == acct && $0.id == trimmedID }) else {
                throw MailError("That label no longer exists.")
            }
            userLabels[index].autoApply = autoApply
            userLabels[index].aiRule = cleanRule
            return userLabels[index]
        }
        publish()
        return updated
    }

    func dismissSuggestedLabel(threadKey: String, labelID: String) async throws {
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
        try lock.withLock {
            if let failure = _changeFailure { throw MailError(failure) }
            let known = (threads + archivedThreads + olderThreads + sentThreads).contains { $0.key == trimmedKey }
            guard known else { throw MailError("That email isn't here any more.") }
            dismissedSuggestions.insert("\(trimmedKey)#\(trimmedID)")
            if var brief = briefs[trimmedKey], let existing = brief.suggestedLabels {
                let remaining = existing.filter { $0.labelID != trimmedID }
                brief.suggestedLabels = remaining.isEmpty ? nil : remaining
                briefs[trimmedKey] = brief
            }
        }
        publish()
    }

    func threads(withLabel labelID: String, accountID: String, limit: Int) async throws -> [InboxRow] {
        if MailLabelSafety.isForbiddenSafetyLabel(labelID) {
            throw MailLabelSafetyError("Woozy Mail never reads Trash, Spam, or Drafts via labels.", forbiddenLabelID: labelID)
        }
        if MailLabelSafety.isSystemLabelID(labelID) {
            throw MailError("System label '\(labelID)' cannot be fetched here.")
        }
        let acct = accountID.lowercased()
        return lock.withLock {
            var seen = Set<String>()
            let pool = (threads + archivedThreads + olderThreads + sentThreads).filter { seen.insert($0.key).inserted }
            let matched = pool.filter { $0.accountID == acct && $0.labelIDs.contains(labelID) }
                .sorted { $0.lastDate > $1.lastDate }
                .prefix(max(1, limit))
            return matched.compactMap { thread in
                accounts[thread.accountID].map { InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key]) }
            }
        }
    }

    /// Sent mail for "in:sent", starred mail for "is:starred", the made-up important set for "is:important", else every kept
    /// thread whose sender, subject or words hold each word of the query. Gmail's other operators are ignored here.
    func search(_ query: String, limit: Int) async throws -> [InboxRow] {
        if draftDelay > .zero { try await Task.sleep(for: draftDelay) }
        return lock.withLock {
            let lower = query.lowercased()
            let pool: [MailThread]
            if lower.contains("in:sent") {
                pool = sentThreads
            } else if lower.contains("-in:inbox") {
                pool = archivedThreads + olderThreads
            } else if lower.contains("is:starred") {
                pool = (threads + archivedThreads + olderThreads).filter(\.isStarred)
            } else if lower.contains("is:important") {
                // What Gmail would mark: mail from people that asks for something, in the inbox or out of it.
                pool = threads.filter { !$0.isBulk && briefs[$0.key]?.kind == .needsYou } + Array(olderThreads.filter { !$0.isBulk }.prefix(2))
            } else {
                pool = threads + archivedThreads + olderThreads + sentThreads
            }
            let words = lower.split(separator: " ").map(String.init).filter { !$0.contains(":") }
            let found = pool.filter { thread in
                guard !words.isEmpty else { return lower.contains("-in:inbox") || lower.contains("in:sent") || lower.contains("is:starred") || lower.contains("is:important") }
                let text = thread.messages.map { "\($0.from.name ?? "") \($0.from.email) \($0.subject) \($0.bodyText)" }.joined(separator: " ").lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            return found.sorted { $0.lastDate > $1.lastDate }.prefix(limit).compactMap { thread in
                accounts[thread.accountID].map { InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key]) }
            }
        }
    }

    /// Writes the made-up file to a temp folder on the click, as the live service fetches a real one.
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-sample", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(AttachmentNames.safe(name))
        // An invitation's calendar file has its own words, written each time under its own id.
        if let invite = Self.sampleInviteFile(attachmentID: attachmentID, now: clock()) {
            let ics = folder.appendingPathComponent(AttachmentNames.safe(attachmentID) + ".ics")
            try Data(invite.utf8).write(to: ics)
            return ics
        }
        let ext = file.pathExtension.lowercased()
        let data: Data
        if ext == "jpg" || ext == "jpeg" {
            data = Self.sampleJPEG
        } else if ext == "png" {
            data = Self.samplePNG
        } else {
            data = Data(Self.samplePDF.utf8)
        }
        if (try? Data(contentsOf: file)) != data {
            try data.write(to: file)
        }
        return file
    }

    func snooze(threadKey: String, until: Date) async throws {
        try lock.withLock {
            guard threads.contains(where: { $0.key == threadKey }) else { throw MailError("That email is no longer in the inbox.") }
            snoozes[threadKey] = Snooze(threadKey: threadKey, until: until, snoozedAt: clock())
        }
        publish()
    }

    func unsnooze(threadKey: String) async {
        lock.withLock { snoozes[threadKey] = nil }
        publish()
    }

    func setFollowUp(_ followUp: FollowUp) async throws {
        try lock.withLock {
            let known = (threads + archivedThreads + sentThreads).contains { $0.key == followUp.threadKey }
            guard known else { throw MailError("That email isn't on this Mac any more.") }
            followUps[followUp.threadKey] = followUp
        }
        publish()
    }

    func clearFollowUp(threadKey: String) async {
        lock.withLock { followUps[threadKey] = nil }
        publish()
    }

    /// The inbox, what was sent, and one draft left in Gmail.
    func looseEnds() async -> LooseEndsCheck {
        if draftDelay > .zero { try? await Task.sleep(for: draftDelay) }
        return lock.withLock {
            let at = clock()
            let all = [Self.freelance, Self.personal, Self.northfield]
            var check = LooseEndsCheck(checked: all.filter { _looseEndProblems[$0.id] == nil }, problems: _looseEndProblems, letGo: letGo, at: at)
            check.inInbox = Set(threads.map(\.key))
            check.rows = (threads + sentThreads).filter { _looseEndProblems[$0.accountID] == nil }.compactMap { thread in
                accounts[thread.accountID].map { InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key]) }
            }
            if _looseEndProblems[Self.freelance.id] == nil {
                check.drafts = [UnsentDraft(id: "\(Self.freelance.id)/draft-tidepool", accountID: Self.freelance.id, to: ["Marek"],
                                            subject: "Quote for the Tidepool store page", savedAt: at.addingTimeInterval(-5 * 86_400),
                                            webURL: URL(string: "https://mail.google.com/mail/u/0/#drafts"))]
            }
            return check
        }
    }

    func setLetGo(threadKey: String, messageID: String?) async throws {
        lock.withLock { letGo[threadKey] = messageID }
    }

    /// A one-page PDF with no text worth reading: enough for Quick Look to open.
    static let samplePDF = """
    %PDF-1.4
    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 420 300] /Contents 4 0 R >> endobj
    4 0 obj << /Length 44 >> stream
    0.36 0.55 0.42 rg 30 30 360 240 re f
    endstream endobj
    trailer << /Root 1 0 R >>
    %%EOF
    """

    /// A valid 1×1 JPEG image for sample `.jpg`/`.jpeg` attachments (e.g. `Front elevation.jpg`).
    static let sampleJPEG = Data(base64Encoded: "/9j/4AAQSkZJRgABAQAASABIAAD/4QBARXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAAaADAAQAAAABAAAAAQAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAAQABAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//EALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYHCAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMABgYGBgYGCgYGCg4KCgoOEg4ODg4SFxISEhISFxwXFxcXFxccHBwcHBwcHCIiIiIiIicnJycnLCwsLCwsLCwsLP/bAEMBBwcHCwoLEwoKEy4fGh8uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLi4uLv/dAAQAAf/aAAwDAQACEQMRAD8A+qaKKKAP/9k=")!

    /// A valid 1×1 PNG image for sample `.png` attachments.
    static let samplePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAAaADAAQAAAABAAAAAQAAAADa6r/EAAAAC0lEQVQIHWNgAAIAAAUAAY27m/MAAAAASUVORK5CYII=")!

    fileprivate func setRule(_ rule: SenderRule?, _ address: String) {
        lock.withLock { senderRules[address] = rule }
        publish()
    }

    func projects() async -> [String] { ["Juniper Skincare", "Fernhill", "Saltline", "Tidepool", "Northfield"] }

    // MARK: Internals

    private func publish() {
        let (snapshot, targets) = lock.withLock { (makeSnapshot(), Array(continuations.values)) }
        for continuation in targets { continuation.yield(snapshot) }
    }

    /// Call with the lock held.
    private func sortedLabels() -> [MailLabel] {
        userLabels.sorted {
            if $0.accountID != $1.accountID { return $0.accountID < $1.accountID }
            let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
            return cmp == .orderedSame ? $0.id < $1.id : cmp == .orderedAscending
        }
    }

    /// Call with the lock held.
    private func makeSnapshot() -> InboxSnapshot {
        let rows = threads.sorted { $0.lastDate > $1.lastDate }.compactMap { thread -> InboxRow? in
            guard let account = accounts[thread.accountID] else { return nil }
            let (thread, rule) = InboxRow.applying(senderRules, to: thread)
            // Mail nobody reads a reply to gets no reply directions, as the live service does it.
            let brief = briefs[thread.key].map { AutomatedMail.guarded($0, for: thread) }
            var row = InboxRow(thread: thread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }
        let split = Snoozing.apply(snoozes, to: rows, now: clock())
        for woke in split.woke { snoozes[woke.threadKey] = woke }
        // Reminders that have come back bring archived and sent threads back here too, as the live service does.
        let kept = (archivedThreads + sentThreads).filter { followUps[$0.key] != nil }.compactMap { thread in
            accounts[thread.accountID].map { InboxRow(thread: thread, account: $0, link: links[thread.key], event: events[thread.key]) }
        }
        let waiting = FollowingUp.apply(followUps, to: split.rows, kept: kept, now: clock())
        for key in waiting.answered { followUps[key] = nil }
        var seenThreadKeys = Set<String>()
        var counts: [String: Int] = [:]
        var unreadCounts: [String: Int] = [:]
        for thread in threads + archivedThreads + olderThreads + sentThreads where seenThreadKeys.insert(thread.key).inserted {
            for lid in thread.labelIDs {
                let key = "\(thread.accountID)/\(lid)"
                counts[key, default: 0] += 1
                if thread.isUnread {
                    unreadCounts[key, default: 0] += 1
                }
            }
        }
        var snapshot = InboxSnapshot(rows: waiting.rows, engine: engine, lastSync: lastSync, readUpTo: readUpTo, accountErrors: accountErrors, snoozed: split.snoozed,
                                     labels: sortedLabels(), labelCounts: counts, labelUnreadCounts: unreadCounts)
        snapshot.followUps = followUps
        return snapshot
    }

    private func lineDraft(thread: MailThread, line: String) -> String {
        let name = thread.lastIncoming.map { firstName($0.from) } ?? "there"
        var sentence = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = sentence.first { sentence = first.uppercased() + sentence.dropFirst() }
        if let last = sentence.last, !".?!".contains(last) { sentence += "." }
        let formal = thread.accountID == Self.northfield.id || name == "Maren"
        return "Hi \(name),\n\n\(sentence)\n\n" + (formal ? "Kind Regards,\nAlex" : "Cheers,\nAlex C")
    }

    private func seed(scenario: Scenario, now: Date) {
        for account in [Self.freelance, Self.personal, Self.northfield] { accounts[account.id] = account }
        userLabels = [
            MailLabel(id: "Label_clients", accountID: Self.freelance.id, name: "Clients", colorHex: "#4986e7"),
            MailLabel(id: "Label_invoices", accountID: Self.freelance.id, name: "Invoices", colorHex: "#16a766"),
            MailLabel(id: "Label_design", accountID: Self.freelance.id, name: "Design", colorHex: "#a479e2"),
            MailLabel(id: "Label_travel", accountID: Self.personal.id, name: "Travel", colorHex: "#2da2bb"),
            MailLabel(id: "Label_receipts", accountID: Self.personal.id, name: "Receipts", colorHex: "#eaa041",
                      autoApply: true, aiRule: "Invoices, receipts, or billing statements"),
            MailLabel(id: "University", accountID: Self.northfield.id, name: "University", colorHex: "#653e9b"),
        ]
        let calendar = LocalTime.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let dueWeekday = Words.weekday(tomorrow, long: true)

        func ago(_ minutes: Int) -> Date { now.addingTimeInterval(TimeInterval(-minutes * 60)) }

        func add(_ id: String, _ account: MailAccount, name: String, email: String, subject: String, minutesAgo: Int, body: [String],
                 unread: Bool = true, bulk: Bool = false, starred: Bool = false, labelIDs: [String] = [], files: [(String, Int, String)] = [],
                 cc: [MailAddress] = [], into list: ReferenceWritableKeyPath<SampleMailService, [MailThread]> = \.threads) -> MailThread {
            let attachments = files.enumerated().map { index, file in
                MailAttachment(id: "\(id)-a\(index + 1)", messageID: "\(id)-1", name: file.0, size: file.1, mimeType: file.2)
            }
            let message = MailMessage(id: "\(id)-1", threadID: id, from: MailAddress(name: name, email: email),
                                      to: [MailAddress(name: "Alex Chen", email: account.email)], cc: cc, subject: subject, date: ago(minutesAgo),
                                      bodyText: body.joined(separator: "\n\n"), snippet: body.first ?? "", attachments: attachments)
            let url = account.kind == .gmail
                ? URL(string: "https://mail.google.com/mail/u/0/#inbox/\(id)")
                : URL(string: "https://outlook.office.com/mail/inbox/id/\(id)")
            let thread = MailThread(id: id, accountID: account.id, subject: subject, messages: [message], isUnread: unread, isBulk: bulk, webURL: url,
                                    isStarred: starred, labelIDs: labelIDs)
            self[keyPath: list].append(thread)
            return thread
        }

        /// Mail the user wrote, for the Sent list.
        func sent(_ id: String, _ account: MailAccount, to name: String, email: String, subject: String, minutesAgo: Int, body: String) {
            let message = MailMessage(id: "\(id)-1", threadID: id, from: MailAddress(name: "Alex Chen", email: account.email),
                                      to: [MailAddress(name: name, email: email)], subject: subject, date: ago(minutesAgo),
                                      bodyText: body, snippet: String(body.prefix(80)), isFromMe: true)
            sentThreads.append(MailThread(id: id, accountID: account.id, subject: subject, messages: [message],
                                          webURL: URL(string: "https://mail.google.com/mail/u/0/#sent/\(id)")))
        }

        func brief(_ thread: MailThread, _ kind: BriefKind, ask: String, want: String, deadline: BriefDeadline? = nil,
                   directions: [(String, String)], task: SuggestedTask, event: BriefEvent? = nil,
                   suggestedLabels: [SuggestedLabel]? = nil) {
            let read = thread.lastIncoming ?? thread.messages[0]
            briefs[thread.key] = Brief(threadKey: thread.key, messageID: read.id, kind: kind, ask: ask, want: want,
                                       deadline: deadline, directions: directions.map(\.0), task: task, event: event,
                                       suggestedLabels: suggestedLabels,
                                       generatedAt: read.date.addingTimeInterval(20))
            cannedDrafts[thread.key] = Dictionary(directions.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        }

        let nadia = add("nadia", Self.freelance, name: "Nadia", email: "nadia@juniperskincare.example", subject: "December posts", minutesAgo: 8, body: [
            "Hi Alex,",
            "Hope uni is winding down for you. I am planning the December calendar and want to get ahead of the Christmas rush. Could I get the drafts by \(dueWeekday)? Same four-post rhythm as November is fine.",
            "I would love one of them to feature the new cleanser, the other three are up to you.",
            "Thanks so much,\nNadia",
        ], labelIDs: ["Label_clients"])
        brief(nadia, .needsYou, ask: "Draft the 4 December posts",
              want: "Draft captions and visuals for the four December posts, and send them over for sign-off.",
              deadline: BriefDeadline(date: LocalTime.dayString(tomorrow), quote: "Could I get the drafts by \(dueWeekday)?"),
              directions: [
                ("Yes, \(dueWeekday) works", "Hi Nadia,\n\n\(dueWeekday) works. I'll send all four drafts through by end of day, with the new cleanser as the lead post.\n\nCheers,\nAlex C"),
                ("Need until Monday", "Hi Nadia,\n\nI'm flat out with uni this week. Would Monday be okay for the four drafts? I'd rather send them properly finished than rushed.\n\nCheers,\nAlex C"),
                ("Ask about the cleanser", "Hi Nadia,\n\nHappy to. Before I start, do you have product shots of the new cleanser, or should I shoot it from the sample you sent?\n\nCheers,\nAlex C"),
              ],
              task: SuggestedTask(title: "Send Nadia the 4 December post drafts", project: "Juniper Skincare", priority: .high),
              suggestedLabels: [SuggestedLabel(labelID: "Label_design", confidence: 0.78, autoApplied: false)])

        // An event stated in the email itself, five days out.
        let walkDay = calendar.date(byAdding: .day, value: 5, to: now) ?? now
        let walkQuote = "site walk at the Marrickville centre on \(Words.weekday(walkDay, long: true)) \(Words.dayMonth(walkDay, now: now)) at 10:30am"
        let maren = add("fernhill", Self.freelance, name: "Maren", email: "maren@fernhillearlylearning.example", subject: "Signage proof v2", minutesAgo: 90, body: [
            "Hi Alex,",
            "The printer has sent back the proof for the front signage (attached). The green looks a little darker than on screen to me, but you would know better.",
            "Can you let me know if we are good to approve, or what to change?",
            "We are also doing a \(walkQuote) if you can make it.",
            "Maren",
        ], labelIDs: ["Label_clients", "Label_design"],
           files: [("Fernhill signage proof v2.pdf", 2_400_000, "application/pdf"), ("Front elevation.jpg", 640_000, "image/jpeg")],
           cc: [MailAddress(name: "Priya", email: "priya@fernhillearlylearning.example")])
        brief(maren, .needsYou, ask: "Approve or change the signage proof",
              want: "Check the printer's proof for the front signage and either approve it or list changes.",
              directions: [
                ("Approve it", "Hi Maren,\n\nI've checked the proof and it's good to approve. The green prints slightly darker than it shows on screen, which is expected and will match the rest of the brand.\n\nKind Regards,\nAlex"),
                ("Ask for a lighter green", "Hi Maren,\n\nGood catch. Can you ask the printer to lift the green to match the brand swatch, then send one more proof? Everything else is right.\n\nKind Regards,\nAlex"),
                ("I'll check tonight", "Hi Maren,\n\nThanks for sending this. I'll compare it against the brand colours tonight and get back to you tomorrow morning.\n\nKind Regards,\nAlex"),
              ],
              task: SuggestedTask(title: "Check Fernhill signage proof and reply to Maren", project: "Fernhill", priority: .medium),
              event: BriefEvent(title: "Fernhill site walk", date: LocalTime.dayString(walkDay), time: "10:30", place: "Marrickville centre", quote: walkQuote),
              suggestedLabels: [SuggestedLabel(labelID: "Label_invoices", confidence: 0.64, autoApplied: false)])

        let kofi = add("kofi", Self.personal, name: "Kofi", email: "kofi@tidepool.example", subject: "shop icon, A or B", minutesAgo: 175, body: [
            "yo",
            "two options for the shop icon attached. A is the crate, B is the paw coin. need one in the build, which do you want",
            "H",
        ])
        brief(kofi, .needsYou, ask: "Pick one of two shop icons",
              want: "Choose shop icon A or B so he can put it in the build.",
              directions: [
                ("Go with A", "Hi Kofi,\n\nA, the crate. It reads better small.\n\nCheers,\nAlex C"),
                ("Go with B", "Hi Kofi,\n\nB, the paw coin. It ties in with the currency.\n\nCheers,\nAlex C"),
                ("Ask to see both in the HUD", "Hi Kofi,\n\nCan you screenshot both in the HUD at phone size? Hard to call from the raw files.\n\nCheers,\nAlex C"),
              ],
              task: SuggestedTask(title: "Pick the shop icon for Kofi", project: "Tidepool", priority: .medium))

        let jonah = add("jonah", Self.personal, name: "Jonah", email: "jonah@saltline.example", subject: "board photos", minutesAgo: 280, body: [
            "Hey man,",
            "All the board photos are in the Drive now, 40 or so. Use whatever works.",
            "They are all in [the Saltline Drive folder](https://drive.example/folders/1AbCdEfGhIjKlMnOpQrStUvWxYz?usp=sharing). The shaper also sent this: https://saltline.example/boards/2026/twin-fin-range?ref=email.",
            "T",
        ], unread: false, starred: true, labelIDs: ["Label_travel"])
        // Four earlier messages, so the thread is long enough to fold.
        let earlier: [(String, Bool, Int, String)] = [
            ("t0", true, 60 * 24 * 4, "Hey Jonah,\n\nCan you send through the board photos for the Saltline homepage when you get a chance? Wide shots work best.\n\nCheers,\nAlex C"),
            ("t1", false, 60 * 24 * 3, "Yeah will do. Shooting the twin fins on Saturday morning if the swell is okay.\n\nT"),
            ("t2", true, 60 * 24 * 2, "Sounds good. Any chance of a few with the logo on the nose? Would be good for the hero.\n\nCheers,\nAlex C"),
            ("t3", false, 60 * 26, "Got a few of those. Uploading tonight, the Drive is being slow.\n\nT"),
        ]
        if let index = threads.firstIndex(where: { $0.id == jonah.id }) {
            let older = earlier.map { id, mine, minutes, body in
                MailMessage(id: "jonah-\(id)", threadID: jonah.id,
                            from: mine ? MailAddress(name: "Alex Chen", email: Self.personal.email) : MailAddress(name: "Jonah", email: "jonah@saltline.example"),
                            to: [mine ? MailAddress(name: "Jonah", email: "jonah@saltline.example") : MailAddress(name: "Alex Chen", email: Self.personal.email)],
                            subject: mine ? "board photos" : "Re: board photos", date: ago(minutes), bodyText: body, snippet: String(body.prefix(80)), isFromMe: mine)
            }
            threads[index].messages.insert(contentsOf: older, at: 0)
        }
        let jonahThread = threads.first { $0.id == jonah.id } ?? jonah
        brief(jonahThread, .fyi, ask: "Board photos are in the Drive",
              want: "Nothing to reply to. The surfboard photos for the Saltline site are in the shared Drive folder.",
              directions: [("Say thanks", "Hi Jonah,\n\nGot them, thanks. I'll pick the best ones for the homepage.\n\nCheers,\nAlex C")],
              task: SuggestedTask(title: "Pick Saltline board photos for the homepage", project: "Saltline", priority: .low))

        let northfield = add("northfield-timetable", Self.northfield, name: "Northfield Student Services", email: "noreply@northfield.example",
                       subject: "Your Term 1 timetable is available", minutesAgo: 365, body: [
            "Dear student,",
            "Your class timetable for Term 1 is now available in myNorthfield.",
            "New commerce students are also invited to a welcome session: [Register for the welcome session](\(Self.welcomePage.absoluteString)).",
            "Northfield Student Services",
        ], unread: false, labelIDs: ["University"])
        brief(northfield, .fyi, ask: "Term 1 timetable is out",
              want: "Nothing to reply to. Your Term 1 class timetable can now be viewed in myNorthfield.",
              directions: [], task: SuggestedTask(title: "Check Term 1 timetable", project: "Northfield", priority: .low))

        let bulk: [(String, String, String)] = [
            ("Canva", "Your receipt", "receipts@canva.example"),
            ("Figma", "What's new this month", "news@figma.example"),
            ("Roblox DevForum", "Weekly digest", "digest@devforum.example"),
            ("Adobe", "Your plan renews soon", "noreply@adobe.example"),
            ("Spotify", "Your receipt", "noreply@spotify.example"),
            ("Uber", "Your Thursday trip", "receipts@uber.example"),
            ("Apple", "Your receipt from Apple", "noreply@apple.example"),
            ("Notion", "New in Notion: November", "team@notion.example"),
            ("GitHub", "Your weekly digest", "noreply@github.example"),
            ("Medium", "Stories for you", "noreply@medium.example"),
            ("Opal", "Your top-up receipt", "noreply@opal.example"),
            ("Woolworths", "Your eReceipt", "ereceipts@woolworths.example"),
            ("Linear", "Changelog", "changelog@linear.example"),
            ("Dribbble", "Popular shots this week", "digest@dribbble.example"),
        ]
        for (index, item) in bulk.enumerated() {
            let bulkLabels: [String] = index == 0 ? ["Label_receipts"] : (index == 1 ? ["Label_design"] : [])
            _ = add("bulk-\(index)", index % 2 == 0 ? Self.personal : Self.freelance, name: item.0, email: item.2,
                    subject: item.1, minutesAgo: 400 + index * 190, body: ["\(item.1)."], unread: false, bulk: true, labelIDs: bulkLabels)
        }

        // The Figma newsletter is the one designed email: tables, colour blocks and an inline image, nothing fetched from the net.
        htmlBodies["\(Self.freelance.id)/bulk-1#bulk-1-1"] = Self.sampleNewsletter
        // Made-up List-Unsubscribe headers (example.com): bulk-1 offers the one-click kind, bulk-7 a web page, bulk-3 only an email.
        func offerUnsubscribe(_ id: String, _ value: String, post: String? = nil) {
            guard let t = threads.firstIndex(where: { $0.id == id }) else { return }
            threads[t].messages[0].listUnsubscribe = value
            threads[t].messages[0].listUnsubscribePost = post
        }
        offerUnsubscribe("bulk-1", "<https://news.example.com/unsubscribe/one-click?u=demo>, <mailto:unsubscribe@news.example.com?subject=unsubscribe>",
                         post: "List-Unsubscribe=One-Click")
        offerUnsubscribe("bulk-7", "<https://team.example.com/email-settings?u=demo>")
        offerUnsubscribe("bulk-3", "<mailto:unsubscribe@billing.example.com?subject=Unsubscribe%20me&body=Please%20stop%20these%20emails.>")

        // Older mail a search of all mail finds, and mail the user wrote for the Sent list. Neither is in the inbox.
        _ = add("old-invoice", Self.freelance, name: "Maren", email: "maren@fernhillearlylearning.example", subject: "Invoice 0142 paid",
                minutesAgo: 60 * 24 * 21, body: ["Hi Alex,", "Invoice 0142 for the logo stage is paid. Thanks for the quick turnaround.", "Maren"],
                unread: false, labelIDs: ["Label_invoices"], into: \.olderThreads)
        _ = add("old-juniper", Self.freelance, name: "Nadia", email: "nadia@juniperskincare.example", subject: "October posts sign-off",
                minutesAgo: 60 * 24 * 40, body: ["All four October posts are approved. The invoice can go out whenever you are ready.", "Nadia"],
                unread: false, into: \.olderThreads)
        _ = add("old-northfield", Self.northfield, name: "Northfield Enrolments", email: "enrol@northfield.example", subject: "Your enrolment is confirmed",
                minutesAgo: 60 * 24 * 60, body: ["Your enrolment for Term 1 is confirmed. Your invoice for fees is in myNorthfield."],
                unread: false, into: \.olderThreads)
        sent("sent-fernhill", Self.freelance, to: "Maren", email: "maren@fernhillearlylearning.example", subject: "Invoice 0151, rebrand stage 2",
             minutesAgo: 60 * 26, body: "Hi Maren,\n\nInvoice 0151 for stage 2 of the rebrand is attached. Due in 14 days.\n\nKind Regards,\nAlex")
        sent("sent-juniper", Self.freelance, to: "Nadia", email: "nadia@juniperskincare.example", subject: "Re: November posts",
             minutesAgo: 60 * 24 * 3, body: "Hi Nadia,\n\nAll four November posts are scheduled. Shout if you want any changes.\n\nCheers,\nAlex C")
        sent("sent-saltline", Self.personal, to: "Jonah", email: "jonah@saltline.example", subject: "Saltline homepage first look",
             minutesAgo: 60 * 24 * 6, body: "Hey Jonah,\n\nFirst pass of the homepage is up on the preview link. Tell me what you think.\n\nCheers,\nAlex C")

        if scenario == .signedOut {
            _ = add("marek", Self.personal, name: "Marek", email: "marek@tidepool.example", subject: "playtest saturday?", minutesAgo: 3, body: [
                "hey, are you free saturday arvo to playtest the new map with kofi? 2pm works for me",
                "B",
            ])
        }

        if scenario == .links {
            let invoice = add("links", Self.personal, name: "Jonah", email: "jonah@saltline.example", subject: "Saltline invoice", minutesAgo: 12, body: [
                "Hi Alex,",
                "Your invoice for the homepage is ready. Please pay it at [saltline.example/invoice](https://saltline-billing.example.net/pay/7731?ref=email) before Friday.",
                "The plan for the summer range is here too: https://saltline.example/plans/summer.",
                "Thanks,\nJonah",
            ])
            if let index = threads.firstIndex(where: { $0.id == invoice.id }) {
                threads[index].messages[0].quotedText = "On Tue 8 Dec 2026, Alex Chen wrote:\nCan you send the invoice for the homepage before Friday? Wide shots are in.\n\nCheers,\nAlex C"
            }
        }

        if scenario == .invites {
            let ids = Self.inviteThreads
            _ = add(ids.review, Self.freelance, name: "Maren Holt", email: "maren@example.com", subject: "Invitation: Fernhill brand review",
                    minutesAgo: 12, body: ["Maren Holt has invited you to Fernhill brand review.", "Going? Yes, Maybe or No."],
                    files: [("invite.ics", 1_200, "application/ics")])
            _ = add(ids.tutorial, Self.northfield, name: "Sam Tutor", email: "tutor@example.com", subject: "Week 6 tutorial swap",
                    minutesAgo: 50, body: ["Hi all,", "The Monday tutorial moves to 11 am in Room G04 for the rest of term.", "Sam"],
                    files: [("invite.ics", 900, "text/calendar")])
            _ = add(ids.cancelled, Self.personal, name: "Marek", email: "marek@example.com", subject: "Cancelled: Tidepool map playtest",
                    minutesAgo: 70, body: ["This event has been cancelled."], files: [("invite.ics", 700, "text/calendar")])
        }

        if scenario == .automated {
            let signIn = add("signin", Self.personal, name: "Saltline Accounts", email: "no-reply@accounts.saltline.example",
                             subject: "Check this new sign-in", minutesAgo: 20, body: [
                "Someone signed in to your Saltline account from a new Mac in Sydney.",
                "If this was you, there is nothing to do. If not, reset your password now.",
            ])
            brief(signIn, .needsYou, ask: "Check the new sign-in to your account",
                  want: "Saltline saw a sign-in from a new Mac. If it was not you, the password needs resetting.",
                  directions: [("Yes, that was me", "Hi,\n\nYes, that was me.\n\nCheers,\nAlex C")],
                  task: SuggestedTask(title: "Check the new Saltline sign-in", project: nil, priority: .high))
            let booking = add("booking", Self.personal, name: "Harbour Dental", email: "notifications@harbourdental.example",
                              subject: "Your appointment on Friday", minutesAgo: 40, body: [
                "Your check-up is booked for Friday at 9:00 am.",
                "Reply YES to confirm your appointment.",
            ])
            brief(booking, .needsYou, ask: "Reply to confirm the appointment",
                  want: "Harbour Dental asks for a reply to confirm Friday's check-up.",
                  directions: [("Confirm it", "Hi,\n\nYES, confirmed for Friday.\n\nCheers,\nAlex C")],
                  task: SuggestedTask(title: "Confirm the dental check-up", project: nil, priority: .low))
        }

        readUpTo = briefs.values.map(\.generatedAt).max()
        lastSync = now
    }
}

extension SampleMailService {
    func bodyHTML(threadKey: String, messageID: String) async -> String? {
        lock.withLock { htmlBodies["\(threadKey)#\(messageID)"] }
    }

    /// Puts an email's original HTML in (nil takes it out), for a still or a test.
    func setBodyHTML(_ html: String?, threadKey: String, messageID: String) {
        lock.withLock { htmlBodies["\(threadKey)#\(messageID)"] = html }
    }

    /// Puts `count` made-up threads in the inbox in one go, from `first` on (SampleCrowd), for measuring.
    func addCrowd(_ range: Range<Int>, now: Date) {
        let made = range.map { SampleCrowd.thread($0, now: now) }
        lock.withLock {
            for item in made {
                threads.append(item.thread)
                if let brief = item.brief { briefs[item.thread.key] = brief }
                for (id, html) in item.html { htmlBodies["\(item.thread.key)#\(id)"] = html }
            }
        }
        publish()
    }

    /// The newsletter with a picture from the web at its top, for what Settings' "Pictures from the web" does.
    static let sampleNewsletterWithPicture = sampleNewsletter.replacingOccurrences(
        of: #"<tr><td class="h""#,
        with: #"<tr><td style="padding:8px 32px 0"><img alt="Faster variables" width="496" height="180" src="https://figma.example/whats-new.png"></td></tr><tr><td class="h""#)

    static let sampleNewsletter = """
    <html><head><style>.h{font:700 26px Helvetica,Arial,sans-serif;color:#111}.p{font:15px/22px Helvetica,Arial,sans-serif;color:#444}</style></head>
    <body style="margin:0;background:#f3f1ec">
    <table width="100%" cellpadding="0" cellspacing="0" bgcolor="#f3f1ec"><tr><td align="center" style="padding:24px 12px">
    <table width="560" cellpadding="0" cellspacing="0" bgcolor="#ffffff" style="border-radius:10px">
    <tr><td style="padding:28px 32px 8px"><img alt="" width="36" height="36" src="data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='36' height='36'><rect width='36' height='36' rx='9' fill='%23a259ff'/><circle cx='18' cy='18' r='7' fill='white'/></svg>"></td></tr>
    <tr><td class="h" style="padding:8px 32px 0">What's new this month</td></tr>
    <tr><td class="p" style="padding:10px 32px 0">Three things shipped in November: faster variables, a calmer inspector and shared libraries that update on their own.</td></tr>
    <tr><td style="padding:20px 32px 0"><table width="100%" cellpadding="0" cellspacing="0"><tr>
    <td width="50%" bgcolor="#efe7ff" style="padding:18px;border-radius:8px" class="p"><b>Variables</b><br>Twice as fast in large files.</td><td width="12"></td>
    <td width="50%" bgcolor="#e4f4ea" style="padding:18px;border-radius:8px" class="p"><b>Inspector</b><br>Fewer panels, same controls.</td>
    </tr></table></td></tr>
    <tr><td style="padding:24px 32px 30px"><a href="https://figma.example/whats-new" style="display:inline-block;background:#111;color:#fff;font:600 15px Helvetica,Arial,sans-serif;padding:12px 20px;border-radius:8px;text-decoration:none">Read the release notes</a></td></tr>
    </table>
    <table width="560" cellpadding="0" cellspacing="0"><tr><td class="p" style="padding:16px 32px;font-size:12px;color:#888">You get this because you have a Figma account. <a href="https://figma.example/unsubscribe" style="color:#888">Unsubscribe</a></td></tr></table>
    <img src="https://track.figma.example/open.gif" width="1" height="1">
    </td></tr></table></body></html>
    """

    func setSenderRule(_ rule: SenderRule?, for address: String) async {
        setRule(rule, address.lowercased())
    }

    /// The made-up event page the Northfield sample email links to.
    static let welcomePage = URL(string: "https://www.eventbrite.example/e/northfield-commerce-welcome-1042")!

    /// The sample mail is already read.
    func readNow(threadKey: String) async {}

    func undoTask(threadKey: String) async throws {
        lock.withLock { links[threadKey] = nil }
        publish()
    }

    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink {
        let link: EventLink = try lock.withLock {
            guard let thread = findThread(threadKey) else { throw MailError("That email is no longer in the inbox.") }
            if let existing = events[threadKey] { return existing }
            let account = accounts[thread.accountID]?.kind == .gmail ? thread.accountID : Self.personal.id
            let link = EventLink(threadKey: threadKey, created: CreatedEvent(id: "sample-\(events.count + 1)", calendarID: "primary", accountEmail: account),
                                 event: event, createdAt: clock())
            events[threadKey] = link
            return link
        }
        publish()
        return link
    }

    func removeEvent(threadKey: String) async throws {
        lock.withLock { events[threadKey] = nil }
        publish()
    }

    /// The same order as the live service: the brief's event, the linked page, then the due day as an all-day entry.
    func findEvent(threadKey: String) async throws -> BriefEvent? {
        let (thread, brief) = lock.withLock { (findThread(threadKey), briefs[threadKey]) }
        guard let thread else { throw MailError("That email is no longer in the inbox.") }
        if let event = brief?.event { return event }
        if let candidate = EventLinks.candidate(in: thread), let found = try await readEventPage(threadKey: threadKey, url: candidate.url) { return found }
        if let brief, let deadline = brief.deadline {
            return BriefEvent(title: brief.task.title, date: deadline.date, time: deadline.time, quote: deadline.quote)
        }
        return nil
    }

    /// The sample page states one event, two weeks out. Any other link states none.
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? {
        try? await Task.sleep(for: draftDelay)
        guard url == Self.welcomePage else { return nil }
        let day = LocalTime.calendar.date(byAdding: .day, value: 14, to: clock()) ?? clock()
        return BriefEvent(title: "Commerce welcome session", date: LocalTime.dayString(day), time: "17:00", endTime: "18:30",
                          place: "Northfield Business School, Level 1", quote: "\(Words.weekday(day, long: true)) \(Words.dayMonth(day, now: clock())), 5:00 pm to 6:30 pm", source: url)
    }
}
