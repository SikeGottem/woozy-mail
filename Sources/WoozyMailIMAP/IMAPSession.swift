// Holds one account's single IMAP connection (one command at a time, reconnecting when it drops), the mailboxes it found, and what it already read, so each sync only fetches what is new.
import Foundation
import WoozyMailCore

/// One waiter at a time, in order. The IMAP connection carries one conversation, so two callers must never interleave commands.
/// Waiting callers respect Task cancellation so a cancelled search or sync never stays queued behind a slow command.
actor AsyncLock {
    private enum Waiter {
        case throwing(UUID, CheckedContinuation<Void, Error>)
        case plain(CheckedContinuation<Void, Never>)
    }

    private var locked = false
    private var waiters: [Waiter] = []

    func lock() async throws {
        try Task.checkCancellation()
        if !locked { locked = true; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !locked {
                    locked = true
                    continuation.resume()
                    return
                }
                waiters.append(.throwing(id, continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func lockUninterruptible() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if !locked {
                locked = true
                continuation.resume()
                return
            }
            waiters.append(.plain(continuation))
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let idx = waiters.firstIndex(where: {
            if case .throwing(let wid, _) = $0 { return wid == id }
            return false
        }) else { return }
        let waiter = waiters.remove(at: idx)
        if case .throwing(_, let cont) = waiter {
            cont.resume(throwing: CancellationError())
        }
    }

    func unlock() {
        if waiters.isEmpty {
            locked = false
        } else {
            switch waiters.removeFirst() {
            case .throwing(_, let cont): cont.resume()
            case .plain(let cont): cont.resume()
            }
        }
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

    var utf8ByteCount: Int {
        text.utf8.count + (html?.utf8.count ?? 0) + (quoted?.utf8.count ?? 0)
    }
}

/// Raw decoded text/HTML parts fetched over IMAP, ready to be cleaned outside `AsyncLock`.
struct RawBodyParts: Sendable {
    var plain: String?
    var html: String?
}

/// The outcome of a batched raw-body fetch: decoded raw bodies and per-location recoverable errors.
struct RawBodyBatchResult: Sendable {
    var fetched: [MessageLocation: RawBodyParts] = [:]
    var failed: [MessageLocation: Error] = [:]
}

final class IMAPSession: @unchecked Sendable {
    /// Cache bounds: `mail.db` is the persistent cache, so in-memory caches stay strictly bounded with LRU eviction.
    static let maxBodyEntries = 200
    static let maxBodyBytes = 16 * 1024 * 1024
    static let maxHeaderEntries = 1_000
    static let maxThreadEntries = 500
    /// Batch limits for fetching uncached message bodies in one `UID FETCH` round-trip.
    static let bodyBatchCount = 16
    static let bodyBatchBytes = 4_000_000
    /// Maximum backoff after repeated authentication failures on background polls (15 minutes).
    static let maxAuthBackoff: TimeInterval = 900

    let settings: IMAPAccountSettings
    private let passwords: PasswordStore
    private let trust: TrustPolicy
    private let timeout: TimeInterval
    private let now: @Sendable () -> Date
    private let lock = AsyncLock()
    private var client: IMAPClient?

    // Read/written under `lock` only.
    var mailboxes: Mailboxes?
    var headers: [MessageLocation: StoredMessage] = [:]
    var bodies: [MessageLocation: StoredBody] = [:]
    /// Where each thread's messages were last seen, and their Message-IDs, so actions find them without searching.
    var threadMembers: [String: [StoredMessage]] = [:]

    private var tick: UInt64 = 0
    private var bodyBytes = 0
    private var bodyTick: [MessageLocation: UInt64] = [:]
    private var headerTick: [MessageLocation: UInt64] = [:]
    private var threadTick: [String: UInt64] = [:]

    // Per-account auth failure backoff state (under `lock`).
    private var authFailures = 0
    private var authBackoffUntil: Date?
    private var failedPasswordHash: String?
    private var lastAuthError: MailError?

    init(settings: IMAPAccountSettings, passwords: PasswordStore, trust: TrustPolicy, timeout: TimeInterval,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.settings = settings
        self.passwords = passwords
        self.trust = trust
        self.timeout = timeout
        self.now = now
    }

    /// Runs `body` with the connection, one caller at a time. A connection that dropped is opened again; when a reused
    /// connection fails part-way and `retry` is true (reads and flag changes, which can be repeated safely), it is tried once
    /// more on a fresh connection.
    func perform<T>(retry: Bool = true, userInitiated: Bool = false, _ body: (IMAPClient) async throws -> T) async throws -> T {
        try await lock.lock()
        do {
            let result = try await attempt(retry: retry, userInitiated: userInitiated, body)
            await lock.unlock()
            return result
        } catch {
            await lock.unlock()
            throw error
        }
    }

    private func attempt<T>(retry: Bool, userInitiated: Bool, _ body: (IMAPClient) async throws -> T) async throws -> T {
        var reused = client.map { !$0.isClosed } ?? false
        var connection = try await connected(userInitiated: userInitiated)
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
                connection = try await connected(userInitiated: userInitiated)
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
            let fresh = try await connected(userInitiated: userInitiated)
            return try await body(fresh)
        }
    }

    private func connected(userInitiated: Bool) async throws -> IMAPClient {
        if let client, !client.isClosed { return client }
        client = nil
        let stored: String?
        do { stored = try passwords.password(for: settings.email) } catch {
            #if os(Windows)
            throw MailError("Couldn't read the password for \(settings.email) from Windows Credential Manager.")
            #else
            throw MailError("Couldn't read the password for \(settings.email) from the Keychain.")
            #endif
        }
        guard let stored, !stored.isEmpty else {
            throw MailError("There's no password saved for \(settings.email). Add the account again in Mail Accounts.")
        }
        let pwHash = IMAPProvider.shortHash(stored)
        if userInitiated || (failedPasswordHash != nil && failedPasswordHash != pwHash) {
            clearAuthBackoff()
        } else if let until = authBackoffUntil, now() < until, let err = lastAuthError {
            throw err
        }
        do {
            let fresh = try await IMAPClient.connect(settings.imap, password: Secret(stored), timeout: timeout, trust: trust)
            clearAuthBackoff()
            client = fresh
            return fresh
        } catch {
            if IMAPClient.isAuthFailure(error), let mailError = error as? MailError {
                authFailures += 1
                let delay = min(Self.maxAuthBackoff, 30.0 * Double(1 << min(authFailures - 1, 30)))
                authBackoffUntil = now().addingTimeInterval(delay)
                failedPasswordHash = pwHash
                lastAuthError = mailError
            }
            throw error
        }
    }

    private func clearAuthBackoff() {
        authFailures = 0
        authBackoffUntil = nil
        failedPasswordHash = nil
        lastAuthError = nil
    }

    func close() async {
        await lock.lockUninterruptible()
        if let client { await client.logout() }
        client = nil
        await lock.unlock()
    }

    // MARK: Bounded cache helpers

    private func nextTick() -> UInt64 {
        tick &+= 1
        return tick
    }

    /// Reads a cached body (updating LRU recency). Must be called under `lock`.
    func cachedBody(for location: MessageLocation) -> StoredBody? {
        guard let body = bodies[location] else { return nil }
        bodyTick[location] = nextTick()
        return body
    }

    /// Stores a body with LRU + UTF-8 byte-budget eviction. Must be called under `lock`.
    func storeBody(_ body: StoredBody, for location: MessageLocation) {
        if let existing = bodies[location] {
            bodyBytes -= existing.utf8ByteCount
        }
        bodies[location] = body
        bodyBytes += body.utf8ByteCount
        bodyTick[location] = nextTick()
        evictBodiesIfNeeded()
    }

    /// Stores a parsed header message and tracks LRU recency. Must be called under `lock`.
    func storeHeader(_ message: StoredMessage, for location: MessageLocation) {
        headers[location] = message
        headerTick[location] = nextTick()
    }

    /// Stores a thread's member list and tracks LRU recency. Must be called under `lock`.
    func storeThreadMembers(_ members: [StoredMessage], for threadID: String) {
        threadMembers[threadID] = members
        threadTick[threadID] = nextTick()
    }

    /// Removes a moved message from both header and body caches. Must be called under `lock`.
    func removeLocation(_ location: MessageLocation) {
        headers[location] = nil
        headerTick[location] = nil
        if let existing = bodies.removeValue(forKey: location) {
            bodyBytes -= existing.utf8ByteCount
        }
        bodyTick[location] = nil
    }

    private func evictBodiesIfNeeded() {
        guard bodies.count > Self.maxBodyEntries || (bodyBytes > Self.maxBodyBytes && bodies.count > 1) else { return }
        let ordered = bodies.keys.sorted { (bodyTick[$0] ?? 0) < (bodyTick[$1] ?? 0) }
        for key in ordered {
            guard bodies.count > Self.maxBodyEntries || (bodyBytes > Self.maxBodyBytes && bodies.count > 1) else { break }
            if let removed = bodies.removeValue(forKey: key) {
                bodyBytes -= removed.utf8ByteCount
            }
            bodyTick[key] = nil
        }
    }

    private func pruneHeadersAndThreads(activeLocations: Set<MessageLocation>, activeThreadIDs: Set<String>) {
        let nowTick = nextTick()
        for loc in activeLocations where headers[loc] != nil {
            headerTick[loc] = nowTick
        }
        for id in activeThreadIDs where threadMembers[id] != nil {
            threadTick[id] = nowTick
        }
        if headers.count > Self.maxHeaderEntries {
            let candidates = headers.keys.filter { !activeLocations.contains($0) }
                .sorted { (headerTick[$0] ?? 0) < (headerTick[$1] ?? 0) }
            let excess = headers.count - Self.maxHeaderEntries
            for key in candidates.prefix(excess) {
                headers[key] = nil
                headerTick[key] = nil
            }
        }
        if threadMembers.count > Self.maxThreadEntries {
            let candidates = threadMembers.keys.filter { !activeThreadIDs.contains($0) }
                .sorted { (threadTick[$0] ?? 0) < (threadTick[$1] ?? 0) }
            let excess = threadMembers.count - Self.maxThreadEntries
            for key in candidates.prefix(excess) {
                threadMembers[key] = nil
                threadTick[key] = nil
            }
        }
    }

    /// Splits `messages` into already-cached bodies and uncached messages, touching LRU timestamps under `lock`.
    func partitionCachedBodies(_ messages: [StoredMessage]) async throws -> (cached: [MessageLocation: StoredBody], missing: [StoredMessage]) {
        try await lock.lock()
        var cached: [MessageLocation: StoredBody] = [:]
        var missing: [StoredMessage] = []
        var seen: Set<MessageLocation> = []
        for message in messages where seen.insert(message.location).inserted {
            if let body = cachedBody(for: message.location) {
                cached[message.location] = body
            } else {
                missing.append(message)
            }
        }
        await lock.unlock()
        return (cached, missing)
    }

    /// Stores newly cleaned bodies, merges thread members, and prunes caches under `lock` without holding it during I/O or CPU work.
    func commitCaches(bodies newBodies: [MessageLocation: StoredBody],
                      threadMembers newThreads: [(String, [StoredMessage])] = [],
                      activeLocations: Set<MessageLocation> = [],
                      activeThreadIDs: Set<String> = []) async {
        await lock.lockUninterruptible()
        for (location, body) in newBodies {
            storeBody(body, for: location)
        }
        for (id, members) in newThreads {
            storeThreadMembers(members, for: id)
        }
        if !activeLocations.isEmpty || !activeThreadIDs.isEmpty {
            pruneHeadersAndThreads(activeLocations: activeLocations, activeThreadIDs: activeThreadIDs)
        }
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
            storeHeader(StoredMessage(location: location, headers: MailHeaders(item.section("HEADER") ?? Data()),
                                      parts: item.items["BODYSTRUCTURE"].map(BodyStructure.parts) ?? [],
                                      internalDate: item.internalDate, size: item.size), for: location)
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
        let stored = StoredMessage(location: location, headers: MailHeaders(item.section("HEADER") ?? Data()), parts: [],
                                   internalDate: item.internalDate, size: item.size, unreadable: true)
        storeHeader(stored, for: location)
    }

    /// Text bigger than this is read only up to here.
    static let textCap = 2_000_000

    /// Cleans raw decoded body parts into a `StoredBody`. Pure CPU; safe to run outside `AsyncLock`.
    static func cleanBody(_ raw: RawBodyParts) -> StoredBody {
        let cleaned: String
        var quoted: String?
        if let plain = raw.plain, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleaned = IMAPCleaning.clean(plain, isHTML: false)
            quoted = IMAPCleaning.quoted(plain, isHTML: false)
        } else if let html = raw.html {
            cleaned = IMAPCleaning.clean(html, isHTML: true)
            quoted = IMAPCleaning.quoted(html, isHTML: true)
        } else {
            cleaned = ""
        }
        let keptHTML = raw.html.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.utf8.count > BodyHTML.limit ? nil : $0 }
        return StoredBody(text: cleaned, html: keptHTML, quoted: quoted)
    }

    private struct BodyFetchSpec {
        var message: StoredMessage
        var layout: BodyStructure.Layout
        var itemSpec: String
        var estimatedBytes: Int
    }

    private struct MailboxKey: Hashable {
        var mailbox: String
        var uidValidity: Int
    }

    /// Fetches uncached raw bodies grouped by `(mailbox, uidValidity)` so each mailbox is `EXAMINE`d once, batching small
    /// messages with matching fetch specs into chunked `UID FETCH` commands with per-UID fallback on `TooMuch`/`TooDeep`/errors.
    func fetchRawBodies(_ client: IMAPClient, for messages: [StoredMessage]) async throws -> RawBodyBatchResult {
        var result = RawBodyBatchResult()
        var byBoxOrder: [MailboxKey] = []
        var byBox: [MailboxKey: [BodyFetchSpec]] = [:]
        var seen: Set<MessageLocation> = []

        for message in messages where seen.insert(message.location).inserted {
            if bodies[message.location] != nil { continue }
            let layout = BodyStructure.layout(message.parts)
            let wanted = [layout.plain, layout.html].compactMap { $0 }
            if wanted.isEmpty {
                result.fetched[message.location] = RawBodyParts(plain: nil, html: nil)
                continue
            }
            let itemSpec = wanted.map { part in
                part.size > Self.textCap ? "BODY.PEEK[\(part.section)]<0.\(Self.textCap)>" : "BODY.PEEK[\(part.section)]"
            }.joined(separator: " ")
            let estimatedBytes = wanted.reduce(0) { $0 + min(max(0, $1.size), Self.textCap) }
            let key = MailboxKey(mailbox: message.location.mailbox, uidValidity: message.location.uidValidity)
            if byBox[key] == nil { byBoxOrder.append(key) }
            byBox[key, default: []].append(BodyFetchSpec(message: message, layout: layout, itemSpec: itemSpec, estimatedBytes: estimatedBytes))
        }

        // Process the already-selected mailbox first to save an unnecessary EXAMINE switch.
        if let current = client.selectedMailbox,
           let idx = byBoxOrder.firstIndex(where: { $0.mailbox == current }), idx > 0 {
            let key = byBoxOrder.remove(at: idx)
            byBoxOrder.insert(key, at: 0)
        }

        for key in byBoxOrder {
            let specs = byBox[key] ?? []
            guard !specs.isEmpty else { continue }
            let info: IMAPClient.MailboxInfo
            do {
                info = try await client.open(key.mailbox, readOnly: true)
            } catch {
                if (error is IMAPRefusal || error is MailError), !client.isClosed {
                    for spec in specs { result.failed[spec.message.location] = error }
                    continue
                }
                throw error
            }
            // The mailbox was renumbered since these messages were found: their UIDs may now name other messages.
            guard info.uidValidity == key.uidValidity else {
                let err = MailError("That email changed on the server. Refresh and try again.")
                for spec in specs { result.failed[spec.message.location] = err }
                continue
            }

            // Sub-group by identical BODY.PEEK item list so each UID FETCH requests only what every UID in the batch needs.
            var specOrder: [String] = []
            var bySpec: [String: [BodyFetchSpec]] = [:]
            for spec in specs {
                if bySpec[spec.itemSpec] == nil { specOrder.append(spec.itemSpec) }
                bySpec[spec.itemSpec, default: []].append(spec)
            }

            for itemSpec in specOrder {
                let group = bySpec[itemSpec] ?? []
                var chunk: [BodyFetchSpec] = []
                var chunkBytes = 0

                func flushChunk() async throws {
                    guard !chunk.isEmpty else { return }
                    let current = chunk
                    chunk = []
                    chunkBytes = 0
                    if current.count == 1 {
                        try await fetchSingleChecked(client, spec: current[0], result: &result)
                        return
                    }
                    do {
                        let uidSet = IMAPClient.set(current.map(\.message.location.uid))
                        let fetched = try await client.fetch(uidSet, items: "UID " + itemSpec)
                        var byUID: [Int: FetchItems] = [:]
                        for item in fetched {
                            if let uid = item.uid { byUID[uid] = item }
                        }
                        for spec in current {
                            guard let item = byUID[spec.message.location.uid] else {
                                result.failed[spec.message.location] = MailError("That email isn't in the mailbox any more.")
                                continue
                            }
                            result.fetched[spec.message.location] = Self.decodeRaw(item: item, layout: spec.layout)
                        }
                    } catch is IMAPClient.TooMuch, is IMAPWire.TooDeep {
                        for spec in current {
                            try await fetchSingleChecked(client, spec: spec, result: &result)
                        }
                    } catch {
                        if (error is IMAPRefusal || error is MailError), !client.isClosed {
                            for spec in current {
                                try await fetchSingleChecked(client, spec: spec, result: &result)
                            }
                        } else {
                            throw error
                        }
                    }
                }

                for spec in group {
                    if !chunk.isEmpty && (chunk.count >= Self.bodyBatchCount || chunkBytes + spec.estimatedBytes > Self.bodyBatchBytes) {
                        try await flushChunk()
                    }
                    chunk.append(spec)
                    chunkBytes += spec.estimatedBytes
                }
                try await flushChunk()
            }
        }
        return result
    }

    private func fetchSingleChecked(_ client: IMAPClient, spec: BodyFetchSpec, result: inout RawBodyBatchResult) async throws {
        do {
            let fetched = try await client.fetch(String(spec.message.location.uid), items: "UID " + spec.itemSpec)
            guard let item = fetched.first(where: { $0.uid == spec.message.location.uid }) else {
                result.failed[spec.message.location] = MailError("That email isn't in the mailbox any more.")
                return
            }
            result.fetched[spec.message.location] = Self.decodeRaw(item: item, layout: spec.layout)
        } catch {
            if (error is IMAPRefusal || error is MailError || error is IMAPClient.TooMuch || error is IMAPWire.TooDeep), !client.isClosed {
                result.failed[spec.message.location] = error
            } else {
                throw error
            }
        }
    }

    private static func decodeRaw(item: FetchItems, layout: BodyStructure.Layout) -> RawBodyParts {
        func text(_ part: MessagePart?) -> String? {
            guard let part, let raw = item.section(part.section) else { return nil }
            return MIME.decode(MIME.decodeTransfer(raw, encoding: part.encoding), charset: part.charset)
        }
        return RawBodyParts(plain: text(layout.plain), html: text(layout.html))
    }

    /// Reads the text and HTML parts of one message, cleaned, keeping the result. The mailbox must be open.
    func body(_ client: IMAPClient, for message: StoredMessage) async throws -> StoredBody {
        if let known = cachedBody(for: message.location) { return known }
        let layout = BodyStructure.layout(message.parts)
        var raw = RawBodyParts(plain: nil, html: nil)
        let wanted = [layout.plain, layout.html].compactMap { $0 }
        if !wanted.isEmpty {
            let items = wanted.map { part in part.size > Self.textCap ? "BODY.PEEK[\(part.section)]<0.\(Self.textCap)>" : "BODY.PEEK[\(part.section)]" }
            let fetched = try await client.fetch(String(message.location.uid), items: "UID " + items.joined(separator: " "))
            guard let item = fetched.first(where: { $0.uid == message.location.uid }) else {
                throw MailError("That email isn't in the mailbox any more.")
            }
            raw = Self.decodeRaw(item: item, layout: layout)
        }
        let stored = Self.cleanBody(raw)
        storeBody(stored, for: message.location)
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

