// Any IMAP mailbox (iCloud, Fastmail, Yahoo, a company server) as a MailProvider: reads and searches over IMAP, sends over SMTP with a copy saved to Sent, and archives, stars and marks read with IMAP flags and moves. The only expunge is of the originals of messages just copied to Archive, on servers without MOVE.
import Foundation
import WoozyMailCore
import WoozyMailGmail

/// The Gmail provider's cleaner, so every account's mail reads the same.
enum IMAPCleaning {
    static func clean(_ raw: String, isHTML: Bool) -> String { GmailBodyCleaner.clean(raw, isHTML: isHTML) }
    static func quoted(_ raw: String, isHTML: Bool) -> String? { GmailBodyCleaner.quoted(raw, isHTML: isHTML) }
}

/// Thread-safe holder for whether the IMAP server's most recent mailbox info advertised `PERMANENTFLAGS (\*)`.
private final class KeywordSupportState: @unchecked Sendable {
    private let lock = NSLock()
    private var supported = false

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return supported
    }

    func set(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        supported = value
    }
}

public struct IMAPProvider: MailProvider {
    public let account: MailAccount
    let settings: IMAPAccountSettings
    let session: IMAPSession
    private let keywordSupport = KeywordSupportState()
    private let passwords: PasswordStore
    private let trust: TrustPolicy
    private let timeout: TimeInterval
    private let files: URL
    private let now: @Sendable () -> Date
    private let fromName: @Sendable () -> String?
    private let newMessageID: @Sendable (String) -> String
    private let newBoundary: @Sendable () -> String
    private let timeZone: TimeZone
    /// How many of each mailbox's newest messages a search looks through.
    private let searchWindow: Int

    /// How many of the newest inbox messages are looked at per thread asked for, and the most ever looked at.
    static let windowPerThread = 3
    static let windowCap = 400
    /// How many of the newest Sent messages are read to find the user's own replies.
    static let sentWindow = 150
    static let batchSize = 12

    /// The app's provider: the system trust store, the platform password store, nothing else.
    public init(settings: IMAPAccountSettings, passwords: PasswordStore = PlatformPasswordStore()) {
        self.init(settings: settings, passwords: passwords, trust: .system)
    }

    /// The seam tests use: their own trust policy, short timeouts, fixed ids and dates.
    init(settings: IMAPAccountSettings, passwords: PasswordStore, trust: TrustPolicy, timeout: TimeInterval = 30,
         files: URL = GmailGogProvider.launchFiles, now: @escaping @Sendable () -> Date = { Date() },
         fromName: @escaping @Sendable () -> String? = { VoiceProfile.current.fullName },
         newMessageID: @escaping @Sendable (String) -> String = { OutgoingMessage.newMessageID(from: $0) },
         newBoundary: @escaping @Sendable () -> String = { OutgoingMessage.newBoundary() }, timeZone: TimeZone = .current,
         searchWindow: Int = 5_000) {
        self.settings = settings
        self.account = settings.account
        self.passwords = passwords
        self.trust = trust
        self.timeout = timeout
        self.files = files
        self.now = now
        self.fromName = fromName
        self.newMessageID = newMessageID
        self.newBoundary = newBoundary
        self.timeZone = timeZone
        self.searchWindow = searchWindow
        session = IMAPSession(settings: settings, passwords: passwords, trust: trust, timeout: timeout, now: now)
    }

    private var me: Set<String> { [account.email.lowercased(), settings.imap.username.lowercased(), settings.smtp.username.lowercased()] }

    // MARK: Reading

    /// The newest inbox conversations, each with the user's own replies from Sent joined in, newest first. Threads whose
    /// bodies could not be read are named in a `PartialInboxFetch`, so they are never mistaken for archived.
    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        return try await mapped("read the inbox") {
            let (boxes, inbox, sent, supportsKeywords) = try await session.perform(userInitiated: false) { client -> (Mailboxes, [(StoredMessage, [String])], [(StoredMessage, [String])], Bool?) in
                let boxes = try await session.discoverMailboxes(client)
                let inbox = try await session.window(client, mailbox: boxes.inbox, count: min(Self.windowCap, max(limit * Self.windowPerThread, 60)))
                let supportsKeywords = client.lastKnownSupportsCustomKeywords
                // The server's THREAD answer is deliberately not used: RFC 5256 lets it join unrelated mail by subject, and every
                // other step (fetchThread, send, archive, mark read) finds a thread by its own References grouping. One rule
                // everywhere keeps what is shown and what is acted on the same.
                var sent: [(StoredMessage, [String])] = []
                if let sentBox = boxes.sent { sent = try await session.window(client, mailbox: sentBox, count: Self.sentWindow) }
                return (boxes, inbox, sent, supportsKeywords)
            }
            if let supportsKeywords { keywordSupport.set(supportsKeywords) }

            // Grouping and body-cache lookup run outside the connection lock so user actions are never starved.
            let allWindow = inbox + sent
            let flags = Dictionary(allWindow.map { ($0.0.location, Set($0.1.map { $0.lowercased() })) }, uniquingKeysWith: { a, _ in a })
            let groups = Threading.group(inbox.map(\.0) + sent.map(\.0), me: me)
                .filter { group in group.messages.contains { $0.location.mailbox == boxes.inbox } }
            let chosen = Array(groups.prefix(limit))

            var prepared: [(id: String, unique: [StoredMessage], unreadable: Bool)] = []
            var needed: [StoredMessage] = []
            for group in chosen {
                if group.messages.contains(where: \.unreadable) {
                    prepared.append((group.id, [], true))
                } else {
                    let unique = Self.collapsingCopies(group.messages, sent: boxes.sent, me: me).sorted { $0.date < $1.date }
                    prepared.append((group.id, unique, false))
                    needed.append(contentsOf: unique)
                }
            }

            let (cachedBodies, missing) = try await session.partitionCachedBodies(needed)
            var newlyCleaned: [MessageLocation: StoredBody] = [:]
            var bodyFailures: [MessageLocation: Error] = [:]
            if !missing.isEmpty {
                let rawBatch = try await session.perform(userInitiated: false) { client in
                    try await session.fetchRawBodies(client, for: missing)
                }
                bodyFailures = rawBatch.failed
                // Run HTML/text cleaning outside AsyncLock.
                for (location, raw) in rawBatch.fetched {
                    newlyCleaned[location] = IMAPSession.cleanBody(raw)
                }
            }

            let allBodies = cachedBodies.merging(newlyCleaned) { _, new in new }
            var threads: [MailThread] = []
            var failed: [String] = []
            var firstError: Error?
            for item in prepared {
                if item.unreadable {
                    failed.append(item.id)
                    firstError = firstError ?? MailError("One email in this conversation is too big or too complex to read here.")
                    continue
                }
                do {
                    let built = try assembleThread(id: item.id, unique: item.unique, flags: flags, boxes: boxes,
                                                   bodies: allBodies, bodyFailures: bodyFailures)
                    threads.append(built.thread)
                } catch {
                    failed.append(item.id)
                    firstError = firstError ?? error
                }
            }

            let activeLocations = Set(allWindow.map(\.0.location))
            let activeThreadIDs = Set(chosen.map(\.id))
            await session.commitCaches(bodies: newlyCleaned,
                                       threadMembers: chosen.map { ($0.id, $0.messages) },
                                       activeLocations: activeLocations,
                                       activeThreadIDs: activeThreadIDs)

            if !failed.isEmpty {
                if threads.isEmpty, let firstError { throw firstError }
                let reason = firstError.map(Self.words) ?? "it did not come back"
                throw PartialInboxFetch(threads: threads, failedThreadIDs: failed,
                                        message: failed.count == 1 ? "Couldn't read 1 email: \(reason)" : "Couldn't read \(failed.count) emails: \(reason)")
            }
            return threads
        }
    }

    public func fetchThread(id: String) async throws -> MailThread {
        try await mapped("read that email") {
            let (messages, flags, boxes) = try await session.perform(userInitiated: true) { client in
                try await resolve(client, threadID: id)
            }
            guard !messages.isEmpty else { throw MailError("That email isn't in the mailbox any more.") }
            return try await buildWithSources(id: id, messages: messages, flags: flags, boxes: boxes, userInitiated: true).thread
        }
    }

    /// Every message of a thread the server still has, in Inbox, Archive and Sent, with flags. Found by the Message-IDs it is
    /// known by, so it works after a move and after a relaunch.
    private func resolve(_ client: IMAPClient, threadID: String) async throws -> ([StoredMessage], [MessageLocation: Set<String>], Mailboxes) {
        let boxes = try await session.discoverMailboxes(client)
        var ids = (session.threadMembers[threadID] ?? []).compactMap(\.messageID)
        if let root = Threading.root(ofThreadID: threadID) { ids.append(root) }
        var found: [StoredMessage] = []
        var flags: [MessageLocation: Set<String>] = [:]
        for mailbox in [boxes.inbox, boxes.archive, boxes.sent].compactMap({ $0 }) {
            let info = try await client.open(mailbox, readOnly: true)
            if info.supportsCustomKeywords { keywordSupport.set(true) }
            var uids = try await session.search(client, mentioning: ids)
            if let location = Threading.location(ofThreadID: threadID), location.mailbox == mailbox, location.uidValidity == info.uidValidity {
                uids.append(location.uid)
            }
            guard !uids.isEmpty else { continue }
            let asked = Set(uids)
            // Only the UIDs asked for: a server may volunteer FETCH answers for others.
            let items = try await client.fetch(IMAPClient.set(uids), items: "UID FLAGS").filter { $0.uid.map(asked.contains) ?? false }
            let present = items.compactMap(\.uid)
            try await session.loadHeaders(client, mailbox: mailbox, uidValidity: info.uidValidity, uids: present)
            for item in items {
                guard let uid = item.uid else { continue }
                let location = MessageLocation(mailbox: mailbox, uidValidity: info.uidValidity, uid: uid)
                if let stored = session.headers[location] { found.append(stored); flags[location] = Set(item.flags.map { $0.lowercased() }) }
            }
        }
        // Only the group that carries this id; a search by References can bring in a neighbour that only quotes it. No group
        // with this id means the thread is not there: nothing else is acted on in its place.
        let groups = Threading.group(found, me: me)
        // Its id can drift (a reply dated before the first message, naming another root): then the one group that still
        // holds a message this thread was shown with, or the message its id was made from, is it.
        let known = Set(ids.map { $0.lowercased() })
        let holding = groups.filter { group in group.messages.contains { ($0.messageID?.lowercased()).map(known.contains) ?? false } }
        let members = groups.first { $0.id == threadID }?.messages ?? (holding.count == 1 ? holding[0].messages : [])
        if !members.isEmpty { session.storeThreadMembers(members, for: threadID) }
        return (members, flags, boxes)
    }

    /// The user's own message kept twice: in Sent, and echoed into another mailbox (cc'd to themselves, a list's copy).
    /// Only then is one copy hidden: the Sent copy must be from the account's own address, and the other must match it in
    /// Message-ID, sender, Date header and size. Message-ID, sender and Date can all be written by anyone, so two copies
    /// anywhere else are always both shown. The Sent copy is the one hidden.
    static func collapsingCopies(_ messages: [StoredMessage], sent: String?, me: Set<String>) -> [StoredMessage] {
        guard let sent else { return messages }
        func key(_ m: StoredMessage) -> String? {
            guard let id = m.messageID else { return nil }
            return [id.lowercased(), (m.from?.email ?? "").lowercased(), m.headers.first("Date") ?? "", String(m.size)].joined(separator: "\u{1F}")
        }
        let elsewhere = Set(messages.filter { $0.location.mailbox != sent }.compactMap(key))
        return messages.filter { m in
            guard m.location.mailbox == sent, me.contains((m.from?.email ?? "").lowercased()), let k = key(m) else { return true }
            return !elsewhere.contains(k)
        }
    }

    /// The app's id for each message: its Message-ID, except a second message claiming an id already used, which is named by
    /// where it is. Every copy is shown, so a message with a borrowed Message-ID can neither hide nor replace another.
    static func appIDs(_ sorted: [StoredMessage]) -> [String] {
        var used: Set<String> = []
        return sorted.map { m in
            let id = m.appID
            if used.insert(id.lowercased()).inserted { return id }
            return "u:" + m.location.token
        }
    }

    /// One conversation as the app shows it, checking cached bodies first, batch-fetching any uncached bodies grouped by
    /// `(mailbox, uidValidity)`, and running body cleaning outside `AsyncLock`.
    private func buildWithSources(id: String, messages: [StoredMessage], flags: [MessageLocation: Set<String>],
                                  boxes: Mailboxes, userInitiated: Bool) async throws -> (thread: MailThread, sources: [String: StoredMessage]) {
        if messages.contains(where: \.unreadable) {
            throw MailError("One email in this conversation is too big or too complex to read here.")
        }
        let unique = Self.collapsingCopies(messages, sent: boxes.sent, me: me).sorted { $0.date < $1.date }
        let (cachedBodies, missing) = try await session.partitionCachedBodies(unique)
        var newlyCleaned: [MessageLocation: StoredBody] = [:]
        var bodyFailures: [MessageLocation: Error] = [:]
        if !missing.isEmpty {
            let rawBatch = try await session.perform(userInitiated: userInitiated) { client in
                try await session.fetchRawBodies(client, for: missing)
            }
            bodyFailures = rawBatch.failed
            for (location, raw) in rawBatch.fetched {
                newlyCleaned[location] = IMAPSession.cleanBody(raw)
            }
            if !newlyCleaned.isEmpty {
                await session.commitCaches(bodies: newlyCleaned)
            }
        }
        let allBodies = cachedBodies.merging(newlyCleaned) { _, new in new }
        return try assembleThread(id: id, unique: unique, flags: flags, boxes: boxes, bodies: allBodies, bodyFailures: bodyFailures)
    }

    /// Pure CPU assembly of a `MailThread` from already-fetched and cleaned bodies.
    private func assembleThread(id: String, unique: [StoredMessage], flags: [MessageLocation: Set<String>], boxes: Mailboxes,
                                bodies: [MessageLocation: StoredBody], bodyFailures: [MessageLocation: Error]) throws -> (thread: MailThread, sources: [String: StoredMessage]) {
        let ids = Self.appIDs(unique)
        var sources: [String: StoredMessage] = [:]
        var built: [MailMessage] = []
        var unread = false, starred = false
        var rawUserLabels: [String] = []
        for (index, stored) in unique.enumerated() {
            if let error = bodyFailures[stored.location] { throw error }
            guard let body = bodies[stored.location] else {
                throw MailError("That email isn't in the mailbox any more.")
            }
            sources[ids[index]] = stored
            let from = stored.from ?? MailAddress(email: "unknown")
            let mine = me.contains(from.email.lowercased()) || stored.location.mailbox == boxes.sent
            let set = flags[stored.location] ?? []
            if !mine && stored.location.mailbox == boxes.inbox && !set.contains("\\seen") { unread = true }
            if set.contains("\\flagged") { starred = true }
            for flag in set where IMAPKeyword.isValidWoozyKeyword(flag) {
                rawUserLabels.append(flag)
            }
            let layout = BodyStructure.layout(stored.parts)
            built.append(MailMessage(
                id: ids[index], threadID: id, from: from, to: stored.to, cc: stored.cc,
                subject: stored.subject, date: stored.date, bodyText: body.text,
                snippet: String(MIME.collapseWhitespace(body.text).prefix(200)),
                isFromMe: mine, bodyHTML: body.html,
                attachments: layout.files.map { part in
                    MailAttachment(id: AttachmentRef(location: stored.location, section: part.section, encoding: part.encoding).token,
                                   messageID: ids[index], name: part.filename ?? (part.type == "message" ? "message.eml" : part.mimeType == "text/calendar" ? "invite.ics" : "attachment"),
                                   size: part.size, mimeType: part.mimeType)
                },
                replyTo: MIME.addresses(stored.headers.first("Reply-To")).filter { $0.email.lowercased() != from.email.lowercased() },
                isAutomated: Self.isAutomated(stored.headers),
                listUnsubscribe: stored.headers.first("List-Unsubscribe"), listUnsubscribePost: stored.headers.first("List-Unsubscribe-Post"),
                quotedText: body.quoted))
        }
        let thread = MailThread(id: id, accountID: account.id, subject: built.first { !$0.subject.isEmpty }?.subject ?? "(no subject)",
                                messages: built, isUnread: unread, isBulk: Self.isBulk(sources, messages: built), webURL: nil, isStarred: starred,
                                labelIDs: MailLabelSafety.normalizeUserLabelIDs(rawUserLabels))
        return (thread, sources)
    }

    static func isAutomated(_ headers: MailHeaders) -> Bool {
        AutomatedMail.headersSayAutomated(autoSubmitted: headers.first("Auto-Submitted"), listID: headers.first("List-Id"),
                                          listUnsubscribe: headers.first("List-Unsubscribe"), precedence: headers.first("Precedence"))
    }

    /// A thread the user wrote in is never bulk. Otherwise its newest incoming message decides: list headers, a bulk
    /// Precedence, or a no-reply sender.
    static func isBulk(_ sources: [String: StoredMessage], messages: [MailMessage]) -> Bool {
        guard !messages.contains(where: \.isFromMe), let last = messages.last, let raw = sources[last.id] else { return false }
        let h = raw.headers
        if !(h.first("List-Unsubscribe") ?? "").isEmpty || !(h.first("List-Id") ?? "").isEmpty { return true }
        if ["bulk", "list", "junk"].contains((h.first("Precedence") ?? "").trimmingCharacters(in: .whitespaces).lowercased()) { return true }
        return AutomatedMail.isNoReplyAddress(last.from.email)
    }

    // MARK: Search

    public func search(_ query: String, limit: Int) async throws -> [MailThread] {
        var all: [MailThread] = []
        for try await batch in searchProgressively(query, limit: limit) { all += batch }
        return all
    }

    public func searchReading(_ query: String, limit: Int) async throws -> SearchReading {
        let gaps = SearchGaps()
        var all: [MailThread] = []
        for try await batch in searchProgressively(query, limit: limit, gaps: gaps) { all += batch }
        return SearchReading(threads: all, missed: gaps.missed, cutShort: gaps.cutShort)
    }

    /// Server-side SEARCH in Inbox, Archive and Sent, with Gmail's operators turned into IMAP keys (see `IMAPSearch`); hits are
    /// grouped into whole conversations (their other messages found by Message-ID), newest first, and handed over in batches
    /// as their bodies are read. A search IMAP cannot answer as asked finds nothing. has:attachment is checked on the threads
    /// built, so it can hand back fewer than `limit`.
    public func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        searchProgressively(query, limit: limit, gaps: nil)
    }

    private func searchProgressively(_ query: String, limit: Int, gaps: SearchGaps?) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !words.isEmpty, limit > 0 else { continuation.finish(); return }
                    guard !IMAPWire.containsForbidden(words) else { throw MailError("Search for words on one line.") }
                    let parsed = MailQuery(words)
                    guard IMAPSearch.canAnswer(parsed) else { continuation.finish(); return }
                    let groups = try await mapped("search") { try await searchGroups(parsed, limit: limit, gaps: gaps) }
                    var batch: [MailThread] = []
                    var sent = 0
                    var firstError: Error?
                    for group in groups {
                        if Task.isCancelled { break }
                        do {
                            let thread = try await mapped("read that email") {
                                try await buildWithSources(id: group.id, messages: group.messages, flags: group.flags, boxes: group.boxes, userInitiated: true).thread
                            }
                            if !parsed.hasAttachment || thread.hasAttachments { batch.append(thread) }
                        } catch { firstError = firstError ?? error; gaps?.miss() }
                        if batch.count >= Self.batchSize {
                            continuation.yield(batch); sent += batch.count; batch = []
                        }
                    }
                    if !batch.isEmpty { continuation.yield(batch); sent += batch.count }
                    if sent == 0, let firstError { throw firstError }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct SearchGroup {
        var id: String
        var messages: [StoredMessage]
        var flags: [MessageLocation: Set<String>]
        var boxes: Mailboxes
    }

    private func searchGroups(_ query: MailQuery, limit: Int, gaps: SearchGaps? = nil) async throws -> [SearchGroup] {
        let keys = IMAPSearch.keys(query, now: now())
        return try await session.perform(userInitiated: true) { client in
            let boxes = try await session.discoverMailboxes(client)
            let mailboxes = IMAPSearch.mailboxes(query, boxes)
            var hits: [StoredMessage] = []
            var seenLocations: Set<MessageLocation> = []
            var flags: [MessageLocation: Set<String>] = [:]
            func load(_ mailbox: String, _ uids: [Int], validity: Int) async throws {
                guard !uids.isEmpty else { return }
                let unseen = uids.filter { !seenLocations.contains(MessageLocation(mailbox: mailbox, uidValidity: validity, uid: $0)) }
                guard !unseen.isEmpty else { return }
                let asked = Set(unseen)
                let items = try await client.fetch(IMAPClient.set(unseen), items: "UID FLAGS").filter { $0.uid.map(asked.contains) ?? false }
                try await session.loadHeaders(client, mailbox: mailbox, uidValidity: validity, uids: items.compactMap(\.uid))
                for item in items {
                    guard let uid = item.uid else { continue }
                    let location = MessageLocation(mailbox: mailbox, uidValidity: validity, uid: uid)
                    guard let stored = session.headers[location], seenLocations.insert(location).inserted else { continue }
                    hits.append(stored)
                    flags[location] = Set(item.flags.map { $0.lowercased() })
                }
            }
            for mailbox in mailboxes {
                let info = try await client.open(mailbox, readOnly: true)
            if info.supportsCustomKeywords { keywordSupport.set(true) }
                // Only the newest messages are searched, so a common word in a huge mailbox gives a short answer.
                let range = info.exists > searchWindow ? "\(info.exists - searchWindow + 1):\(info.exists)" : nil
                let uids = try await client.uidSearch(try IMAPSearch.pieces(keys, prefix: range, argument: client.argument))
                if uids.count > limit { gaps?.cut() }
                try await load(mailbox, Array(uids.sorted().suffix(limit)), validity: info.uidValidity)
            }
            // Whole conversations: the other messages of each hit's thread, by the ids the hits name.
            let first = Array(Threading.group(hits, me: me).prefix(limit))
            let roots = first.flatMap { $0.messages.compactMap(\.root) + $0.messages.compactMap(\.messageID) }
            // The rest of each conversation can be anywhere, whatever in: narrowed the hits to.
            for mailbox in [boxes.inbox, boxes.archive, boxes.sent].compactMap({ $0 }) {
                let info = try await client.open(mailbox, readOnly: true)
            if info.supportsCustomKeywords { keywordSupport.set(true) }
                try await load(mailbox, try await session.search(client, mentioning: roots), validity: info.uidValidity)
            }
            let hitLocations = Set(first.flatMap { $0.messages.map(\.location) })
            let groups = Threading.group(hits, me: me).filter { group in
                group.messages.contains { hitLocations.contains($0.location) }
            }
            return Array(groups.prefix(limit)).map { SearchGroup(id: $0.id, messages: $0.messages, flags: flags, boxes: boxes) }
        }
    }

    // MARK: Attachments

    /// Fetches one attached file, by its section, into this launch's own folder. Only from a click.
    public func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        guard let ref = AttachmentRef(token: attachmentID) else { throw MailError("Couldn't find that file.") }
        let folder = files.appendingPathComponent(AttachmentNames.safe(String(ref.location.uid)) + "-" + Self.shortHash(attachmentID), isDirectory: true)
        let file = folder.appendingPathComponent(AttachmentNames.safe(name))
        guard file.standardizedFileURL.deletingLastPathComponent() == folder.standardizedFileURL else {
            throw MailError("Couldn't save the file safely.")
        }
        if FileManager.default.fileExists(atPath: file.nativeFilePath) { return file }
        let data: Data = try await mapped("get the file") {
            try await session.perform(userInitiated: true) { client in
                let info = try await client.open(ref.location.mailbox, readOnly: true)
                var location = ref.location
                if info.uidValidity != location.uidValidity { location.uidValidity = -1 }
                var bytes: Data?
                if location.uidValidity >= 0 {
                    let items = try await client.fetch(String(location.uid), items: "UID BODY.PEEK[\(ref.section)]", maxBytes: IMAPClient.fetchCap,
                                                     expectedBytes: IMAPClient.fetchCap)
                    bytes = items.first { $0.uid == location.uid }?.section(ref.section)
                }
                if bytes == nil, OutgoingMessage.isMessageID(messageID) {
                    // It moved since: find it again by its Message-ID.
                    let boxes = try await session.discoverMailboxes(client)
                    for mailbox in [boxes.inbox, boxes.archive, boxes.sent].compactMap({ $0 }) where bytes == nil {
                        _ = try await client.open(mailbox, readOnly: true)
                        let uids = try await client.uidSearch([.text("HEADER Message-ID ")] + (try client.argument(messageID)))
                        if let uid = uids.first {
                            bytes = try await client.fetch(String(uid), items: "UID BODY.PEEK[\(ref.section)]", maxBytes: IMAPClient.fetchCap,
                                                     expectedBytes: IMAPClient.fetchCap)
                                .first { $0.uid == uid }?.section(ref.section)
                        }
                    }
                }
                guard let bytes else { throw MailError("That file isn't in the mailbox any more.") }
                return MIME.decodeTransfer(bytes, encoding: ref.encoding)
            }
        }
        let temp = folder.appendingPathComponent(".\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            #if os(Windows)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: temp)
            #else
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw MailError("Couldn't save the file safely.")
            }
            #endif
            // Marked as downloaded before moving into the cache, so no un-quarantined file ever lands at `file`.
            try Quarantine.mark(temp)
            #if os(Windows)
            if !FileManager.default.fileExists(atPath: file.nativeFilePath) {
                let retryDelaysMs: [UInt64] = [10, 25, 50]
                var lastError: Error?
                var published = false
                for attempt in 0...retryDelaysMs.count {
                    do {
                        try FileManager.default.moveItem(at: temp, to: file)
                        if FileManager.default.fileExists(atPath: file.nativeFilePath) {
                            published = true
                            break
                        }
                    } catch {
                        if FileManager.default.fileExists(atPath: file.nativeFilePath) {
                            published = true
                            break
                        }
                        lastError = error
                        if attempt < retryDelaysMs.count {
                            try? await Task.sleep(for: .milliseconds(retryDelaysMs[attempt]))
                        }
                    }
                }
                if !published, let lastError { throw lastError }
            }
            #else
            do {
                try FileManager.default.linkItem(at: temp, to: file)
            } catch CocoaError.fileWriteFileExists {
                if FileManager.default.fileExists(atPath: file.path) { return file }
                throw MailError("Couldn't save the file safely.")
            }
            #endif
        } catch {
            throw MailError("Couldn't save the file: \(error.localizedDescription)")
        }
        return file
    }

    static func shortHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    // MARK: Labels

    public var labelSyncMode: MailLabelSyncMode { .keywordsIfSupported }

    /// IMAP has no server-side label definition table; authoritative definitions live in Woozy's local `MailStore`.
    public func fetchLabels() async throws -> [MailLabel] { [] }

    /// Generates a deterministic RFC 3501-safe `$woozy_<slug>_<shortHash>` ID. Marks `isLocalOnly` whenever
    /// the server has not advertised `PERMANENTFLAGS (\*)`.
    public func createLabel(name: String, colorHex: String?) async throws -> MailLabel {
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let id = try IMAPKeyword.makeID(forName: cleanName)
        return MailLabel(
            id: id,
            accountID: account.id,
            name: cleanName,
            colorHex: colorHex,
            kind: .user,
            isLocalOnly: !keywordSupport.get()
        )
    }

    /// Renames or recolors an IMAP label while preserving its opaque `$woozy_*` keyword ID so existing flags stay linked.
    public func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw MailError("Label ID cannot be empty.") }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmedID) {
            throw MailLabelSafetyError(
                "Woozy Mail never moves mail to Trash, Spam, or Drafts via labels. Use Archive instead.",
                forbiddenLabelID: trimmedID
            )
        }
        if MailLabelSafety.isSystemLabelID(trimmedID) {
            throw MailError("System label '\(trimmedID)' cannot be edited.")
        }
        let cleanName = try MailLabelSafety.validateLabelName(name)
        let isLocalOnly = !keywordSupport.get() || !IMAPKeyword.isValidWoozyKeyword(trimmedID)
        return MailLabel(
            id: trimmedID,
            accountID: account.id,
            name: cleanName,
            colorHex: colorHex,
            kind: .user,
            isLocalOnly: isLocalOnly
        )
    }

    /// Best-effort IMAP custom keyword sync via `UID STORE +FLAGS.SILENT` / `-FLAGS.SILENT`.
    /// Never uses COPY, EXPUNGE, or `\Deleted`. Rejects TRASH/SPAM/DRAFT/system flags before any network call.
    /// When the server does not advertise `PERMANENTFLAGS (\*)` or refuses custom keywords, returns cleanly so
    /// the label persists locally in SQLite without failing the user action.
    public func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        let removeSet = Set(remove)
        let normalizedAdd = Array(Set(add).subtracting(removeSet)).sorted()
        let normalizedRemove = Array(removeSet).sorted()
        guard !normalizedAdd.isEmpty || !normalizedRemove.isEmpty else { return }

        // Only valid `$woozy_*` RFC 3501 keyword atoms are synced remotely; other user label IDs stay local-only.
        guard (normalizedAdd + normalizedRemove).allSatisfy(IMAPKeyword.isValidWoozyKeyword) else {
            return
        }
        let safeAdd = try normalizedAdd.map(IMAPKeyword.validate)
        let safeRemove = try normalizedRemove.map(IMAPKeyword.validate)

        try await mapped("update labels") {
            try await session.perform(retry: true, userInitiated: true) { client in
                let (members, _, _) = try await resolve(client, threadID: threadID)
                guard !members.isEmpty else { return }
                for (mailbox, group) in Dictionary(grouping: members, by: \.location.mailbox) {
                    let info: IMAPClient.MailboxInfo
                    do {
                        info = try await client.open(mailbox, readOnly: false)
                    } catch let refusal as IMAPRefusal {
                        Log.note("imap \(account.label)", "mailbox refused read-write select for labels (\(refusal.status)); keeping local-only")
                        return
                    }
                    keywordSupport.set(info.supportsCustomKeywords)
                    guard info.supportsCustomKeywords else { continue }
                    let uids = group.filter { $0.location.uidValidity == info.uidValidity }.map(\.location.uid)
                    guard !uids.isEmpty else { continue }
                    do {
                        try await client.storeKeywords(uids, add: safeAdd, remove: safeRemove)
                    } catch let refusal as IMAPRefusal {
                        keywordSupport.set(false)
                        Log.note("imap \(account.label)", "server refused custom keyword store (\(refusal.status)); falling back to local-only")
                        return
                    }
                }
            }
        }
    }

    // MARK: Flags and moves

    public func markRead(threadID: String) async throws {
        try await change("mark it read", threadID: threadID) { client, members, _, boxes in
            try await store(client, members.filter { $0.location.mailbox == boxes.inbox }, "+FLAGS.SILENT (\\Seen)")
        }
    }

    /// The newest incoming message only, as other mail apps do.
    public func markUnread(threadID: String) async throws {
        try await change("mark it unread", threadID: threadID) { client, members, _, boxes in
            let incoming = members.filter { !me.contains(($0.from?.email ?? "").lowercased()) && $0.location.mailbox != boxes.sent }
            guard let newest = (incoming.isEmpty ? members : incoming).max(by: { $0.date < $1.date }) else { return }
            try await store(client, [newest], "-FLAGS.SILENT (\\Seen)")
        }
    }

    /// On flags the newest message; off takes the flag off every message of the thread.
    public func setStarred(threadID: String, _ on: Bool) async throws {
        try await change(on ? "star it" : "remove the star", threadID: threadID) { client, members, _, _ in
            if on {
                guard let newest = members.max(by: { $0.date < $1.date }) else { return }
                try await store(client, [newest], "+FLAGS.SILENT (\\Flagged)")
            } else {
                try await store(client, members, "-FLAGS.SILENT (\\Flagged)")
            }
        }
    }

    /// Moves the thread's Inbox messages to Archive (found by its SPECIAL-USE flag, else by name, else made). With MOVE nothing is
    /// expunged; without it, only the originals of the messages just copied, by UID.
    public func archive(threadID: String) async throws {
        try await change("archive it", threadID: threadID, retry: false) { client, members, _, boxes in
            let inInbox = members.filter { $0.location.mailbox == boxes.inbox }
            guard !inInbox.isEmpty else { return }
            let archive = try await session.archiveMailbox(client)
            try await move(client, inInbox, to: archive)
        }
    }

    /// Moves the thread's archived messages back to the Inbox.
    public func unarchive(threadID: String) async throws {
        try await change("move it back to the inbox", threadID: threadID, retry: false) { client, members, _, boxes in
            guard let archive = boxes.archive else { return }
            try await move(client, members.filter { $0.location.mailbox == archive }, to: boxes.inbox)
        }
    }

    private func change(_ what: String, threadID: String, retry: Bool = true,
                        _ body: @escaping (IMAPClient, [StoredMessage], [MessageLocation: Set<String>], Mailboxes) async throws -> Void) async throws {
        try await mapped(what) {
            try await session.perform(retry: retry, userInitiated: true) { client in
                let (members, flags, boxes) = try await resolve(client, threadID: threadID)
                guard !members.isEmpty else { throw MailError("That email isn't in the mailbox any more.") }
                // The members stay remembered by Message-ID: a thread grouped by subject alone is found again only that way.
                try await body(client, members, flags, boxes)
            }
        }
    }

    private func store(_ client: IMAPClient, _ messages: [StoredMessage], _ change: String) async throws {
        for (mailbox, group) in Dictionary(grouping: messages, by: \.location.mailbox) {
            let info = try await client.open(mailbox, readOnly: false)
            keywordSupport.set(info.supportsCustomKeywords)
            try await client.store(group.filter { $0.location.uidValidity == info.uidValidity }.map(\.location.uid), change)
        }
    }

    private func move(_ client: IMAPClient, _ messages: [StoredMessage], to target: String) async throws {
        for (mailbox, group) in Dictionary(grouping: messages, by: \.location.mailbox) where mailbox != target {
            // Without MOVE, a copy may already be in the target from a move that stopped before its expunge. Only a message
            // provably the same (the identical Message-ID header, the same size and the same arrival time) counts as copied;
            // anything else is copied again, since a second copy is harmless and a wrong match would lose the message.
            var alreadyCopied: Set<Int> = []
            if !client.capabilities.contains("MOVE") {
                _ = try await client.open(target, readOnly: true)
                for message in group {
                    let size = message.size
                    guard let id = message.messageID, size > 0, let arrived = message.internalDate else { continue }
                    let hits = try await client.uidSearch([.text("HEADER Message-ID ")] + (try client.argument(id)))
                    guard !hits.isEmpty else { continue }
                    let asked = Set(hits)
                    let items = try await client.fetch(IMAPClient.set(hits), items: "UID RFC822.SIZE INTERNALDATE BODY.PEEK[HEADER]<0.65536>")
                    let same = items.contains { item in
                        guard let uid = item.uid, asked.contains(uid) else { return false }
                        let theirs = MailHeaders(item.section("HEADER") ?? Data()).first("Message-ID")
                        return theirs == message.headers.first("Message-ID") && item.size == size && item.internalDate == arrived
                    }
                    if same { alreadyCopied.insert(message.location.uid) }
                }
            }
            let info = try await client.open(mailbox, readOnly: false)
            // Messages found under another UIDVALIDITY are not touched: their UIDs may now name other messages.
            let uids = group.filter { $0.location.uidValidity == info.uidValidity }.map(\.location.uid)
            guard !uids.isEmpty else { throw MailError("That email changed on the server. Refresh and try again.") }
            try await client.move(uids, to: target, alreadyCopied: alreadyCopied)
            for message in group { session.removeLocation(message.location) }
        }
    }

    // MARK: Sending

    /// Replies on the thread over SMTP, threaded under its newest incoming message, then saves a copy in Sent. Called only from
    /// an explicit Send click. Never retried.
    public func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SendFailure.notSent("The reply is empty.") }
        let fileData = try readFiles(attachments)
        let (whole, sources): (MailThread, [String: StoredMessage]) = try await mapped("read that email") {
            let (members, flags, boxes) = try await session.perform(userInitiated: true) { client in
                try await resolve(client, threadID: threadID)
            }
            guard !members.isEmpty else { throw MailError("That email isn't in the mailbox any more.") }
            return try await buildWithSources(id: threadID, messages: members, flags: flags, boxes: boxes, userInitiated: true)
        }
        let thread = try Self.answeredPart(of: whole, answering: answering)
        let people = ReplyRecipients.compute(thread: thread, me: Array(me), replyAll: replyAll)
        guard !people.to.isEmpty else { throw SendFailure.notSent("There is nobody to reply to on this email.") }
        let target = thread.lastIncoming.flatMap { sources[$0.id] }
        let base = thread.lastIncoming.flatMap { $0.subject.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.subject } ?? thread.subject
        var references = target?.references ?? []
        if references.isEmpty, let parent = target?.inReplyTo.first { references = [parent] }
        if let id = target?.messageID { references.append(id) }
        let message = OutgoingMessage(from: sender, to: people.to, cc: people.cc, subject: Self.replySubject(base), body: body,
                                      inReplyTo: target?.messageID, references: Array(references.suffix(20)), files: fileData,
                                      date: now(), messageID: newMessageID(account.email), boundary: newBoundary(), timeZone: timeZone)
        return try await deliver(message, envelope: (people.to + people.cc).map(\.email))
    }

    /// The thread as it stood for the reply: up to and including the message being answered. Someone else writing after that
    /// message holds the reply back (`newerMessage`); an answered message that isn't in the thread at all refuses the send,
    /// since nobody can say who it would reach. A message that is not newer (one delivered late, or the user's own) changes
    /// nothing. Nil `answering` keeps the whole thread.
    static func answeredPart(of thread: MailThread, answering: String?) throws -> MailThread {
        guard let answering else { return thread }
        guard let index = thread.messages.firstIndex(where: { $0.id == answering }) else {
            throw SendFailure.notSent("The email you were answering isn't in this thread any more, so nothing was sent. Open it again and check.")
        }
        let answered = thread.messages[index]
        if let newer = thread.messages.last(where: { !$0.isFromMe && $0.id != answering && $0.date > answered.date }) {
            throw SendFailure.newerMessage(id: newer.id, from: newer.from.name ?? newer.from.email)
        }
        var part = thread
        part.messages = thread.messages.filter { ($0.date <= answered.date || $0.isFromMe) && $0.id != answering }
        // The answered message is the one replied to, even when another incoming message shares its time.
        let after = answered.isFromMe ? part.messages.count : (part.messages.lastIndex(where: { !$0.isFromMe }) ?? -1) + 1
        part.messages.insert(answered, at: after)
        return part
    }

    public func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        guard !to.isEmpty else { throw SendFailure.notSent("The email has nobody to go to.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SendFailure.notSent("The email is empty.") }
        let fileData = try readFiles(attachments)
        var message = OutgoingMessage(from: sender, to: to.map { MailAddress(email: $0) }, cc: cc.map { MailAddress(email: $0) },
                                      subject: subject, body: body, inReplyTo: nil, references: [], files: fileData,
                                      date: now(), messageID: newMessageID(account.email), boundary: newBoundary(), timeZone: timeZone)
        message.bcc = bcc.map { MailAddress(email: $0) }
        // Bcc goes only in the envelope: nobody sees it in the message.
        return try await deliver(message, envelope: to + cc + bcc)
    }

    private var sender: MailAddress {
        let name = fromName()?.trimmingCharacters(in: .whitespaces)
        return MailAddress(name: name?.isEmpty == false ? name : nil, email: account.email)
    }

    private func readFiles(_ urls: [URL]) throws -> [OutgoingFile] {
        let files = try urls.map(OutgoingFile.read)
        guard files.reduce(0, { $0 + $1.data.count }) <= OutgoingMessage.fileLimit else {
            throw SendFailure.notSent("The files are too big to send. Under 20 MB in all works with most mail servers.")
        }
        return files
    }

    /// SMTP on its own connection, then a copy in Sent over IMAP. Once the server has said yes, a failed copy is only logged:
    /// turning it into an error would invite sending the email twice.
    private func deliver(_ message: OutgoingMessage, envelope: [String]) async throws -> String {
        // The wire copy never names Bcc; the user's own copy in Sent does, so they can see who else it went to.
        let bytes = message.bytes()
        let sentCopy = message.bcc.isEmpty ? bytes : message.bytes(includingBcc: true)
        let stored: String?
        do { stored = try passwords.password(for: settings.email) } catch {
            #if os(Windows)
            throw SendFailure.notSent("Couldn't read the password for \(settings.email) from Windows Credential Manager.")
            #else
            throw SendFailure.notSent("Couldn't read the password for \(settings.email) from the Keychain.")
            #endif
        }
        guard let stored, !stored.isEmpty else {
            throw SendFailure.notSent("There's no password saved for \(settings.email). Add the account again in Mail Accounts.")
        }
        let smtp: SMTPClient
        do {
            smtp = try await SMTPClient.connect(settings.smtp, password: Secret(stored), timeout: max(timeout, 30), trust: trust)
        } catch {
            Log.failure("imap \(account.label)", "sending could not start", error)
            throw SendFailure.notSent(Self.words(error))
        }
        do {
            try await smtp.send(from: account.email, recipients: envelope, message: bytes)
        } catch {
            Log.failure("imap \(account.label)", "send did not finish", error)
            await smtp.quit()
            throw SendFailure.from(error)
        }
        await smtp.quit()
        do {
            try await session.perform(retry: false, userInitiated: true) { client in
                let boxes = try await session.discoverMailboxes(client)
                guard let sent = boxes.sent else {
                    Log.note("imap \(account.label)", "no Sent mailbox, so no copy was saved")
                    return
                }
                try await client.append(sent, flags: ["\\Seen"], message: sentCopy)
            }
        } catch {
            Log.failure("imap \(account.label)", "the sent copy was not saved", error)
        }
        return message.messageID
    }

    static func replySubject(_ subject: String) -> String {
        let trimmed = HeaderText.oneLine(subject)
        if trimmed.isEmpty { return "Re: (no subject)" }
        if trimmed.range(of: #"^re\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil { return trimmed }
        return "Re: \(trimmed)"
    }

    // MARK: Errors

    /// Runs `work` and puts any failure in plain words, logged without addresses or content.
    private func mapped<T>(_ what: String, _ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let safety as MailLabelSafetyError {
            throw safety
        } catch let failure as SendFailure {
            throw failure
        } catch let partial as PartialInboxFetch {
            throw partial
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.failure("imap \(account.label)", "couldn't \(what)", error)
            if let mail = error as? MailError { throw mail }
            throw MailError("Couldn't \(what) in \(account.email): \(Self.words(error))")
        }
    }

    static func words(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }

    // MARK: Checking settings

    /// Signs in to both servers with these settings and this password, and signs out. Sends nothing, changes nothing.
    public static func test(settings: IMAPAccountSettings, password: String) async throws {
        try await test(settings: settings, password: password, trust: .system, timeout: 20)
    }

    static func test(settings: IMAPAccountSettings, password: String, trust: TrustPolicy, timeout: TimeInterval) async throws {
        let secret = Secret(password)
        let imap = try await IMAPClient.connect(settings.imap, password: secret, timeout: timeout, trust: trust)
        await imap.logout()
        let smtp = try await SMTPClient.connect(settings.smtp, password: secret, timeout: timeout, trust: trust)
        await smtp.quit()
    }
}

/// Where an attached file is: its message's location, the part's section, and how the part is encoded.
struct AttachmentRef: Hashable, Sendable {
    var location: MessageLocation
    var section: String
    var encoding: String?

    var token: String { "\(location.token).\(section).\(encoding ?? "")" }

    init(location: MessageLocation, section: String, encoding: String?) {
        self.location = location; self.section = section; self.encoding = encoding
    }

    init?(token: String) {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let location = MessageLocation(token: parts[0]) else { return nil }
        let section = parts[1..<(parts.count - 1)].joined(separator: ".")
        guard section.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil else { return nil }
        self.location = location
        self.section = section
        self.encoding = parts.last.flatMap { $0.isEmpty ? nil : $0 }
    }
}
