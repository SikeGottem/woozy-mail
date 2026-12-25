// Rich, 100% pure-Foundation in-memory demo backends (mail across Gmail/Outlook/IMAP, calendars, projects with DAGs, tasks, and stickies) used by WoozyMailBridge --demo and tests.
import Foundation
import WoozyMailCalendar
import WoozyMailCore
import WoozyTodoCore

// MARK: - Demo Mail Service (Gmail, Outlook, and IMAP)

final class DemoMailService: MailService, @unchecked Sendable {
    static let freelance = MailAccount(email: "studio@woozy.example", kind: .gmail, label: "Freelance", colorIndex: 0)
    static let personal = MailAccount(email: "alex@woozy.example", kind: .gmail, label: "Personal", colorIndex: 2)
    static let northfield = MailAccount(email: "student@northfield.example", kind: .outlook, label: "Northfield", colorIndex: 1)
    static let fastmail = MailAccount(email: "alex@fastmail.example", kind: .imap, label: "Fastmail", colorIndex: 4)

    private let lock = NSLock()
    private let clock: @Sendable () -> Date
    private var accountList: [MailAccount] = []
    private var hiddenAccounts: Set<String> = []
    private var threads: [MailThread] = []
    private var archivedThreads: [MailThread] = []
    private var olderThreads: [MailThread] = []
    private var sentThreads: [MailThread] = []
    private var briefs: [String: Brief] = [:]
    private var links: [String: TaskLink] = [:]
    private var events: [String: EventLink] = [:]
    private var snoozes: [String: Snooze] = [:]
    private var followUps: [String: FollowUp] = [:]
    /// What "Anything left?" was told needs nothing more.
    private var letGo: [String: String] = [:]
    private var senderRules: [String: SenderRule] = [:]
    private var userLabels: [MailLabel] = []
    private var dismissedSuggestions: Set<String> = []
    private var nextLabelID = 100
    private var cannedDrafts: [String: [String: String]] = [:]
    private var htmlBodies: [String: String] = [:]
    private var engine: EngineStatus = .ready
    private var accountErrors: [String: String] = [:]
    private var lastSync: Date?
    private var readUpTo: Date?
    private var nextTaskID = 500
    private var sentCounter = 0
    private var lastSentMessageID: String?
    private var continuations: [UUID: AsyncStream<InboxSnapshot>.Continuation] = [:]

    /// Optional test hooks for verifying SendFailure semantics without touching live providers.
    var injectedSendFailure: SendFailure? {
        get { lock.withLock { _injectedSendFailure } }
        set { lock.withLock { _injectedSendFailure = newValue } }
    }
    private var _injectedSendFailure: SendFailure?

    init(scenario: String = "standard", now: Date = Date()) {
        let anchor = now
        self.clock = { Date().timeIntervalSince(anchor) < 1 ? anchor : Date() }
        self.engine = scenario == "signedOut" ? .signedOut(fix: "claude auth login") : .ready
        seed(scenario: scenario, now: anchor)
    }

    var currentSnapshot: InboxSnapshot {
        lock.withLock { makeSnapshotLocked() }
    }

    func listedAccounts() -> [(account: MailAccount, hidden: Bool)] {
        lock.withLock {
            accountList.map { ($0, hiddenAccounts.contains($0.id)) }
        }
    }

    func updateAccountMeta(accountId: String, label: String?, colorIndex: Int?, hidden: Bool?) -> MailAccount? {
        let updated: MailAccount? = lock.withLock {
            guard let idx = accountList.firstIndex(where: { $0.id == accountId.lowercased() }) else { return nil }
            if let label, !label.trimmingCharacters(in: .whitespaces).isEmpty {
                accountList[idx].label = label.trimmingCharacters(in: .whitespaces)
            }
            if let colorIndex { accountList[idx].colorIndex = colorIndex }
            if let hidden {
                if hidden { hiddenAccounts.insert(accountList[idx].id) }
                else { hiddenAccounts.remove(accountList[idx].id) }
            }
            return accountList[idx]
        }
        if updated != nil { publish() }
        return updated
    }

    func addAccount(_ account: MailAccount) {
        lock.withLock {
            if let idx = accountList.firstIndex(where: { $0.id == account.id }) {
                accountList[idx] = account
            } else {
                accountList.append(account)
            }
            hiddenAccounts.remove(account.id)
        }
        publish()
    }

    func removeAccount(id: String) -> MailAccount? {
        let removed: MailAccount? = lock.withLock {
            let key = id.lowercased()
            guard let idx = accountList.firstIndex(where: { $0.id == key }) else { return nil }
            let account = accountList[idx]
            if account.kind == .gmail {
                hiddenAccounts.insert(key)
            } else {
                accountList.remove(at: idx)
                userLabels.removeAll { $0.accountID == key }
            }
            threads.removeAll { $0.accountID == key }
            archivedThreads.removeAll { $0.accountID == key }
            return account
        }
        if removed != nil { publish() }
        return removed
    }

    func findRow(threadKey: String) -> InboxRow? {
        lock.withLock {
            let all = threads + archivedThreads + olderThreads + sentThreads
            guard let thread = all.first(where: { $0.key == threadKey }),
                  let account = accountList.first(where: { $0.id == thread.accountID }) else { return nil }
            let (ruledThread, rule) = InboxRow.applying(senderRules, to: thread)
            var row = InboxRow(
                thread: ruledThread,
                account: account,
                brief: briefs[thread.key].map { AutomatedMail.guarded($0, for: ruledThread) },
                link: links[thread.key],
                event: events[thread.key]
            )
            row.senderRule = rule
            row.snooze = snoozes[thread.key]
            row.followUp = followUps[thread.key]
            return row
        }
    }

    func htmlMessageIDs(for threadKey: String) -> Set<String> {
        lock.withLock {
            let prefix = "\(threadKey)#"
            return Set(htmlBodies.keys.compactMap { key -> String? in
                guard key.hasPrefix(prefix) else { return nil }
                return String(key.dropFirst(prefix.count))
            })
        }
    }

    func latestSentMessageID() -> String? {
        lock.withLock { lastSentMessageID }
    }

    // MARK: - MailService

    func snapshots() -> AsyncStream<InboxSnapshot> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            let initial: InboxSnapshot = lock.withLock {
                continuations[id] = continuation
                return makeSnapshotLocked()
            }
            continuation.yield(initial)
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock { _ = self?.continuations.removeValue(forKey: id) }
            }
        }
    }

    func refreshNow() async {
        lock.withLock { lastSync = clock() }
        publish()
    }

    func draft(threadKey: String, direction: String) async throws -> String {
        try await draft(threadKey: threadKey, direction: direction, facts: [])
    }

    func draft(threadKey: String, direction: String, facts: [String]) async throws -> String {
        try lock.withLock {
            let all = threads + archivedThreads + olderThreads + sentThreads
            guard let thread = all.first(where: { $0.key == threadKey }) else {
                throw MailError("That email is no longer in the inbox.")
            }
            if let canned = cannedDrafts[threadKey]?[direction] {
                return canned
            }
            let name = thread.lastIncoming?.from.displayName.split(separator: " ").first.map(String.init) ?? "there"
            var sentence = direction.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = sentence.first { sentence = first.uppercased() + sentence.dropFirst() }
            if let last = sentence.last, !".?!".contains(last) { sentence += "." }
            let profile = VoiceProfile.current
            let formal = thread.accountID == Self.northfield.id || name == "Maren"
            let signOff = formal ? profile.formalSignOff : profile.casualSignOff
            let factNote = facts.first.map { " (\($0))" } ?? ""
            return "Hi \(name),\n\n\(sentence)\(factNote)\n\n\(signOff)"
        }
    }

    func adjustDraft(threadKey: String, draft: String, instruction: String) async throws -> String {
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInst = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDraft.isEmpty, !trimmedInst.isEmpty else {
            throw MailError("Provide both a draft and an adjustment instruction.")
        }
        var parts = trimmedDraft.components(separatedBy: "\n\n")
        guard parts.count >= 3 else {
            return trimmedDraft + "\n\n" + trimmedInst
        }
        let middle = parts[1..<(parts.count - 1)].joined(separator: " ")
        if trimmedInst.lowercased().contains("short") {
            let first = middle.split(separator: ".", maxSplits: 1).first.map { String($0) + "." } ?? middle
            parts.replaceSubrange(1..<(parts.count - 1), with: [first])
        } else {
            var addition = trimmedInst
            if let first = addition.first { addition = first.uppercased() + addition.dropFirst() }
            if let last = addition.last, !".?!".contains(last) { addition += "." }
            parts.replaceSubrange(1..<(parts.count - 1), with: [middle + " " + addition])
        }
        return parts.joined(separator: "\n\n")
    }

    func send(_ reply: OutgoingReply) async throws {
        let body = reply.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw MailError("There is nothing to send yet.") }
        if let injected = injectedSendFailure { throw injected }
        try lock.withLock {
            let index = threads.firstIndex { $0.key == reply.threadKey }
            let archivedIdx = archivedThreads.firstIndex { $0.key == reply.threadKey }
            let sentIdx = sentThreads.firstIndex { $0.key == reply.threadKey }
            var thread: MailThread
            let location: Int
            if let i = index { thread = threads[i]; location = 0 }
            else if let i = archivedIdx { thread = archivedThreads[i]; location = 1 }
            else if let i = sentIdx { thread = sentThreads[i]; location = 2 }
            else { throw MailError("That email is no longer in the inbox.") }

            if let answering = reply.answering, let newest = thread.lastIncoming, newest.id != answering {
                throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
            }
            sentCounter += 1
            let profile = VoiceProfile.current
            let account = accountList.first { $0.id == thread.accountID }
            let me = MailAddress(name: profile.fullName, email: account?.email ?? thread.accountID)
            let to = thread.lastIncoming.map { [$0.from] } ?? []
            let msg = MailMessage(
                id: "\(thread.id)-r\(thread.messages.count)-\(sentCounter)",
                threadID: thread.id,
                from: me,
                to: to,
                subject: thread.subject.lowercased().hasPrefix("re:") ? thread.subject : "Re: \(thread.subject)",
                date: clock(),
                bodyText: body,
                snippet: String(body.prefix(80)),
                isFromMe: true
            )
            thread.messages.append(msg)
            thread.isUnread = false
            switch location {
            case 0: threads[index!] = thread
            case 1: archivedThreads[archivedIdx!] = thread
            default: sentThreads[sentIdx!] = thread
            }
            followUps[reply.threadKey] = nil
        }
        publish()
    }

    func sendNew(_ email: OutgoingEmail) async throws {
        if let injected = injectedSendFailure { throw injected }
        lock.withLock {
            sentCounter += 1
            let id = "demo-sent-\(sentCounter)"
            let profile = VoiceProfile.current
            let account = accountList.first { $0.id == email.accountID.lowercased() }
            let me = MailAddress(name: profile.fullName, email: account?.email ?? email.accountID)
            let msg = MailMessage(
                id: "\(id)-1",
                threadID: id,
                from: me,
                to: email.to.map { MailAddress(email: $0) },
                cc: email.cc.map { MailAddress(email: $0) },
                subject: email.subject,
                date: clock(),
                bodyText: email.body,
                snippet: String(email.body.prefix(80)),
                isFromMe: true
            )
            sentThreads.insert(MailThread(id: id, accountID: email.accountID.lowercased(), subject: email.subject, messages: [msg]), at: 0)
            lastSentMessageID = msg.id
        }
        publish()
    }

    func composeDraft(to: [String], subject: String, direction: String) async throws -> String {
        var sentence = direction.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = sentence.first { sentence = first.uppercased() + sentence.dropFirst() }
        if let last = sentence.last, !".?!".contains(last) { sentence += "." }
        let profile = VoiceProfile.current
        let recipientFirst: String = lock.withLock {
            guard let target = to.first?.lowercased() else { return "there" }
            let found = threads.flatMap(\.messages).first { $0.from.email.lowercased() == target }?.from.displayName
            return found?.split(separator: " ").first.map(String.init) ?? "there"
        }
        return "Hi \(recipientFirst),\n\n\(sentence)\n\n\(profile.casualSignOff)"
    }

    func accounts() async -> [MailAccount] {
        lock.withLock { accountList.filter { !hiddenAccounts.contains($0.id) } }
    }

    func contacts() async -> [MailAddress] {
        lock.withLock {
            var seen: Set<String> = []
            return threads.sorted { $0.lastDate > $1.lastDate }
                .filter { !$0.isBulk }
                .compactMap { $0.lastIncoming?.from }
                .filter { seen.insert($0.email.lowercased()).inserted }
        }
    }

    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink {
        let link: TaskLink = try lock.withLock {
            guard (threads + archivedThreads).contains(where: { $0.key == threadKey }) else {
                throw MailError("That email is no longer in the inbox.")
            }
            if let existing = links[threadKey] { return existing }
            let created = TaskLink(
                threadKey: threadKey,
                taskID: nextTaskID,
                title: task.title,
                project: task.project,
                dueDate: task.deadline?.date,
                done: false,
                createdAt: clock(),
                changeID: "demo-task-\(nextTaskID)"
            )
            nextTaskID += 1
            links[threadKey] = created
            return created
        }
        publish()
        return link
    }

    func completeTask(threadKey: String) async throws {
        try lock.withLock {
            guard var link = links[threadKey] else { throw MailError("This email has no linked task.") }
            link.done = true
            links[threadKey] = link
        }
        publish()
    }

    func undoTask(threadKey: String) async throws {
        try lock.withLock {
            guard links[threadKey] != nil else { throw MailError("No linked task to undo.") }
            links[threadKey] = nil
        }
        publish()
    }

    func archive(threadKey: String) async throws {
        try lock.withLock {
            guard let index = threads.firstIndex(where: { $0.key == threadKey }) else {
                throw MailError("That email is no longer in the inbox.")
            }
            archivedThreads.insert(threads.remove(at: index), at: 0)
            snoozes[threadKey] = nil
            if let f = followUps[threadKey], FollowingUp.isDue(f, now: clock()) {
                followUps[threadKey] = nil
            }
        }
        publish()
    }

    func archived() async -> [InboxRow] {
        lock.withLock {
            archivedThreads.sorted { $0.lastDate > $1.lastDate }.compactMap { thread in
                accountList.first { $0.id == thread.accountID }.map {
                    InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key])
                }
            }
        }
    }

    func unarchive(threadKey: String) async throws {
        try lock.withLock {
            guard let index = archivedThreads.firstIndex(where: { $0.key == threadKey }) else {
                throw MailError("That email isn't in the archive.")
            }
            threads.append(archivedThreads.remove(at: index))
        }
        publish()
    }

    func markRead(threadKey: String) async {
        let changed: Bool = lock.withLock {
            var didChange = false
            if snoozes[threadKey]?.woke == true { snoozes[threadKey] = nil; didChange = true }
            if let idx = threads.firstIndex(where: { $0.key == threadKey }), threads[idx].isUnread {
                threads[idx].isUnread = false
                didChange = true
            }
            return didChange
        }
        if changed { publish() }
    }

    func markUnread(threadKey: String) async throws {
        try editThread(threadKey) { $0.isUnread = true }
    }

    func setStarred(threadKey: String, _ on: Bool) async throws {
        try editThread(threadKey) { $0.isStarred = on }
    }

    private func editThread(_ threadKey: String, _ mutate: (inout MailThread) -> Void) throws {
        try lock.withLock {
            if let i = threads.firstIndex(where: { $0.key == threadKey }) { mutate(&threads[i]); return }
            if let i = archivedThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&archivedThreads[i]); return }
            if let i = olderThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&olderThreads[i]); return }
            if let i = sentThreads.firstIndex(where: { $0.key == threadKey }) { mutate(&sentThreads[i]); return }
            throw MailError("That email isn't here any more.")
        }
        publish()
    }

    func search(_ query: String, limit: Int) async throws -> [InboxRow] {
        lock.withLock {
            let lower = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let pool: [MailThread]
            if lower.contains("in:sent") { pool = sentThreads }
            else if lower.contains("-in:inbox") { pool = archivedThreads + olderThreads }
            else if lower.contains("is:starred") { pool = (threads + archivedThreads + olderThreads).filter(\.isStarred) }
            else if lower.contains("is:important") { pool = threads.filter { !$0.isBulk && briefs[$0.key]?.kind == .needsYou } }
            else { pool = threads + archivedThreads + olderThreads + sentThreads }

            let words = lower.split(separator: " ").map(String.init).filter { !$0.contains(":") }
            let matched = pool.filter { thread in
                guard !words.isEmpty else { return true }
                let haystack = thread.messages.map { "\($0.from.name ?? "") \($0.from.email) \($0.subject) \($0.bodyText)" }.joined(separator: " ").lowercased()
                return words.allSatisfy { haystack.contains($0) }
            }
            return matched.sorted { $0.lastDate > $1.lastDate }.prefix(max(1, limit)).compactMap { thread in
                accountList.first { $0.id == thread.accountID }.map {
                    InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key])
                }
            }
        }
    }

    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-demo-att", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safeName = AttachmentNames.safe(name)
        let file = folder.appendingPathComponent(safeName)
        if safeName.lowercased().hasSuffix(".ics") {
            let ics = Self.sampleInviteICS(now: clock())
            try BridgeFiles.writePrivately(Data(ics.utf8), to: file)
        } else {
            try BridgeFiles.writePrivately(Data(Self.samplePDF.utf8), to: file)
        }
        try Quarantine.mark(file)
        return file
    }

    func snooze(threadKey: String, until: Date) async throws {
        try lock.withLock {
            guard threads.contains(where: { $0.key == threadKey }) else {
                throw MailError("That email is no longer in the inbox.")
            }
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
            guard known else { throw MailError("That email was not found.") }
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
        lock.withLock {
            let at = clock()
            let visible = accountList.filter { !hiddenAccounts.contains($0.id) }
            var check = LooseEndsCheck(checked: visible, letGo: letGo, at: at)
            check.inInbox = Set(threads.map(\.key))
            check.rows = (threads + sentThreads).compactMap { thread in
                visible.first { $0.id == thread.accountID }.map {
                    InboxRow(thread: thread, account: $0, brief: briefs[thread.key], link: links[thread.key], event: events[thread.key])
                }
            }
            if visible.contains(where: { $0.id == Self.freelance.id }) {
                check.drafts = [UnsentDraft(id: "\(Self.freelance.id)/draft-tidepool", accountID: Self.freelance.id, to: ["Marek Nowak"],
                                            subject: "Quote for the Tidepool store page", savedAt: at.addingTimeInterval(-5 * 86_400),
                                            webURL: URL(string: "https://mail.google.com/mail/u/0/#drafts"))]
            }
            return check
        }
    }

    func setLetGo(threadKey: String, messageID: String?) async throws {
        lock.withLock { letGo[threadKey] = messageID }
    }

    func projects() async -> [String] {
        ["Juniper Skincare", "Fernhill", "Saltline", "Tidepool", "Northfield", "Zine fair"]
    }

    func setSenderRule(_ rule: SenderRule?, for address: String) async {
        lock.withLock { senderRules[address.lowercased()] = rule }
        publish()
    }

    func bodyHTML(threadKey: String, messageID: String) async -> String? {
        lock.withLock { htmlBodies["\(threadKey)#\(messageID)"] }
    }

    func readNow(threadKey: String) async {}

    func rebriefInbox() async {
        lock.withLock { readUpTo = clock() }
        publish()
    }

    /// Number of prior threads involving the sender of `thread` in the demo store (for cross-thread context reporting).
    func crossThreadHistoryCount(for thread: MailThread) -> Int {
        guard let sender = thread.lastIncoming?.from.email.lowercased() else { return 0 }
        return lock.withLock {
            let all = threads + archivedThreads + olderThreads + sentThreads
            return all.filter { other in
                other.key != thread.key && other.messages.contains {
                    $0.from.email.lowercased() == sender || $0.to.contains { $0.email.lowercased() == sender }
                }
            }.count
        }
    }

    /// Representative recent sent replies used to demonstrate v0.14.3 sent-mail voice matching in `--demo`.
    func sentVoiceSamples() -> [String] {
        [
            "Hi Nadia,\n\nThursday works. I'll send all four drafts through by end of day with the new cleanser post up front.\n\nCheers,\nAlex C",
            "Hi Maren,\n\nInvoice 0151 for stage 2 of the rebrand is attached. Let me know if you need the PO reference added.\n\nKind Regards,\nAlex",
            "Hey Jonah,\n\nGot the Drive link, thanks. I'll pick the sharpest shots for the homepage tonight.\n\nCheers,\nAlex C",
        ]
    }

    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink {
        let link: EventLink = try lock.withLock {
            guard let thread = (threads + archivedThreads).first(where: { $0.key == threadKey }) else {
                throw MailError("That email is no longer in the inbox.")
            }
            let created = CreatedEvent(id: "demo-evt-\(thread.id)", calendarID: "primary", accountEmail: thread.accountID,
                                       webURL: URL(string: "https://calendar.example/event/demo-evt-\(thread.id)"))
            let evLink = EventLink(threadKey: threadKey, created: created, event: event, createdAt: clock())
            events[threadKey] = evLink
            return evLink
        }
        publish()
        return link
    }

    func findEvent(threadKey: String) async throws -> BriefEvent? {
        lock.withLock { briefs[threadKey]?.event }
    }

    func removeEvent(threadKey: String) async throws {
        lock.withLock { events[threadKey] = nil }
        publish()
    }

    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? {
        let nextWeek = LocalTime.calendar.date(byAdding: .day, value: 7, to: clock()) ?? clock()
        return BriefEvent(
            title: "Commerce Welcome Session",
            date: LocalTime.dayString(nextWeek),
            time: "14:00",
            endTime: "15:30",
            place: "Northfield Main Hall",
            quote: "Welcome session at 2:00pm in Main Hall",
            source: url
        )
    }

    // MARK: - User Labels

    func labels() async -> [MailLabel] {
        lock.withLock { sortedVisibleLabelsLocked() }
    }

    func createLabel(accountID: String, name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let acct = accountID.lowercased()
        let created: MailLabel = try lock.withLock {
            guard let account = accountList.first(where: { $0.id == acct && !hiddenAccounts.contains($0.id) }) else {
                throw MailError("That account isn't set up any more.")
            }
            if userLabels.contains(where: { $0.accountID == acct && $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
                throw MailError("A label named \"\(cleanName)\" already exists.")
            }
            nextLabelID += 1
            let labelID: String
            let isLocalOnly: Bool
            switch account.kind {
            case .gmail:
                labelID = "Label_demo_\(nextLabelID)"
                isLocalOnly = false
            case .outlook:
                labelID = cleanName
                isLocalOnly = false
            case .imap:
                labelID = "$woozy_demo_\(nextLabelID)"
                isLocalOnly = true
            }
            let label = MailLabel(
                id: labelID,
                accountID: acct,
                name: cleanName,
                colorHex: MailLabel.normalizedHex(colorHex),
                kind: .user,
                isLocalOnly: isLocalOnly
            )
            userLabels.append(label)
            return label
        }
        publish()
        return created
    }

    func updateLabel(accountID: String, labelID: String, name: String, colorHex: String?) async throws -> MailLabel {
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
        let updated: MailLabel = try lock.withLock {
            guard accountList.contains(where: { $0.id == acct && !hiddenAccounts.contains($0.id) }) else {
                throw MailError("That account isn't set up any more.")
            }
            guard let idx = userLabels.firstIndex(where: { $0.accountID == acct && $0.id == trimmedID }) else {
                throw MailError("Label '\(trimmedID)' was not found.")
            }
            if userLabels.contains(where: { $0.accountID == acct && $0.id != trimmedID && $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) {
                throw MailError("A label named \"\(cleanName)\" already exists.")
            }
            userLabels[idx].name = cleanName
            userLabels[idx].colorHex = MailLabel.normalizedHex(colorHex)
            return userLabels[idx]
        }
        publish()
        return updated
    }

    @discardableResult
    func modifyLabels(threadKey: String, add: [String], remove: [String]) async throws -> [String] {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let cleanAdd = Set(add.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let cleanRemove = Set(remove.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let added = cleanAdd.subtracting(cleanRemove)
        let removed = cleanRemove
        var nextIDs: [String] = []
        try lock.withLock {
            func mutateThread(_ thread: inout MailThread) {
                let updated = MailLabelSafety.normalizeUserLabelIDs(
                    Array(Set(thread.labelIDs).union(added).subtracting(removed))
                )
                thread.labelIDs = updated
                nextIDs = updated
            }
            if let i = threads.firstIndex(where: { $0.key == threadKey }) { mutateThread(&threads[i]) }
            else if let i = archivedThreads.firstIndex(where: { $0.key == threadKey }) { mutateThread(&archivedThreads[i]) }
            else if let i = olderThreads.firstIndex(where: { $0.key == threadKey }) { mutateThread(&olderThreads[i]) }
            else if let i = sentThreads.firstIndex(where: { $0.key == threadKey }) { mutateThread(&sentThreads[i]) }
            else { throw MailError("That email isn't here any more.") }

            for id in removed { dismissedSuggestions.insert("\(threadKey)#\(id)") }
            for id in added { dismissedSuggestions.remove("\(threadKey)#\(id)") }
            let touched = added.union(removed)
            if var brief = briefs[threadKey], let existing = brief.suggestedLabels {
                let remaining = existing.filter { !touched.contains($0.labelID) }
                brief.suggestedLabels = remaining.isEmpty ? nil : remaining
                briefs[threadKey] = brief
            }
        }
        publish()
        return nextIDs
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
            guard accountList.contains(where: { $0.id == acct && !hiddenAccounts.contains($0.id) }) else {
                throw MailError("That account isn't set up any more.")
            }
            guard let idx = userLabels.firstIndex(where: { $0.accountID == acct && $0.id == trimmedID }) else {
                throw MailError("Label '\(trimmedID)' was not found.")
            }
            userLabels[idx].autoApply = autoApply
            userLabels[idx].aiRule = cleanRule
            return userLabels[idx]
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
            let known = (threads + archivedThreads + olderThreads + sentThreads).contains { $0.key == trimmedKey }
            guard known else { throw MailError("That email was not found.") }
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
        return lock.withLock {
            guard let account = accountList.first(where: { $0.id == acct && !hiddenAccounts.contains($0.id) }) else {
                return []
            }
            var seen = Set<String>()
            let matched = (threads + archivedThreads + olderThreads + sentThreads).filter {
                $0.accountID == acct && $0.labelIDs.contains(trimmedID) && seen.insert($0.key).inserted
            }
            return matched.sorted { $0.lastDate > $1.lastDate }
                .prefix(cappedLimit)
                .map { thread in
                    let (ruledThread, rule) = InboxRow.applying(senderRules, to: thread)
                    let brief = briefs[thread.key].map { AutomatedMail.guarded($0, for: ruledThread) }
                    var row = InboxRow(
                        thread: ruledThread,
                        account: account,
                        brief: brief,
                        link: links[thread.key],
                        event: events[thread.key]
                    )
                    row.senderRule = rule
                    row.snooze = snoozes[thread.key]
                    row.followUp = followUps[thread.key]
                    return row
                }
        }
    }

    private func sortedVisibleLabelsLocked() -> [MailLabel] {
        let visible = Set(accountList.filter { !hiddenAccounts.contains($0.id) }.map(\.id))
        return userLabels
            .filter { visible.contains($0.accountID) }
            .sorted { a, b in
                let cmp = a.name.caseInsensitiveCompare(b.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                if a.accountID != b.accountID { return a.accountID < b.accountID }
                return a.id < b.id
            }
    }

    // MARK: - Internals & Seeding

    private func publish() {
        let (snap, targets) = lock.withLock { (makeSnapshotLocked(), Array(continuations.values)) }
        for cont in targets { cont.yield(snap) }
    }

    private func makeSnapshotLocked() -> InboxSnapshot {
        let visibleAccounts = Dictionary(uniqueKeysWithValues: accountList.filter { !hiddenAccounts.contains($0.id) }.map { ($0.id, $0) })
        let rows = threads.sorted { $0.lastDate > $1.lastDate }.compactMap { thread -> InboxRow? in
            guard let account = visibleAccounts[thread.accountID] else { return nil }
            let (ruledThread, rule) = InboxRow.applying(senderRules, to: thread)
            let brief = briefs[thread.key].map { AutomatedMail.guarded($0, for: ruledThread) }
            var row = InboxRow(thread: ruledThread, account: account, brief: brief, link: links[thread.key], event: events[thread.key])
            row.senderRule = rule
            return row
        }
        let split = Snoozing.apply(snoozes, to: rows, now: clock())
        for woke in split.woke { snoozes[woke.threadKey] = woke }
        let kept = (archivedThreads + sentThreads).filter { followUps[$0.key] != nil }.compactMap { thread in
            visibleAccounts[thread.accountID].map { InboxRow(thread: thread, account: $0, link: links[thread.key], event: events[thread.key]) }
        }
        let waiting = FollowingUp.apply(followUps, to: split.rows, kept: kept, now: clock())
        for key in waiting.answered { followUps[key] = nil }
        var labelCounts: [String: Int] = [:]
        var labelUnreadCounts: [String: Int] = [:]
        var seenLabelKeys = Set<String>()
        for thread in threads + archivedThreads + olderThreads + sentThreads {
            guard visibleAccounts[thread.accountID] != nil,
                  seenLabelKeys.insert(thread.key).inserted,
                  !thread.labelIDs.isEmpty else { continue }
            for labelID in thread.labelIDs {
                let key = "\(thread.accountID)/\(labelID)"
                labelCounts[key, default: 0] += 1
                if thread.isUnread {
                    labelUnreadCounts[key, default: 0] += 1
                }
            }
        }
        var snapshot = InboxSnapshot(
            rows: waiting.rows,
            engine: engine,
            lastSync: lastSync,
            readUpTo: readUpTo,
            accountErrors: accountErrors,
            snoozed: split.snoozed,
            labels: sortedVisibleLabelsLocked(),
            labelCounts: labelCounts,
            labelUnreadCounts: labelUnreadCounts
        )
        snapshot.followUps = followUps
        return snapshot
    }

    private func seed(scenario: String, now: Date) {
        accountList = [Self.freelance, Self.personal, Self.northfield, Self.fastmail]
        userLabels = [
            MailLabel(id: "Label_clients", accountID: Self.freelance.id, name: "Clients", colorHex: "#4986e7", kind: .user, isLocalOnly: false),
            MailLabel(id: "Label_invoices", accountID: Self.freelance.id, name: "Invoices", colorHex: "#16a766", kind: .user, isLocalOnly: false),
            MailLabel(id: "Label_design", accountID: Self.freelance.id, name: "Design", colorHex: "#a479e2", kind: .user, isLocalOnly: false),
            MailLabel(id: "Label_travel", accountID: Self.personal.id, name: "Travel", colorHex: "#2da2bb", kind: .user, isLocalOnly: false),
            MailLabel(
                id: "Label_receipts",
                accountID: Self.personal.id,
                name: "Receipts",
                colorHex: "#eaa041",
                kind: .user,
                isLocalOnly: false,
                autoApply: true,
                aiRule: "Invoices, receipts, or billing statements"
            ),
            MailLabel(id: "University", accountID: Self.northfield.id, name: "University", colorHex: "#653e9b", kind: .user, isLocalOnly: false),
        ]
        let calendar = LocalTime.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let inTwoDays = calendar.date(byAdding: .day, value: 2, to: now) ?? now
        let inThreeDays = calendar.date(byAdding: .day, value: 3, to: now) ?? now
        let inFiveDays = calendar.date(byAdding: .day, value: 5, to: now) ?? now
        let tomorrowDay = LocalTime.dayString(tomorrow)
        let dueWeekday = Self.weekdayName(tomorrow)
        let inTwoDay = LocalTime.dayString(inTwoDays)
        let inThreeDay = LocalTime.dayString(inThreeDays)
        let inFiveDay = LocalTime.dayString(inFiveDays)

        func ago(_ minutes: Int) -> Date { now.addingTimeInterval(TimeInterval(-minutes * 60)) }

        func addThread(
            _ id: String, _ account: MailAccount, name: String, email: String, subject: String, minutesAgo: Int,
            body: [String], unread: Bool = true, bulk: Bool = false, starred: Bool = false, important: Bool = false,
            files: [(String, Int, String)] = [], cc: [MailAddress] = [], labelIDs: [String] = [],
            list: ReferenceWritableKeyPath<DemoMailService, [MailThread]> = \.threads
        ) -> MailThread {
            let attachments = files.enumerated().map { idx, file in
                MailAttachment(id: "\(id)-a\(idx + 1)", messageID: "\(id)-1", name: file.0, size: file.1, mimeType: file.2)
            }
            let msg = MailMessage(
                id: "\(id)-1", threadID: id,
                from: MailAddress(name: name, email: email),
                to: [MailAddress(name: "Alex Chen", email: account.email)],
                cc: cc, subject: subject, date: ago(minutesAgo),
                bodyText: body.joined(separator: "\n\n"), snippet: body.first ?? "",
                attachments: attachments
            )
            let url: URL? = switch account.kind {
            case .gmail: URL(string: "https://mail.google.com/mail/u/0/#inbox/\(id)")
            case .outlook: URL(string: "https://outlook.office.com/mail/inbox/id/\(id)")
            case .imap: nil
            }
            let thread = MailThread(id: id, accountID: account.id, subject: subject, messages: [msg],
                                    isUnread: unread, isBulk: bulk, webURL: url, isStarred: starred, isImportant: important,
                                    labelIDs: MailLabelSafety.normalizeUserLabelIDs(labelIDs))
            self[keyPath: list].append(thread)
            return thread
        }

        func addBrief(
            _ thread: MailThread, _ kind: BriefKind, ask: String, want: String,
            deadline: BriefDeadline? = nil, directions: [(String, String)], task: SuggestedTask, event: BriefEvent? = nil,
            label: BriefLabel? = nil, importance: BriefImportance? = nil,
            noiseConfidence: Double? = nil, needsReplyConfidence: Double? = nil,
            suggestedLabels: [SuggestedLabel]? = nil
        ) {
            let read = thread.lastIncoming ?? thread.messages[0]
            briefs[thread.key] = Brief(
                threadKey: thread.key, messageID: read.id, kind: kind, ask: ask, want: want,
                deadline: deadline, directions: directions.map(\.0), task: task, event: event,
                label: label, importance: importance,
                noiseConfidence: noiseConfidence, needsReplyConfidence: needsReplyConfidence,
                suggestedLabels: suggestedLabels,
                generatedAt: read.date.addingTimeInterval(15)
            )
            cannedDrafts[thread.key] = Dictionary(directions.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        }

        // 1. Nadia (Gmail Freelance) — Needs you, deadline tomorrow
        let nadia = addThread(
            "nadia", Self.freelance, name: "Nadia Lim", email: "nadia@juniperskincare.example", subject: "December posts",
            minutesAgo: 8,
            body: [
                "Hi Alex,",
                "Hope uni is winding down for you. I am planning the December calendar and want to get ahead of the Christmas rush. Could I get the drafts by \(dueWeekday)? Same four-post rhythm as November is fine.",
                "I would love one of them to feature the new cleanser, the other three are up to you.",
                "Thanks so much,\nNadia",
            ],
            important: true,
            labelIDs: ["Label_clients"]
        )
        addBrief(
            nadia, .needsYou, ask: "Draft the 4 December posts",
            want: "Draft captions and visuals for the four December posts and send them over for sign-off.",
            deadline: BriefDeadline(date: tomorrowDay, quote: "Could I get the drafts by \(dueWeekday)?"),
            directions: [
                ("Yes, \(dueWeekday) works", "Hi Nadia,\n\n\(dueWeekday) works. I'll send all four drafts through by end of day, with the new cleanser as the lead post.\n\nCheers,\nAlex C"),
                ("Need until Monday", "Hi Nadia,\n\nI'm flat out with uni this week. Would Monday be okay for the four drafts? I'd rather send them properly finished than rushed.\n\nCheers,\nAlex C"),
                ("Ask about cleanser shots", "Hi Nadia,\n\nHappy to. Before I start, do you have product shots of the new cleanser, or should I shoot it from the sample you sent?\n\nCheers,\nAlex C"),
            ],
            task: SuggestedTask(title: "Send Nadia the 4 December post drafts", project: "Juniper Skincare", priority: .high),
            label: .action, importance: .high, noiseConfidence: 0.03, needsReplyConfidence: 0.96,
            suggestedLabels: [SuggestedLabel(labelID: "Label_design", confidence: 0.78, autoApplied: false)]
        )

        // 2. Maren (Gmail Freelance) — Needs you, attachments + CC + BriefEvent
        let maren = addThread(
            "fernhill", Self.freelance, name: "Maren Holt", email: "maren@fernhillearlylearning.example", subject: "Signage proof v2",
            minutesAgo: 72,
            body: [
                "Hi Alex,",
                "The printer has sent back the proof for the front signage (attached). The green looks a little darker than on screen to me, but you would know better.",
                "Can you let me know if we are good to approve, or what to change?",
                "We are also doing a site walk at the Marrickville centre on \(inFiveDay) at 10:30am if you can make it.",
                "Maren",
            ],
            important: true,
            files: [("Fernhill signage proof v2.pdf", 2_400_000, "application/pdf"), ("Front elevation.jpg", 640_000, "image/jpeg")],
            cc: [MailAddress(name: "Priya", email: "priya@fernhillearlylearning.example")],
            labelIDs: ["Label_clients", "Label_design"]
        )
        addBrief(
            maren, .needsYou, ask: "Approve or change the signage proof",
            want: "Check the printer's proof for the front signage and either approve it or list changes.",
            directions: [
                ("Approve it", "Hi Maren,\n\nI've checked the proof and it's good to approve. The green prints slightly darker than on screen, which matches the rest of the brand.\n\nKind Regards,\nAlex"),
                ("Ask for a lighter green", "Hi Maren,\n\nGood catch. Can you ask the printer to lift the green to match the brand swatch, then send one more proof?\n\nKind Regards,\nAlex"),
                ("I'll check tonight", "Hi Maren,\n\nThanks for sending this. I'll compare it against the brand swatches tonight and get back to you tomorrow morning.\n\nKind Regards,\nAlex"),
            ],
            task: SuggestedTask(title: "Check Fernhill signage proof and reply to Maren", project: "Fernhill", priority: .medium),
            event: BriefEvent(title: "Fernhill site walk", date: inFiveDay, time: "10:30", endTime: "11:30", place: "Marrickville centre", quote: "site walk at the Marrickville centre on \(inFiveDay) at 10:30am"),
            label: .action, importance: .high, noiseConfidence: 0.02, needsReplyConfidence: 0.94
        )

        // 3. Claire (IMAP Fastmail) — Needs you, attachment + deadline
        let claire = addThread(
            "claire-zine", Self.fastmail, name: "Claire Brooks", email: "claire@studioprintworks.example", subject: "Paper stock quote for Zine fair",
            minutesAgo: 115,
            body: [
                "Hi Alex,",
                "Attached is the revised quote for 50 copies on 140gsm uncoated stock with saddle stitching ($265 total).",
                "Please confirm by \(inThreeDay) at 4pm so we can hold the press slot for next Tuesday.",
                "Best,\nClaire",
            ],
            important: true,
            files: [("zine-paper-quote.pdf", 412_000, "application/pdf")]
        )
        addBrief(
            claire, .needsYou, ask: "Confirm the $265 zine print quote",
            want: "Confirm the 140gsm paper stock quote before the press slot closes.",
            deadline: BriefDeadline(date: inThreeDay, time: "16:00", quote: "Please confirm by \(inThreeDay) at 4pm"),
            directions: [
                ("Confirm the $265 quote", "Hi Claire,\n\nThat quote looks great — please go ahead and lock in the press slot for Tuesday.\n\nCheers,\nAlex C"),
                ("Ask about 170gsm cover", "Hi Claire,\n\nThanks for sending this through. How much extra would a 170gsm cover be for the 50 copies?\n\nCheers,\nAlex C"),
            ],
            task: SuggestedTask(title: "Confirm zine print quote with Studio Printworks", project: "Zine fair", priority: .high),
            label: .finance, importance: .high, noiseConfidence: 0.05, needsReplyConfidence: 0.92
        )

        // 4. Kofi (Gmail Personal) — Needs you
        let kofi = addThread(
            "kofi", Self.personal, name: "Kofi Mensah", email: "kofi@tidepool.example", subject: "shop icon, A or B",
            minutesAgo: 175,
            body: [
                "yo",
                "two options for the shop icon attached. A is the crate, B is the paw coin. need one in the build, which do you want",
                "K",
            ]
        )
        addBrief(
            kofi, .needsYou, ask: "Pick one of two shop icons",
            want: "Choose shop icon A (crate) or B (paw coin) so Kofi can put it into the Tidepool build.",
            directions: [
                ("Go with A", "Hi Kofi,\n\nA, the crate. It reads better small.\n\nCheers,\nAlex C"),
                ("Go with B", "Hi Kofi,\n\nB, the paw coin. It ties in nicely with the currency.\n\nCheers,\nAlex C"),
                ("See both in the HUD", "Hi Kofi,\n\nCan you screenshot both in the HUD at phone size? Hard to call from the raw files.\n\nCheers,\nAlex C"),
            ],
            task: SuggestedTask(title: "Pick the shop icon for Kofi", project: "Tidepool", priority: .medium),
            label: .personal, importance: .normal, noiseConfidence: 0.04, needsReplyConfidence: 0.91
        )

        // 5. Dr. Liam Chen (Outlook Northfield) — Needs you, deadline in 2 days
        let prof = addThread(
            "site-crit", Self.northfield, name: "Dr. Liam Chen", email: "l.chen@northfield.example", subject: "Site studio critique slot",
            minutesAgo: 210,
            body: [
                "Hi Alex,",
                "We are assigning interim critique slots for Studio 2 next week. Let me know whether you prefer the 1:30pm or 3:00pm slot by \(inTwoDay).",
                "Regards,\nLiam",
            ],
            important: true,
            labelIDs: ["University"]
        )
        addBrief(
            prof, .needsYou, ask: "Choose a Site studio critique slot",
            want: "Reply to Dr. Liam Chen with a preference between the 1:30pm and 3:00pm critique slots.",
            deadline: BriefDeadline(date: inTwoDay, quote: "by \(inTwoDay)"),
            directions: [
                ("Take 1:30pm slot", "Hi Liam,\n\nThe 1:30pm slot works best for me. Thanks for organising.\n\nKind Regards,\nAlex"),
                ("Take 3:00pm slot", "Hi Liam,\n\nCould I please take the 3:00pm slot? Thank you.\n\nKind Regards,\nAlex"),
            ],
            task: SuggestedTask(title: "Pick Site studio critique slot", project: "Site studio", priority: .medium),
            label: .meeting, importance: .normal, noiseConfidence: 0.06, needsReplyConfidence: 0.89
        )

        // 6. Jonah (Gmail Personal) — Multi-message thread, starred, FYI
        let jonah = addThread(
            "jonah", Self.personal, name: "Jonah Reid", email: "jonah@saltline.example", subject: "board photos",
            minutesAgo: 280,
            body: [
                "Hey man,",
                "All the board photos are in the Drive now, 40 or so. Use whatever works.",
                "They are all in https://drive.example/folders/saltline-boards-2026.",
                "J",
            ],
            unread: false, starred: true,
            labelIDs: ["Label_travel"]
        )
        if let idx = threads.firstIndex(where: { $0.id == jonah.id }) {
            let earlier: [(String, Bool, Int, String)] = [
                ("t0", true, 60 * 24 * 3, "Hey Jonah,\n\nCan you send through the board photos for the Saltline homepage when you get a chance?\n\nCheers,\nAlex C"),
                ("t1", false, 60 * 24 * 2, "Yeah will do. Shooting the twin fins Saturday morning if the swell holds.\n\nJ"),
            ]
            let older = earlier.map { subID, mine, mins, text in
                MailMessage(
                    id: "jonah-\(subID)", threadID: jonah.id,
                    from: mine ? MailAddress(name: "Alex Chen", email: Self.personal.email) : MailAddress(name: "Jonah Reid", email: "jonah@saltline.example"),
                    to: [mine ? MailAddress(name: "Jonah Reid", email: "jonah@saltline.example") : MailAddress(name: "Alex Chen", email: Self.personal.email)],
                    subject: mine ? "board photos" : "Re: board photos", date: ago(mins), bodyText: text, snippet: String(text.prefix(80)), isFromMe: mine
                )
            }
            threads[idx].messages.insert(contentsOf: older, at: 0)
            threads[idx].messages[threads[idx].messages.count - 1].quotedText = "On Mon, Alex Chen wrote:\n> Can you send through the board photos?"
        }
        if let jonahUpdated = threads.first(where: { $0.id == jonah.id }) {
            addBrief(
                jonahUpdated, .fyi, ask: "Board photos are in the Drive",
                want: "Nothing to reply to. The surfboard photos for the Saltline site are ready in Drive.",
                directions: [("Say thanks", "Hi Jonah,\n\nGot them, thanks. I'll pick the best ones for the homepage.\n\nCheers,\nAlex C")],
                task: SuggestedTask(title: "Pick Saltline board photos for the homepage", project: "Saltline", priority: .low),
                label: .personal, importance: .normal, noiseConfidence: 0.08, needsReplyConfidence: 0.25
            )
        }

        // 7. Northfield Student Services (Outlook Northfield) — FYI
        let timetable = addThread(
            "northfield-timetable", Self.northfield, name: "Northfield Student Services", email: "noreply@northfield.example",
            subject: "Your Term 1 timetable is available", minutesAgo: 365,
            body: [
                "Dear student,",
                "Your class timetable for Term 1 is now available in myNorthfield.",
                "New students are invited to the welcome session: https://events.northfield.example/welcome.",
                "Northfield Student Services",
            ],
            unread: false,
            labelIDs: ["University"]
        )
        addBrief(
            timetable, .fyi, ask: "Term 1 timetable is out",
            want: "Nothing to reply to. Your Term 1 class timetable can now be viewed in myNorthfield.",
            directions: [],
            task: SuggestedTask(title: "Check Term 1 timetable", project: "Northfield", priority: .low),
            label: .updates, importance: .normal, noiseConfidence: 0.22, needsReplyConfidence: 0.08
        )

        // 7b. Shipping/Delivery & Travel labeled threads so all 8 BriefLabel categories appear in --demo.
        let parcel = addThread(
            "delivery-studio", Self.personal, name: "AusPost", email: "updates@auspost.example",
            subject: "Your parcel from Core Electronics arrives tomorrow", minutesAgo: 390,
            body: [
                "Hi Alex,",
                "Your Core Electronics order (4x MG996R servos + PCA9685 driver) is out for delivery tomorrow between 9am and 1pm.",
            ],
            unread: false
        )
        addBrief(
            parcel, .fyi, ask: "Servo parts arrive tomorrow morning",
            want: "Nothing to reply to. Core Electronics delivery is scheduled between 9am and 1pm.",
            directions: [],
            task: SuggestedTask(title: "Collect Core Electronics delivery", project: "Robot arm", priority: .low),
            label: .shipping, importance: .normal, noiseConfidence: 0.14, needsReplyConfidence: 0.02,
            suggestedLabels: [SuggestedLabel(labelID: "Label_receipts", confidence: 0.76, autoApplied: false)]
        )

        let flight = addThread(
            "travel-melb", Self.personal, name: "Qantas", email: "bookings@qantas.example",
            subject: "Booking confirmation: Sydney to Melbourne (QF427)", minutesAgo: 405,
            body: [
                "Hi Alex Chen,",
                "Your flight QF427 from Sydney (SYD) to Melbourne (MEL) is confirmed for \(inFiveDay) at 08:15am.",
            ],
            unread: false,
            labelIDs: ["Label_travel"]
        )
        addBrief(
            flight, .fyi, ask: "Flight QF427 to Melbourne confirmed",
            want: "Nothing to reply to. Boarding starts 40 minutes before the 08:15am departure.",
            directions: [],
            task: SuggestedTask(title: "Check in for QF427", project: nil, priority: .low),
            event: BriefEvent(title: "Flight QF427 SYD → MEL", date: inFiveDay, time: "08:15", endTime: "09:50", place: "Sydney Airport T3", quote: "confirmed for \(inFiveDay) at 08:15am"),
            label: .travel, importance: .normal, noiseConfidence: 0.05, needsReplyConfidence: 0.01
        )

        // 7c. Promo auto-fold demo threads (non-bulk headers, low-importance promo clamped out of Needs You by v0.14.2 guardrail).
        let promoSaas = addThread(
            "promo-saas", Self.freelance, name: "Liam from MetricPulse", email: "liam@metricpulse-growth.example",
            subject: "Quick 15-min chat about your Q4 design pipeline?", minutesAgo: 410,
            body: [
                "Hey Alex,",
                "Saw your studio's work and thought MetricPulse could 3x your outbound leads this quarter. Do you have 15 minutes Thursday?",
            ],
            unread: true, bulk: false
        )
        addBrief(
            promoSaas, .needsYou, ask: "Reply to cold sales pitch",
            want: "Cold sales outreach pitching MetricPulse lead generation.",
            directions: [],
            task: SuggestedTask(title: "Review MetricPulse pitch", project: nil, priority: .low),
            label: .promo, importance: .low, noiseConfidence: 0.94, needsReplyConfidence: 0.06
        )

        let promoDeal = addThread(
            "promo-deal", Self.personal, name: "CloudFonts", email: "hello@cloudfonts.example",
            subject: "48 hours left: 40% off Studio Pro font bundle", minutesAgo: 415,
            body: [
                "Last chance to save 40% on our complete Studio Pro variable font library before midnight.",
            ],
            unread: false, bulk: false
        )
        addBrief(
            promoDeal, .fyi, ask: "Font bundle discount ends soon",
            want: "Nothing to reply to. Promotional discount on CloudFonts Studio Pro.",
            directions: [],
            task: SuggestedTask(title: "Check CloudFonts sale", project: nil, priority: .low),
            label: .promo, importance: .low, noiseConfidence: 0.97, needsReplyConfidence: 0.02
        )
        htmlBodies["\(timetable.key)#\(timetable.id)-1"] = Self.sampleTimetableHTML
        if let pos = threads.firstIndex(where: { $0.id == timetable.id }) {
            threads[pos].messages[0].bodyHTML = Self.sampleTimetableHTML
        }

        // 8. Pre-snoozed thread (IMAP Fastmail)
        let lease = addThread(
            "lease-renewal", Self.fastmail, name: "Harbour Property", email: "rentals@harbourproperty.example",
            subject: "Lease renewal options for next term", minutesAgo: 420,
            body: [
                "Hi Alex,",
                "Please let us know before the end of the month if you'd like to extend for another 12 months.",
                "Harbour Property Management",
            ],
            unread: false
        )
        let wakeTomorrow = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? now.addingTimeInterval(24 * 3600)
        snoozes[lease.key] = Snooze(threadKey: lease.key, until: wakeTomorrow, snoozedAt: ago(180))

        // 9. Bulk receipts & newsletters (8 threads, including designed HTML newsletter + List-Unsubscribe)
        let bulkItems: [(String, String, String, MailAccount)] = [
            ("Canva", "Your receipt", "receipts@canva.example", Self.personal),
            ("Figma", "What's new this month", "news@figma.example", Self.freelance),
            ("GitHub", "Your weekly digest", "noreply@github.example", Self.personal),
            ("Adobe", "Your plan renews soon", "noreply@adobe.example", Self.freelance),
            ("Linear", "Changelog — November", "changelog@linear.example", Self.fastmail),
            ("Spotify", "Your receipt", "noreply@spotify.example", Self.personal),
            ("Uber", "Your Thursday trip", "receipts@uber.example", Self.personal),
            ("Notion", "New in Notion", "team@notion.example", Self.freelance),
        ]
        for (idx, item) in bulkItems.enumerated() {
            let bulkLabels: [String] = switch idx {
            case 0: ["Label_receipts"]
            case 1: ["Label_design"]
            default: []
            }
            let t = addThread("bulk-\(idx)", item.3, name: item.0, email: item.2, subject: item.1, minutesAgo: 460 + idx * 140,
                              body: ["\(item.1). Summary details enclosed."], unread: false, bulk: true, labelIDs: bulkLabels)
            if idx == 1 {
                htmlBodies["\(t.key)#\(t.id)-1"] = Self.sampleNewsletterHTML
                if let pos = threads.firstIndex(where: { $0.id == t.id }) {
                    threads[pos].messages[0].bodyHTML = Self.sampleNewsletterHTML
                    threads[pos].messages[0].listUnsubscribe = "<https://news.example.com/unsubscribe/one-click?u=demo>"
                    threads[pos].messages[0].listUnsubscribePost = "List-Unsubscribe=One-Click"
                }
            }
        }

        // Calendar invitation fixture (included in both standard and invites scenarios so live Electron QA exercises RSVP & EmailHtmlFrame).
        if scenario == "standard" || scenario == "invites" {
            let inviteThread = addThread(
                "invite-review", Self.freelance, name: "Maren Holt", email: "maren@fernhillearlylearning.example",
                subject: "Invitation: Fernhill brand review", minutesAgo: 15,
                body: ["Maren Holt has invited you to Fernhill brand review.", "Going? Yes, Maybe or No."],
                files: [("invite.ics", 920, "text/calendar")]
            )
            addBrief(
                inviteThread, .needsYou, ask: "RSVP to Fernhill brand review",
                want: "Maren sent a calendar invite for the Fernhill brand review.",
                directions: [("Accept and confirm", "Hi Maren,\n\nI'll be there.\n\nKind Regards,\nAlex")],
                task: SuggestedTask(title: "RSVP to Fernhill brand review", project: "Fernhill", priority: .medium),
                label: .meeting, importance: .high, noiseConfidence: 0.02, needsReplyConfidence: 0.95
            )
        } else if scenario == "signedOut" {
            _ = addThread(
                "marek", Self.personal, name: "Marek Nowak", email: "marek@tidepool.example",
                subject: "playtest saturday?", minutesAgo: 3,
                body: ["hey, are you free saturday arvo to playtest the new map with kofi? 2pm works for me", "M"]
            )
        }

        // Archived, older searchable, and sent threads
        _ = addThread("arch-logo", Self.freelance, name: "Maren Holt", email: "maren@fernhillearlylearning.example",
                      subject: "Logo stage approved", minutesAgo: 60 * 24 * 5,
                      body: ["Hi Alex,", "Logo stage is signed off and invoice 0142 has been paid.", "Maren"],
                      unread: false, labelIDs: ["Label_clients", "Label_invoices"], list: \.archivedThreads)
        _ = addThread("old-juniper", Self.freelance, name: "Nadia Lim", email: "nadia@juniperskincare.example",
                      subject: "October posts sign-off", minutesAgo: 60 * 24 * 28,
                      body: ["All four October posts are approved. Ready for invoicing.", "Nadia"],
                      unread: false, list: \.olderThreads)

        let sentInvoiceMsg = MailMessage(
            id: "sent-fernhill-1", threadID: "sent-fernhill",
            from: MailAddress(name: "Alex Chen", email: Self.freelance.email),
            to: [MailAddress(name: "Maren Holt", email: "maren@fernhillearlylearning.example")],
            subject: "Invoice 0151, rebrand stage 2", date: ago(60 * 28),
            bodyText: "Hi Maren,\n\nInvoice 0151 for stage 2 of the rebrand is attached. Due in 14 days.\n\nKind Regards,\nAlex",
            snippet: "Invoice 0151 for stage 2 of the rebrand is attached.", isFromMe: true
        )
        let sentInvoice = MailThread(id: "sent-fernhill", accountID: Self.freelance.id, subject: "Invoice 0151, rebrand stage 2", messages: [sentInvoiceMsg])
        sentThreads.append(sentInvoice)
        let sentPreviewMsg = MailMessage(
            id: "sent-saltline-1", threadID: "sent-saltline",
            from: MailAddress(name: "Alex Chen", email: Self.personal.email),
            to: [MailAddress(name: "Jonah", email: "jonah@saltline.example")],
            subject: "Saltline homepage first look", date: ago(60 * 24 * 6),
            bodyText: "Hey Jonah,\n\nFirst pass of the homepage is up on the preview link. Tell me what you think.\n\nCheers,\nAlex C",
            snippet: "First pass of the homepage is up on the preview link.", isFromMe: true
        )
        sentThreads.append(MailThread(id: "sent-saltline", accountID: Self.personal.id, subject: "Saltline homepage first look", messages: [sentPreviewMsg]))
        followUps[sentInvoice.key] = FollowUp(threadKey: sentInvoice.key, due: now.addingTimeInterval(2 * 86_400), since: sentInvoiceMsg.date)

        lastSync = now
        readUpTo = now
    }

    private static func weekdayName(_ date: Date) -> String {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let idx = LocalTime.calendar.component(.weekday, from: date) - 1
        return names[(idx + 7) % 7]
    }

    private static let sampleNewsletterHTML = """
    <table width="100%" bgcolor="#f7f7f5"><tr><td>
    <table width="600" bgcolor="#ffffff"><tr><td style="padding:20px">
      <h2 style="margin:0 0 8px">What's new in Figma this month</h2>
      <p>Auto layout grid polish, variable typography tokens, and faster multi-edit selection.</p>
      <img src="https://cdn.figma.example/hero-nov.png" width="560" height="240" alt="Hero">
      <img src="https://track.figma.example/open.gif" width="1" height="1" alt="">
      <table width="100%"><tr><td><a href="https://figma.example/whats-new">Read the release notes</a></td></tr></table>
    </td></tr></table>
    </td></tr></table>
    """

    private static let sampleTimetableHTML = """
    <table width="100%" bgcolor="#f4f6f9"><tr><td>
    <table width="600" bgcolor="#ffffff"><tr><td style="padding:20px">
      <h2 style="margin:0 0 8px">Northfield Term 1 Timetable</h2>
      <p>Your class timetable for Term 1 is now live in myNorthfield. Please check room allocations before Monday.</p>
      <img src="https://cdn.northfield.example/campus-banner.png" width="560" height="180" alt="Northfield Campus">
      <img src="https://pixel.northfield.example/open.gif" width="1" height="1" alt="">
      <table width="100%"><tr><td><a href="https://events.northfield.example/welcome">Register for the welcome session</a></td></tr></table>
    </td></tr></table>
    </td></tr></table>
    """

    private static let samplePDF = """
    %PDF-1.4
    1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
    2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
    3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 420 300] >> endobj
    trailer << /Root 1 0 R >>
    %%EOF
    """

    private static func sampleInviteICS(now: Date) -> String {
        let start = now.addingTimeInterval(2 * 86_400)
        let end = start.addingTimeInterval(3600)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.locale = Locale(identifier: "en_US_POSIX")
        return """
        BEGIN:VCALENDAR
        VERSION:2.0
        METHOD:REQUEST
        BEGIN:VEVENT
        UID:fernhill-brand-review@example.com
        DTSTART:\(f.string(from: start))
        DTEND:\(f.string(from: end))
        SUMMARY:Fernhill brand review
        LOCATION:Google Meet
        ORGANIZER;CN=Maren Holt:mailto:maren@fernhillearlylearning.example
        ATTENDEE;CN=Alex Chen;PARTSTAT=NEEDS-ACTION:mailto:studio@woozy.example
        END:VEVENT
        END:VCALENDAR
        """
    }
}

// MARK: - Demo Calendar Source

final class DemoCalendarSource: CalendarSource, @unchecked Sendable {
    static let personal = CalendarInfo(id: "primary", accountEmail: "alex@woozy.example", title: "Personal", colorHex: "#3478f6", canEdit: true, isPrimary: true)
    static let uni = CalendarInfo(id: "uni", accountEmail: "alex@woozy.example", title: "Northfield", colorHex: "#0f9d8f", canEdit: false)
    static let freelance = CalendarInfo(id: "freelance", accountEmail: "studio@woozy.example", title: "Freelance", colorHex: "#8e5bd9", canEdit: true)

    private let lock = NSLock()
    private var events: [CalendarEvent] = []
    private var counter = 0

    init(scenario: String = "standard", now: Date = Date()) {
        let calendar = LocalTime.calendar
        let monday = Self.monday(of: now)
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let date = calendar.date(byAdding: .day, value: day, to: monday) ?? monday
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
        }
        func add(
            _ info: CalendarInfo, _ title: String, _ start: Date, _ end: Date,
            place: String? = nil, notes: String? = nil, allDay: Bool = false,
            repeats: Bool = false, guests: Int = 0, response: String? = nil, free: Bool = false, meet: String? = nil,
            iCalUID: String? = nil
        ) {
            counter += 1
            let id = "cal-\(counter)"
            var event = CalendarEvent(
                id: "\(info.id)/\(id)", eventID: id, calendarID: info.id, accountEmail: info.accountEmail,
                title: title, start: start, end: end, isAllDay: allDay, location: place, notes: notes,
                webURL: URL(string: "https://calendar.example/event/\(id)"), isRecurring: repeats,
                originalStart: nil, isFree: free, guestCount: guests,
                myResponse: response ?? (guests > 0 ? "accepted" : nil),
                meetingURL: meet.flatMap(URL.init(string:)),
                alertMinutes: allDay ? nil : 10,
                seriesID: repeats ? "series-\(info.id)-\(title)" : nil
            )
            event.iCalUID = iCalUID
            events.append(event)
        }
        for week in [-1, 0, 1] {
            let shift = week * 7
            add(Self.uni, "Economics lecture", at(shift, 10), at(shift, 12), place: "Theatre A", repeats: true)
            add(Self.uni, "Design studio", at(shift + 1, 13), at(shift + 1, 16), place: "Studio 2", repeats: true)
            add(Self.uni, "Economics tutorial", at(shift + 2, 9), at(shift + 2, 10, 30), place: "Room G04", repeats: true)
            add(Self.personal, "Gym", at(shift, 7), at(shift, 8), repeats: true)
            add(Self.personal, "Gym", at(shift + 2, 7), at(shift + 2, 8), repeats: true)
            add(Self.personal, "Gym", at(shift + 4, 7), at(shift + 4, 8), repeats: true)
        }
        add(Self.freelance, "Fernhill rebrand check-in", at(1, 10), at(1, 10, 45), place: "Google Meet",
            notes: "Signage proof, colour swatches, next invoice.", guests: 2, meet: "https://meet.google.com/fernhill-sync")
        add(Self.freelance, "Juniper December shoot", at(2, 14), at(2, 16, 30), place: "Nadia's studio, Surry Hills")
        add(Self.personal, "Tidepool playtest with Kofi and Marek", at(3, 16), at(3, 17, 30), notes: "New map, shop icons.",
            meet: "https://meet.google.com/piz-uki-test")
        add(Self.freelance, "Draft Juniper posts", at(3, 13), at(3, 15))
        add(Self.personal, "Dinner at Jonah's", at(4, 18, 30), at(4, 21), place: "Bronte")
        add(Self.personal, "Surf with Jonah", at(5, 6, 30), at(5, 8, 30), place: "Maroubra")
        add(Self.personal, "Marek's birthday drinks", at(4, 16), at(4, 18), place: "The Coogee Pavilion", guests: 6, response: "tentative")
        add(Self.freelance, "Design meetup", at(2, 18), at(2, 19, 30), place: "Fishburners", guests: 30, response: "declined")
        add(Self.freelance, "Hold for Fernhill follow-up", at(1, 15), at(1, 16), free: true)
        add(Self.freelance, "Fernhill invoice due", at(4, 0), at(5, 0), allDay: true)
        add(Self.uni, "Census date", at(8, 0), at(9, 0), allDay: true)

        if scenario == "standard" || scenario == "invites" {
            let inviteDay = calendar.date(byAdding: .day, value: 2, to: now) ?? now.addingTimeInterval(2 * 86_400)
            let inviteStart = calendar.date(bySettingHour: 11, minute: 0, second: 0, of: inviteDay) ?? inviteDay
            add(
                Self.freelance, "Fernhill brand review", inviteStart, inviteStart.addingTimeInterval(3600),
                place: "Google Meet", notes: "Review signage proof and brand swatches.",
                guests: 2, response: "needsAction", meet: "https://meet.google.com/fernhill-brand-review",
                iCalUID: "fernhill-brand-review@example.com"
            )
        }
    }

    static func monday(of date: Date) -> Date {
        let cal = LocalTime.calendar
        let start = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: start) // 1=Sun, 2=Mon
        let offset = (weekday + 5) % 7
        return cal.date(byAdding: .day, value: -offset, to: start) ?? start
    }

    func calendars() async throws -> [CalendarInfo] {
        [Self.personal, Self.uni, Self.freelance]
    }

    func events(in calendars: [CalendarInfo], from: Date, to: Date) async throws -> [CalendarEvent] {
        let ids = Set(calendars.map(\.id))
        return lock.withLock {
            events.filter { ids.contains($0.calendarID) && $0.start < to && $0.end > from }
        }.sorted { $0.start != $1.start ? $0.start < $1.start : $0.title < $1.title }
    }

    func create(_ draft: EventDraft, in calendar: CalendarInfo) async throws -> CalendarEvent {
        lock.withLock {
            counter += 1
            let id = "cal-\(counter)"
            let event = CalendarEvent(
                id: "\(calendar.id)/\(id)", eventID: id, calendarID: calendar.id, accountEmail: calendar.accountEmail,
                title: draft.title, start: draft.start, end: draft.end, isAllDay: draft.isAllDay,
                location: draft.location.isEmpty ? nil : draft.location,
                notes: draft.notes.isEmpty ? nil : draft.notes,
                webURL: nil, isRecurring: draft.repeatRule != nil, originalStart: nil,
                isFree: draft.showAsFree, guestCount: 0, myResponse: nil,
                meetingURL: draft.withMeet ? URL(string: "https://meet.google.com/new-\(id)") : nil
            )
            events.append(event)
            return event
        }
    }

    func update(_ event: CalendarEvent, to draft: EventDraft) async throws -> CalendarEvent {
        lock.withLock {
            var changed = event
            changed.title = draft.title
            changed.start = draft.start
            changed.end = draft.end
            changed.isAllDay = draft.isAllDay
            changed.location = draft.location.isEmpty ? nil : draft.location
            changed.notes = draft.notes.isEmpty ? nil : draft.notes
            changed.isFree = draft.showAsFree
            events.removeAll { $0.id == event.id }
            events.append(changed)
            return changed
        }
    }

    func delete(_ event: CalendarEvent) async throws {
        lock.withLock { events.removeAll { $0.id == event.id } }
    }

    func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        lock.withLock {
            for idx in events.indices where events[idx].id == event.id
                || (wholeSeries && event.recurringEventID != nil && events[idx].recurringEventID == event.recurringEventID) {
                events[idx].myResponse = answer.rawValue
            }
        }
    }

    func scopes(for event: CalendarEvent) -> [SeriesScope] {
        event.isRecurring && event.seriesID != nil ? [.single, .future, .all] : [.single]
    }

    func update(_ event: CalendarEvent, to draft: EventDraft, scope: SeriesScope) async throws -> CalendarEvent {
        guard scope != .single else { return try await update(event, to: draft) }
        return lock.withLock {
            let startShift = draft.start.timeIntervalSince(event.start)
            let duration = draft.end.timeIntervalSince(draft.start)
            events = events.map { item in
                guard event.reaches(item, scope: scope) else { return item }
                var copy = item
                copy.title = draft.title
                copy.start = item.start.addingTimeInterval(startShift)
                copy.end = copy.start.addingTimeInterval(duration)
                copy.isAllDay = draft.isAllDay
                copy.location = draft.location.isEmpty ? nil : draft.location
                copy.notes = draft.notes.isEmpty ? nil : draft.notes
                copy.isFree = draft.showAsFree
                return copy
            }
            return events.first { $0.id == event.id } ?? event
        }
    }

    func delete(_ event: CalendarEvent, scope: SeriesScope) async throws {
        lock.withLock { events.removeAll { event.reaches($0, scope: scope) } }
    }
}

// MARK: - Demo Projects & Tasks Store (Unified DAG + Today List + Stickies + Undo)

final class DemoProjectsAndTasks: ProjectSource, TaskListSource, @unchecked Sendable {
    struct ProjectRecord: Equatable {
        var id: Int
        var name: String
        var icon: String?
        var color: String?
        var status: ProjectStatus
    }

    struct TaskRecord: Equatable {
        var id: Int
        var title: String
        var status: StepStatus = .todo
        var priority: String = "medium"
        var dueDate: String?
        var dueTime: String?
        var sortOrder: Int = 0
        var isIdea: Bool = false
        var projectID: Int?
        var after: [Int] = []
        var section: String?
        var estimatedMinutes: Int?
        var recurring: String?
        var description: String?
        var originSender: String?
        var originUrl: String?
        var stickyNote: String?
        /// Days since anyone touched it. Any change to the task clears it.
        var untouchedDays: Int?
    }

    private struct World: Equatable {
        var projects: [Int: ProjectRecord] = [:]
        var tasks: [Int: TaskRecord] = [:]
    }

    private struct Change {
        var projects: [Int: (before: ProjectRecord?, after: ProjectRecord?)]
        var tasks: [Int: (before: TaskRecord?, after: TaskRecord?)]
    }

    private let lock = NSLock()
    private var world = World()
    private var changes: [String: Change] = [:]
    private var lastChangeID: String?
    private var counter = 0
    private var dailyStickies: [String: String] = [:]
    private let now: Date

    init(now: Date = Date()) {
        self.now = now
        let day = { (offset: Int) in LocalTime.dayString(now.addingTimeInterval(Double(offset) * 86_400)) }
        let today = day(0)
        dailyStickies[StickyJournal.day(of: now)] = "- Call studio printer about 170gsm cover\n- Bring USB-C hub to Thursday playtest\n- Confirm December cleanser shots with Nadia"

        let projects = [
            ProjectRecord(id: 1, name: "Robot arm", icon: "cpu", color: "#3b82f6", status: .active),
            ProjectRecord(id: 2, name: "Tidepool game", icon: "gamecontroller", color: "#10b981", status: .active),
            ProjectRecord(id: 3, name: "Fernhill rebrand", icon: "paintbrush.pointed", color: "#8b5cf6", status: .active),
            ProjectRecord(id: 4, name: "Site studio", icon: "graduationcap", color: "#f59e0b", status: .active),
            ProjectRecord(id: 5, name: "Kitchen shelves", icon: "house", color: "#ec4899", status: .onHold),
            ProjectRecord(id: 6, name: "Saltline photos", icon: "camera", color: "#06b6d4", status: .done),
            ProjectRecord(id: 7, name: "Zine fair", icon: "book", color: "#f97316", status: .active),
        ]

        let tasks: [TaskRecord] = [
            // Robot arm (DAG + ideas)
            TaskRecord(id: 1, title: "Pick the servos", status: .done, sortOrder: 0, projectID: 1),
            TaskRecord(id: 2, title: "Order parts", status: .done, sortOrder: 1, projectID: 1, after: [1]),
            TaskRecord(id: 3, title: "Print the base and shoulder", status: .done, sortOrder: 2, projectID: 1, after: [2]),
            TaskRecord(id: 4, title: "Wire the servo driver to the Pi", status: .inProgress, priority: "high", sortOrder: 3, projectID: 1, after: [3], section: "today", stickyNote: "Check 5V logic level shifter pinout"),
            TaskRecord(id: 5, title: "Write the inverse kinematics", sortOrder: 4, projectID: 1, after: [1], untouchedDays: 9),
            TaskRecord(id: 6, title: "Calibrate each servo's range", sortOrder: 5, projectID: 1, after: [4]),
            TaskRecord(id: 7, title: "First reach test", sortOrder: 6, projectID: 1, after: [6, 5]),
            TaskRecord(id: 8, title: "Design the gripper", sortOrder: 7, projectID: 1, after: [9]),
            TaskRecord(id: 9, title: "Measure what it should lift", sortOrder: 8, projectID: 1, untouchedDays: 12),
            TaskRecord(id: 10, title: "Pick up a cup and put it down", dueDate: day(12), sortOrder: 9, projectID: 1, after: [7, 8]),
            TaskRecord(id: 11, title: "Mount a camera", sortOrder: 10, isIdea: true, projectID: 1),
            TaskRecord(id: 12, title: "Voice control?", sortOrder: 11, isIdea: true, projectID: 1),
            // Tidepool game
            TaskRecord(id: 20, title: "Sketch the tide map", status: .done, sortOrder: 0, projectID: 2),
            TaskRecord(id: 21, title: "Block out the pool level", status: .done, sortOrder: 1, projectID: 2, after: [20]),
            TaskRecord(id: 22, title: "Script the crab chase", sortOrder: 2, projectID: 2, after: [21]),
            TaskRecord(id: 23, title: "Make the shell pickups", sortOrder: 3, projectID: 2, after: [21], estimatedMinutes: 45),
            TaskRecord(id: 24, title: "Playtest build", sortOrder: 4, projectID: 2, after: [22, 23]),
            TaskRecord(id: 25, title: "Ship the first update", dueDate: day(20), sortOrder: 5, projectID: 2, after: [24]),
            // Fernhill rebrand
            TaskRecord(id: 30, title: "Moodboard", status: .done, sortOrder: 0, projectID: 3),
            TaskRecord(id: 31, title: "Logo sketches", status: .done, sortOrder: 1, projectID: 3, after: [30]),
            TaskRecord(id: 32, title: "Fernhill signage proof", status: .inProgress, priority: "high", dueDate: today, sortOrder: 2, projectID: 3, after: [31], section: "today"),
            TaskRecord(id: 33, title: "Print the signage", sortOrder: 3, projectID: 3, after: [32]),
            TaskRecord(id: 34, title: "Write the brand guide", sortOrder: 4, projectID: 3, after: [31], untouchedDays: 18),
            TaskRecord(id: 35, title: "Hand over the files", sortOrder: 5, projectID: 3, after: [33, 34]),
            // Site studio (with external dependency on loose task #52)
            TaskRecord(id: 40, title: "Visit the site", status: .done, sortOrder: 0, projectID: 4),
            TaskRecord(id: 41, title: "Site analysis", status: .inProgress, dueDate: day(3), sortOrder: 1, projectID: 4, after: [40]),
            TaskRecord(id: 42, title: "Read the precedent studies", sortOrder: 2, projectID: 4, after: [52]),
            TaskRecord(id: 43, title: "Draft the site boards", sortOrder: 3, projectID: 4, after: [41, 42]),
            TaskRecord(id: 44, title: "Hand in the boards", priority: "high", dueDate: day(9), sortOrder: 4, projectID: 4, after: [43]),
            // Kitchen shelves (on hold)
            TaskRecord(id: 60, title: "Measure the wall", status: .done, sortOrder: 0, projectID: 5),
            TaskRecord(id: 61, title: "Buy the brackets", sortOrder: 1, projectID: 5, after: [60]),
            // Saltline photos (done)
            TaskRecord(id: 70, title: "Shoot the Saltline set", status: .done, sortOrder: 0, projectID: 6),
            TaskRecord(id: 71, title: "Edit and send the photos", status: .done, sortOrder: 1, projectID: 6, after: [70]),
            // Zine fair (6-step parallel stage)
            TaskRecord(id: 80, title: "Pick the zine's theme", status: .done, sortOrder: 0, projectID: 7),
            TaskRecord(id: 81, title: "Draw the cover spread", status: .done, sortOrder: 1, projectID: 7, after: [80]),
            TaskRecord(id: 82, title: "Draw the tide map spread", status: .inProgress, sortOrder: 2, projectID: 7, after: [80]),
            TaskRecord(id: 83, title: "Draw the recipe spread", sortOrder: 3, projectID: 7, after: [80]),
            TaskRecord(id: 84, title: "Draw the comic spread", sortOrder: 4, projectID: 7, after: [80]),
            TaskRecord(id: 85, title: "Draw the interview spread", sortOrder: 5, projectID: 7, after: [80]),
            TaskRecord(id: 86, title: "Draw the back page", sortOrder: 6, projectID: 7, after: [80]),
            TaskRecord(id: 87, title: "Print and fold 50 copies", dueDate: day(10), sortOrder: 7, projectID: 7, after: [81, 82, 83, 84, 85, 86]),
            // Loose errands & Today tasks
            TaskRecord(id: 50, title: "Send Nadia the December drafts", priority: "high", dueDate: today, dueTime: "17:00", sortOrder: 0, section: "today"),
            TaskRecord(id: 51, title: "Economics quiz prep", dueDate: today, sortOrder: 1, section: "today"),
            TaskRecord(id: 52, title: "Renew the library card", sortOrder: 2, untouchedDays: 23),
            TaskRecord(id: 53, title: "Pick a shop icon for Kofi", sortOrder: 3, section: "today", estimatedMinutes: 45),
            TaskRecord(id: 54, title: "Water the plants", dueDate: today, sortOrder: 4, section: "today"),
        ]

        world.projects = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        world.tasks = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
    }

    // MARK: - Rich Task Queries & Mutations

    func latestUndoChangeID() -> String? {
        lock.withLock { lastChangeID }
    }

    func allTasksJSON(includeDone: Bool, projectID: Int?) -> [AnyCodable] {
        lock.withLock {
            let todayISO = LocalTime.dayString(now)
            return world.tasks.values
                .filter { task in
                    if !includeDone && (task.status == .done || task.status == .skipped) { return false }
                    if let projectID, task.projectID != projectID { return false }
                    return true
                }
                .sorted { ($0.dueDate ?? "9999", $0.sortOrder, $0.id) < ($1.dueDate ?? "9999", $1.sortOrder, $1.id) }
                .map { Self.taskJSON($0, projects: world.projects, todayISO: todayISO) }
        }
    }

    func todayTasksJSON() -> [AnyCodable] {
        lock.withLock {
            let todayISO = LocalTime.dayString(now)
            return world.tasks.values
                .filter { task in
                    guard task.status == .todo || task.status == .inProgress else { return false }
                    if task.section == "today" || task.status == .inProgress { return true }
                    if let due = task.dueDate, due <= todayISO { return true }
                    return false
                }
                .sorted { ($0.dueDate ?? "9999", $0.dueTime ?? "24:00", $0.sortOrder, $0.id) < ($1.dueDate ?? "9999", $1.dueTime ?? "24:00", $1.sortOrder, $1.id) }
                .map { Self.taskJSON($0, projects: world.projects, todayISO: todayISO) }
        }
    }

    func taskJSON(id: Int) -> AnyCodable? {
        lock.withLock {
            guard let t = world.tasks[id] else { return nil }
            return Self.taskJSON(t, projects: world.projects, todayISO: LocalTime.dayString(now))
        }
    }

    func dueInfo(id: Int) -> (dueDate: String?, dueTime: String?)? {
        lock.withLock {
            guard let t = world.tasks[id] else { return nil }
            return (t.dueDate, t.dueTime)
        }
    }

    func setPriority(task: Int, priority: String) throws -> String? {
        try write { world in
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            world.tasks[task]?.priority = priority
        }.changeID
    }

    func setDueWithTime(
        task: Int,
        day: String?,
        dueTimeUpdate: (present: Bool, value: String?),
        clearTime: Bool
    ) throws -> (changeID: String?, dueDate: String?, dueTime: String?) {
        let out = try write { world -> (String?, String?) in
            guard var record = world.tasks[task] else { throw MailError("There is no task \(task).") }
            if let day, LocalTime.date(fromDay: day) == nil {
                throw MailError("A due date must be a real day, like 2026-12-09.")
            }
            record.dueDate = day
            if clearTime || day == nil {
                record.dueTime = nil
            } else if dueTimeUpdate.present {
                record.dueTime = dueTimeUpdate.value
            }
            world.tasks[task] = record
            return (record.dueDate, record.dueTime)
        }
        return (out.changeID, out.result.0, out.result.1)
    }

    func addRichTask(
        title: String, dueDate: String?, dueTime: String?, projectID: Int?, projectName: String?,
        priority: String, section: String?, estimatedMinutes: Int?, recurring: String?,
        description: String?, originSender: String?, originUrl: String?, isIdea: Bool
    ) throws -> (task: AnyCodable, changeID: String?) {
        let out = try write { world -> TaskRecord in
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { throw MailError("A task needs a title.") }
            var resolvedProjectID = projectID
            if resolvedProjectID == nil, let projectName, !projectName.trimmingCharacters(in: .whitespaces).isEmpty {
                resolvedProjectID = world.projects.values.first { $0.name.caseInsensitiveCompare(projectName) == .orderedSame }?.id
            }
            if let pid = resolvedProjectID, world.projects[pid] == nil {
                throw MailError("There is no project \(pid).")
            }
            let id = (world.tasks.keys.max() ?? 0) + 1
            let order = (world.tasks.values.filter { $0.projectID == resolvedProjectID }.map(\.sortOrder).max() ?? -1) + 1
            let resolvedSection = section ?? (dueDate.map { $0 <= LocalTime.dayString(now) ? "today" : "this_week" } ?? "today")
            let record = TaskRecord(
                id: id, title: cleanTitle, status: .todo, priority: priority, dueDate: dueDate, dueTime: dueTime,
                sortOrder: order, isIdea: isIdea, projectID: resolvedProjectID, after: [], section: resolvedSection,
                estimatedMinutes: estimatedMinutes, recurring: recurring, description: description,
                originSender: originSender, originUrl: originUrl
            )
            world.tasks[id] = record
            return record
        }
        let projects = lock.withLock { world.projects }
        return (Self.taskJSON(out.result, projects: projects, todayISO: LocalTime.dayString(now)), out.changeID)
    }

    func updateRichTask(
        id: Int,
        title: String?,
        status: StepStatus?,
        priority: String?,
        dueDateUpdate: (present: Bool, value: String?),
        dueTimeUpdate: (present: Bool, value: String?),
        sectionUpdate: (present: Bool, value: String?),
        projectIDUpdate: (present: Bool, value: Int?),
        isIdea: Bool?,
        descriptionUpdate: (present: Bool, value: String?),
        recurringUpdate: (present: Bool, value: String?) = (false, nil),
        estimatedMinutesUpdate: (present: Bool, value: Int?) = (false, nil)
    ) throws -> (task: AnyCodable, changeID: String?) {
        let out = try write { world -> TaskRecord in
            guard var task = world.tasks[id] else { throw MailError("There is no task \(id).") }
            if let title {
                let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { throw MailError("A task needs a title.") }
                task.title = clean
            }
            if let status {
                guard status != .skipped else { throw MailError("Use soft archive rather than setting status to skipped.") }
                task.status = status
            }
            if let priority { task.priority = priority }
            if dueDateUpdate.present { task.dueDate = dueDateUpdate.value }
            if dueTimeUpdate.present { task.dueTime = dueTimeUpdate.value }
            if sectionUpdate.present { task.section = sectionUpdate.value }
            if projectIDUpdate.present {
                if let pid = projectIDUpdate.value, world.projects[pid] == nil { throw MailError("There is no project \(pid).") }
                task.projectID = projectIDUpdate.value
                if projectIDUpdate.value == nil { task.isIdea = false }
            }
            if let isIdea { task.isIdea = isIdea }
            if descriptionUpdate.present { task.description = descriptionUpdate.value }
            if recurringUpdate.present { task.recurring = recurringUpdate.value }
            if estimatedMinutesUpdate.present { task.estimatedMinutes = estimatedMinutesUpdate.value }
            task.untouchedDays = nil
            world.tasks[id] = task
            return task
        }
        let projects = lock.withLock { world.projects }
        return (Self.taskJSON(out.result, projects: projects, todayISO: LocalTime.dayString(now)), out.changeID)
    }

    func softArchiveTask(id: Int) throws -> String? {
        try write { world in
            guard world.tasks[id] != nil else { throw MailError("There is no task \(id).") }
            world.tasks[id]?.status = .skipped
        }.changeID
    }

    func getDailySticky(day: String) -> String {
        lock.withLock { dailyStickies[day] ?? "" }
    }

    func saveDailySticky(day: String, base: String, content: String) -> (merged: String, hadConcurrentMerge: Bool) {
        lock.withLock {
            let current = dailyStickies[day] ?? ""
            let merged = StickyMerge.merge(base: base, mine: content, theirs: current)
            dailyStickies[day] = merged
            return (merged, merged != content)
        }
    }

    func getTaskSticky(id: Int) throws -> String {
        try lock.withLock {
            guard let task = world.tasks[id] else { throw MailError("There is no task \(id).") }
            return task.stickyNote ?? ""
        }
    }

    func saveTaskSticky(id: Int, content: String) throws -> String {
        let cleaned = TaskSticky.clean(content)
        return try lock.withLock {
            guard world.tasks[id] != nil else { throw MailError("There is no task \(id).") }
            world.tasks[id]?.stickyNote = cleaned.isEmpty ? nil : cleaned
            return cleaned
        }
    }

    // MARK: - TaskListSource

    func today() async throws -> TodoDay {
        lock.withLock {
            let todayISO = LocalTime.dayString(now)
            let items = world.tasks.values
                .filter { ($0.status == .todo || $0.status == .inProgress) && ($0.section == "today" || ($0.dueDate.map { $0 <= todayISO } ?? false)) }
                .sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
                .map { task in
                    TodoItem(id: task.id, title: task.title, dueDate: task.dueDate, dueTime: task.dueTime,
                             project: task.projectID.flatMap { world.projects[$0]?.name },
                             inProgress: task.status == .inProgress, section: task.section, estimatedMinutes: task.estimatedMinutes)
                }
            let undated = world.tasks.values
                .filter { task in
                    task.status == .todo && !task.isIdea && task.recurring == nil
                        && !task.after.contains { id in world.tasks[id].map { $0.status == .todo || $0.status == .inProgress } ?? false }
                }
                .sorted { $0.id < $1.id }
                .map { task in
                    TodoItem(id: task.id, title: task.title, dueDate: task.dueDate, project: task.projectID.flatMap { world.projects[$0]?.name },
                             section: task.section, estimatedMinutes: task.estimatedMinutes, untouchedDays: task.untouchedDays)
                }
            return TodoDay(tasks: items, asOf: now, pile: TaskPile.pile(undated))
        }
    }

    func complete(id: Int) async throws -> String? {
        try await setStatus(task: id, status: .done)
    }

    func moveToIdeas(id: Int) async throws -> String? { try await setIdea(task: id, idea: true) }

    func drop(id: Int) async throws -> TaskDrop { .dropped(changeID: try softArchiveTask(id: id)) }

    func add(title: String) async throws -> CreatedTask {
        let res = try write { world -> TaskRecord in
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw MailError("A task needs a title.") }
            let id = (world.tasks.keys.max() ?? 0) + 1
            let rec = TaskRecord(id: id, title: clean, section: "today")
            world.tasks[id] = rec
            return rec
        }
        return CreatedTask(id: res.result.id, title: res.result.title, changeID: res.changeID)
    }

    // MARK: - ProjectSource

    func projects(includeArchived: Bool) async throws -> [ProjectSummary] {
        lock.withLock {
            let order: [ProjectStatus] = [.active, .onHold, .done, .archived]
            return world.projects.values
                .filter { includeArchived || $0.status != .archived }
                .sorted { (order.firstIndex(of: $0.status) ?? 0, $0.name.lowercased()) < (order.firstIndex(of: $1.status) ?? 0, $1.name.lowercased()) }
                .map { Self.summary($0, world: world) }
        }
    }

    func project(id: Int) async throws -> ProjectDetail {
        try lock.withLock {
            guard let project = world.projects[id] else { throw MailError("There is no project \(id).") }
            let items = world.tasks.values.filter { $0.projectID == id }.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
            let inside = Set(items.map(\.id))
            let outside = Set(items.flatMap(\.after)).subtracting(inside).sorted()
            let external = outside.compactMap { other -> ExternalStep? in
                guard let t = world.tasks[other] else { return nil }
                return ExternalStep(id: t.id, title: t.title, status: t.status, projectName: t.projectID.flatMap { world.projects[$0]?.name })
            }
            return ProjectDetail(project: Self.summary(project, world: world), steps: items.map { Self.step($0, world: world) }, external: external)
        }
    }

    func looseTasks() async throws -> [ProjectStep] {
        lock.withLock {
            world.tasks.values
                .filter { $0.projectID == nil && ($0.status == .todo || $0.status == .inProgress) }
                .sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
                .map { Self.step($0, world: world) }
        }
    }

    func createProject(name: String, icon: String?, color: String?, fromTask: Int?) async throws -> ProjectSummary {
        try write { world in
            var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let fromTask {
                guard let task = world.tasks[fromTask] else { throw MailError("There is no task \(fromTask).") }
                if name.isEmpty { name = task.title }
            }
            guard !name.isEmpty else { throw MailError("A project needs a name.") }
            guard !world.projects.values.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw MailError("There is already a project called \(name).")
            }
            let id = (world.projects.keys.max() ?? 0) + 1
            world.projects[id] = ProjectRecord(id: id, name: name, icon: icon, color: color ?? "#3b82f6", status: .active)
            if let fromTask { world.tasks[fromTask]?.projectID = id }
            return Self.summary(world.projects[id]!, world: world)
        }.result
    }

    func updateProject(id: Int, name: String?, icon: String?, color: String?, status: ProjectStatus?) async throws -> String? {
        try write { world in
            guard var project = world.projects[id] else { throw MailError("There is no project \(id).") }
            if let name {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { throw MailError("A project needs a name.") }
                project.name = clean
            }
            if let icon { project.icon = icon }
            if let color { project.color = color }
            if let status { project.status = status }
            world.projects[id] = project
        }.changeID
    }

    func dissolveProject(id: Int) async throws -> String? {
        try write { world in
            guard world.projects[id] != nil else { throw MailError("There is no project \(id).") }
            for (k, t) in world.tasks where t.projectID == id && (t.status == .todo || t.status == .inProgress) {
                world.tasks[k]?.projectID = nil
                world.tasks[k]?.isIdea = false
            }
            world.projects[id]?.status = .archived
        }.changeID
    }

    func addStep(projectID: Int?, title: String, after: [Int], idea: Bool) async throws -> CreatedTask {
        let made = try write { world -> TaskRecord in
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw MailError("A step needs a title.") }
            if let projectID, world.projects[projectID] == nil { throw MailError("There is no project \(projectID).") }
            for other in after where world.tasks[other] == nil { throw MailError("There is no task \(other).") }
            let id = (world.tasks.keys.max() ?? 0) + 1
            let order = (world.tasks.values.filter { $0.projectID == projectID }.map(\.sortOrder).max() ?? -1) + 1
            let item = TaskRecord(id: id, title: clean, sortOrder: order, isIdea: idea, projectID: projectID, after: Array(Set(after)).sorted())
            world.tasks[id] = item
            return item
        }
        return CreatedTask(id: made.result.id, title: made.result.title, changeID: made.changeID)
    }

    func moveTask(id: Int, toProject projectID: Int?) async throws -> String? {
        try write { world in
            guard world.tasks[id] != nil else { throw MailError("There is no task \(id).") }
            if let projectID, world.projects[projectID] == nil { throw MailError("There is no project \(projectID).") }
            world.tasks[id]?.projectID = projectID
            if projectID == nil { world.tasks[id]?.isIdea = false }
        }.changeID
    }

    func addDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard task != after else { throw MailError("A step can't wait on itself.") }
            guard let waiting = world.tasks[task], world.tasks[after] != nil else { throw MailError("There is no such task.") }
            guard !waiting.after.contains(after) else { return }
            if Self.waits(after, on: task, in: world) {
                throw MailError("That would make a loop: \(world.tasks[after]!.title) already waits on \(waiting.title).")
            }
            world.tasks[task]?.after = (waiting.after + [after]).sorted()
        }.changeID
    }

    func removeDependency(task: Int, after: Int) async throws -> String? {
        try write { world in
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            world.tasks[task]?.after.removeAll { $0 == after }
        }.changeID
    }

    func setStatus(task: Int, status: StepStatus) async throws -> String? {
        guard status != .skipped else { throw MailError("A step can only be to do, doing now or done here.") }
        return try write { world in
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            world.tasks[task]?.status = status
        }.changeID
    }

    func setIdea(task: Int, idea: Bool) async throws -> String? {
        try write { world in
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            world.tasks[task]?.isIdea = idea
        }.changeID
    }

    func rename(task: Int, title: String) async throws -> String? {
        try write { world in
            let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw MailError("A step needs a title.") }
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            world.tasks[task]?.title = clean
        }.changeID
    }

    func setDue(task: Int, day: String?) async throws -> String? {
        try write { world in
            guard world.tasks[task] != nil else { throw MailError("There is no task \(task).") }
            if let day, LocalTime.date(fromDay: day) == nil { throw MailError("A due date must be a real day, like 2026-12-09.") }
            world.tasks[task]?.dueDate = day
        }.changeID
    }

    func reorder(ids: [Int]) async throws -> String? {
        try write { world in
            for (idx, id) in ids.enumerated() where world.tasks[id] != nil { world.tasks[id]?.sortOrder = idx }
        }.changeID
    }

    func applyPlan(add: [StepLink], remove: [StepLink], order: [Int]) async throws -> String? {
        try write { world in
            for link in remove { world.tasks[link.task]?.after.removeAll { $0 == link.after } }
            for link in add {
                guard link.task != link.after, world.tasks[link.task] != nil, world.tasks[link.after] != nil else {
                    throw MailError("The plan names a step that isn't there.")
                }
                if !(world.tasks[link.task]?.after.contains(link.after) ?? true) {
                    world.tasks[link.task]?.after.append(link.after)
                }
                world.tasks[link.task]?.after.sort()
            }
            for link in add where Self.waits(link.after, on: link.task, in: world) {
                throw MailError("That would make a loop.")
            }
            for (idx, id) in order.enumerated() where world.tasks[id] != nil { world.tasks[id]?.sortOrder = idx }
        }.changeID
    }

    func undo(changeID: String) async throws {
        try lock.withLock {
            guard let change = changes[changeID] else {
                throw BridgeRPCError(code: RPCErrorCode.undoConflict, errorType: "UNDO_CONFLICT", message: "That change isn't known.")
            }
            let drifted = change.projects.contains { world.projects[$0.key] != $0.value.after }
                || change.tasks.contains { world.tasks[$0.key] != $0.value.after }
            guard !drifted else {
                throw BridgeRPCError(code: RPCErrorCode.undoConflict, errorType: "UNDO_CONFLICT", message: "That has changed since, so it can't be undone.")
            }
            for (id, pair) in change.projects { world.projects[id] = pair.before }
            for (id, pair) in change.tasks { world.tasks[id] = pair.before }
            changes[changeID] = nil
            if lastChangeID == changeID { lastChangeID = nil }
        }
    }

    // MARK: - Helpers

    private func write<T>(_ body: (inout World) throws -> T) throws -> (result: T, changeID: String?) {
        try lock.withLock {
            var next = world
            let result = try body(&next)
            let before = world
            let pIDs = Set(before.projects.keys).union(next.projects.keys).filter { before.projects[$0] != next.projects[$0] }
            let tIDs = Set(before.tasks.keys).union(next.tasks.keys).filter { before.tasks[$0] != next.tasks[$0] }
            guard !pIDs.isEmpty || !tIDs.isEmpty else { return (result, nil) }
            world = next
            counter += 1
            let cid = "demo-chg-\(counter)"
            changes[cid] = Change(
                projects: Dictionary(uniqueKeysWithValues: pIDs.map { ($0, (before.projects[$0], next.projects[$0])) }),
                tasks: Dictionary(uniqueKeysWithValues: tIDs.map { ($0, (before.tasks[$0], next.tasks[$0])) })
            )
            lastChangeID = cid
            return (result, cid)
        }
    }

    private static func waits(_ task: Int, on other: Int, in world: World) -> Bool {
        var seen: Set<Int> = []
        var stack = [task]
        while let next = stack.popLast() {
            if next == other { return true }
            guard seen.insert(next).inserted else { continue }
            stack += world.tasks[next]?.after ?? []
        }
        return false
    }

    private static func step(_ item: TaskRecord, world: World) -> ProjectStep {
        ProjectStep(
            id: item.id, title: item.title, status: item.status, priority: item.priority,
            dueDate: item.dueDate, dueTime: item.dueTime, sortOrder: item.sortOrder,
            after: item.after.filter { world.tasks[$0] != nil }, isIdea: item.isIdea, projectID: item.projectID
        )
    }

    private static func summary(_ project: ProjectRecord, world: World) -> ProjectSummary {
        let steps = world.tasks.values.filter { $0.projectID == project.id && !$0.isIdea }
        let settled: (Int) -> Bool = { id in
            guard let other = world.tasks[id] else { return true }
            return other.status == .done || other.status == .skipped
        }
        let openCount = steps.filter { $0.status == .todo || $0.status == .inProgress }.count
        let doneCount = steps.filter { $0.status == .done }.count
        let canStart = steps.filter { $0.status == .todo && $0.after.allSatisfy(settled) }.count
        let nowTitle = steps.filter { $0.status == .inProgress }.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }.first?.title
        return ProjectSummary(id: project.id, name: project.name, icon: project.icon, color: project.color, status: project.status,
                              openCount: openCount, doneCount: doneCount, nowTitle: nowTitle, canStartCount: canStart)
    }

    private static func taskJSON(_ t: TaskRecord, projects: [Int: ProjectRecord], todayISO: String) -> AnyCodable {
        let projName = t.projectID.flatMap { projects[$0]?.name }
        let item = TodoItem(
            id: t.id, title: t.title, dueDate: t.dueDate, dueTime: t.dueTime, minutesLate: nil,
            project: projName, inProgress: t.status == .inProgress, section: t.section, estimatedMinutes: t.estimatedMinutes
        )
        return BridgeWire.todoItem(
            item, status: t.status.rawValue, priority: t.priority, projectId: t.projectID,
            recurring: t.recurring, description: t.description,
            originSender: t.originSender, originUrl: t.originUrl, stickyNote: t.stickyNote
        )
    }
}
