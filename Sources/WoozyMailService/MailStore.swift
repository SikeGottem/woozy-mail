// The local SQLite cache behind the inbox: threads, Claude's briefs, thread-to-task links, snoozes, follow-up reminders and sync facts, stored as versioned JSON blobs.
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

    private let db: SQLiteConnection
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Each blob carries the layout version it was written with; a blob from another version is skipped, never guessed at.
    private struct Envelope<Value: Codable>: Codable {
        var v: Int
        var value: Value
    }

    init(path: String) throws {
        db = try SQLiteConnection(path: path)
        try migrate()
    }

    private func migrate() throws {
        try db.transaction {
            try db.execute("""
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS threads (
                key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1);
            CREATE INDEX IF NOT EXISTS threads_inbox ON threads (in_inbox, last_date DESC);
            CREATE TABLE IF NOT EXISTS briefs (
                thread_key TEXT PRIMARY KEY, message_id TEXT NOT NULL, json TEXT NOT NULL, generated_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS task_links (thread_key TEXT PRIMARY KEY, task_id INTEGER NOT NULL, json TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS event_links (thread_key TEXT PRIMARY KEY, json TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS html_bodies (
                thread_key TEXT NOT NULL, message_id TEXT NOT NULL, account_id TEXT NOT NULL, html TEXT NOT NULL,
                PRIMARY KEY (thread_key, message_id));
            CREATE TABLE IF NOT EXISTS snoozes (
                thread_key TEXT PRIMARY KEY, until REAL NOT NULL, snoozed_at REAL NOT NULL, woke INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS follow_ups (thread_key TEXT PRIMARY KEY, due REAL NOT NULL, since REAL NOT NULL);
            """)
            // Threads first seen in a search (or the Sent list) are kept to open and answer, but they never left the inbox, so the
            // Archived list leaves them out. Added to caches made before search existed.
            let columns = try db.rows("PRAGMA table_info(threads)") { $0.text(1) ?? "" }
            if !columns.contains("searched") {
                try db.execute("ALTER TABLE threads ADD COLUMN searched INTEGER NOT NULL DEFAULT 0")
            }
            if meta("schema_version") == nil {
                try setMeta("schema_version", String(Self.schemaVersion))
            }
        }
    }

    // MARK: Encoding

    private func encode<Value: Codable>(_ value: Value) throws -> String {
        let data = try encoder.encode(Envelope(v: Self.schemaVersion, value: value))
        return String(decoding: data, as: UTF8.self)
    }

    private func decode<Value: Codable>(_ type: Value.Type, _ json: String?) -> Value? {
        guard let json, let envelope = try? decoder.decode(Envelope<Value>.self, from: Data(json.utf8)),
              envelope.v == Self.schemaVersion else { return nil }
        return envelope.value
    }

    // MARK: Threads

    /// `fromSearch` marks a thread this cache has not seen before as found by a search, so it stays out of the Archived list
    /// until it is seen in the inbox.
    func upsert(_ thread: MailThread, inInbox: Bool, fromSearch: Bool = false) throws {
        // Original HTML goes to its own table; the thread row, and every snapshot built from it, carries text only.
        var thread = thread
        for index in thread.messages.indices {
            guard let html = thread.messages[index].bodyHTML else { continue }
            try db.run("""
            INSERT INTO html_bodies (thread_key, message_id, account_id, html) VALUES (?, ?, ?, ?)
            ON CONFLICT(thread_key, message_id) DO UPDATE SET html = excluded.html
            """, [.text(thread.key), .text(thread.messages[index].id), .text(thread.accountID), .text(html)])
            thread.messages[index].bodyHTML = nil
        }
        try db.run("""
        INSERT INTO threads (key, account_id, json, last_date, in_inbox, searched) VALUES (?, ?, ?, ?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET account_id = excluded.account_id, json = excluded.json,
            last_date = excluded.last_date,
            in_inbox = CASE WHEN excluded.in_inbox = 0 AND threads.in_inbox = 2 THEN 2 ELSE excluded.in_inbox END,
            searched = CASE WHEN excluded.in_inbox = 1 THEN 0 ELSE threads.searched END
        """, [.text(thread.key), .text(thread.accountID), .text(try encode(thread)),
              .double(thread.lastDate.timeIntervalSince1970), .int(inInbox ? 1 : 0), .int(fromSearch && !inInbox ? 1 : 0)])
    }

    /// Writes one account's fresh inbox and marks the account's other threads as having left it. Rows are kept.
    /// Keys in `protecting` were changed by the user after this fetch began, so the fetch is older than they are: left as they are.
    ///
    /// `in_inbox` has three values. 1 is in the inbox. 0 has left it (archived). 2 is not known: the fetch only reads the newest
    /// so many threads, and when it came back full (`windowFull`) an inbox thread older than the oldest one fetched was simply
    /// not asked about. Such a thread is not shown as inbox mail and is not passed off as archived either.
    func replaceInbox(accountID: String, with threads: [MailThread], protecting: Set<String> = [], windowFull: Bool = false) throws {
        try db.transaction {
            let kept = try protecting.compactMap { key -> (String, Int64)? in
                try db.rows("SELECT in_inbox FROM threads WHERE key = ?", [.text(key)]) { $0.int(0) }.first.map { (key, $0) }
            }
            if windowFull, let oldest = threads.map(\.lastDate).min() {
                try db.run("""
                UPDATE threads SET in_inbox = CASE WHEN in_inbox IN (1, 2) AND last_date < ? THEN 2 ELSE 0 END WHERE account_id = ?
                """, [.double(oldest.timeIntervalSince1970), .text(accountID)])
            } else {
                // The whole inbox was read, so anything not in it has left.
                try db.run("UPDATE threads SET in_inbox = 0 WHERE account_id = ?", [.text(accountID)])
            }
            for thread in threads where !protecting.contains(thread.key) { try upsert(thread, inInbox: true) }
            for (key, flag) in kept { try db.run("UPDATE threads SET in_inbox = ? WHERE key = ?", [.int(flag), .text(key)]) }
            // HTML is only kept for mail not known to have left the inbox.
            try db.run("DELETE FROM html_bodies WHERE account_id = ? AND thread_key NOT IN (SELECT key FROM threads WHERE in_inbox >= 1)", [.text(accountID)])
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
            try db.run("DELETE FROM html_bodies WHERE account_id = ?", [.text(accountID)])
            try db.run("DELETE FROM threads WHERE account_id = ?", [.text(accountID)])
        }
    }

    func thread(key: String) -> MailThread? {
        let json = try? db.rows("SELECT json FROM threads WHERE key = ?", [.text(key)]) { $0.text(0) }.first ?? nil
        return decode(MailThread.self, json)
    }

    func bodyHTML(threadKey: String, messageID: String) -> String? {
        (try? db.rows("SELECT html FROM html_bodies WHERE thread_key = ? AND message_id = ?", [.text(threadKey), .text(messageID)]) { $0.text(0) })?.first ?? nil
    }

    func isInInbox(key: String) -> Bool {
        ((try? db.rows("SELECT in_inbox FROM threads WHERE key = ?", [.text(key)]) { $0.int(0) })?.first ?? 0) == 1
    }

    /// True for a thread in the inbox or one older than the fetch reaches: anything not known to have left it.
    func hasNotLeftInbox(key: String) -> Bool {
        ((try? db.rows("SELECT in_inbox FROM threads WHERE key = ?", [.text(key)]) { $0.int(0) })?.first ?? 0) >= 1
    }

    func setInInbox(key: String, _ inInbox: Bool) throws {
        try db.run("UPDATE threads SET in_inbox = ? WHERE key = ?", [.int(inInbox ? 1 : 0), .text(key)])
    }

    /// In-inbox threads, newest first. `withOlder` adds the threads with these keys that are older than the fetch reaches
    /// (see `replaceInbox`): a snoozed thread stays findable so it can wake, however much mail has come since.
    func inboxThreads(withOlder keys: Set<String> = []) -> [MailThread] {
        let rows = (try? db.rows("SELECT json FROM threads WHERE in_inbox = 1 ORDER BY last_date DESC") { $0.text(0) }) ?? []
        var threads = rows.compactMap { decode(MailThread.self, $0) }
        guard !keys.isEmpty else { return threads }
        for key in keys.sorted() {
            let older = (try? db.rows("SELECT json FROM threads WHERE key = ? AND in_inbox = 2", [.text(key)]) { $0.text(0) }) ?? []
            threads += older.compactMap { decode(MailThread.self, $0) }
        }
        return threads
    }

    /// How many inbox threads are older than the fetch reaches, so the list can say they exist.
    func olderInboxCount() -> Int {
        Int(((try? db.rows("SELECT COUNT(*) FROM threads WHERE in_inbox = 2") { $0.int(0) })?.first ?? 0))
    }

    /// Threads that have left the inbox and are still kept, newest first.
    func archivedThreads(limit: Int) -> [MailThread] {
        let rows = (try? db.rows("SELECT json FROM threads WHERE in_inbox = 0 AND searched = 0 ORDER BY last_date DESC LIMIT ?", [.int(Int64(limit))]) { $0.text(0) }) ?? []
        return rows.compactMap { decode(MailThread.self, $0) }
    }

    /// Every kept thread, newest first, for finding people the user has had mail from.
    func recentThreads(limit: Int) -> [MailThread] {
        let rows = (try? db.rows("SELECT json FROM threads ORDER BY last_date DESC LIMIT ?", [.int(Int64(limit))]) { $0.text(0) }) ?? []
        return rows.compactMap { decode(MailThread.self, $0) }
    }

    /// Kept threads whose stored text holds every one of `terms`, newest first, with whether each is in the inbox. Reads only.
    /// A coarse first pass: the LIKE runs over the stored JSON (field names and all), so callers check each thread properly after.
    /// `since` leaves out threads whose newest message is older.
    func candidateThreads(containing terms: [String], since: Date?, limit: Int) -> [(thread: MailThread, inInbox: Bool?)] {
        var sql = "SELECT json, in_inbox FROM threads WHERE 1"
        var values: [SQLValue] = []
        for term in terms {
            var escaped = term.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            // A vowel stands for any one character, so "cafe" still finds "café"; the consonants keep the pass narrow.
            escaped = String(escaped.map { "aeiouyAEIOUY".contains($0) ? "_" : $0 })
            sql += " AND json LIKE ? ESCAPE '\\'"
            values.append(.text("%\(escaped)%"))
        }
        if let since {
            sql += " AND last_date >= ?"
            values.append(.double(since.timeIntervalSince1970))
        }
        sql += " ORDER BY last_date DESC LIMIT ?"
        values.append(.int(Int64(limit)))
        let rows = (try? db.rows(sql, values) { ($0.text(0), $0.int(1)) }) ?? []
        // 2 is a thread older than the fetch reaches: whether it is still in the inbox is not known.
        return rows.compactMap { json, inInbox in decode(MailThread.self, json).map { ($0, inInbox == 2 ? nil : inInbox == 1) } }
    }

    // MARK: Briefs

    func save(_ brief: Brief) throws {
        try db.run("""
        INSERT INTO briefs (thread_key, message_id, json, generated_at) VALUES (?, ?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET message_id = excluded.message_id, json = excluded.json, generated_at = excluded.generated_at
        """, [.text(brief.threadKey), .text(brief.messageID), .text(try encode(brief)), .double(brief.generatedAt.timeIntervalSince1970)])
    }

    func brief(threadKey: String) -> Brief? {
        let json = try? db.rows("SELECT json FROM briefs WHERE thread_key = ?", [.text(threadKey)]) { $0.text(0) }.first ?? nil
        return decode(Brief.self, json)
    }

    /// Thread key to the message id its stored brief was written for.
    func briefedMessageIDs() -> [String: String] {
        let pairs = (try? db.rows("SELECT thread_key, message_id FROM briefs") { ($0.text(0) ?? "", $0.text(1) ?? "") }) ?? []
        return Dictionary(pairs, uniquingKeysWith: { _, last in last })
    }

    func allBriefs() -> [String: Brief] {
        let rows = (try? db.rows("SELECT json FROM briefs") { $0.text(0) }) ?? []
        let briefs = rows.compactMap { decode(Brief.self, $0) }
        return Dictionary(briefs.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    // MARK: Task links

    func save(_ link: TaskLink) throws {
        try db.run("""
        INSERT INTO task_links (thread_key, task_id, json) VALUES (?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET task_id = excluded.task_id, json = excluded.json
        """, [.text(link.threadKey), .int(Int64(link.taskID)), .text(try encode(link))])
    }

    func link(threadKey: String) -> TaskLink? {
        let json = try? db.rows("SELECT json FROM task_links WHERE thread_key = ?", [.text(threadKey)]) { $0.text(0) }.first ?? nil
        return decode(TaskLink.self, json)
    }

    func allLinks() -> [String: TaskLink] {
        let rows = (try? db.rows("SELECT json FROM task_links") { $0.text(0) }) ?? []
        let links = rows.compactMap { decode(TaskLink.self, $0) }
        return Dictionary(links.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    func deleteLink(threadKey: String) throws {
        try db.run("DELETE FROM task_links WHERE thread_key = ?", [.text(threadKey)])
    }

    // MARK: Event links

    func save(_ link: EventLink) throws {
        try db.run("""
        INSERT INTO event_links (thread_key, json) VALUES (?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET json = excluded.json
        """, [.text(link.threadKey), .text(try encode(link))])
    }

    func eventLink(threadKey: String) -> EventLink? {
        let json = try? db.rows("SELECT json FROM event_links WHERE thread_key = ?", [.text(threadKey)]) { $0.text(0) }.first ?? nil
        return decode(EventLink.self, json)
    }

    func allEventLinks() -> [String: EventLink] {
        let rows = (try? db.rows("SELECT json FROM event_links") { $0.text(0) }) ?? []
        let links = rows.compactMap { decode(EventLink.self, $0) }
        return Dictionary(links.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    func deleteEventLink(threadKey: String) throws {
        try db.run("DELETE FROM event_links WHERE thread_key = ?", [.text(threadKey)])
    }

    // MARK: Snoozes

    func save(_ snooze: Snooze) throws {
        try db.run("""
        INSERT INTO snoozes (thread_key, until, snoozed_at, woke) VALUES (?, ?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET until = excluded.until, snoozed_at = excluded.snoozed_at, woke = excluded.woke
        """, [.text(snooze.threadKey), .double(snooze.until.timeIntervalSince1970), .double(snooze.snoozedAt.timeIntervalSince1970),
              .int(snooze.woke ? 1 : 0)])
    }

    /// Thread key to its snooze.
    func snoozes() -> [String: Snooze] {
        let rows = (try? db.rows("SELECT thread_key, until, snoozed_at, woke FROM snoozes") { row in
            Snooze(threadKey: row.text(0) ?? "", until: Date(timeIntervalSince1970: row.double(1)),
                   snoozedAt: Date(timeIntervalSince1970: row.double(2)), woke: row.int(3) == 1)
        }) ?? []
        return Dictionary(rows.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    func deleteSnooze(threadKey: String) throws {
        try db.run("DELETE FROM snoozes WHERE thread_key = ?", [.text(threadKey)])
    }

    // MARK: Follow-ups

    func save(_ followUp: FollowUp) throws {
        try db.run("""
        INSERT INTO follow_ups (thread_key, due, since) VALUES (?, ?, ?)
        ON CONFLICT(thread_key) DO UPDATE SET due = excluded.due, since = excluded.since
        """, [.text(followUp.threadKey), .double(followUp.due.timeIntervalSince1970), .double(followUp.since.timeIntervalSince1970)])
    }

    /// Thread key to its "Remind me if no reply".
    func followUps() -> [String: FollowUp] {
        let rows = (try? db.rows("SELECT thread_key, due, since FROM follow_ups") { row in
            FollowUp(threadKey: row.text(0) ?? "", due: Date(timeIntervalSince1970: row.double(1)), since: Date(timeIntervalSince1970: row.double(2)))
        }) ?? []
        return Dictionary(rows.map { ($0.threadKey, $0) }, uniquingKeysWith: { _, last in last })
    }

    func deleteFollowUp(threadKey: String) throws {
        try db.run("DELETE FROM follow_ups WHERE thread_key = ?", [.text(threadKey)])
    }

    // MARK: Sender rules

    /// Lowercased address to the user's rule for it.
    func senderRules() -> [String: SenderRule] {
        decode([String: SenderRule].self, meta("sender_rules")) ?? [:]
    }

    func setSenderRule(_ rule: SenderRule?, for address: String) throws {
        var rules = senderRules()
        rules[address.lowercased()] = rule
        try setMeta("sender_rules", rules.isEmpty ? nil : encode(rules))
    }

    // MARK: Meta

    func meta(_ key: String) -> String? {
        (try? db.rows("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) })?.first ?? nil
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
