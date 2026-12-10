// Holds one account's single IMAP connection (one command at a time, reconnecting when it drops), the mailboxes it found, and what it already read, so each sync only fetches what is new.
import Foundation
import WoozyMailCore

/// One waiter at a time, in order. The IMAP connection carries one conversation, so two callers must never interleave commands.
actor AsyncLock {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func unlock() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }
}

/// The mailboxes that matter, by role. Found from SPECIAL-USE flags, else by their usual names.
struct Mailboxes: Sendable, Equatable {
    var inbox = "INBOX"
    var sent: String?
    var archive: String?
}

/// A body already read: the cleaned text and, when there was one, the HTML.
struct StoredBody: Sendable, Hashable {
    var text: String
    var html: String?
    /// The quoted earlier mail cut from `text`, for Show quoted text.
    var quoted: String?
}

final class IMAPSession: @unchecked Sendable {
    let settings: IMAPAccountSettings
    private let passwords: PasswordStore
    private let trust: TrustPolicy
    private let timeout: TimeInterval
    private let lock = AsyncLock()
    private var client: IMAPClient?

    // Read under `lock` only.
    var mailboxes: Mailboxes?
    var headers: [MessageLocation: StoredMessage] = [:]
    var bodies: [MessageLocation: StoredBody] = [:]
    /// Where each thread's messages were last seen, and their Message-IDs, so actions find them without searching.
    var threadMembers: [String: [StoredMessage]] = [:]

    init(settings: IMAPAccountSettings, passwords: PasswordStore, trust: TrustPolicy, timeout: TimeInterval) {
        self.settings = settings
        self.passwords = passwords
        self.trust = trust
        self.timeout = timeout
    }

    /// Runs `body` with the connection, one caller at a time. A connection that dropped is opened again; when a reused
    /// connection fails part-way and `retry` is true (reads and flag changes, which can be repeated safely), it is tried once
    /// more on a fresh connection.
    func perform<T>(retry: Bool = true, _ body: (IMAPClient) async throws -> T) async throws -> T {
        await lock.lock()
        do {
            let result = try await attempt(retry: retry, body)
            await lock.unlock()
            return result
        } catch {
            await lock.unlock()
            throw error
        }
    }

    private func attempt<T>(retry: Bool, _ body: (IMAPClient) async throws -> T) async throws -> T {
        var reused = client.map { !$0.isClosed } ?? false
        var connection = try await connected()
        if reused && !retry {
            // Work that must not be repeated starts on a connection known to be alive: a NOOP first, and a fresh connection
            // if the server dropped this one while it sat idle. Nothing has been written yet, so this is safe to redo.
            do {
                try await connection.command([.text("NOOP")])
            } catch is IMAPRefusal {
                // Answered, so alive.
            } catch {
                connection.closeQuietly()
                client = nil
                connection = try await connected()
                reused = false
            }
        }
        do {
            return try await body(connection)
        } catch let refusal as IMAPRefusal {
            throw refusal
        } catch {
            // A transport failure: this connection is done with.
            if let current = client, current === connection { current.closeQuietly(); client = nil }
            guard retry, reused, !(error is CancellationError) else { throw error }
            let fresh = try await connected()
            return try await body(fresh)
        }
    }

    private func connected() async throws -> IMAPClient {
        if let client, !client.isClosed { return client }
        client = nil
        let stored: String?
        do { stored = try passwords.password(for: settings.email) } catch {
            throw MailError("Couldn't read the password for \(settings.email) from the Keychain.")
        }
        guard let stored, !stored.isEmpty else {
            throw MailError("There's no password saved for \(settings.email). Add the account again in Mail Accounts.")
        }
        let fresh = try await IMAPClient.connect(settings.imap, password: Secret(stored), timeout: timeout, trust: trust)
        client = fresh
        return fresh
    }

    func close() async {
        await lock.lock()
        if let client { await client.logout() }
        client = nil
        await lock.unlock()
    }

    // MARK: Helpers used inside `perform`

    func discoverMailboxes(_ client: IMAPClient) async throws -> Mailboxes {
        if let mailboxes { return mailboxes }
        let listed = try await client.list()
        var found = Mailboxes()
        func byFlag(_ flag: String) -> String? { listed.first { $0.attributes.contains(flag) }?.name }
        func byName(_ names: [String]) -> String? {
            for name in names {
                if let hit = listed.first(where: { $0.name.lowercased() == name.lowercased() && !$0.attributes.contains("\\noselect") }) { return hit.name }
            }
            return nil
        }
        found.sent = byFlag("\\sent") ?? byName(["Sent", "Sent Messages", "Sent Items", "Sent Mail", "INBOX.Sent", "INBOX/Sent"])
        found.archive = byFlag("\\archive") ?? byName(["Archive", "INBOX.Archive", "INBOX/Archive"])
        mailboxes = found
        return found
    }

    /// The Archive mailbox, made when there is none. Only a mailbox called "Archive" is ever made.
    func archiveMailbox(_ client: IMAPClient) async throws -> String {
        let boxes = try await discoverMailboxes(client)
        if let archive = boxes.archive { return archive }
        try await client.create("Archive")
        mailboxes?.archive = "Archive"
        return "Archive"
    }

    /// The newest `count` messages of a mailbox with their flags, reading headers and structure only for ones not seen before.
    /// Opened read-only, and every body read is a PEEK, so looking never marks anything read.
    func window(_ client: IMAPClient, mailbox: String, count: Int) async throws -> [(StoredMessage, [String])] {
        let info = try await client.open(mailbox, readOnly: true)
        guard info.exists > 0, count > 0 else { return [] }
        let low = max(1, info.exists - count + 1)
        // Only answers for the sequence numbers asked for: a server may volunteer others.
        let flagged = try await client.fetch("\(low):\(info.exists)", items: "UID FLAGS", uid: false)
            .filter { item in item.seq.map { (low...info.exists).contains($0) } ?? false }
        let uids = flagged.compactMap(\.uid)
        try await loadHeaders(client, mailbox: mailbox, uidValidity: info.uidValidity, uids: uids)
        return flagged.compactMap { item in
            guard let uid = item.uid, let stored = headers[MessageLocation(mailbox: mailbox, uidValidity: info.uidValidity, uid: uid)] else { return nil }
            return (stored, item.flags)
        }
    }

    /// Reads headers, size, date and structure for UIDs not already known. The mailbox must be open.
    func loadHeaders(_ client: IMAPClient, mailbox: String, uidValidity: Int, uids: [Int]) async throws {
        let missing = uids.filter { headers[MessageLocation(mailbox: mailbox, uidValidity: uidValidity, uid: $0)] == nil }
        for start in stride(from: 0, to: missing.count, by: 50) {
            let chunk = Array(missing[start..<min(missing.count, start + 50)])
            do {
                try await loadChunk(client, mailbox: mailbox, uidValidity: uidValidity, uids: chunk)
            } catch is IMAPWire.TooDeep, is IMAPClient.TooMuch {
                // One message in the chunk is too big or too deeply nested to read. Read them one at a time, so only that one
                // is left out, and then only its body: its headers still place it in its thread, which then shows as not
                // read rather than gone.
                for uid in chunk {
                    do {
                        try await loadChunk(client, mailbox: mailbox, uidValidity: uidValidity, uids: [uid])
                    } catch is IMAPWire.TooDeep, is IMAPClient.TooMuch {
                        try await loadHeadersOnly(client, mailbox: mailbox, uidValidity: uidValidity, uid: uid)
                    }
                }
            }
        }
    }

    private func loadChunk(_ client: IMAPClient, mailbox: String, uidValidity: Int, uids: [Int]) async throws {
        let asked = Set(uids)
        // Headers are read up to 64 KB each, which is far past any real header block.
        let items = try await client.fetch(IMAPClient.set(uids), items: "UID INTERNALDATE RFC822.SIZE BODYSTRUCTURE BODY.PEEK[HEADER]<0.65536>")
        for item in items {
            guard let uid = item.uid, asked.contains(uid) else { continue }
            let location = MessageLocation(mailbox: mailbox, uidValidity: uidValidity, uid: uid)
            headers[location] = StoredMessage(location: location, headers: MailHeaders(item.section("HEADER") ?? Data()),
                                              parts: item.items["BODYSTRUCTURE"].map(BodyStructure.parts) ?? [],
                                              internalDate: item.internalDate, size: item.size)
        }
    }

    /// The headers of one message whose structure can't be read, kept as unreadable so its thread reports it.
    private func loadHeadersOnly(_ client: IMAPClient, mailbox: String, uidValidity: Int, uid: Int) async throws {
        let location = MessageLocation(mailbox: mailbox, uidValidity: uidValidity, uid: uid)
        let items = (try? await client.fetch(String(uid), items: "UID INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER]<0.65536>")) ?? []
        guard let item = items.first(where: { $0.uid == uid }) else {
            Log.note("imap", "a message could not be read at all and is left out")
            return
        }
        var stored = StoredMessage(location: location, headers: MailHeaders(item.section("HEADER") ?? Data()), parts: [],
                                   internalDate: item.internalDate, size: item.size)
        stored.unreadable = true
        headers[location] = stored
    }

    /// Text bigger than this is read only up to here.
    static let textCap = 2_000_000

    /// Reads the text and HTML parts of one message, cleaned, keeping the result. The mailbox must be open.
    func body(_ client: IMAPClient, for message: StoredMessage) async throws -> StoredBody {
        if let known = bodies[message.location] { return known }
        let layout = BodyStructure.layout(message.parts)
        var plain: String?
        var html: String?
        let wanted = [layout.plain, layout.html].compactMap { $0 }
        if !wanted.isEmpty {
            let items = wanted.map { part in part.size > Self.textCap ? "BODY.PEEK[\(part.section)]<0.\(Self.textCap)>" : "BODY.PEEK[\(part.section)]" }
            let fetched = try await client.fetch(String(message.location.uid), items: "UID " + items.joined(separator: " "))
            guard let item = fetched.first(where: { $0.uid == message.location.uid }) else {
                throw MailError("That email isn't in the mailbox any more.")
            }
            func text(_ part: MessagePart?) -> String? {
                guard let part, let raw = item.section(part.section) else { return nil }
                return MIME.decode(MIME.decodeTransfer(raw, encoding: part.encoding), charset: part.charset)
            }
            plain = text(layout.plain)
            html = text(layout.html)
        }
        let cleaned: String
        var quoted: String?
        if let plain, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleaned = IMAPCleaning.clean(plain, isHTML: false)
            quoted = IMAPCleaning.quoted(plain, isHTML: false)
        } else if let html {
            cleaned = IMAPCleaning.clean(html, isHTML: true)
            quoted = IMAPCleaning.quoted(html, isHTML: true)
        } else {
            cleaned = ""
        }
        let keptHTML = html.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.utf8.count > BodyHTML.limit ? nil : $0 }
        let stored = StoredBody(text: cleaned, html: keptHTML, quoted: quoted)
        bodies[message.location] = stored
        return stored
    }

    /// UIDs in the open mailbox whose headers name any of `ids` as their Message-ID, In-Reply-To or References.
    func search(_ client: IMAPClient, mentioning ids: [String]) async throws -> [Int] {
        let wanted = Array(Set(ids.filter(OutgoingMessage.isMessageID))).sorted()
        guard !wanted.isEmpty else { return [] }
        var found: Set<Int> = []
        for start in stride(from: 0, to: wanted.count, by: 8) {
            let chunk = Array(wanted[start..<min(wanted.count, start + 8)])
            var keys: [[CommandPiece]] = []
            for id in chunk {
                for header in ["Message-ID", "References", "In-Reply-To"] {
                    keys.append([.text("HEADER \(header) ")] + (try client.argument(id)))
                }
            }
            found.formUnion(try await client.uidSearch(Self.or(keys)))
        }
        return found.sorted()
    }

    /// "OR a OR b c" for a list of search keys.
    static func or(_ keys: [[CommandPiece]]) -> [CommandPiece] {
        guard let first = keys.first else { return [.text("ALL")] }
        guard keys.count > 1 else { return first }
        return [.text("OR ")] + first + [.text(" ")] + or(Array(keys.dropFirst()))
    }
}

