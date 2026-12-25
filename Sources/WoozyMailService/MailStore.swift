// The local SQLite cache behind the inbox: threads, Claude's briefs, thread-to-task links, snoozes, follow-up reminders and sync facts, stored as versioned JSON blobs.
import Dispatch
import Foundation
import WoozyMailCore

/// What the cache remembers about the last sync, so a fresh launch states the same staleness the last run knew.
struct SyncMeta: Equatable {
    var lastSync: Date?
    var accountErrors: [String: String] = [:]
    var engine: EngineStatus = .ready
}

/// One SQLite file. Not thread safe on its own: `LiveMailService` (an actor) is its only owner.
final class MailStore {
    static let schemaVersion = 1
    private static let sqlChunkSize = 400

    private let db: SQLiteConnection
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Threads known to be stored as `in_inbox = 1, searched = 0` with identical stripped content, so unchanged polls skip JSON encoding and writes.
    private var storedInboxThreads: [String: MailThread] = [:]
    /// Per-account digest of HTML blobs already persisted in `html_bodies`, so unchanged polls skip re-binding up to 1.5MB blobs.
    private var storedHTMLDigests: [String: [String: ContentDigest]] = [:]
    // MARK: Decoded copies

    /// Rows already decoded, so publishing a snapshot after every star, archive, brief or poll does not decode the whole inbox
    /// again. This store writes the file and updates these together; a rollback drops them (`onRollback`), and so does a write
    /// by any other connection (`dropCopiesIfChangedElsewhere`). For briefs and links a stored nil means "known to have none".
    private var threadCopies: [String: MailThread] = [:]
    private var threadCopyBytes = 0
    private var briefCopies: [String: Brief?] = [:]
    private var linkCopies: [String: TaskLink?] = [:]
    private var eventCopies: [String: EventLink?] = [:]
    private var snoozeCopy: [String: Snooze]?
    private var followUpCopy: [String: FollowUp]?
    private var ruleCopy: [String: SenderRule]?
    private var labelCopy: [MailLabel]?
    private var labelCountCopy: [String: Int]?
    private var labelUnreadCopy: [String: Int]?
    private var seenDataVersion: Int64?
    /// The threads the last inbox read returned: the ones worth keeping when the copies grow past their limits.
    private var inboxKeys: Set<String> = []
    private static let maxThreadCopies = 1200
    private static let maxThreadCopyBytes = 24 * 1024 * 1024
    private static let maxSmallCopies = 4000
    /// Fewer rows than this are decoded one after another; more are spread over the cores.
    private static let parallelDecodeFrom = 24

    private let ftsEnabled = SQLiteConnection.supportsFTS5
    private var ftsReady = false
    private var contactsReady = false
    private var labelsReady = false

    /// Each blob carries the layout version it was written with; a blob from another version is skipped, never guessed at.
    private struct Envelope<Value: Codable>: Codable {
        var v: Int
        var value: Value
    }

    convenience init(url: URL) throws {
        try self.init(path: PortablePath.fileSystemPath(for: url))
    }

    init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try migrate()
        db.onRollback = { [unowned self] in self.invalidateInMemoryCaches() }
        seenDataVersion = try db.dataVersion()
    }

    /// True for a stored thread that is unread, read from its JSON by SQLite. The same words make the `threads_unread` index and
    /// ask for it, so SQLite keeps the answer up to date itself and no email is decoded to count unread ones.
    private static let unreadCondition = """
    CASE WHEN json_valid(json) THEN json_extract(json, '$.v') = \(schemaVersion) AND json_extract(json, '$.value.isUnread') = 1 ELSE 0 END
    """

    private func migrate() throws {
        try db.transaction {
            try db.execute("""
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS threads (
                key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1);
            CREATE INDEX IF NOT EXISTS threads_inbox ON threads (in_inbox, last_date DESC);
            CREATE INDEX IF NOT EXISTS threads_account_inbox ON threads (account_id, in_inbox, last_date DESC);
            CREATE INDEX IF NOT EXISTS threads_last_date ON threads (last_date DESC);
            CREATE INDEX IF NOT EXISTS threads_unread ON threads (key) WHERE \(Self.unreadCondition);
            CREATE TABLE IF NOT EXISTS briefs (
                thread_key TEXT PRIMARY KEY, message_id TEXT NOT NULL, json TEXT NOT NULL, generated_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS task_links (thread_key TEXT PRIMARY KEY, task_id INTEGER NOT NULL, json TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS event_links (thread_key TEXT PRIMARY KEY, json TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS html_bodies (
                thread_key TEXT NOT NULL, message_id TEXT NOT NULL, account_id TEXT NOT NULL, html TEXT NOT NULL,
                PRIMARY KEY (thread_key, message_id));
            CREATE INDEX IF NOT EXISTS html_bodies_account ON html_bodies (account_id, thread_key);
            CREATE TABLE IF NOT EXISTS snoozes (
                thread_key TEXT PRIMARY KEY, until REAL NOT NULL, snoozed_at REAL NOT NULL, woke INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS follow_ups (thread_key TEXT PRIMARY KEY, due REAL NOT NULL, since REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS let_go (thread_key TEXT PRIMARY KEY, message_id TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS contacts (
                account_id TEXT NOT NULL, email TEXT NOT NULL, name TEXT, raw_email TEXT NOT NULL,
                last_date REAL NOT NULL, is_bulk INTEGER NOT NULL DEFAULT 0, has_incoming INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (account_id, email));
            CREATE INDEX IF NOT EXISTS contacts_order ON contacts (has_incoming, is_bulk, last_date DESC);
            CREATE TABLE IF NOT EXISTS sent_habits (
                account_id TEXT NOT NULL, recipient TEXT NOT NULL, greeting TEXT, sign_off TEXT, message_date REAL NOT NULL,
                PRIMARY KEY (account_id, recipient));
            CREATE INDEX IF NOT EXISTS sent_habits_recipient ON sent_habits (recipient, message_date DESC);
            CREATE TABLE IF NOT EXISTS labels (
                account_id TEXT NOT NULL,
                id TEXT NOT NULL,
                name TEXT NOT NULL,
                color_hex TEXT,
                is_local_only INTEGER NOT NULL DEFAULT 0,
                auto_apply INTEGER NOT NULL DEFAULT 0,
                ai_rule TEXT,
                updated_at REAL NOT NULL,
                PRIMARY KEY (account_id, id));
            CREATE INDEX IF NOT EXISTS labels_account_name ON labels (account_id, name COLLATE NOCASE);
            CREATE TABLE IF NOT EXISTS thread_labels (
                thread_key TEXT NOT NULL,
                account_id TEXT NOT NULL,
                label_id TEXT NOT NULL,
                is_local_only INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (thread_key, label_id));
            CREATE INDEX IF NOT EXISTS thread_labels_lookup ON thread_labels (account_id, label_id, thread_key);
            CREATE INDEX IF NOT EXISTS thread_labels_account ON thread_labels (account_id);
            CREATE TABLE IF NOT EXISTS dismissed_label_suggestions (
                thread_key TEXT NOT NULL,
                account_id TEXT NOT NULL,
                label_id TEXT NOT NULL,
                dismissed_at REAL NOT NULL,
                PRIMARY KEY (thread_key, label_id));
            CREATE INDEX IF NOT EXISTS dismissed_label_suggestions_thread ON dismissed_label_suggestions (thread_key);
            CREATE INDEX IF NOT EXISTS dismissed_label_suggestions_account ON dismissed_label_suggestions (account_id);
            """)
            if ftsEnabled {
                try db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS threads_fts USING fts5(content, tokenize = 'unicode61 remove_diacritics 2');")
            }
            // Threads first seen in a search (or the Sent list) are kept to open and answer, but they never left the inbox, so the
            // Archived list leaves them out. Added to caches made before search existed.
            let columns = try db.rows("PRAGMA table_info(threads)") { $0.text(1) ?? "" }
            if !columns.contains("searched") {
                try db.execute("ALTER TABLE threads ADD COLUMN searched INTEGER NOT NULL DEFAULT 0")
            }
            // Additive migration for pre-existing `labels` tables created before AI auto-apply & matching rules.
            let labelColumns = try db.rows("PRAGMA table_info(labels)") { $0.text(1) ?? "" }
            if !labelColumns.contains("auto_apply") {
                try db.execute("ALTER TABLE labels ADD COLUMN auto_apply INTEGER NOT NULL DEFAULT 0")
            }
            if !labelColumns.contains("ai_rule") {
                try db.execute("ALTER TABLE labels ADD COLUMN ai_rule TEXT")
            }
            if try metaThrowing("schema_version") == nil {
                try setMeta("schema_version", String(Self.schemaVersion))
            }
            let existingCount = try db.rows("SELECT COUNT(*) FROM threads") { $0.int(0) }.first ?? 0
            if existingCount == 0 {
                if try metaThrowing("fts_indexed") == nil { try setMeta("fts_indexed", "1") }
                if try metaThrowing("contacts_indexed") == nil { try setMeta("contacts_indexed", "1") }
                if try metaThrowing("labels_indexed") == nil { try setMeta("labels_indexed", "1") }
            }
            ftsReady = (try metaThrowing("fts_indexed")) == "1"
            contactsReady = (try metaThrowing("contacts_indexed")) == "1"
            labelsReady = (try metaThrowing("labels_indexed")) == "1"
        }
    }

    // MARK: Encoding & helpers

    private func encode<Value: Codable>(_ value: Value) throws -> String {
        let data = try encoder.encode(Envelope(v: Self.schemaVersion, value: value))
        return String(decoding: data, as: UTF8.self)
    }

    private func decode<Value: Codable>(_ type: Value.Type, _ json: String?) -> Value? {
        guard let json, let envelope = try? decoder.decode(Envelope<Value>.self, from: Data(json.utf8)),
              envelope.v == Self.schemaVersion else { return nil }
        return envelope.value
    }

    private func read<T>(_ what: String, default fallback: T, _ work: () throws -> T) -> T {
        do { return try work() }
        catch {
            Log.failure("store", what, error)
            return fallback
        }
    }

    /// Forgets every decoded copy when another connection has written to the file since the last look. Asked before each cached
    /// read, and before a write is compared with the copy it replaces.
    private func dropCopiesIfChangedElsewhere() throws {
        let version = try db.dataVersion()
        if let seen = seenDataVersion, seen != version { dropCopies() }
        seenDataVersion = version
    }

    private func dropCopies() {
        storedInboxThreads.removeAll(keepingCapacity: true)
        storedHTMLDigests.removeAll(keepingCapacity: true)
        threadCopies.removeAll(keepingCapacity: true)
        threadCopyBytes = 0
        briefCopies.removeAll(keepingCapacity: true)
        linkCopies.removeAll(keepingCapacity: true)
        eventCopies.removeAll(keepingCapacity: true)
        snoozeCopy = nil
        followUpCopy = nil
        ruleCopy = nil
        labelCopy = nil
        dropLabelCounts()
    }

    private func dropLabelCounts() {
        labelCountCopy = nil
        labelUnreadCopy = nil
    }

    private static func copyBytes(_ thread: MailThread) -> Int {
        thread.messages.reduce(400) { $0 + $1.bodyText.utf8.count + ($1.quotedText?.utf8.count ?? 0) + 400 }
    }

    /// Keeps a decoded thread. Past the limits, everything but the inbox is let go.
    private func keepCopy(_ thread: MailThread) {
        if let old = threadCopies.updateValue(thread, forKey: thread.key) { threadCopyBytes -= Self.copyBytes(old) }
        threadCopyBytes += Self.copyBytes(thread)
        guard threadCopies.count > Self.maxThreadCopies || threadCopyBytes > Self.maxThreadCopyBytes else { return }
        threadCopies = threadCopies.filter { inboxKeys.contains($0.key) && $0.key != thread.key }
        threadCopyBytes = threadCopies.values.reduce(0) { $0 + Self.copyBytes($1) }
        // An inbox too big to keep whole is read from the file each time, as before.
        if threadCopyBytes > Self.maxThreadCopyBytes {
            threadCopies.removeAll()
            threadCopyBytes = 0
        }
    }

    private func forgetCopy(_ key: String) {
        if let old = threadCopies.removeValue(forKey: key) { threadCopyBytes -= Self.copyBytes(old) }
    }

    private static func trim<Value>(_ copies: inout [String: Value]) {
        if copies.count > maxSmallCopies { copies.removeAll(keepingCapacity: true) }
    }

    /// Decodes rows in the order given, over the cores when there are many. A row that can't be read is nil.
    private func decodeThreads(_ rows: [String?]) -> [MailThread?] {
        guard rows.count >= Self.parallelDecodeFrom else { return rows.map { decode(MailThread.self, $0) } }
        let parts = min(max(2, ProcessInfo.processInfo.activeProcessorCount), (rows.count + 7) / 8)
        let size = (rows.count + parts - 1) / parts
        var decoded = [MailThread?](repeating: nil, count: rows.count)
        decoded.withUnsafeMutableBufferPointer { buffer in
            // Each part writes only its own places, and the call returns when all are done.
            nonisolated(unsafe) let places = buffer
            DispatchQueue.concurrentPerform(iterations: parts) { part in
                let decoder = JSONDecoder()
                let start = part * size
                for index in start..<max(start, min(start + size, rows.count)) {
                    guard let json = rows[index],
                          let envelope = try? decoder.decode(Envelope<MailThread>.self, from: Data(json.utf8)),
                          envelope.v == Self.schemaVersion else { continue }
                    places[index] = envelope.value
                }
            }
        }
        return decoded
    }

    /// The stored threads with these keys, from the copies where they are kept and the file otherwise.
    private func loadThreads(_ keys: [String]) throws -> [String: MailThread] {
        guard !keys.isEmpty else { return [:] }
        try dropCopiesIfChangedElsewhere()
        var result: [String: MailThread] = Dictionary(minimumCapacity: keys.count)
        var missing: [String] = []
        for key in keys {
            if let copy = threadCopies[key] { result[key] = copy } else { missing.append(key) }
        }
        for chunk in Self.chunked(missing) {
            let rows = try db.rows("SELECT json FROM threads WHERE key IN (\(Self.placeholders(chunk.count)))", chunk.map(SQLValue.text)) { $0.text(0) }
            for thread in decodeThreads(rows) {
                guard let thread else { continue }
                result[thread.key] = thread
                keepCopy(thread)
            }
        }
        return result
    }

    private func loadThreadsInOrder(_ keys: [String]) throws -> [MailThread] {
        let found = try loadThreads(keys)
        return keys.compactMap { found[$0] }
    }

    /// Values of a one-row-per-thread table for these keys, from the copies where they are kept and the file otherwise.
    private func loadSmall<Value: Codable>(_ keys: [String], from table: String, copies: inout [String: Value?], key keyOf: (Value) -> String) throws -> [String: Value] {
        guard !keys.isEmpty else { return [:] }
        var result: [String: Value] = [:]
        var missing: [String] = []
        for key in keys {
            if let known = copies[key] { result[key] = known } else { missing.append(key) }
        }
        guard !missing.isEmpty else { return result }
        Self.trim(&copies)
        for chunk in Self.chunked(missing) {
            let rows = try db.rows("SELECT json FROM \(table) WHERE thread_key IN (\(Self.placeholders(chunk.count)))", chunk.map(SQLValue.text)) { $0.text(0) }
            for key in chunk { copies[key] = .some(nil) }
            for json in rows {
                guard let value = decode(Value.self, json) else { continue }
                result[keyOf(value)] = value
                copies[keyOf(value)] = value
            }
        }
        return result
    }

    private static func chunked(_ keys: [String]) -> [[String]] {
        guard !keys.isEmpty else { return [] }
        var chunks: [[String]] = []
        chunks.reserveCapacity((keys.count + sqlChunkSize - 1) / sqlChunkSize)
        var start = 0
        while start < keys.count {
            let end = min(start + sqlChunkSize, keys.count)
            chunks.append(Array(keys[start..<end]))
            start = end
        }
        return chunks
    }

    private static func placeholders(_ count: Int) -> String {
        Array(repeating: "?", count: count).joined(separator: ",")
    }

    // MARK: Threads

    private func stripHTML(_ thread: MailThread) -> (stripped: MailThread, htmlBodies: [(messageID: String, html: String)]) {
        var copy = thread
        var bodies: [(String, String)] = []
        for index in copy.messages.indices {
            if let html = copy.messages[index].bodyHTML {
                bodies.append((copy.messages[index].id, html))
                copy.messages[index].bodyHTML = nil
            }
        }
        return (copy, bodies)
    }

    private func upsertHTMLBodies(threadKey: String, accountID: String, bodies: [(messageID: String, html: String)]) throws {
        for (messageID, html) in bodies {
            let cacheKey = "\(threadKey)#\(messageID)"
            let digest = ContentDigest.sha256(html)
            if storedHTMLDigests[accountID]?[cacheKey] == digest { continue }
            try db.run("""
            INSERT INTO html_bodies (thread_key, message_id, account_id, html) VALUES (?, ?, ?, ?)
            ON CONFLICT(thread_key, message_id) DO UPDATE SET html = excluded.html
            WHERE html_bodies.html IS NOT excluded.html
            """, [.text(threadKey), .text(messageID), .text(accountID), .text(html)])
            storedHTMLDigests[accountID, default: [:]][cacheKey] = digest
        }
    }

    /// Clears in-memory write-skip caches after a rolled-back transaction so subsequent syncs always reconcile against `mail.db`.
    private func invalidateInMemoryCaches() {
        dropCopies()
        labelsReady = false
    }

    /// After a thread row was written: keeps the copy in step, and says whether what search and contacts are built from changed.
    private func noteStored(_ thread: MailThread) throws -> Bool {
        try dropCopiesIfChangedElsewhere()
        let old = threadCopies[thread.key]
        if old?.isUnread != thread.isUnread || old?.labelIDs != thread.labelIDs, old == nil || !thread.labelIDs.isEmpty || !old!.labelIDs.isEmpty {
            dropLabelCounts()
        }
        keepCopy(thread)
        guard let old else { return true }
        return old.subject != thread.subject || old.isBulk != thread.isBulk || old.accountID != thread.accountID || old.messages != thread.messages
    }

    /// `fromSearch` marks a thread this cache has not seen before as found by a search, so it stays out of the Archived list
    /// until it is seen in the inbox.
    func upsert(_ thread: MailThread, inInbox: Bool, fromSearch: Bool = false) throws {
        var (stripped, htmlBodies) = stripHTML(thread)
        let remoteIDs = MailLabelSafety.normalizeUserLabelIDs(stripped.labelIDs)
        do {
            try db.withinTransaction {
                try ensureLabelsIndexed()
                let localIDs = try localOnlyLabelIDs(for: [stripped.key])[stripped.key] ?? []
                stripped.labelIDs = MailLabelSafety.normalizeUserLabelIDs(remoteIDs + localIDs)
                try upsertStripped(
                    stripped,
                    remoteLabelIDs: remoteIDs,
                    localOnlyLabelIDs: Set(localIDs),
                    htmlBodies: htmlBodies,
                    inInbox: inInbox,
                    fromSearch: fromSearch
                )
            }
        } catch {
            invalidateInMemoryCaches()
            throw error
        }
    }

    private func upsertStripped(
        _ thread: MailThread,
        remoteLabelIDs: [String],
        localOnlyLabelIDs: Set<String>,
        htmlBodies: [(messageID: String, html: String)],
        inInbox: Bool,
        fromSearch: Bool
    ) throws {
        // Original HTML goes to its own table; the thread row, and every snapshot built from it, carries text only.
        try upsertHTMLBodies(threadKey: thread.key, accountID: thread.accountID, bodies: htmlBodies)
        let encoded = try encode(thread)
        let lastDate = thread.lastDate.timeIntervalSince1970
        let flag: Int64 = inInbox ? 1 : 0
        let searched: Int64 = fromSearch && !inInbox ? 1 : 0
        try db.run("""
        INSERT INTO threads (key, account_id, json, last_date, in_inbox, searched) VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
            account_id = excluded.account_id,
            json = excluded.json,
            last_date = excluded.last_date,
            in_inbox = CASE WHEN excluded.in_inbox = 0 AND threads.in_inbox = 2 THEN 2 ELSE excluded.in_inbox END,
            searched = CASE WHEN excluded.in_inbox = 1 THEN 0 ELSE threads.searched END
        WHERE threads.account_id IS NOT excluded.account_id
           OR threads.json IS NOT excluded.json
           OR threads.last_date != excluded.last_date
           OR threads.in_inbox != CASE WHEN excluded.in_inbox = 0 AND threads.in_inbox = 2 THEN 2 ELSE excluded.in_inbox END
           OR threads.searched != CASE WHEN excluded.in_inbox = 1 THEN 0 ELSE threads.searched END
        """, [.text(thread.key), .text(thread.accountID), .text(encoded), .double(lastDate), .int(flag), .int(searched)])
        let changed = db.changes > 0
        try syncRemoteThreadLabels(
            threadKey: thread.key,
            accountID: thread.accountID,
            remoteIDs: remoteLabelIDs,
            localOnlyIDs: localOnlyLabelIDs
        )
        if inInbox {
            storedInboxThreads[thread.key] = thread
        } else {
            storedInboxThreads.removeValue(forKey: thread.key)
        }
        if changed, try noteStored(thread) {
            try indexThreadMetadata(thread)
        }
    }

    /// Inserts a new thread using `defaultInInbox`, or updates an existing row's content without ever changing its `in_inbox` or `searched` flags.
    /// Avoids any fallible `isInInbox` pre-read that could accidentally archive an inbox thread on a transient SQLite error.
    @discardableResult
    func upsertPreservingInbox(_ thread: MailThread, defaultInInbox: Bool, fromSearch: Bool = false) throws -> MailThread {
        var (stripped, htmlBodies) = stripHTML(thread)
        let remoteIDs = MailLabelSafety.normalizeUserLabelIDs(stripped.labelIDs)
        do {
            try db.withinTransaction {
                try ensureLabelsIndexed()
                let localIDs = try localOnlyLabelIDs(for: [stripped.key])[stripped.key] ?? []
                let localOnlySet = Set(localIDs)
                stripped.labelIDs = MailLabelSafety.normalizeUserLabelIDs(remoteIDs + localIDs)
                try upsertHTMLBodies(threadKey: stripped.key, accountID: stripped.accountID, bodies: htmlBodies)
                let encoded = try encode(stripped)
                let lastDate = stripped.lastDate.timeIntervalSince1970
                let flag: Int64 = defaultInInbox ? 1 : 0
                let searched: Int64 = fromSearch && !defaultInInbox ? 1 : 0
                try db.run("""
                INSERT INTO threads (key, account_id, json, last_date, in_inbox, searched) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET
                    account_id = excluded.account_id,
                    json = excluded.json,
                    last_date = excluded.last_date
                WHERE threads.account_id IS NOT excluded.account_id
                   OR threads.json IS NOT excluded.json
                   OR threads.last_date != excluded.last_date
                """, [.text(stripped.key), .text(stripped.accountID), .text(encoded), .double(lastDate), .int(flag), .int(searched)])
                let changed = db.changes > 0
                try syncRemoteThreadLabels(
                    threadKey: stripped.key,
                    accountID: stripped.accountID,
                    remoteIDs: remoteIDs,
                    localOnlyIDs: localOnlySet
                )
                if storedInboxThreads[stripped.key] != nil {
                    storedInboxThreads[stripped.key] = stripped
                }
                if changed, try noteStored(stripped) {
                    try indexThreadMetadata(stripped)
                }
            }
        } catch {
            invalidateInMemoryCaches()
            throw error
        }
        return stripped
    }

    /// Persists a batch of search hits in one transaction, preserving each existing thread's inbox status and returning the stripped threads.
    func upsertSearchBatch(_ threads: [MailThread]) throws -> [MailThread] {
        guard !threads.isEmpty else { return [] }
        return try db.transaction {
            try threads.map { try upsertPreservingInbox($0, defaultInInbox: false, fromSearch: true) }
        }
    }

    /// Writes one account's fresh inbox and marks the account's other threads as having left it. Rows are kept.
    /// Keys in `protecting` were changed by the user after this fetch began, so the fetch is older than they are: left as they are.
    ///
    /// `in_inbox` has four values. 1 is in the inbox (inside the fetched window). 0 has left it (archived). 2 is not known:
    /// the fetch only reads the newest so many threads, and when it came back full (`windowFull`) an inbox thread older than the
    /// oldest one fetched was simply not asked about. Such a thread is not shown as inbox mail and is not passed off as archived either.
    /// 3 is an older-than-window snoozed thread promoted back to the inbox (via unsnooze or opening after wake): shown as in-inbox
    /// and preserved across `windowFull` passes until it re-enters the fetched window (reset to 1), `!windowFull` omits it (0), or it is archived (0).
    func replaceInbox(accountID: String, with threads: [MailThread], protecting: Set<String> = [], windowFull: Bool = false) throws {
        do {
            try db.transaction {
                try dropCopiesIfChangedElsewhere()
                let existing = try db.rows(
                    "SELECT key, in_inbox, last_date FROM threads WHERE account_id = ? AND in_inbox != 0",
                    [.text(accountID)]
                ) { (key: $0.text(0) ?? "", flag: $0.int(1), lastDate: $0.double(2)) }

                let incomingKeys = Set(threads.map(\.key)).subtracting(protecting)
                let oldest = windowFull ? threads.map(\.lastDate).min()?.timeIntervalSince1970 : nil

                var existingFlags: [String: Int64] = [:]
                existingFlags.reserveCapacity(existing.count)
                var toZero: [String] = []
                var toTwo: [String] = []
                for row in existing {
                    existingFlags[row.key] = row.flag
                    if incomingKeys.contains(row.key) || protecting.contains(row.key) { continue }
                    let desired: Int64
                    if let oldest {
                        if row.flag == 3 && row.lastDate < oldest {
                            desired = 3
                        } else {
                            desired = (row.flag == 1 || row.flag == 2) && row.lastDate < oldest ? 2 : 0
                        }
                    } else {
                        desired = 0
                    }
                    if desired != row.flag {
                        if desired == 2 { toTwo.append(row.key) } else { toZero.append(row.key) }
                    }
                }

                for chunk in Self.chunked(toZero) {
                    let placeholders = Self.placeholders(chunk.count)
                    try db.run("UPDATE threads SET in_inbox = 0 WHERE key IN (\(placeholders))", chunk.map(SQLValue.text))
                    for key in chunk { storedInboxThreads.removeValue(forKey: key) }
                }
                for chunk in Self.chunked(toTwo) {
                    let placeholders = Self.placeholders(chunk.count)
                    try db.run("UPDATE threads SET in_inbox = 2 WHERE key IN (\(placeholders))", chunk.map(SQLValue.text))
                    for key in chunk { storedInboxThreads.removeValue(forKey: key) }
                }

                try ensureLabelsIndexed()
                let incomingToWrite = threads.filter { !protecting.contains($0.key) }
                let localLabelsByKey = try localOnlyLabelIDs(for: incomingToWrite.map(\.key))
                for thread in incomingToWrite {
                    var (stripped, htmlBodies) = stripHTML(thread)
                    let remoteIDs = MailLabelSafety.normalizeUserLabelIDs(stripped.labelIDs)
                    let localIDs = localLabelsByKey[stripped.key] ?? []
                    stripped.labelIDs = MailLabelSafety.normalizeUserLabelIDs(remoteIDs + localIDs)
                    if existingFlags[stripped.key] == 1, storedInboxThreads[stripped.key] == stripped {
                        try upsertHTMLBodies(threadKey: stripped.key, accountID: stripped.accountID, bodies: htmlBodies)
                        continue
                    }
                    try upsertStripped(
                        stripped,
                        remoteLabelIDs: remoteIDs,
                        localOnlyLabelIDs: Set(localIDs),
                        htmlBodies: htmlBodies,
                        inInbox: true,
                        fromSearch: false
                    )
                }

                // HTML is only kept for threads actively in the inbox (1 or promoted 3) or referenced by a snooze/follow-up, so `in_inbox = 2` threads don't leak blobs forever.
                try db.run("""
                DELETE FROM html_bodies
                WHERE account_id = ?
                  AND NOT EXISTS (SELECT 1 FROM threads t WHERE t.key = html_bodies.thread_key AND t.in_inbox IN (1, 3))
                  AND NOT EXISTS (SELECT 1 FROM snoozes s WHERE s.thread_key = html_bodies.thread_key)
                  AND NOT EXISTS (SELECT 1 FROM follow_ups f WHERE f.thread_key = html_bodies.thread_key)
                """, [.text(accountID)])
                if db.changes > 0 {
                    storedHTMLDigests[accountID] = nil
                }
            }
        } catch {
            invalidateInMemoryCaches()
            throw error
        }
    }

    /// Takes a removed account's mail out of this Mac's cache: its threads, kept HTML, briefs, snoozes and reminders. Task and calendar links
    /// stay (they are only ids), so an account added back finds its tasks linked again.
    func forgetAccount(_ accountID: String) throws {
        try db.transaction {
            let keys = "SELECT key FROM threads WHERE account_id = ?"
            try db.run("DELETE FROM briefs WHERE thread_key IN (\(keys))", [.text(accountID)])
            try db.run("DELETE FROM snoozes WHERE thread_key IN (\(keys))", [.text(accountID)])
            try db.run("DELETE FROM follow_ups WHERE thread_key IN (\(keys))", [.text(accountID)])
            // By prefix: it holds drafts too, which are not in `threads`.
            try db.run("DELETE FROM let_go WHERE substr(thread_key, 1, length(?1) + 1) = ?1 || '/'", [.text(accountID)])
            if ftsEnabled {
                try db.run("DELETE FROM threads_fts WHERE rowid IN (SELECT rowid FROM threads WHERE account_id = ?)", [.text(accountID)])
            }
            try db.run("DELETE FROM contacts WHERE account_id = ?", [.text(accountID)])
            try db.run("DELETE FROM sent_habits WHERE account_id = ?", [.text(accountID)])
            try db.run("DELETE FROM html_bodies WHERE account_id = ?", [.text(accountID)])
            try db.run("DELETE FROM labels WHERE account_id = ?", [.text(accountID.lowercased())])
            try db.run("DELETE FROM thread_labels WHERE account_id = ?", [.text(accountID.lowercased())])
            try db.run(
                "DELETE FROM dismissed_label_suggestions WHERE account_id = ? OR thread_key IN (\(keys))",
                [.text(accountID.lowercased()), .text(accountID)]
            )
            try db.run("DELETE FROM threads WHERE account_id = ?", [.text(accountID)])
        }
        dropCopies()
    }

    func thread(key: String) -> MailThread? {
        read("read thread", default: nil) { try loadThreads([key])[key] }
    }

    func threadsThrowing(keys: [String]) throws -> [String: MailThread] {
        try loadThreads(keys)
    }

    func bodyHTML(threadKey: String, messageID: String) -> String? {
        read("read bodyHTML", default: nil) {
            try db.rows("SELECT html FROM html_bodies WHERE thread_key = ? AND message_id = ?",
                        [.text(threadKey), .text(messageID)]) { $0.text(0) }.first ?? nil
        }
    }

    func isInInbox(key: String) -> Bool {
        read("read isInInbox", default: false) {
            let flag = try db.rows("SELECT in_inbox FROM threads WHERE key = ?", [.text(key)]) { $0.int(0) }.first ?? 0
            return flag == 1 || flag == 3
        }
    }

    /// True for a thread in the inbox or one older than the fetch reaches: anything not known to have left it.
    func hasNotLeftInbox(key: String) -> Bool {
        read("read hasNotLeftInbox", default: false) {
            (try db.rows("SELECT in_inbox FROM threads WHERE key = ?", [.text(key)]) { $0.int(0) }.first ?? 0) >= 1
        }
    }

    func setInInbox(key: String, _ inInbox: Bool) throws {
        try db.run("UPDATE threads SET in_inbox = ? WHERE key = ?", [.int(inInbox ? 1 : 0), .text(key)])
        storedInboxThreads.removeValue(forKey: key)
    }

    /// Promotes an older-than-window (`in_inbox = 2`) thread to `in_inbox = 3` when its snooze is cleared,
    /// so unsnoozing or opening a woken older thread keeps it visible in the inbox across full-window refreshes.
    func promoteOlderSnoozeToInbox(threadKey: String) throws {
        try db.run("UPDATE threads SET in_inbox = 3 WHERE key = ? AND in_inbox = 2", [.text(threadKey)])
        if db.changes > 0 {
            storedInboxThreads.removeValue(forKey: threadKey)
        }
    }

    /// In-inbox threads, newest first. `withOlder` adds the threads with these keys that are older than the fetch reaches
    /// (see `replaceInbox`): a snoozed thread stays findable so it can wake, however much mail has come since.
    func inboxThreadsThrowing(withOlder keys: Set<String> = []) throws -> [MailThread] {
        var wanted = try db.rows("SELECT key FROM threads WHERE in_inbox IN (1, 3) ORDER BY last_date DESC") { $0.text(0) ?? "" }
        for chunk in Self.chunked(keys.sorted()) {
            let placeholders = Self.placeholders(chunk.count)
            wanted += try db.rows("SELECT key FROM threads WHERE in_inbox = 2 AND key IN (\(placeholders))", chunk.map(SQLValue.text)) { $0.text(0) ?? "" }
        }
        inboxKeys = Set(wanted)
        return try loadThreadsInOrder(wanted)
    }

    func inboxThreads(withOlder keys: Set<String> = []) -> [MailThread] {
        read("read inboxThreads", default: []) { try inboxThreadsThrowing(withOlder: keys) }
    }

    /// Keys of in-inbox threads (plus any `withOlder` keys with `in_inbox = 2`) without decoding thread JSON.
    func inboxThreadKeys(withOlder keys: Set<String> = []) -> Set<String> {
        read("read inboxThreadKeys", default: []) {
            var result = Set(try db.rows("SELECT key FROM threads WHERE in_inbox IN (1, 3)") { $0.text(0) ?? "" })
            guard !keys.isEmpty else { return result }
            for chunk in Self.chunked(keys.sorted()) {
                let placeholders = Self.placeholders(chunk.count)
                let older = try db.rows("SELECT key FROM threads WHERE in_inbox = 2 AND key IN (\(placeholders))", chunk.map(SQLValue.text)) {
                    $0.text(0) ?? ""
                }
                result.formUnion(older)
            }
            return result
        }
    }

    /// How many inbox threads are older than the fetch reaches, so the list can say they exist.
    /// When `accounts` is provided, only counts threads belonging to those active accounts so hidden/removed accounts do not leak phantom counts.
    func olderInboxCountThrowing(accounts: Set<String>? = nil) throws -> Int {
        guard let accounts else {
            return Int(try db.rows("SELECT COUNT(*) FROM threads WHERE in_inbox = 2") { $0.int(0) }.first ?? 0)
        }
        guard !accounts.isEmpty else { return 0 }
        var total = 0
        for chunk in Self.chunked(accounts.sorted()) {
            let placeholders = Self.placeholders(chunk.count)
            let count = try db.rows(
                "SELECT COUNT(*) FROM threads WHERE in_inbox = 2 AND account_id IN (\(placeholders))",
                chunk.map(SQLValue.text)
            ) { $0.int(0) }.first ?? 0
            total += Int(count)
        }
        return total
    }

    func olderInboxCount(accounts: Set<String>? = nil) -> Int {
        read("read olderInboxCount", default: 0) { try olderInboxCountThrowing(accounts: accounts) }
    }

    /// Threads that have left the inbox and are still kept, newest first.
    func archivedThreads(limit: Int) -> [MailThread] {
        read("read archivedThreads", default: []) {
            try loadThreadsInOrder(db.rows("SELECT key FROM threads WHERE in_inbox = 0 AND searched = 0 ORDER BY last_date DESC LIMIT ?",
                                           [.int(Int64(limit))]) { $0.text(0) ?? "" })
        }
    }

    /// Every kept thread, newest first.
    func recentThreads(limit: Int) -> [MailThread] {
        read("read recentThreads", default: []) {
            try loadThreadsInOrder(db.rows("SELECT key FROM threads ORDER BY last_date DESC LIMIT ?", [.int(Int64(limit))]) { $0.text(0) ?? "" })
        }
    }

    /// Up to `limit` compact, dated one-line summaries of recent prior threads with `email` (excluding `threadKey`),
    /// giving AI writers ongoing cross-thread context from local `mail.db` with zero extra network calls.
    func recentHistory(with email: String, excluding threadKey: String, limit: Int = 4) -> [String] {
        let lower = email.lowercased()
        guard !lower.isEmpty, limit > 0 else { return [] }
        return read("read recentHistory", default: []) {
            let recent = try loadThreadsInOrder(db.rows(
                "SELECT key FROM threads WHERE key != ? ORDER BY last_date DESC LIMIT 120",
                [.text(threadKey)]
            ) { $0.text(0) ?? "" })
            var matched: [MailThread] = []
            for thread in recent {
                let involves = thread.messages.contains { msg in
                    msg.from.email.caseInsensitiveCompare(lower) == .orderedSame
                        || msg.to.contains { $0.email.caseInsensitiveCompare(lower) == .orderedSame }
                }
                if involves {
                    matched.append(thread)
                    if matched.count >= limit { break }
                }
            }
            guard !matched.isEmpty else { return [] }
            let cachedBriefs = briefs(for: matched.map(\.key))
            return matched.map { thread in
                let day = LocalTime.dayString(thread.lastDate)
                let subject = String(thread.subject.prefix(70))
                if let brief = cachedBriefs[thread.key] {
                    let detail = String(brief.want.prefix(110))
                    return "[\(day)] \"\(subject)\" — \(brief.ask). \(detail)"
                }
                let snippet = String((thread.lastMessage?.snippet ?? thread.lastMessage?.bodyText ?? "")
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "\r", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(120))
                return snippet.isEmpty ? "[\(day)] \"\(subject)\"" : "[\(day)] \"\(subject)\" — \(snippet)"
            }
        }
    }

    /// Up to `limit` short, clean recent replies sent by the user (from `mail.db`) so AI writers mirror their real voice & brevity.
    func recentSentSamples(limit: Int = 3) -> [String] {
        guard limit > 0 else { return [] }
        return read("read recentSentSamples", default: []) {
            let recent = try loadThreadsInOrder(db.rows("SELECT key FROM threads ORDER BY last_date DESC LIMIT 80") { $0.text(0) ?? "" })
            var samples: [String] = []
            for thread in recent {
                for msg in thread.messages.reversed() where msg.isFromMe {
                    let body = BodyText.plain(msg.bodyText)
                        .replacingOccurrences(of: "\r\n", with: "\n")
                        .replacingOccurrences(of: "\r", with: "\n")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    // Skip tiny 1-word acks and huge forwarded blocks; pick crisp human replies (40..320 chars).
                    guard body.count >= 40, body.count <= 450,
                          !body.localizedCaseInsensitiveContains("forwarded message") else { continue }
                    let compact = body.replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
                    samples.append(String(compact.prefix(260)))
                    break
                }
                if samples.count >= limit { break }
            }
            return samples
        }
    }

    /// Removes cached briefs for current inbox threads so the active AI scanner can freshly sort and label them.
    func clearInboxBriefs() throws {
        try db.run("DELETE FROM briefs WHERE thread_key IN (SELECT key FROM threads WHERE in_inbox IN (1, 3))")
        briefCopies.removeAll()
    }

    // MARK: Search index (FTS5)

    private static func searchText(for thread: MailThread) -> String {
        var parts: [String] = []
        if !thread.subject.isEmpty { parts.append(thread.subject) }
        for message in thread.messages {
            if let name = message.from.name, !name.isEmpty { parts.append(name) }
            if !message.from.email.isEmpty { parts.append(message.from.email) }
            for recipient in message.to + message.cc {
                if let name = recipient.name, !name.isEmpty { parts.append(name) }
                if !recipient.email.isEmpty { parts.append(recipient.email) }
            }
            if !message.subject.isEmpty && message.subject != thread.subject { parts.append(message.subject) }
            if !message.snippet.isEmpty { parts.append(message.snippet) }
            if !message.bodyText.isEmpty { parts.append(message.bodyText) }
            for attachment in message.attachments where !attachment.name.isEmpty {
                parts.append(attachment.name)
            }
        }
        return parts.joined(separator: "\n")
    }

    private static func ftsMatchQuery(for terms: [String]) -> String? {
        var clauses: [String] = []
        for term in terms {
            let tokens = term.split { !($0.isLetter || $0.isNumber) }.map(String.init).filter { !$0.isEmpty }
            guard !tokens.isEmpty else { continue }
            let phrase = tokens.joined(separator: " ")
            clauses.append("\"\(phrase)\"*")
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " ")
    }

    private func indexThreadMetadata(_ thread: MailThread) throws {
        if ftsEnabled, ftsReady, let rowid = try db.rows("SELECT rowid FROM threads WHERE key = ?", [.text(thread.key)], { $0.int(0) }).first {
            try db.run("DELETE FROM threads_fts WHERE rowid = ?", [.int(rowid)])
            try db.run("INSERT INTO threads_fts (rowid, content) VALUES (?, ?)", [.int(rowid), .text(Self.searchText(for: thread))])
        }
        if contactsReady {
            try indexContactsAndHabits(for: thread)
        }
    }

    private func ensureFTSIndexed() throws {
        guard ftsEnabled, !ftsReady else { return }
        if try metaThrowing("fts_indexed") == "1" {
            ftsReady = true
            return
        }
        try db.withinTransaction {
            try db.run("DELETE FROM threads_fts")
            let all = try db.rows("SELECT rowid, json FROM threads") { ($0.int(0), $0.text(1)) }
            for (rowid, json) in all {
                guard let thread = decode(MailThread.self, json) else { continue }
                try db.run("INSERT INTO threads_fts (rowid, content) VALUES (?, ?)", [.int(rowid), .text(Self.searchText(for: thread))])
            }
            try setMeta("fts_indexed", "1")
        }
        ftsReady = true
    }

    /// Kept threads matching `terms` (via FTS5 with diacritic folding) and optional `accounts` / `since`, newest first. Reads only.
    func candidateThreads(containing terms: [String], accounts: Set<String> = [], since: Date?, limit: Int) -> [(thread: MailThread, inInbox: Bool?)] {
        candidateThreads(containing: terms, accounts: accounts, since: since, limit: limit, wanted: limit) { _, _ in true }
    }

    /// The first `wanted` of those that also pass `keeps`. Only the newest `limit` are looked at, and they are read a batch at a
    /// time, so a search that has its answers early never decodes the rest.
    func candidateThreads(containing terms: [String], accounts: Set<String> = [], since: Date?, limit: Int, wanted: Int,
                          where keeps: (MailThread, Bool?) -> Bool) -> [(thread: MailThread, inInbox: Bool?)] {
        read("read candidateThreads", default: []) {
            try ensureFTSIndexed()
            // Row ids only, straight from the date index: a word half the mailbox uses must not pull all that mail through a sort.
            var values: [SQLValue] = []
            var query = "SELECT rowid FROM threads INDEXED BY threads_last_date WHERE 1"
            if ftsEnabled, let match = Self.ftsMatchQuery(for: terms) {
                query += " AND rowid IN (SELECT rowid FROM threads_fts WHERE threads_fts MATCH ?)"
                values.append(.text(match))
            }
            if let since {
                query += " AND last_date >= ?"
                values.append(.double(since.timeIntervalSince1970))
            }
            if !accounts.isEmpty {
                let sortedAccounts = accounts.sorted()
                query += " AND account_id IN (\(Self.placeholders(sortedAccounts.count)))"
                values += sortedAccounts.map(SQLValue.text)
            }
            query += " ORDER BY last_date DESC LIMIT ?"
            values.append(.int(Int64(limit)))
            let rowids = try db.rows(query, values) { $0.int(0) }

            var found: [(thread: MailThread, inInbox: Bool?)] = []
            var start = 0
            while start < rowids.count, found.count < wanted {
                let batch = rowids[start..<min(start + Self.searchBatch, rowids.count)]
                start += Self.searchBatch
                var rows: [Int64: (key: String, flag: Int64)] = [:]
                for row in try db.rows("SELECT rowid, key, in_inbox FROM threads WHERE rowid IN (\(Self.placeholders(batch.count)))", batch.map(SQLValue.int), {
                    (rowid: $0.int(0), key: $0.text(1) ?? "", flag: $0.int(2))
                }) { rows[row.rowid] = (row.key, row.flag) }
                let threads = try loadThreads(rows.values.map(\.key))
                for rowid in batch {
                    guard let row = rows[rowid], let thread = threads[row.key] else { continue }
                    // 2 is a thread older than the fetch reaches: whether it is still in the inbox is not known.
                    let inInbox: Bool? = row.flag == 2 ? nil : (row.flag == 1 || row.flag == 3)
                    guard keeps(thread, inInbox) else { continue }
                    found.append((thread, inInbox))
                    if found.count == wanted { break }
                }
            }
            return found
        }
    }

    private static let searchBatch = 64

    // MARK: Contacts & sent habits

    private func indexContactsAndHabits(for thread: MailThread) throws {
        var perSender: [String: (address: MailAddress, hasIncoming: Bool)] = [:]
        for message in thread.messages {
            let lower = message.from.email.lowercased()
            guard !lower.isEmpty else { continue }
            let hadIncoming = perSender[lower]?.hasIncoming ?? false
            perSender[lower] = (message.from, hadIncoming || !message.isFromMe)
        }
        let threadDate = thread.lastDate.timeIntervalSince1970
        let bulk: Int64 = thread.isBulk ? 1 : 0
        for (email, info) in perSender {
            try db.run("""
            INSERT INTO contacts (account_id, email, name, raw_email, last_date, is_bulk, has_incoming)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(account_id, email) DO UPDATE SET
                name = CASE WHEN excluded.last_date >= contacts.last_date THEN excluded.name ELSE contacts.name END,
                raw_email = CASE WHEN excluded.last_date >= contacts.last_date THEN excluded.raw_email ELSE contacts.raw_email END,
                is_bulk = CASE WHEN excluded.last_date >= contacts.last_date THEN excluded.is_bulk ELSE contacts.is_bulk END,
                last_date = MAX(contacts.last_date, excluded.last_date),
                has_incoming = MAX(contacts.has_incoming, excluded.has_incoming)
            """, [.text(thread.accountID), .text(email), SQLValue(info.address.name), .text(info.address.email),
                  .double(threadDate), .int(bulk), .int(info.hasIncoming ? 1 : 0)])
        }

        var recipients: [String: Date] = [:]
        for message in thread.messages where message.isFromMe {
            for to in message.to {
                let lower = to.email.lowercased()
                guard !lower.isEmpty else { continue }
                if let existing = recipients[lower] {
                    if message.date > existing { recipients[lower] = message.date }
                } else {
                    recipients[lower] = message.date
                }
            }
        }
        for (recipient, sentDate) in recipients {
            let habits = DraftContext.habits(with: recipient, in: [thread])
            guard habits.greeting != nil || habits.signOff != nil else { continue }
            try db.run("""
            INSERT INTO sent_habits (account_id, recipient, greeting, sign_off, message_date)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(account_id, recipient) DO UPDATE SET
                greeting = CASE WHEN excluded.message_date >= sent_habits.message_date THEN excluded.greeting ELSE sent_habits.greeting END,
                sign_off = CASE WHEN excluded.message_date >= sent_habits.message_date THEN excluded.sign_off ELSE sent_habits.sign_off END,
                message_date = MAX(sent_habits.message_date, excluded.message_date)
            """, [.text(thread.accountID), .text(recipient), SQLValue(habits.greeting), SQLValue(habits.signOff),
                  .double(sentDate.timeIntervalSince1970)])
        }
    }

    private func ensureContactsIndexed() throws {
        guard !contactsReady else { return }
        if try metaThrowing("contacts_indexed") == "1" {
            contactsReady = true
            return
        }
        try db.withinTransaction {
            let rows = try db.rows("SELECT json FROM threads ORDER BY last_date ASC") { $0.text(0) }
            for json in rows {
                guard let thread = decode(MailThread.self, json) else { continue }
                try indexContactsAndHabits(for: thread)
            }
            try setMeta("contacts_indexed", "1")
        }
        contactsReady = true
    }

    /// People first, then bulk senders, each newest first, excluding own addresses.
    func contacts(excluding mine: Set<String>, limit: Int) -> [MailAddress] {
        read("read contacts", default: []) {
            try ensureContactsIndexed()
            let fetchCap = limit + mine.count + 64
            let rows = try db.rows("""
            SELECT email, name, raw_email FROM contacts
            WHERE has_incoming = 1
            ORDER BY is_bulk ASC, last_date DESC
            LIMIT ?
            """, [.int(Int64(fetchCap))]) {
                (email: $0.text(0) ?? "", name: $0.text(1), rawEmail: $0.text(2) ?? "")
            }
            var result: [MailAddress] = []
            result.reserveCapacity(min(rows.count, limit))
            var seen: Set<String> = []
            for row in rows {
                guard !row.email.isEmpty, !mine.contains(row.email), seen.insert(row.email).inserted else { continue }
                result.append(MailAddress(name: row.name, email: row.rawEmail))
                if result.count == limit { break }
            }
            return result
        }
    }

    /// Newest known address for a lowercased email across kept threads, if any.
    func contact(email: String) -> MailAddress? {
        let lower = email.lowercased()
        guard !lower.isEmpty else { return nil }
        return read("read contact", default: nil) {
            try ensureContactsIndexed()
            return try db.rows("""
            SELECT name, raw_email FROM contacts WHERE email = ? ORDER BY last_date DESC LIMIT 1
            """, [.text(lower)]) {
                MailAddress(name: $0.text(0), email: $0.text(1) ?? lower)
            }.first
        }
    }

    /// Most recent greeting and sign-off used when writing to `email`.
    func sentHabit(for email: String) -> (greeting: String?, signOff: String?, date: Date)? {
        let lower = email.lowercased()
        guard !lower.isEmpty else { return nil }
        return read("read sentHabit", default: nil) {
            try ensureContactsIndexed()
            return try db.rows("""
            SELECT greeting, sign_off, message_date FROM sent_habits
            WHERE recipient = ?
            ORDER BY message_date DESC
            LIMIT 1
            """, [.text(lower)]) {
                (greeting: $0.text(0), signOff: $0.text(1), date: Date(timeIntervalSince1970: $0.double(2)))
            }.first
        }
    }

    // MARK: Briefs

    func save(_ brief: Brief) throws {
        try db.run("""
        INSERT INTO briefs (thread_key, message_id, json, generated_at) VALUES (?, ?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET message_id = excluded.message_id, json = excluded.json, generated_at = excluded.generated_at
        """, [.text(brief.threadKey), .text(brief.messageID), .text(try encode(brief)), .double(brief.generatedAt.timeIntervalSince1970)])
        briefCopies[brief.threadKey] = brief
    }

    func brief(threadKey: String) -> Brief? {
        read("read brief", default: nil) { try briefsThrowing(for: [threadKey])[threadKey] }
    }

    func briefedMessageID(threadKey: String) -> String? {
        read("read briefedMessageID", default: nil) {
            try db.rows("SELECT message_id FROM briefs WHERE thread_key = ?", [.text(threadKey)]) { $0.text(0) }.first ?? nil
        }
    }

    func briefedMessageIDsThrowing(for keys: [String]) throws -> [String: String] {
        guard !keys.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for chunk in Self.chunked(keys) {
            let placeholders = Self.placeholders(chunk.count)
            let pairs = try db.rows("SELECT thread_key, message_id FROM briefs WHERE thread_key IN (\(placeholders))", chunk.map(SQLValue.text)) {
                ($0.text(0) ?? "", $0.text(1) ?? "")
            }
            for (key, messageID) in pairs { result[key] = messageID }
        }
        return result
    }

    /// Thread key to the message id its stored brief was written for.
    func briefedMessageIDs() -> [String: String] {
        read("read briefedMessageIDs", default: [:]) {
            let pairs = try db.rows("SELECT thread_key, message_id FROM briefs") { ($0.text(0) ?? "", $0.text(1) ?? "") }
            return Dictionary(pairs, uniquingKeysWith: { _, last in last })
        }
    }

    func briefsThrowing(for keys: [String]) throws -> [String: Brief] {
        try dropCopiesIfChangedElsewhere()
        return try loadSmall(keys, from: "briefs", copies: &briefCopies, key: \.threadKey)
    }

    func briefs(for keys: [String]) -> [String: Brief] {
        read("read briefs", default: [:]) { try briefsThrowing(for: keys) }
    }

    func allBriefs() -> [String: Brief] {
        read("read allBriefs", default: [:]) {
            let rows = try db.rows("SELECT json FROM briefs") { $0.text(0) }
            let briefs = rows.compactMap { decode(Brief.self, $0) }
            return Dictionary(briefs.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
        }
    }

    // MARK: Task links

    func save(_ link: TaskLink) throws {
        try db.run("""
        INSERT INTO task_links (thread_key, task_id, json) VALUES (?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET task_id = excluded.task_id, json = excluded.json
        """, [.text(link.threadKey), .int(Int64(link.taskID)), .text(try encode(link))])
        linkCopies[link.threadKey] = link
    }

    func link(threadKey: String) -> TaskLink? {
        read("read link", default: nil) {
            try linksThrowing(for: [threadKey])[threadKey]
        }
    }

    func linksThrowing(for keys: [String]) throws -> [String: TaskLink] {
        try dropCopiesIfChangedElsewhere()
        return try loadSmall(keys, from: "task_links", copies: &linkCopies, key: \.threadKey)
    }

    func links(for keys: [String]) -> [String: TaskLink] {
        read("read links", default: [:]) { try linksThrowing(for: keys) }
    }

    func allLinks() -> [String: TaskLink] {
        read("read allLinks", default: [:]) {
            let rows = try db.rows("SELECT json FROM task_links") { $0.text(0) }
            let links = rows.compactMap { decode(TaskLink.self, $0) }
            return Dictionary(links.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
        }
    }

    func deleteLink(threadKey: String) throws {
        try db.run("DELETE FROM task_links WHERE thread_key = ?", [.text(threadKey)])
        linkCopies[threadKey] = .some(nil)
    }

    // MARK: Event links

    func save(_ link: EventLink) throws {
        try db.run("""
        INSERT INTO event_links (thread_key, json) VALUES (?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET json = excluded.json
        """, [.text(link.threadKey), .text(try encode(link))])
        eventCopies[link.threadKey] = link
    }

    func eventLink(threadKey: String) -> EventLink? {
        read("read eventLink", default: nil) {
            try eventLinksThrowing(for: [threadKey])[threadKey]
        }
    }

    func eventLinksThrowing(for keys: [String]) throws -> [String: EventLink] {
        try dropCopiesIfChangedElsewhere()
        return try loadSmall(keys, from: "event_links", copies: &eventCopies, key: \.threadKey)
    }

    func eventLinks(for keys: [String]) -> [String: EventLink] {
        read("read eventLinks", default: [:]) { try eventLinksThrowing(for: keys) }
    }

    func allEventLinks() -> [String: EventLink] {
        read("read allEventLinks", default: [:]) {
            let rows = try db.rows("SELECT json FROM event_links") { $0.text(0) }
            let links = rows.compactMap { decode(EventLink.self, $0) }
            return Dictionary(links.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
        }
    }

    func deleteEventLink(threadKey: String) throws {
        try db.run("DELETE FROM event_links WHERE thread_key = ?", [.text(threadKey)])
        eventCopies[threadKey] = .some(nil)
    }

    // MARK: Snoozes

    func save(_ snooze: Snooze) throws {
        try db.run("""
        INSERT INTO snoozes (thread_key, until, snoozed_at, woke) VALUES (?, ?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET until = excluded.until, snoozed_at = excluded.snoozed_at, woke = excluded.woke
        """, [.text(snooze.threadKey), .double(snooze.until.timeIntervalSince1970), .double(snooze.snoozedAt.timeIntervalSince1970),
              .int(snooze.woke ? 1 : 0)])
        snoozeCopy = nil
    }

    func snooze(threadKey: String) -> Snooze? {
        read("read snooze", default: nil) {
            try db.rows("SELECT thread_key, until, snoozed_at, woke FROM snoozes WHERE thread_key = ?", [.text(threadKey)]) { row in
                Snooze(threadKey: row.text(0) ?? "", until: Date(timeIntervalSince1970: row.double(1)),
                       snoozedAt: Date(timeIntervalSince1970: row.double(2)), woke: row.int(3) == 1)
            }.first
        }
    }

    func snoozesThrowing() throws -> [String: Snooze] {
        try dropCopiesIfChangedElsewhere()
        if let snoozeCopy { return snoozeCopy }
        let rows = try db.rows("SELECT thread_key, until, snoozed_at, woke FROM snoozes") { row in
            Snooze(threadKey: row.text(0) ?? "", until: Date(timeIntervalSince1970: row.double(1)),
                   snoozedAt: Date(timeIntervalSince1970: row.double(2)), woke: row.int(3) == 1)
        }
        let all = Dictionary(rows.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
        snoozeCopy = all
        return all
    }

    /// Thread key to its snooze.
    func snoozes() -> [String: Snooze] {
        read("read snoozes", default: [:]) { try snoozesThrowing() }
    }

    func deleteSnooze(threadKey: String) throws {
        try db.run("DELETE FROM snoozes WHERE thread_key = ?", [.text(threadKey)])
        snoozeCopy = nil
    }

    // MARK: Follow-ups

    func save(_ followUp: FollowUp) throws {
        try db.run("""
        INSERT INTO follow_ups (thread_key, due, since) VALUES (?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET due = excluded.due, since = excluded.since
        """, [.text(followUp.threadKey), .double(followUp.due.timeIntervalSince1970), .double(followUp.since.timeIntervalSince1970)])
        followUpCopy = nil
    }

    func followUp(threadKey: String) -> FollowUp? {
        read("read followUp", default: nil) {
            try db.rows("SELECT thread_key, due, since FROM follow_ups WHERE thread_key = ?", [.text(threadKey)]) { row in
                FollowUp(threadKey: row.text(0) ?? "", due: Date(timeIntervalSince1970: row.double(1)), since: Date(timeIntervalSince1970: row.double(2)))
            }.first
        }
    }

    func followUpsThrowing() throws -> [String: FollowUp] {
        try dropCopiesIfChangedElsewhere()
        if let followUpCopy { return followUpCopy }
        let rows = try db.rows("SELECT thread_key, due, since FROM follow_ups") { row in
            FollowUp(threadKey: row.text(0) ?? "", due: Date(timeIntervalSince1970: row.double(1)), since: Date(timeIntervalSince1970: row.double(2)))
        }
        let all = Dictionary(rows.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
        followUpCopy = all
        return all
    }

    /// Thread key to its "Remind me if no reply".
    func followUps() -> [String: FollowUp] {
        read("read followUps", default: [:]) { try followUpsThrowing() }
    }

    func deleteFollowUp(threadKey: String) throws {
        try db.run("DELETE FROM follow_ups WHERE thread_key = ?", [.text(threadKey)])
        followUpCopy = nil
    }

    /// Thread key to the newest message he said needs nothing more ("Anything left?").
    func letGo() -> [String: String] {
        read("read letGo", default: [:]) {
            let rows = try db.rows("SELECT thread_key, message_id FROM let_go") { ($0.text(0) ?? "", $0.text(1) ?? "") }
            return Dictionary(rows, uniquingKeysWith: { _, last in last })
        }
    }

    func setLetGo(threadKey: String, messageID: String?) throws {
        guard let messageID else {
            try db.run("DELETE FROM let_go WHERE thread_key = ?", [.text(threadKey)])
            return
        }
        try db.run("""
        INSERT INTO let_go (thread_key, message_id) VALUES (?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET message_id = excluded.message_id
        """, [.text(threadKey), .text(messageID)])
    }

    /// Persists woken snoozes and clears answered follow-ups in one transaction.
    func recordWakeAndAnswered(woke: [Snooze], answeredFollowUps: [String]) throws {
        guard !woke.isEmpty || !answeredFollowUps.isEmpty else { return }
        try db.transaction {
            for snooze in woke { try save(snooze) }
            for chunk in Self.chunked(answeredFollowUps) {
                let placeholders = Self.placeholders(chunk.count)
                try db.run("DELETE FROM follow_ups WHERE thread_key IN (\(placeholders))", chunk.map(SQLValue.text))
            }
        }
        followUpCopy = nil
    }

    // MARK: Labels

    private func ensureLabelsIndexed() throws {
        guard !labelsReady else { return }
        if try metaThrowing("labels_indexed") == "1" {
            labelsReady = true
            return
        }
        try db.withinTransaction {
            let rows = try db.rows("SELECT key, account_id, json FROM threads") {
                (key: $0.text(0) ?? "", accountID: $0.text(1) ?? "", json: $0.text(2))
            }
            for row in rows {
                guard let thread = decode(MailThread.self, row.json), !thread.labelIDs.isEmpty else { continue }
                let acct = row.accountID.lowercased()
                for labelID in MailLabelSafety.normalizeUserLabelIDs(thread.labelIDs) {
                    try db.run("""
                    INSERT OR IGNORE INTO thread_labels (thread_key, account_id, label_id, is_local_only)
                    VALUES (?, ?, ?, 0)
                    """, [.text(row.key), .text(acct), .text(labelID)])
                }
            }
            try setMeta("labels_indexed", "1")
        }
        dropLabelCounts()
        labelsReady = true
    }

    private func syncRemoteThreadLabels(
        threadKey: String,
        accountID: String,
        remoteIDs: [String],
        localOnlyIDs: Set<String>
    ) throws {
        let acct = accountID.lowercased()
        let desiredRemote = Set(MailLabelSafety.normalizeUserLabelIDs(remoteIDs)).subtracting(localOnlyIDs)
        let currentRemote = Set(try db.rows(
            "SELECT label_id FROM thread_labels WHERE thread_key = ? AND is_local_only = 0",
            [.text(threadKey)]
        ) { $0.text(0) ?? "" })
        guard currentRemote != desiredRemote else { return }
        dropLabelCounts()
        for removed in currentRemote.subtracting(desiredRemote) {
            try db.run(
                "DELETE FROM thread_labels WHERE thread_key = ? AND label_id = ? AND is_local_only = 0",
                [.text(threadKey), .text(removed)]
            )
        }
        for added in desiredRemote.subtracting(currentRemote) {
            try db.run("""
            INSERT INTO thread_labels (thread_key, account_id, label_id, is_local_only)
            VALUES (?, ?, ?, 0)
            ON CONFLICT(thread_key, label_id) DO NOTHING
            """, [.text(threadKey), .text(acct), .text(added)])
        }
    }

    func labelsThrowing(for accountID: String? = nil) throws -> [MailLabel] {
        if let accountID {
            let acct = accountID.lowercased()
            return try db.rows("""
            SELECT id, account_id, name, color_hex, is_local_only, auto_apply, ai_rule
            FROM labels
            WHERE account_id = ?
            ORDER BY name COLLATE NOCASE ASC, id ASC
            """, [.text(acct)]) { row in
                MailLabel(
                    id: row.text(0) ?? "",
                    accountID: row.text(1) ?? acct,
                    name: row.text(2) ?? "",
                    colorHex: row.text(3),
                    kind: .user,
                    isLocalOnly: row.int(4) == 1,
                    autoApply: row.int(5) == 1,
                    aiRule: row.text(6)
                )
            }
        }
        try dropCopiesIfChangedElsewhere()
        if let labelCopy { return labelCopy }
        let all = try db.rows("""
        SELECT id, account_id, name, color_hex, is_local_only, auto_apply, ai_rule
        FROM labels
        ORDER BY name COLLATE NOCASE ASC, account_id ASC, id ASC
        """) { row in
            MailLabel(
                id: row.text(0) ?? "",
                accountID: row.text(1) ?? "",
                name: row.text(2) ?? "",
                colorHex: row.text(3),
                kind: .user,
                isLocalOnly: row.int(4) == 1,
                autoApply: row.int(5) == 1,
                aiRule: row.text(6)
            )
        }
        labelCopy = all
        return all
    }

    func labels(for accountID: String? = nil) -> [MailLabel] {
        read("read labels", default: []) { try labelsThrowing(for: accountID) }
    }

    func replaceRemoteLabels(accountID: String, with remote: [MailLabel], now: Date) throws {
        let acct = accountID.lowercased()
        let timestamp = now.timeIntervalSince1970
        labelCopy = nil
        try db.withinTransaction {
            let existingRows = try db.rows(
                "SELECT id, color_hex, auto_apply, ai_rule FROM labels WHERE account_id = ? AND is_local_only = 0",
                [.text(acct)]
            ) { (id: $0.text(0) ?? "", colorHex: $0.text(1), autoApply: $0.int(2) == 1, aiRule: $0.text(3)) }
            var existingMeta: [String: (colorHex: String?, autoApply: Bool, aiRule: String?)] = [:]
            for row in existingRows where !row.id.isEmpty {
                existingMeta[row.id] = (row.colorHex, row.autoApply, row.aiRule)
            }
            try db.run("DELETE FROM labels WHERE account_id = ? AND is_local_only = 0", [.text(acct)])
            for label in remote {
                guard label.kind == .user, !MailLabelSafety.isSystemLabelID(label.id) else { continue }
                let prev = existingMeta[label.id]
                let colorHex = MailLabel.normalizedHex(label.colorHex) ?? prev?.colorHex
                let autoApply = prev?.autoApply ?? label.autoApply
                let aiRule = prev != nil ? prev!.aiRule : MailLabelAI.validateRule(label.aiRule)
                try db.run("""
                INSERT INTO labels (account_id, id, name, color_hex, is_local_only, auto_apply, ai_rule, updated_at)
                VALUES (?, ?, ?, ?, 0, ?, ?, ?)
                ON CONFLICT(account_id, id) DO UPDATE SET
                    name = excluded.name,
                    color_hex = COALESCE(excluded.color_hex, labels.color_hex),
                    is_local_only = 0,
                    auto_apply = CASE WHEN labels.auto_apply = 1 THEN 1 ELSE excluded.auto_apply END,
                    ai_rule = COALESCE(labels.ai_rule, excluded.ai_rule),
                    updated_at = excluded.updated_at
                """, [.text(acct), .text(label.id), .text(label.name), SQLValue(colorHex),
                      .int(autoApply ? 1 : 0), SQLValue(aiRule), .double(timestamp)])
            }
        }
    }

    func upsertLabel(_ label: MailLabel, now: Date) throws {
        let acct = label.accountID.lowercased()
        let colorHex = MailLabel.normalizedHex(label.colorHex)
        let aiRule = MailLabelAI.validateRule(label.aiRule)
        labelCopy = nil
        try db.run("""
        INSERT INTO labels (account_id, id, name, color_hex, is_local_only, auto_apply, ai_rule, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(account_id, id) DO UPDATE SET
            name = excluded.name,
            color_hex = excluded.color_hex,
            is_local_only = excluded.is_local_only,
            auto_apply = excluded.auto_apply,
            ai_rule = excluded.ai_rule,
            updated_at = excluded.updated_at
        """, [.text(acct), .text(label.id), .text(label.name), SQLValue(colorHex),
              .int(label.isLocalOnly ? 1 : 0), .int(label.autoApply ? 1 : 0), SQLValue(aiRule),
              .double(now.timeIntervalSince1970)])
    }

    func setLabelAIRule(accountID: String, labelID: String, autoApply: Bool, aiRule: String?, now: Date) throws -> MailLabel {
        let acct = accountID.lowercased()
        let trimmedID = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRule = MailLabelAI.validateRule(aiRule)
        labelCopy = nil
        return try db.withinTransaction {
            let existing = try db.rows("""
            SELECT id, account_id, name, color_hex, is_local_only
            FROM labels
            WHERE account_id = ? AND id = ?
            """, [.text(acct), .text(trimmedID)]) { row in
                MailLabel(
                    id: row.text(0) ?? trimmedID,
                    accountID: row.text(1) ?? acct,
                    name: row.text(2) ?? "",
                    colorHex: row.text(3),
                    kind: .user,
                    isLocalOnly: row.int(4) == 1,
                    autoApply: autoApply,
                    aiRule: cleanRule
                )
            }.first
            guard let updated = existing else {
                throw MailError("Label '\(trimmedID)' was not found.")
            }
            try db.run("""
            UPDATE labels
            SET auto_apply = ?, ai_rule = ?, updated_at = ?
            WHERE account_id = ? AND id = ?
            """, [.int(autoApply ? 1 : 0), SQLValue(cleanRule), .double(now.timeIntervalSince1970),
                  .text(acct), .text(trimmedID)])
            return updated
        }
    }

    private static func accountID(fromThreadKey threadKey: String) -> String {
        guard let slash = threadKey.firstIndex(of: "/") else { return "" }
        return String(threadKey[..<slash]).lowercased()
    }

    func dismissLabelSuggestion(threadKey: String, accountID: String? = nil, labelID: String, now: Date) throws {
        let acct = (accountID ?? Self.accountID(fromThreadKey: threadKey)).lowercased()
        try db.run("""
        INSERT INTO dismissed_label_suggestions (thread_key, account_id, label_id, dismissed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(thread_key, label_id) DO UPDATE SET
            account_id = excluded.account_id,
            dismissed_at = excluded.dismissed_at
        """, [.text(threadKey), .text(acct), .text(labelID), .double(now.timeIntervalSince1970)])
    }

    func clearDismissedLabelSuggestion(threadKey: String, labelID: String) throws {
        try db.run(
            "DELETE FROM dismissed_label_suggestions WHERE thread_key = ? AND label_id = ?",
            [.text(threadKey), .text(labelID)]
        )
    }

    func dismissedLabelIDsThrowing(for threadKey: String) throws -> Set<String> {
        let ids = try db.rows(
            "SELECT label_id FROM dismissed_label_suggestions WHERE thread_key = ?",
            [.text(threadKey)]
        ) { $0.text(0) ?? "" }
        return Set(ids.filter { !$0.isEmpty })
    }

    func dismissedLabelIDs(for threadKey: String) -> Set<String> {
        read("read dismissedLabelIDs", default: []) { try dismissedLabelIDsThrowing(for: threadKey) }
    }

    /// Upserts `updated` and, when a provider changed the label's `id`, atomically removes `oldID` from `labels` and
    /// migrates all `thread_labels`, `dismissed_label_suggestions`, and cached `threads.json` references so zero orphaned labels or stale references remain.
    func migrateLabel(accountID: String, oldID: String, to updated: MailLabel, now: Date) throws {
        let acct = accountID.lowercased()
        if oldID == updated.id {
            try upsertLabel(updated, now: now)
            return
        }
        do {
            try db.withinTransaction {
                try ensureLabelsIndexed()
                labelCopy = nil
                dropLabelCounts()
                try db.run("DELETE FROM labels WHERE account_id = ? AND id = ?", [.text(acct), .text(oldID)])
                try upsertLabel(updated, now: now)

                let affected = try db.rows("""
                SELECT tl.thread_key, tl.is_local_only, t.json
                FROM thread_labels tl
                LEFT JOIN threads t ON t.key = tl.thread_key
                WHERE tl.account_id = ? AND tl.label_id = ?
                """, [.text(acct), .text(oldID)]) {
                    (key: $0.text(0) ?? "", isLocalOnly: $0.int(1), json: $0.text(2))
                }
                for row in affected where !row.key.isEmpty {
                    let isLocal: Int64 = updated.isLocalOnly ? 1 : row.isLocalOnly
                    try db.run("""
                    INSERT OR IGNORE INTO thread_labels (thread_key, account_id, label_id, is_local_only)
                    VALUES (?, ?, ?, ?)
                    """, [.text(row.key), .text(acct), .text(updated.id), .int(isLocal)])
                    if var thread = decode(MailThread.self, row.json) {
                        let replaced = thread.labelIDs.map { $0 == oldID ? updated.id : $0 }
                        thread.labelIDs = MailLabelSafety.normalizeUserLabelIDs(replaced)
                        let encoded = try encode(thread)
                        try db.run("UPDATE threads SET json = ? WHERE key = ?", [.text(encoded), .text(row.key)])
                        storedInboxThreads.removeValue(forKey: row.key)
                        forgetCopy(row.key)
                    }
                }
                try db.run(
                    "DELETE FROM thread_labels WHERE account_id = ? AND label_id = ?",
                    [.text(acct), .text(oldID)]
                )
                try db.run("""
                INSERT OR IGNORE INTO dismissed_label_suggestions (thread_key, account_id, label_id, dismissed_at)
                SELECT thread_key, account_id, ?, dismissed_at
                FROM dismissed_label_suggestions
                WHERE account_id = ? AND label_id = ?
                """, [.text(updated.id), .text(acct), .text(oldID)])
                try db.run(
                    "DELETE FROM dismissed_label_suggestions WHERE account_id = ? AND label_id = ?",
                    [.text(acct), .text(oldID)]
                )
            }
        } catch {
            invalidateInMemoryCaches()
            throw error
        }
    }

    func ensureDiscoveredLabels(accountID: String, ids: [String], isLocalOnly: Bool, now: Date) throws {
        let acct = accountID.lowercased()
        let cleanIDs = MailLabelSafety.normalizeUserLabelIDs(ids)
        guard !cleanIDs.isEmpty else { return }
        let localFlag: Int64 = isLocalOnly ? 1 : 0
        labelCopy = nil
        let timestamp = now.timeIntervalSince1970
        try db.withinTransaction {
            for id in cleanIDs {
                try db.run("""
                INSERT OR IGNORE INTO labels (account_id, id, name, color_hex, is_local_only, updated_at)
                VALUES (?, ?, ?, NULL, ?, ?)
                """, [.text(acct), .text(id), .text(id), .int(localFlag), .double(timestamp)])
            }
        }
    }

    func localOnlyLabelIDs(for threadKeys: [String]) throws -> [String: [String]] {
        try ensureLabelsIndexed()
        guard !threadKeys.isEmpty else { return [:] }
        var result: [String: [String]] = [:]
        for chunk in Self.chunked(threadKeys) {
            let placeholders = Self.placeholders(chunk.count)
            let rows = try db.rows("""
            SELECT thread_key, label_id FROM thread_labels
            WHERE is_local_only = 1 AND thread_key IN (\(placeholders))
            """, chunk.map(SQLValue.text)) {
                (key: $0.text(0) ?? "", labelID: $0.text(1) ?? "")
            }
            for row in rows where !row.key.isEmpty && !row.labelID.isEmpty {
                result[row.key, default: []].append(row.labelID)
            }
        }
        return result.mapValues { MailLabelSafety.normalizeUserLabelIDs($0) }
    }

    func setThreadLabels(threadKey: String, accountID: String, labelIDs: [String], localOnlyIDs: Set<String>) throws {
        let acct = accountID.lowercased()
        let normalized = MailLabelSafety.normalizeUserLabelIDs(labelIDs)
        do {
            try db.withinTransaction {
                try ensureLabelsIndexed()
                let existingJSON = try db.rows("SELECT json FROM threads WHERE key = ?", [.text(threadKey)]) { $0.text(0) }.first ?? nil
                guard var thread = decode(MailThread.self, existingJSON) else {
                    throw MailError("That email isn't in the cache any more. Refresh and try again.")
                }
                thread.labelIDs = normalized
                let encoded = try encode(thread)
                try db.run("UPDATE threads SET json = ? WHERE key = ?", [.text(encoded), .text(threadKey)])
                try db.run("DELETE FROM thread_labels WHERE thread_key = ?", [.text(threadKey)])
                for id in normalized {
                    let isLocal: Int64 = localOnlyIDs.contains(id) ? 1 : 0
                    try db.run("""
                    INSERT INTO thread_labels (thread_key, account_id, label_id, is_local_only)
                    VALUES (?, ?, ?, ?)
                    """, [.text(threadKey), .text(acct), .text(id), .int(isLocal)])
                }
                storedInboxThreads.removeValue(forKey: threadKey)
                keepCopy(thread)
                dropLabelCounts()
            }
        } catch {
            invalidateInMemoryCaches()
            throw error
        }
    }

    func threadsWithLabelThrowing(accountID: String, labelID: String, limit: Int) throws -> [MailThread] {
        guard limit > 0 else { return [] }
        try ensureLabelsIndexed()
        let acct = accountID.lowercased()
        let keys = try db.rows("""
        SELECT t.key FROM threads t
        INNER JOIN thread_labels tl ON tl.thread_key = t.key
        WHERE tl.account_id = ? AND tl.label_id = ?
        ORDER BY t.last_date DESC
        LIMIT ?
        """, [.text(acct), .text(labelID), .int(Int64(limit))]) { $0.text(0) ?? "" }
        return try loadThreadsInOrder(keys)
    }

    func labelCountsThrowing() throws -> [String: Int] {
        try ensureLabelsIndexed()
        try dropCopiesIfChangedElsewhere()
        if let labelCountCopy { return labelCountCopy }
        let counts = try countLabels(where: "1")
        labelCountCopy = counts
        return counts
    }

    func labelUnreadCountsThrowing() throws -> [String: Int] {
        try ensureLabelsIndexed()
        try dropCopiesIfChangedElsewhere()
        if let labelUnreadCopy { return labelUnreadCopy }
        let counts = try countLabels(where: Self.unreadCondition)
        labelUnreadCopy = counts
        return counts
    }

    /// Kept threads per label, by `MailLabel.key`, among those `condition` (on the thread) is true for.
    private func countLabels(where condition: String) throws -> [String: Int] {
        let rows = try db.rows("""
        SELECT tl.account_id, tl.label_id, COUNT(*)
        FROM thread_labels tl
        INNER JOIN threads ON threads.key = tl.thread_key
        WHERE \(condition)
        GROUP BY tl.account_id, tl.label_id
        """) {
            (accountID: $0.text(0) ?? "", labelID: $0.text(1) ?? "", count: Int($0.int(2)))
        }
        var result: [String: Int] = [:]
        result.reserveCapacity(rows.count)
        for row in rows where row.count > 0 { result["\(row.accountID)/\(row.labelID)"] = row.count }
        return result
    }

    // MARK: Sender rules

    func senderRulesThrowing() throws -> [String: SenderRule] {
        try dropCopiesIfChangedElsewhere()
        if let ruleCopy { return ruleCopy }
        let rules = decode([String: SenderRule].self, try metaThrowing("sender_rules")) ?? [:]
        ruleCopy = rules
        return rules
    }

    /// Lowercased address to the user's rule for it.
    func senderRules() -> [String: SenderRule] {
        read("read senderRules", default: [:]) { try senderRulesThrowing() }
    }

    func setSenderRule(_ rule: SenderRule?, for address: String) throws {
        var rules = try senderRulesThrowing()
        rules[address.lowercased()] = rule
        ruleCopy = nil
        try setMeta("sender_rules", rules.isEmpty ? nil : encode(rules))
    }

    // MARK: Meta

    func metaThrowing(_ key: String) throws -> String? {
        try db.rows("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) }.first ?? nil
    }

    func meta(_ key: String) -> String? {
        read("read meta \(key)", default: nil) { try metaThrowing(key) }
    }

    func setMeta(_ key: String, _ value: String?) throws {
        if let value {
            try db.run("INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                       [.text(key), .text(value)])
        } else {
            try db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    func loadSyncMeta() -> SyncMeta {
        var result = SyncMeta()
        if let raw = meta("last_sync"), let seconds = Double(raw) { result.lastSync = Date(timeIntervalSince1970: seconds) }
        if let raw = meta("account_errors"), let errors = try? decoder.decode([String: String].self, from: Data(raw.utf8)) {
            result.accountErrors = errors
        }
        if let raw = meta("engine"), let status = EngineStatusCoding.decode(raw) { result.engine = status }
        return result
    }

    func saveSyncMeta(_ meta: SyncMeta) throws {
        try db.transaction {
            try setMeta("last_sync", meta.lastSync.map { String($0.timeIntervalSince1970) })
            let errors = try encoder.encode(meta.accountErrors)
            try setMeta("account_errors", String(decoding: errors, as: UTF8.self))
            try setMeta("engine", EngineStatusCoding.encode(meta.engine))
        }
    }
}

/// `EngineStatus` is not Codable; this keeps it in one meta string.
enum EngineStatusCoding {
    private struct Stored: Codable { var state: String; var detail: String? }

    static func encode(_ status: EngineStatus) -> String {
        let stored: Stored
        switch status {
        case .ready: stored = Stored(state: "ready")
        case .signedOut(let fix): stored = Stored(state: "signedOut", detail: fix)
        case .missing: stored = Stored(state: "missing")
        case .failing(let message): stored = Stored(state: "failing", detail: message)
        }
        return (try? JSONEncoder().encode(stored)).map { String(decoding: $0, as: UTF8.self) } ?? "{\"state\":\"ready\"}"
    }

    static func decode(_ raw: String) -> EngineStatus? {
        guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(raw.utf8)) else { return nil }
        switch stored.state {
        case "ready": return .ready
        case "signedOut": return .signedOut(fix: stored.detail ?? "claude auth login")
        case "missing": return .missing
        case "failing": return .failing(message: stored.detail ?? "Claude is not working.")
        default: return nil
        }
    }
}
