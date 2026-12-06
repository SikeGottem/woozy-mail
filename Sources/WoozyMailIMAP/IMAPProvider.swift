// Any IMAP mailbox (iCloud, Fastmail, Yahoo, a company server) as a MailProvider: reads and searches over IMAP, sends over SMTP with a copy saved to Sent, and archives, stars and marks read with IMAP flags and moves. Never deletes.
import Foundation
import WoozyMailCore
import WoozyMailGmail

/// The Gmail provider's cleaner, so every account's mail reads the same.
enum IMAPCleaning {
    static func clean(_ raw: String, isHTML: Bool) -> String { GmailBodyCleaner.clean(raw, isHTML: isHTML) }
}

public struct IMAPProvider: MailProvider {
    public let account: MailAccount
    let settings: IMAPAccountSettings
    let session: IMAPSession
    private let passwords: PasswordStore
    private let trust: TrustPolicy
    private let timeout: TimeInterval
    private let files: URL
    private let now: @Sendable () -> Date
    private let fromName: @Sendable () -> String?
    private let newMessageID: @Sendable (String) -> String
    private let newBoundary: @Sendable () -> String
    private let timeZone: TimeZone

    /// How many of the newest inbox messages are looked at per thread asked for, and the most ever looked at.
    static let windowPerThread = 3
    static let windowCap = 400
    /// How many of the newest Sent messages are read to find the user's own replies.
    static let sentWindow = 150
    static let batchSize = 12

    /// The app's provider: the system trust store, the Keychain password, nothing else.
    public init(settings: IMAPAccountSettings, passwords: PasswordStore = KeychainPasswordStore()) {
        self.init(settings: settings, passwords: passwords, trust: .system)
    }

    /// The seam tests use: their own trust policy, short timeouts, fixed ids and dates.
    init(settings: IMAPAccountSettings, passwords: PasswordStore, trust: TrustPolicy, timeout: TimeInterval = 30,
         files: URL = GmailGogProvider.launchFiles, now: @escaping @Sendable () -> Date = { Date() },
         fromName: @escaping @Sendable () -> String? = { VoiceProfile.current.fullName },
         newMessageID: @escaping @Sendable (String) -> String = { OutgoingMessage.newMessageID(from: $0) },
         newBoundary: @escaping @Sendable () -> String = { OutgoingMessage.newBoundary() }, timeZone: TimeZone = .current) {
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
        session = IMAPSession(settings: settings, passwords: passwords, trust: trust, timeout: timeout)
    }

    private var me: Set<String> { [account.email.lowercased(), settings.imap.username.lowercased(), settings.smtp.username.lowercased()] }

    // MARK: Reading

    /// The newest inbox conversations, each with the user's own replies from Sent joined in, newest first. Threads whose
    /// bodies could not be read are named in a `PartialInboxFetch`, so they are never mistaken for archived.
    public func fetchInbox(limit: Int) async throws -> [MailThread] {
        guard limit > 0 else { return [] }
        return try await mapped("read the inbox") {
            try await session.perform { client in
                let boxes = try await session.discoverMailboxes(client)
                let inbox = try await session.window(client, mailbox: boxes.inbox, count: min(Self.windowCap, max(limit * Self.windowPerThread, 60)))
                var serverGroups: [[MessageLocation]] = []
                if client.capabilities.contains("THREAD=REFERENCES"), let validity = inbox.first?.0.location.uidValidity {
                    let set = IMAPClient.set(inbox.map(\.0.location.uid))
                    let groups = (try? await client.threads(set)) ?? []
                    serverGroups = groups.map { $0.map { MessageLocation(mailbox: boxes.inbox, uidValidity: validity, uid: $0) } }
                }
                var sent: [(StoredMessage, [String])] = []
                if let sentBox = boxes.sent { sent = try await session.window(client, mailbox: sentBox, count: Self.sentWindow) }
                let flags = Dictionary((inbox + sent).map { ($0.0.location, Set($0.1.map { $0.lowercased() })) }, uniquingKeysWith: { a, _ in a })
                let groups = Threading.group(inbox.map(\.0) + sent.map(\.0), serverGroups: serverGroups, me: me)
                    .filter { group in group.messages.contains { $0.location.mailbox == boxes.inbox } }
                let chosen = Array(groups.prefix(limit))
                var threads: [MailThread] = []
                var failed: [String] = []
                var firstError: Error?
                for group in chosen {
                    do {
                        threads.append(try await build(client, id: group.id, messages: group.messages, flags: flags, boxes: boxes))
                    } catch {
                        if error is IMAPRefusal || error is MailError, !client.isClosed { failed.append(group.id); firstError = firstError ?? error } else { throw error }
                    }
                }
                session.threadMembers.merge(chosen.map { ($0.id, $0.messages) }, uniquingKeysWith: { _, new in new })
                if !failed.isEmpty {
                    if threads.isEmpty, let firstError { throw firstError }
                    let reason = firstError.map(Self.words) ?? "it did not come back"
                    throw PartialInboxFetch(threads: threads, failedThreadIDs: failed,
                                            message: failed.count == 1 ? "Couldn't read 1 email: \(reason)" : "Couldn't read \(failed.count) emails: \(reason)")
                }
                return threads
            }
        }
    }

    public func fetchThread(id: String) async throws -> MailThread {
        try await mapped("read that email") {
            try await session.perform { client in
                let (messages, flags, boxes) = try await resolve(client, threadID: id)
                guard !messages.isEmpty else { throw MailError("That email isn't in the mailbox any more.") }
                return try await build(client, id: id, messages: messages, flags: flags, boxes: boxes)
            }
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
            var uids = try await session.search(client, mentioning: ids)
            if let location = Threading.location(ofThreadID: threadID), location.mailbox == mailbox, location.uidValidity == info.uidValidity {
                uids.append(location.uid)
            }
            guard !uids.isEmpty else { continue }
            let items = try await client.fetch(IMAPClient.set(uids), items: "UID FLAGS")
            let present = items.compactMap(\.uid)
            try await session.loadHeaders(client, mailbox: mailbox, uidValidity: info.uidValidity, uids: present)
            for item in items {
                guard let uid = item.uid else { continue }
                let location = MessageLocation(mailbox: mailbox, uidValidity: info.uidValidity, uid: uid)
                if let stored = session.headers[location] { found.append(stored); flags[location] = Set(item.flags.map { $0.lowercased() }) }
            }
        }
        // Keep the group that carries this id; a search by References can bring in a neighbour that only quotes it.
        let groups = Threading.group(found, me: me)
        let members = groups.first { $0.id == threadID }?.messages ?? (groups.count == 1 ? groups[0].messages : found.sorted { $0.date < $1.date })
        if !members.isEmpty { session.threadMembers[threadID] = members }
        return (members, flags, boxes)
    }

    /// One conversation as the app shows it. Bodies are read here, one message at a time, from the mailbox each is in.
    private func build(_ client: IMAPClient, id: String, messages: [StoredMessage], flags: [MessageLocation: Set<String>], boxes: Mailboxes) async throws -> MailThread {
        // The same message in two mailboxes is shown once, the Inbox copy first.
        var seen: Set<String> = []
        let unique = messages.sorted { ($0.location.mailbox == boxes.inbox ? 0 : 1) < ($1.location.mailbox == boxes.inbox ? 0 : 1) }
            .filter { m in m.messageID.map { seen.insert($0.lowercased()).inserted } ?? true }
            .sorted { $0.date < $1.date }
        var built: [MailMessage] = []
        var unread = false, starred = false
        for stored in unique {
            _ = try await client.open(stored.location.mailbox, readOnly: true)
            let body = try await session.body(client, for: stored)
            let from = stored.from ?? MailAddress(email: "unknown")
            let mine = me.contains(from.email.lowercased()) || stored.location.mailbox == boxes.sent
            let set = flags[stored.location] ?? []
            if !mine && stored.location.mailbox == boxes.inbox && !set.contains("\\seen") { unread = true }
            if set.contains("\\flagged") { starred = true }
            let layout = BodyStructure.layout(stored.parts)
            built.append(MailMessage(
                id: stored.appID, threadID: id, from: from, to: stored.to, cc: stored.cc,
                subject: stored.subject, date: stored.date, bodyText: body.text,
                snippet: String(body.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).prefix(200)),
                isFromMe: mine, bodyHTML: body.html,
                attachments: layout.files.map { part in
                    MailAttachment(id: AttachmentRef(location: stored.location, section: part.section, encoding: part.encoding).token,
                                   messageID: stored.appID, name: part.filename ?? (part.type == "message" ? "message.eml" : "attachment"),
                                   size: part.size, mimeType: part.mimeType)
                },
                replyTo: MIME.addresses(stored.headers.first("Reply-To")).filter { $0.email.lowercased() != from.email.lowercased() },
                isAutomated: Self.isAutomated(stored.headers)))
        }
        return MailThread(id: id, accountID: account.id, subject: built.first { !$0.subject.isEmpty }?.subject ?? "(no subject)",
                          messages: built, isUnread: unread, isBulk: Self.isBulk(unique, messages: built), webURL: nil, isStarred: starred)
    }

    static func isAutomated(_ headers: MailHeaders) -> Bool {
        AutomatedMail.headersSayAutomated(autoSubmitted: headers.first("Auto-Submitted"), listID: headers.first("List-Id"),
                                          listUnsubscribe: headers.first("List-Unsubscribe"), precedence: headers.first("Precedence"))
    }

    /// A thread the user wrote in is never bulk. Otherwise its newest incoming message decides: list headers, a bulk
    /// Precedence, or a no-reply sender.
    static func isBulk(_ stored: [StoredMessage], messages: [MailMessage]) -> Bool {
        guard !messages.contains(where: \.isFromMe), let last = messages.last,
              let raw = stored.first(where: { $0.appID == last.id }) else { return false }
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

    /// Server-side SEARCH TEXT in Inbox, Archive and Sent; hits are grouped into whole conversations (their other messages
    /// found by Message-ID), newest first, and handed over in batches as their bodies are read.
    public func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !words.isEmpty, limit > 0 else { continuation.finish(); return }
                    guard !IMAPWire.containsForbidden(words) else { throw MailError("Search for words on one line.") }
                    let groups = try await mapped("search") { try await searchGroups(words, limit: limit) }
                    var batch: [MailThread] = []
                    var sent = 0
                    var firstError: Error?
                    for group in groups {
                        if Task.isCancelled { break }
                        do {
                            let thread = try await mapped("read that email") {
                                try await session.perform { client in
                                    try await build(client, id: group.id, messages: group.messages, flags: group.flags, boxes: group.boxes)
                                }
                            }
                            batch.append(thread)
                        } catch { firstError = firstError ?? error }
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

    private func searchGroups(_ words: String, limit: Int) async throws -> [SearchGroup] {
        try await session.perform { client in
            let boxes = try await session.discoverMailboxes(client)
            let mailboxes = [boxes.inbox, boxes.archive, boxes.sent].compactMap { $0 }
            var hits: [StoredMessage] = []
            var flags: [MessageLocation: Set<String>] = [:]
            func load(_ mailbox: String, _ uids: [Int], validity: Int) async throws {
                guard !uids.isEmpty else { return }
                let items = try await client.fetch(IMAPClient.set(uids), items: "UID FLAGS")
                try await session.loadHeaders(client, mailbox: mailbox, uidValidity: validity, uids: items.compactMap(\.uid))
                for item in items {
                    guard let uid = item.uid else { continue }
                    let location = MessageLocation(mailbox: mailbox, uidValidity: validity, uid: uid)
                    guard let stored = session.headers[location], !hits.contains(where: { $0.location == location }) else { continue }
                    hits.append(stored)
                    flags[location] = Set(item.flags.map { $0.lowercased() })
                }
            }
            for mailbox in mailboxes {
                let info = try await client.open(mailbox, readOnly: true)
                let uids = try await client.uidSearch([.text("TEXT ")] + (try client.argument(words)))
                try await load(mailbox, Array(uids.sorted().suffix(limit)), validity: info.uidValidity)
            }
            // Whole conversations: the other messages of each hit's thread, by the ids the hits name.
            let first = Array(Threading.group(hits, me: me).prefix(limit))
            let roots = first.flatMap { $0.messages.compactMap(\.root) + $0.messages.compactMap(\.messageID) }
            for mailbox in mailboxes {
                let info = try await client.open(mailbox, readOnly: true)
                try await load(mailbox, try await session.search(client, mentioning: roots), validity: info.uidValidity)
            }
            let groups = Threading.group(hits, me: me).filter { group in
                first.contains { hit in hit.messages.contains { m in group.messages.contains { $0.location == m.location } } }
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
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let data: Data = try await mapped("get the file") {
            try await session.perform { client in
                let info = try await client.open(ref.location.mailbox, readOnly: true)
                var location = ref.location
                if info.uidValidity != location.uidValidity { location.uidValidity = -1 }
                var bytes: Data?
                if location.uidValidity >= 0 {
                    let items = try await client.fetch(String(location.uid), items: "UID BODY.PEEK[\(ref.section)]")
                    bytes = items.first { $0.uid == location.uid }?.section(ref.section)
                }
                if bytes == nil, OutgoingMessage.isMessageID(messageID) {
                    // It moved since: find it again by its Message-ID.
                    let boxes = try await session.discoverMailboxes(client)
                    for mailbox in [boxes.inbox, boxes.archive, boxes.sent].compactMap({ $0 }) where bytes == nil {
                        _ = try await client.open(mailbox, readOnly: true)
                        let uids = try await client.uidSearch([.text("HEADER Message-ID ")] + (try client.argument(messageID)))
                        if let uid = uids.first {
                            bytes = try await client.fetch(String(uid), items: "UID BODY.PEEK[\(ref.section)]").first?.section(ref.section)
                        }
                    }
                }
                guard let bytes else { throw MailError("That file isn't in the mailbox any more.") }
                return MIME.decodeTransfer(bytes, encoding: ref.encoding)
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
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

    /// Moves the thread's Inbox messages to Archive (found by its SPECIAL-USE flag, else by name, else made). Never deletes.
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
            try await session.perform(retry: retry) { client in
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
            try await client.store(group.filter { $0.location.uidValidity == info.uidValidity }.map(\.location.uid), change)
        }
    }

    private func move(_ client: IMAPClient, _ messages: [StoredMessage], to target: String) async throws {
        for (mailbox, group) in Dictionary(grouping: messages, by: \.location.mailbox) where mailbox != target {
            let info = try await client.open(mailbox, readOnly: false)
            let uids = group.filter { $0.location.uidValidity == info.uidValidity }.map(\.location.uid)
            try await client.move(uids, to: target)
            for message in group { session.headers[message.location] = nil; session.bodies[message.location] = nil }
        }
    }

    // MARK: Sending

    /// Replies on the thread over SMTP, threaded under its newest incoming message, then saves a copy in Sent. Called only from
    /// an explicit Send click. Never retried.
    public func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SendFailure.notSent("The reply is empty.") }
        let fileData = try readFiles(attachments)
        let (thread, raws): (MailThread, [StoredMessage]) = try await mapped("read that email") {
            try await session.perform { client in
                let (members, flags, boxes) = try await resolve(client, threadID: threadID)
                guard !members.isEmpty else { throw MailError("That email isn't in the mailbox any more.") }
                return (try await build(client, id: threadID, messages: members, flags: flags, boxes: boxes), members)
            }
        }
        // Someone wrote after the reply was written: it would go to a message, and maybe to people, the pane never showed.
        if let answering, let newest = thread.lastIncoming, newest.id != answering {
            throw SendFailure.newerMessage(id: newest.id, from: newest.from.name ?? newest.from.email)
        }
        let people = ReplyRecipients.compute(thread: thread, me: Array(me), replyAll: replyAll)
        guard !people.to.isEmpty else { throw SendFailure.notSent("There is nobody to reply to on this email.") }
        let target = thread.lastIncoming.flatMap { incoming in raws.first { $0.appID == incoming.id } }
        let base = thread.lastIncoming.flatMap { $0.subject.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0.subject } ?? thread.subject
        var references = target?.references ?? []
        if references.isEmpty, let parent = target?.inReplyTo.first { references = [parent] }
        if let id = target?.messageID { references.append(id) }
        let message = OutgoingMessage(from: sender, to: people.to, cc: people.cc, subject: Self.replySubject(base), body: body,
                                      inReplyTo: target?.messageID, references: Array(references.suffix(20)), files: fileData,
                                      date: now(), messageID: newMessageID(account.email), boundary: newBoundary(), timeZone: timeZone)
        return try await deliver(message, envelope: (people.to + people.cc).map(\.email))
    }

    public func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        guard !to.isEmpty else { throw SendFailure.notSent("The email has nobody to go to.") }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SendFailure.notSent("The email is empty.") }
        let fileData = try readFiles(attachments)
        let message = OutgoingMessage(from: sender, to: to.map { MailAddress(email: $0) }, cc: cc.map { MailAddress(email: $0) },
                                      subject: subject, body: body, inReplyTo: nil, references: [], files: fileData,
                                      date: now(), messageID: newMessageID(account.email), boundary: newBoundary(), timeZone: timeZone)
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
        let bytes = message.bytes()
        let stored: String?
        do { stored = try passwords.password(for: settings.email) } catch {
            throw SendFailure.notSent("Couldn't read the password for \(settings.email) from the Keychain.")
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
            try await session.perform(retry: false) { client in
                let boxes = try await session.discoverMailboxes(client)
                guard let sent = boxes.sent else {
                    Log.note("imap \(account.label)", "no Sent mailbox, so no copy was saved")
                    return
                }
                try await client.append(sent, flags: ["\\Seen"], message: bytes)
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
