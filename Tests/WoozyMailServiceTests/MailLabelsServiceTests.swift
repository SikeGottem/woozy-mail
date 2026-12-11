// Tests for MailStore labels/thread_labels schema migration, local-only sync preservation, optimistic LiveMailService updates, and rollback.
import Foundation
import Testing
import WoozyMailCore
@testable import WoozyMailService

/// Label-capable fake provider with independent gating and failure hooks for sync, label fetches, and label mutations.
private actor LabelFakeProvider: MailProvider {
    nonisolated let account: MailAccount
    nonisolated let labelSyncMode: MailLabelSyncMode

    var inbox: [MailThread]
    var remoteLabels: [MailLabel]
    var fetchLabelsError: Error?
    var modifyLabelsError: Error?
    var searchResults: [MailThread] = []
    var searchError: Error?
    var nextCreatedID = 1

    private(set) var calls: [String] = []
    private(set) var modifyCalls: [(threadID: String, add: [String], remove: [String])] = []
    private(set) var searchQueries: [String] = []

    var fetchInboxGated = false
    private var fetchInboxWaiters: [CheckedContinuation<Void, Never>] = []
    var fetchInboxWaiting: Int { fetchInboxWaiters.count }

    var modifyLabelsGated = false
    private var modifyLabelsWaiters: [CheckedContinuation<Void, Never>] = []
    var modifyLabelsWaiting: Int { modifyLabelsWaiters.count }

    init(
        _ account: MailAccount,
        labelSyncMode: MailLabelSyncMode = .remote,
        inbox: [MailThread] = [],
        labels: [MailLabel] = []
    ) {
        self.account = account
        self.labelSyncMode = labelSyncMode
        self.inbox = inbox
        self.remoteLabels = labels
    }

    func setInbox(_ threads: [MailThread]) { inbox = threads }
    func setRemoteLabels(_ labels: [MailLabel]) { remoteLabels = labels }
    func setFetchLabelsError(_ error: Error?) { fetchLabelsError = error }
    func setModifyLabelsError(_ error: Error?) { modifyLabelsError = error }
    func setSearchResults(_ threads: [MailThread]) { searchResults = threads }
    func setSearchError(_ error: Error?) { searchError = error }
    func setFetchInboxGated(_ gated: Bool) { fetchInboxGated = gated }
    func setModifyLabelsGated(_ gated: Bool) { modifyLabelsGated = gated }

    func releaseFetchInbox() {
        let waiters = fetchInboxWaiters
        fetchInboxWaiters = []
        waiters.forEach { $0.resume() }
    }

    func releaseModifyLabels() {
        let waiters = modifyLabelsWaiters
        modifyLabelsWaiters = []
        waiters.forEach { $0.resume() }
    }

    func fetchInbox(limit: Int) async throws -> [MailThread] {
        calls.append("fetchInbox:\(limit)")
        let snapshot = Array(inbox.prefix(limit))
        if fetchInboxGated {
            await withCheckedContinuation { fetchInboxWaiters.append($0) }
        }
        return snapshot
    }

    func fetchThread(id: String) async throws -> MailThread {
        calls.append("fetchThread:\(id)")
        guard let found = inbox.first(where: { $0.id == id }) else { throw MailError("No such thread") }
        return found
    }

    func sendReply(threadID: String, body: String, replyAll: Bool, attachments: [URL], answering: String?) async throws -> String {
        calls.append("sendReply:\(threadID)")
        return "sent-1"
    }

    func sendNew(to: [String], cc: [String], bcc: [String], subject: String, body: String, attachments: [URL]) async throws -> String {
        calls.append("sendNew")
        return "new-1"
    }

    func archive(threadID: String) async throws { calls.append("archive:\(threadID)") }
    func unarchive(threadID: String) async throws { calls.append("unarchive:\(threadID)") }
    func markRead(threadID: String) async throws { calls.append("markRead:\(threadID)") }
    func markUnread(threadID: String) async throws { calls.append("markUnread:\(threadID)") }
    func setStarred(threadID: String, _ on: Bool) async throws { calls.append("setStarred:\(threadID):\(on)") }

    func search(_ query: String, limit: Int) async throws -> [MailThread] {
        calls.append("search:\(query)")
        searchQueries.append(query)
        if let searchError { throw searchError }
        return Array(searchResults.prefix(limit))
    }

    func attachment(messageID: String, attachmentID: String, name: String) async throws -> URL {
        throw MailError("Not implemented in test fake")
    }

    func fetchLabels() async throws -> [MailLabel] {
        calls.append("fetchLabels")
        if let fetchLabelsError { throw fetchLabelsError }
        return remoteLabels
    }

    func createLabel(name: String, colorHex: String?) async throws -> MailLabel {
        calls.append("createLabel:\(name)")
        let clean = try MailLabelSafety.validateLabelName(name)
        let id = labelSyncMode == .localOnly ? "$woozy_local_\(nextCreatedID)" : "Label_\(nextCreatedID)"
        nextCreatedID += 1
        let created = MailLabel(
            id: id,
            accountID: account.id,
            name: clean,
            colorHex: colorHex,
            kind: .user,
            isLocalOnly: labelSyncMode == .localOnly
        )
        if !created.isLocalOnly { remoteLabels.append(created) }
        return created
    }

    func updateLabel(id: String, name: String, colorHex: String?) async throws -> MailLabel {
        calls.append("updateLabel:\(id):\(name)")
        let clean = try MailLabelSafety.validateLabelName(name)
        let updated = MailLabel(id: id, accountID: account.id, name: clean, colorHex: colorHex, kind: .user, isLocalOnly: false)
        if let idx = remoteLabels.firstIndex(where: { $0.id == id }) {
            remoteLabels[idx] = updated
        }
        return updated
    }

    func modifyLabels(threadID: String, add: [String], remove: [String]) async throws {
        try MailLabelSafety.validateMutation(add: add, remove: remove)
        calls.append("modifyLabels:\(threadID)")
        modifyCalls.append((threadID, add, remove))
        if modifyLabelsGated {
            await withCheckedContinuation { modifyLabelsWaiters.append($0) }
        }
        if let modifyLabelsError { throw modifyLabelsError }
    }
}

private func labelledThread(
    _ id: String,
    account: MailAccount = personal,
    body: String = "Quarterly report attached.",
    at minutes: Double = 10,
    unread: Bool = true,
    starred: Bool = false,
    labelIDs: [String] = []
) -> MailThread {
    MailThread(
        id: id,
        accountID: account.id,
        subject: "Subject \(id)",
        messages: [message("\(id)-1", thread: id, at: minutes, body: body)],
        isUnread: unread,
        isBulk: false,
        isStarred: starred,
        labelIDs: labelIDs
    )
}

@Suite("Email Labelling Service & Store")
struct MailLabelsServiceTests {

    @Test("Schema migration on pre-existing v1 mail.db preserves existing data and lazily backfills thread_labels")
    func migratesLegacyV1DatabaseCleanly() throws {
        let url = tempStore()
        // Create a pre-labelling v1 SQLite database without `labels` or `thread_labels` tables.
        do {
            let db = try SQLiteConnection(url: url)
            try db.transaction {
                try db.execute("""
                CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE threads (
                    key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                    last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1, searched INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE briefs (
                    thread_key TEXT PRIMARY KEY, message_id TEXT NOT NULL, json TEXT NOT NULL, generated_at REAL NOT NULL);
                CREATE TABLE task_links (thread_key TEXT PRIMARY KEY, task_id INTEGER NOT NULL, json TEXT NOT NULL);
                CREATE TABLE event_links (thread_key TEXT PRIMARY KEY, json TEXT NOT NULL);
                CREATE TABLE html_bodies (
                    thread_key TEXT NOT NULL, message_id TEXT NOT NULL, account_id TEXT NOT NULL, html TEXT NOT NULL,
                    PRIMARY KEY (thread_key, message_id));
                CREATE TABLE snoozes (
                    thread_key TEXT PRIMARY KEY, until REAL NOT NULL, snoozed_at REAL NOT NULL, woke INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE follow_ups (thread_key TEXT PRIMARY KEY, due REAL NOT NULL, since REAL NOT NULL);
                CREATE TABLE contacts (
                    account_id TEXT NOT NULL, email TEXT NOT NULL, name TEXT, raw_email TEXT NOT NULL,
                    last_date REAL NOT NULL, is_bulk INTEGER NOT NULL DEFAULT 0, has_incoming INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY (account_id, email));
                CREATE TABLE sent_habits (
                    account_id TEXT NOT NULL, recipient TEXT NOT NULL, greeting TEXT, sign_off TEXT, message_date REAL NOT NULL,
                    PRIMARY KEY (account_id, recipient));
                """)
                try db.run("INSERT INTO meta (key, value) VALUES ('schema_version', '1')")
                try db.run("INSERT INTO meta (key, value) VALUES ('fts_indexed', '1')")
                try db.run("INSERT INTO meta (key, value) VALUES ('contacts_indexed', '1')")

                // Pre-labelling JSON payload with no `labelIDs` field at all.
                let legacyJSON = """
                {"v":1,"value":{"id":"legacy","accountID":"\(personal.id)","subject":"Old email","messages":[{"id":"m1","threadID":"legacy","from":{"email":"nadia@example.com"},"to":[],"cc":[],"subject":"Old email","date":\(base.timeIntervalSince1970),"bodyText":"Hello","snippet":"Hello","isFromMe":false}],"isUnread":true,"isBulk":false}}
                """
                try db.run(
                    "INSERT INTO threads (key, account_id, json, last_date, in_inbox, searched) VALUES (?, ?, ?, ?, 1, 0)",
                    [.text("\(personal.id)/legacy"), .text(personal.id), .text(legacyJSON), .double(base.timeIntervalSince1970)]
                )

                // A second row whose JSON already carried a user labelID, testing lazy backfill into `thread_labels`.
                let withLabelJSON = """
                {"v":1,"value":{"id":"tagged","accountID":"\(personal.id)","subject":"Tagged","messages":[{"id":"m2","threadID":"tagged","from":{"email":"nadia@example.com"},"to":[],"cc":[],"subject":"Tagged","date":\(base.timeIntervalSince1970 + 60),"bodyText":"Hi","snippet":"Hi","isFromMe":false}],"isUnread":true,"isBulk":false,"labelIDs":["Label_1"]}}
                """
                try db.run(
                    "INSERT INTO threads (key, account_id, json, last_date, in_inbox, searched) VALUES (?, ?, ?, ?, 1, 0)",
                    [.text("\(personal.id)/tagged"), .text(personal.id), .text(withLabelJSON), .double(base.timeIntervalSince1970 + 60)]
                )

                // Preserve an existing snooze across migration.
                try db.run(
                    "INSERT INTO snoozes (thread_key, until, snoozed_at, woke) VALUES (?, ?, ?, 0)",
                    [.text("\(personal.id)/legacy"), .double(base.timeIntervalSince1970 + 3600), .double(base.timeIntervalSince1970)]
                )
            }
        }

        // Opening through MailStore must migrate additively without touching existing rows.
        let store = try MailStore(url: url)
        let legacy = try #require(store.thread(key: "\(personal.id)/legacy"))
        #expect(legacy.labelIDs.isEmpty)
        #expect(store.snooze(threadKey: "\(personal.id)/legacy") != nil)

        // Before first label read, `labels_indexed` is still nil (lazy backfill).
        #expect(store.meta("labels_indexed") == nil)

        // First label read triggers lazy backfill and marks `labels_indexed = 1`.
        let counts = try store.labelCountsThrowing()
        let unreadCounts = try store.labelUnreadCountsThrowing()
        #expect(store.meta("labels_indexed") == "1")
        #expect(counts["\(personal.id)/Label_1"] == 1)
        #expect(unreadCounts["\(personal.id)/Label_1"] == 1)
        let matches = try store.threadsWithLabelThrowing(accountID: personal.id, labelID: "Label_1", limit: 20)
        #expect(matches.map(\.id) == ["tagged"])
    }

    @Test("replaceInbox and upsertPreservingInbox preserve local-only labels and invalidate write-skip cache on label changes")
    func preservesLocalOnlyLabelsAcrossSyncs() throws {
        let store = try MailStore(url: tempStore())
        let remoteLabel1 = MailLabel(id: "Label_1", accountID: personal.id, name: "Clients", colorHex: "#4986e7", isLocalOnly: false)
        let localLabel = MailLabel(id: "$woozy_local", accountID: personal.id, name: "Local Pin", colorHex: "#16a766", isLocalOnly: true)
        try store.upsertLabel(remoteLabel1, now: base)
        try store.upsertLabel(localLabel, now: base)

        let initial = labelledThread("t1", at: 10, unread: true, labelIDs: ["Label_1"])
        try store.replaceInbox(accountID: personal.id, with: [initial])

        // Apply local-only label alongside remote Label_1.
        try store.setThreadLabels(
            threadKey: initial.key,
            accountID: personal.id,
            labelIDs: ["Label_1", "$woozy_local"],
            localOnlyIDs: ["$woozy_local"]
        )
        #expect(store.thread(key: initial.key)?.labelIDs == ["$woozy_local", "Label_1"])

        // Remote sync arrives with Label_2 (and knows nothing about `$woozy_local`).
        let synced1 = labelledThread("t1", at: 10, unread: true, labelIDs: ["Label_2"])
        try store.replaceInbox(accountID: personal.id, with: [synced1])
        let afterSync1 = try #require(store.thread(key: initial.key))
        #expect(afterSync1.labelIDs == ["$woozy_local", "Label_2"])
        #expect(try store.localOnlyLabelIDs(for: [initial.key])[initial.key] == ["$woozy_local"])
        let counts1 = try store.labelCountsThrowing()
        #expect(counts1["\(personal.id)/Label_1"] == nil)
        #expect(counts1["\(personal.id)/Label_2"] == 1)
        #expect(counts1["\(personal.id)/$woozy_local"] == 1)

        // Second sync changes ONLY `labelIDs` (Label_2 -> Label_3): write-skip cache must NOT drop it.
        let synced2 = labelledThread("t1", at: 10, unread: true, labelIDs: ["Label_3"])
        try store.replaceInbox(accountID: personal.id, with: [synced2])
        #expect(store.thread(key: initial.key)?.labelIDs == ["$woozy_local", "Label_3"])
        #expect(try store.labelCountsThrowing()["\(personal.id)/Label_3"] == 1)
        #expect(try store.labelCountsThrowing()["\(personal.id)/Label_2"] == nil)

        // upsertPreservingInbox (e.g. from search) must also keep `$woozy_local` intact while applying remote labels.
        let fromSearch = labelledThread("t1", at: 10, unread: true, labelIDs: ["Label_4"])
        let merged = try store.upsertPreservingInbox(fromSearch, defaultInInbox: false, fromSearch: true)
        #expect(merged.labelIDs == ["$woozy_local", "Label_4"])
        #expect(store.thread(key: initial.key)?.labelIDs == ["$woozy_local", "Label_4"])

        // replaceRemoteLabels preserves local-only labels and keeps user-chosen color when remote omits colorHex.
        let remoteNoColor = MailLabel(id: "Label_1", accountID: personal.id, name: "Clients Renamed", colorHex: nil, isLocalOnly: false)
        try store.replaceRemoteLabels(accountID: personal.id, with: [remoteNoColor], now: base.addingTimeInterval(60))
        let storedLabels = try store.labelsThrowing(for: personal.id)
        #expect(storedLabels.count == 2)
        let preservedRemote = try #require(storedLabels.first(where: { $0.id == "Label_1" }))
        #expect(preservedRemote.name == "Clients Renamed")
        #expect(preservedRemote.colorHex == "#4986e7")
        #expect(storedLabels.contains(where: { $0.id == "$woozy_local" && $0.isLocalOnly }))
    }

    @Test("forgetAccount removes labels and thread_labels for that account only")
    func forgetAccountCleansUpLabelsAndThreadLabels() throws {
        let store = try MailStore(url: tempStore())
        try store.upsertLabel(MailLabel(id: "L1", accountID: personal.id, name: "Personal Clients"), now: base)
        try store.upsertLabel(MailLabel(id: "L2", accountID: freelance.id, name: "Studio Clients"), now: base)

        let pThread = labelledThread("p1", account: personal, at: 10, unread: true, labelIDs: ["L1"])
        let fThread = labelledThread("f1", account: freelance, at: 12, unread: true, labelIDs: ["L2"])
        try store.replaceInbox(accountID: personal.id, with: [pThread])
        try store.replaceInbox(accountID: freelance.id, with: [fThread])

        #expect(try store.labelsThrowing().count == 2)
        #expect(try store.labelCountsThrowing().count == 2)

        try store.forgetAccount(personal.id)

        let remainingLabels = try store.labelsThrowing()
        #expect(remainingLabels.map(\.accountID) == [freelance.id])
        #expect(try store.labelCountsThrowing() == ["\(freelance.id)/L2": 1])
        #expect(try store.labelUnreadCountsThrowing() == ["\(freelance.id)/L2": 1])
    }

    @Test("modifyLabels emits optimistic snapshot immediately, rolls back surgically preserving concurrent star edit, and protects against overlapping sync")
    func optimisticModifyRollbackAndSyncProtection() async throws {
        let clock = TestClock()
        let t1 = labelledThread("t1", at: 10, unread: true, starred: false, labelIDs: ["Label_existing"])
        let clients = MailLabel(id: "Label_clients", accountID: personal.id, name: "Clients", colorHex: "#4986e7")
        let existing = MailLabel(id: "Label_existing", accountID: personal.id, name: "Existing", colorHex: "#16a766")
        let provider = LabelFakeProvider(personal, inbox: [t1], labels: [clients, existing])
        let service = LiveMailService(
            providers: [provider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        // Gate modifyLabels and set it to fail so we can inspect optimistic state + concurrent edit + surgical rollback.
        await provider.setModifyLabelsGated(true)
        await provider.setModifyLabelsError(MailError("Provider rejected mutation"))

        let modifyTask = Task {
            try await service.modifyLabels(threadKey: t1.key, add: ["Label_clients"], remove: [])
        }

        // Wait until the provider RPC is in-flight.
        #expect(await eventually { await provider.modifyLabelsWaiting == 1 })

        // 1. Optimistic snapshot already shows Label_clients and updated counts/unreadCounts.
        let optimistic = await service.currentSnapshot
        let optimisticRow = try #require(optimistic.rows.first(where: { $0.id == t1.key }))
        #expect(optimisticRow.thread.labelIDs == ["Label_clients", "Label_existing"])
        #expect(optimistic.labelCounts[clients.key] == 1)
        #expect(optimistic.labelUnreadCounts[clients.key] == 1)

        // 2. An overlapping syncPass returning stale remote mail (without Label_clients) must NOT clobber the in-flight edit.
        await service.refreshNow()
        let duringSyncRow = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(duringSyncRow.thread.labelIDs == ["Label_clients", "Label_existing"])

        // 3. A concurrent setStarred edit succeeds while modifyLabels is still in flight.
        try await service.setStarred(threadKey: t1.key, true)
        #expect(try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key })).thread.isStarred == true)

        // 4. Release the failing modifyLabels call: surgical rollback reverts ONLY Label_clients while preserving isStarred and Label_existing!
        await provider.releaseModifyLabels()
        await #expect(throws: MailError.self) {
            _ = try await modifyTask.value
        }

        let afterRollback = await service.currentSnapshot
        let rolledRow = try #require(afterRollback.rows.first(where: { $0.id == t1.key }))
        #expect(rolledRow.thread.labelIDs == ["Label_existing"])
        #expect(rolledRow.thread.isStarred == true, "concurrent star edit must survive label rollback")
        #expect(afterRollback.labelCounts[clients.key] == nil)
        #expect(afterRollback.labelUnreadCounts[clients.key] == nil)
        #expect(afterRollback.labelCounts[existing.key] == 1)
    }

    @Test("modifyLabels and createLabel refuse TRASH, SPAM, DRAFT with MailLabelSafetyError without touching SQLite or provider")
    func safetyRefusalBlocksForbiddenLabels() async throws {
        let clock = TestClock()
        let t1 = labelledThread("t1", at: 10, unread: true, labelIDs: ["Label_1"])
        let provider = LabelFakeProvider(personal, inbox: [t1], labels: [
            MailLabel(id: "Label_1", accountID: personal.id, name: "Clients")
        ])
        let service = LiveMailService(
            providers: [provider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        for forbidden in ["TRASH", "trash", "SPAM", "DRAFT", "BIN", "\\Deleted", "Deleted Items"] {
            await #expect(throws: MailLabelSafetyError.self) {
                _ = try await service.modifyLabels(threadKey: t1.key, add: [forbidden], remove: [])
            }
            await #expect(throws: MailLabelSafetyError.self) {
                _ = try await service.modifyLabels(threadKey: t1.key, add: [], remove: [forbidden])
            }
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await service.createLabel(accountID: personal.id, name: "Trash", colorHex: nil)
        }
        await #expect(throws: MailError.self) {
            _ = try await service.modifyLabels(threadKey: t1.key, add: ["INBOX"], remove: [])
        }
        await #expect(throws: MailLabelSafetyError.self) {
            _ = try await service.threads(withLabel: "TRASH", accountID: personal.id, limit: 20)
        }

        // Zero provider mutation calls were ever issued, and cached thread labels remain untouched.
        #expect(await provider.modifyCalls.isEmpty)
        let row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs == ["Label_1"])
    }

    @Test("labelUnreadCounts tracks unread vs read threads accurately across markRead, markUnread, and label toggles")
    func labelUnreadCountsTrackReadStateAndToggles() async throws {
        let clock = TestClock()
        let clients = MailLabel(id: "Label_clients", accountID: personal.id, name: "Clients", colorHex: "#4986e7")
        let tUnread = labelledThread("t-unread", at: 20, unread: true, labelIDs: ["Label_clients"])
        let tRead = labelledThread("t-read", at: 10, unread: false, labelIDs: ["Label_clients"])
        let tOther = labelledThread("t-other", at: 5, unread: true, labelIDs: [])
        let provider = LabelFakeProvider(personal, inbox: [tUnread, tRead, tOther], labels: [clients])
        let service = LiveMailService(
            providers: [provider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        var snap = await service.currentSnapshot
        #expect(snap.labelCounts[clients.key] == 2)
        #expect(snap.labelUnreadCounts[clients.key] == 1)

        // Marking the unread thread as read drops unread count to 0 while total stays 2.
        await service.markRead(threadKey: tUnread.key)
        snap = await service.currentSnapshot
        #expect(snap.labelCounts[clients.key] == 2)
        #expect((snap.labelUnreadCounts[clients.key] ?? 0) == 0)

        // Marking it unread restores unread count to 1.
        try await service.markUnread(threadKey: tUnread.key)
        snap = await service.currentSnapshot
        #expect(snap.labelUnreadCounts[clients.key] == 1)

        // Applying Clients to the other unread thread bumps total to 3 and unread to 2.
        try await service.modifyLabels(threadKey: tOther.key, add: ["Label_clients"], remove: [])
        snap = await service.currentSnapshot
        #expect(snap.labelCounts[clients.key] == 3)
        #expect(snap.labelUnreadCounts[clients.key] == 2)

        // Removing Clients from tOther decrements both total and unread.
        try await service.modifyLabels(threadKey: tOther.key, add: [], remove: ["Label_clients"])
        snap = await service.currentSnapshot
        #expect(snap.labelCounts[clients.key] == 2)
        #expect(snap.labelUnreadCounts[clients.key] == 1)
    }

    @Test("syncPass handles non-fatal fetchLabels failure and discovers Outlook categories when masterCategories is empty")
    func syncPassNonFatalFetchLabelsAndOutlookDiscovery() async throws {
        let clock = TestClock()
        let gmailLabel = MailLabel(id: "Label_1", accountID: personal.id, name: "Clients", colorHex: "#4986e7")
        let gmailProvider = LabelFakeProvider(
            personal,
            labelSyncMode: .remote,
            inbox: [labelledThread("g1", account: personal, at: 10, unread: true, labelIDs: ["Label_1"])],
            labels: [gmailLabel]
        )
        let outlookAccount = MailAccount(email: "work@outlook.example", kind: .outlook, label: "Work", colorIndex: 2)
        // Outlook returns empty masterCategories (simulating HTTP 403), but thread carries "Finance" category.
        let outlookProvider = LabelFakeProvider(
            outlookAccount,
            labelSyncMode: .remote,
            inbox: [labelledThread("o1", account: outlookAccount, at: 15, unread: true, labelIDs: ["Finance"])],
            labels: []
        )
        let service = LiveMailService(
            providers: [gmailProvider, outlookProvider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        var snap = await service.currentSnapshot
        #expect(snap.accountErrors.isEmpty)
        let hasClients = snap.labels.contains { $0.accountID == personal.id && $0.name == "Clients" }
        let hasFinance = snap.labels.contains {
            $0.accountID == outlookAccount.id && $0.id == "Finance" && $0.name == "Finance"
        }
        #expect(hasClients)
        #expect(hasFinance)

        // Next sync: Gmail fetchLabels fails — cached labels stay intact and inbox sync still succeeds!
        await gmailProvider.setFetchLabelsError(MailError("Temporary 503 on labels"))
        await service.refreshNow()
        snap = await service.currentSnapshot
        #expect(snap.accountErrors.isEmpty, "fetchLabels failure must be non-fatal")
        let stillHasClients = snap.labels.contains { $0.accountID == personal.id && $0.name == "Clients" }
        #expect(stillHasClients)
    }

    @Test("createLabel, updateLabel, threads(withLabel:), and LocalSearch label: matching work end-to-end")
    func createUpdateThreadsAndLocalSearch() async throws {
        let clock = TestClock()
        let storeURL = tempStore()
        let t1 = labelledThread("t1", body: "Invoice 42 for website redesign.", at: 20, unread: true, labelIDs: ["Label_clients"])
        let t2 = labelledThread("t2", body: "Coffee catch-up next week.", at: 10, unread: false, labelIDs: [])
        let remoteArchived = labelledThread("t-remote", body: "Archived client contract.", at: 30, unread: false, labelIDs: ["Label_clients"])
        let clients = MailLabel(id: "Label_clients", accountID: personal.id, name: "Clients", colorHex: "#4986e7")

        let provider = LabelFakeProvider(personal, labelSyncMode: .remote, inbox: [t1, t2], labels: [clients])
        await provider.setSearchResults([remoteArchived])

        let service = LiveMailService(
            providers: [provider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: storeURL,
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        // Create a new label & verify duplicate case-insensitive rejection.
        let created = try await service.createLabel(accountID: personal.id, name: "Receipts", colorHex: "#eaa041")
        #expect(created.name == "Receipts")
        #expect(created.colorHex == "#eaa041")
        #expect(await service.labels().contains(where: { $0.id == created.id }))

        await #expect(throws: MailError.self) {
            _ = try await service.createLabel(accountID: personal.id, name: "receipts", colorHex: nil)
        }

        // Update label name and swatch.
        let updated = try await service.updateLabel(accountID: personal.id, labelID: created.id, name: "Tax Receipts", colorHex: "#16a766")
        #expect(updated.name == "Tax Receipts")
        #expect(updated.colorHex == "#16a766")
        #expect(await service.labels().first(where: { $0.id == created.id })?.name == "Tax Receipts")

        // threads(withLabel:) merges cached + remote search results, newest first.
        let rows = try await service.threads(withLabel: "Label_clients", accountID: personal.id, limit: 20)
        #expect(rows.map(\.thread.id) == ["t-remote", "t1"])
        #expect(await provider.searchQueries.contains("label:\"Clients\""))

        // When offline, threads(withLabel:) falls back cleanly to cached matches.
        await provider.setSearchError(MailError("Offline"))
        let cachedOnly = try await service.threads(withLabel: "Label_clients", accountID: personal.id, limit: 20)
        #expect(cachedOnly.map(\.thread.id) == ["t-remote", "t1"])

        // LocalSearch matches `label:Clients`, `label:Clients invoice`, and `-label:Clients` offline using labelNamesByID!
        let reopenedStore = try MailStore(url: storeURL)
        let byLabelOnly = LocalSearch.threads(
            in: reopenedStore,
            query: MailQuery("label:Clients"),
            accounts: [personal.id],
            limit: 20,
            now: clock.now
        )
        #expect(byLabelOnly.map(\.id) == ["t-remote", "t1"])

        let byLabelAndText = LocalSearch.threads(
            in: reopenedStore,
            query: MailQuery("label:Clients invoice"),
            accounts: [personal.id],
            limit: 20,
            now: clock.now
        )
        #expect(byLabelAndText.map(\.id) == ["t1"])

        let excludedLabel = LocalSearch.threads(
            in: reopenedStore,
            query: MailQuery("coffee -label:Clients"),
            accounts: [personal.id],
            limit: 20,
            now: clock.now
        )
        #expect(excludedLabel.map(\.id) == ["t2"])
    }

    @Test("Local-only labels update and toggle locally without invoking remote provider mutations")
    func localOnlyLabelsSkipRemoteProviderMutations() async throws {
        let clock = TestClock()
        let t1 = labelledThread("t1", at: 10, unread: true)
        let provider = LabelFakeProvider(personal, labelSyncMode: .localOnly, inbox: [t1], labels: [])
        let service = LiveMailService(
            providers: [provider],
            engine: FakeEngine(clock: clock),
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()

        let created = try await service.createLabel(accountID: personal.id, name: "Reading List", colorHex: "#2da2bb")
        #expect(created.isLocalOnly == true)

        let renamed = try await service.updateLabel(accountID: personal.id, labelID: created.id, name: "To Read", colorHex: "#653e9b")
        #expect(renamed.name == "To Read")
        #expect(renamed.colorHex == "#653e9b")
        #expect(renamed.isLocalOnly == true)

        let resulting = try await service.modifyLabels(threadKey: t1.key, add: [created.id], remove: [])
        #expect(resulting == [created.id])

        // updateLabel and modifyLabels must NOT hit the remote provider for local-only labels.
        let calls = await provider.calls
        #expect(!calls.contains(where: { $0.hasPrefix("updateLabel:") }))
        #expect(await provider.modifyCalls.isEmpty)

        let snap = await service.currentSnapshot
        #expect(snap.labelCounts[created.key] == 1)
        #expect(snap.labelUnreadCounts[created.key] == 1)
    }

    @Test("MailStore.migrateLabel atomically replaces old label ID across labels, thread_labels, and threads.json")
    func migrateLabelCleansUpOldLabelAndMigratesThreads() throws {
        let store = try MailStore(url: tempStore())
        let oldLabel = MailLabel(id: "OldID", accountID: personal.id, name: "Old Name", colorHex: "#4986e7")
        try store.upsertLabel(oldLabel, now: base)
        let t1 = labelledThread("t1", at: 10, unread: true, labelIDs: ["OldID", "KeepMe"])
        try store.replaceInbox(accountID: personal.id, with: [t1])

        let renamed = MailLabel(id: "NewID", accountID: personal.id, name: "New Name", colorHex: "#16a766")
        try store.migrateLabel(accountID: personal.id, oldID: "OldID", to: renamed, now: base.addingTimeInterval(30))

        let labels = try store.labelsThrowing(for: personal.id)
        #expect(!labels.contains(where: { $0.id == "OldID" }))
        let migratedLabel = try #require(labels.first(where: { $0.id == "NewID" }))
        #expect(migratedLabel.name == "New Name")
        #expect(migratedLabel.colorHex == "#16a766")

        let migratedThread = try #require(store.thread(key: t1.key))
        #expect(migratedThread.labelIDs == ["KeepMe", "NewID"])

        let counts = try store.labelCountsThrowing()
        #expect(counts["\(personal.id)/OldID"] == nil)
        #expect(counts["\(personal.id)/NewID"] == 1)
        let unreadCounts = try store.labelUnreadCountsThrowing()
        #expect(unreadCounts["\(personal.id)/OldID"] == nil)
        #expect(unreadCounts["\(personal.id)/NewID"] == 1)
        let oldMatches = try store.threadsWithLabelThrowing(accountID: personal.id, labelID: "OldID", limit: 10)
        #expect(oldMatches.isEmpty)
        let newMatches = try store.threadsWithLabelThrowing(accountID: personal.id, labelID: "NewID", limit: 10)
        #expect(newMatches.map(\.id) == ["t1"])
    }

    @Test("replaceRemoteLabels preserves local auto_apply and ai_rule, legacy labels table migrates idempotently, and forgetAccount cleans dismissed suggestions")
    func replaceRemoteLabelsPreservesAISettingsAndForgetAccountCleansDismissals() throws {
        let url = tempStore()
        // Pre-AI `labels` table missing `auto_apply` and `ai_rule` columns.
        do {
            let db = try SQLiteConnection(url: url)
            try db.transaction {
                try db.execute("""
                CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE threads (
                    key TEXT PRIMARY KEY, account_id TEXT NOT NULL, json TEXT NOT NULL,
                    last_date REAL NOT NULL, in_inbox INTEGER NOT NULL DEFAULT 1, searched INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE labels (
                    account_id TEXT NOT NULL,
                    id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    color_hex TEXT,
                    is_local_only INTEGER NOT NULL DEFAULT 0,
                    updated_at REAL NOT NULL,
                    PRIMARY KEY (account_id, id));
                """)
                try db.run(
                    "INSERT INTO labels (account_id, id, name, color_hex, is_local_only, updated_at) VALUES (?, ?, ?, ?, 0, ?)",
                    [.text(personal.id), .text("Label_receipts"), .text("Receipts"), .text("#eaa041"), .double(base.timeIntervalSince1970)]
                )
            }
        }

        let store = try MailStore(url: url)
        let initial = try #require(try store.labelsThrowing(for: personal.id).first(where: { $0.id == "Label_receipts" }))
        #expect(initial.autoApply == false)
        #expect(initial.aiRule == nil)

        // Enable opt-in autoApply and set a matching rule locally.
        let configured = try store.setLabelAIRule(
            accountID: personal.id,
            labelID: "Label_receipts",
            autoApply: true,
            aiRule: "  Invoices,\nreceipts,\tor billing statements  ",
            now: base.addingTimeInterval(30)
        )
        #expect(configured.autoApply == true)
        #expect(configured.aiRule == "Invoices, receipts, or billing statements")

        // Remote label sync arrives from Gmail/Outlook (which know nothing about autoApply/aiRule).
        let remoteReceipts = MailLabel(
            id: "Label_receipts",
            accountID: personal.id,
            name: "Receipts & Bills",
            colorHex: nil,
            kind: .user,
            isLocalOnly: false,
            autoApply: false,
            aiRule: nil
        )
        try store.replaceRemoteLabels(accountID: personal.id, with: [remoteReceipts], now: base.addingTimeInterval(60))

        let afterSync = try #require(try store.labelsThrowing(for: personal.id).first(where: { $0.id == "Label_receipts" }))
        #expect(afterSync.name == "Receipts & Bills")
        #expect(afterSync.colorHex == "#eaa041")
        #expect(afterSync.autoApply == true, "replaceRemoteLabels must preserve local auto_apply")
        #expect(afterSync.aiRule == "Invoices, receipts, or billing statements", "replaceRemoteLabels must preserve local ai_rule")

        // Dismissals are scoped by account and cleaned up by forgetAccount for that account only.
        try store.dismissLabelSuggestion(threadKey: "\(personal.id)/t1", accountID: personal.id, labelID: "Label_receipts", now: base)
        try store.dismissLabelSuggestion(threadKey: "\(freelance.id)/f1", accountID: freelance.id, labelID: "Label_clients", now: base)
        #expect(store.dismissedLabelIDs(for: "\(personal.id)/t1") == ["Label_receipts"])
        #expect(store.dismissedLabelIDs(for: "\(freelance.id)/f1") == ["Label_clients"])

        try store.forgetAccount(personal.id)
        #expect(store.dismissedLabelIDs(for: "\(personal.id)/t1").isEmpty)
        #expect(store.dismissedLabelIDs(for: "\(freelance.id)/f1") == ["Label_clients"])
    }

    @Test("AI label suggestions respect opt-in autoApply and 0.85 threshold: auto-applies only when opted-in >= 0.85")
    func aiLabelSuggestionsRespectOptInAndConfidenceThresholds() async throws {
        let clock = TestClock()
        let receipts = MailLabel(
            id: "Label_receipts",
            accountID: personal.id,
            name: "Receipts",
            colorHex: "#eaa041",
            autoApply: true,
            aiRule: "Invoices and receipts"
        )
        let clients = MailLabel(
            id: "Label_clients",
            accountID: personal.id,
            name: "Clients",
            colorHex: "#4986e7",
            autoApply: false,
            aiRule: "Client correspondence"
        )
        let travel = MailLabel(
            id: "Label_travel",
            accountID: personal.id,
            name: "Travel",
            colorHex: "#2da2bb",
            autoApply: true,
            aiRule: "Flight bookings"
        )

        let tAuto = labelledThread("t-auto", body: "Your receipt for $42.", at: 30)
        let tOptOut = labelledThread("t-optout", body: "Client feedback on deck.", at: 20)
        let tMedium = labelledThread("t-medium", body: "Maybe travel next month.", at: 10)

        let provider = LabelFakeProvider(personal, inbox: [tAuto, tOptOut, tMedium], labels: [receipts, clients, travel])
        let engine = LabelSuggestingFakeEngine(clock: clock, suggestionsByThreadID: [
            // High confidence + autoApply == true -> MUST auto-apply
            "t-auto": [SuggestedLabel(labelID: "Label_receipts", confidence: 0.92)],
            // High confidence + autoApply == false -> MUST NOT auto-apply (suggestion only)
            "t-optout": [SuggestedLabel(labelID: "Label_clients", confidence: 0.95)],
            // Medium confidence (0.55..0.84) + autoApply == true -> MUST NOT auto-apply (suggestion only)
            "t-medium": [SuggestedLabel(labelID: "Label_travel", confidence: 0.72)],
        ])

        let service = LiveMailService(
            providers: [provider],
            engine: engine,
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )

        await service.refreshNow()
        // Wait for initial sync, enable autoApply/aiRule via service API, then rebrief so engine receives configured labels.
        await service.waitForBriefs()
        _ = try await service.setLabelAIRule(accountID: personal.id, labelID: "Label_receipts", autoApply: true, aiRule: "Invoices and receipts")
        _ = try await service.setLabelAIRule(accountID: personal.id, labelID: "Label_clients", autoApply: false, aiRule: "Client correspondence")
        _ = try await service.setLabelAIRule(accountID: personal.id, labelID: "Label_travel", autoApply: true, aiRule: "Flight bookings")

        // Reset provider inbox without labels if initial pass already auto-applied receipts
        await service.rebriefInbox()
        await service.waitForBriefs()

        // Verify engine received the account's user labels
        let receivedLabelIDs = await engine.receivedLabelIDs(for: tAuto.id)
        #expect(Set(receivedLabelIDs) == Set(["Label_receipts", "Label_clients", "Label_travel"]))

        let snap = await service.currentSnapshot

        // 1. High-confidence (>=0.85) + autoApply == true -> auto-applied to thread & remote provider!
        let autoRow = try #require(snap.rows.first(where: { $0.thread.id == "t-auto" }))
        #expect(autoRow.thread.labelIDs == ["Label_receipts"])
        #expect(snap.labelCounts[receipts.key] == 1)
        let modifyCalls = await provider.modifyCalls
        #expect(modifyCalls.contains(where: { $0.threadID == "t-auto" && $0.add == ["Label_receipts"] && $0.remove.isEmpty }))

        // 2. High-confidence (>=0.85) + autoApply == false -> NOT auto-applied, shown as suggestion only!
        let optOutRow = try #require(snap.rows.first(where: { $0.thread.id == "t-optout" }))
        #expect(optOutRow.thread.labelIDs.isEmpty)
        #expect(optOutRow.brief?.suggestedLabels == [SuggestedLabel(labelID: "Label_clients", confidence: 0.95, autoApplied: false)])
        #expect(!modifyCalls.contains(where: { $0.threadID == "t-optout" }))

        // 3. Medium-confidence (0.72 < 0.85) + autoApply == true -> NOT auto-applied, shown as suggestion only!
        let mediumRow = try #require(snap.rows.first(where: { $0.thread.id == "t-medium" }))
        #expect(mediumRow.thread.labelIDs.isEmpty)
        #expect(mediumRow.brief?.suggestedLabels == [SuggestedLabel(labelID: "Label_travel", confidence: 0.72, autoApplied: false)])
        #expect(!modifyCalls.contains(where: { $0.threadID == "t-medium" }))
    }

    @Test("Dismissing a suggestion or manually removing an auto-applied label permanently prevents re-suggesting or re-applying it")
    func dismissalAndManualRemovalPreventReapply() async throws {
        let clock = TestClock()
        let receipts = MailLabel(id: "Label_receipts", accountID: personal.id, name: "Receipts", colorHex: "#eaa041", autoApply: true)
        let travel = MailLabel(id: "Label_travel", accountID: personal.id, name: "Travel", colorHex: "#2da2bb", autoApply: false)
        let t1 = labelledThread("t1", body: "Receipt for flight.", at: 20)

        let provider = LabelFakeProvider(personal, inbox: [t1], labels: [receipts, travel])
        let engine = LabelSuggestingFakeEngine(clock: clock, suggestionsByThreadID: [
            "t1": [
                SuggestedLabel(labelID: "Label_receipts", confidence: 0.93),
                SuggestedLabel(labelID: "Label_travel", confidence: 0.76),
            ],
        ])

        let service = LiveMailService(
            providers: [provider],
            engine: engine,
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()
        await service.waitForBriefs()

        // Receipts was auto-applied; Travel is an unapplied suggestion chip.
        var row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs == ["Label_receipts"])
        #expect(row.brief?.suggestedLabels?.contains(where: { $0.labelID == "Label_travel" && !$0.autoApplied }) == true)

        // 1. User dismisses the Travel suggestion chip -> disappears immediately from cached brief.
        try await service.dismissSuggestedLabel(threadKey: t1.key, labelID: "Label_travel")
        row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.brief?.suggestedLabels?.contains(where: { $0.labelID == "Label_travel" }) != true)

        // 2. User manually removes the auto-applied Receipts label -> records dismissal.
        _ = try await service.modifyLabels(threadKey: t1.key, add: [], remove: ["Label_receipts"])
        row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs.isEmpty)

        // Even if Travel is later turned on for autoApply with 0.99 confidence, and Receipts stays autoApply at 0.93:
        _ = try await service.setLabelAIRule(accountID: personal.id, labelID: "Label_travel", autoApply: true, aiRule: nil)
        await engine.setSuggestions(for: "t1", [
            SuggestedLabel(labelID: "Label_receipts", confidence: 0.93),
            SuggestedLabel(labelID: "Label_travel", confidence: 0.99),
        ])

        let callsBeforeRebrief = await provider.modifyCalls.count
        await service.rebriefInbox()
        await service.waitForBriefs()

        // Neither Receipts (manually removed) nor Travel (dismissed) may EVER be re-applied or re-suggested!
        row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs.isEmpty)
        #expect(row.brief?.suggestedLabels == nil)
        #expect(await provider.modifyCalls.count == callsBeforeRebrief)
    }

    @Test("TRASH, SPAM, DRAFT, and system labels are never suggested or auto-applied, and setLabelAIRule refuses forbidden IDs")
    func adversarialSuggestionsAndForbiddenAIRulesAreBlocked() async throws {
        let clock = TestClock()
        let clients = MailLabel(id: "Label_clients", accountID: personal.id, name: "Clients", colorHex: "#4986e7", autoApply: true)
        let t1 = labelledThread("t1", body: "Please delete this spam draft.", at: 20)
        let provider = LabelFakeProvider(personal, inbox: [t1], labels: [clients])
        let engine = LabelSuggestingFakeEngine(clock: clock, suggestionsByThreadID: [
            "t1": [
                SuggestedLabel(labelID: "TRASH", confidence: 0.99),
                SuggestedLabel(labelID: "SPAM", confidence: 0.99),
                SuggestedLabel(labelID: "DRAFT", confidence: 0.99),
                SuggestedLabel(labelID: "BIN", confidence: 0.99),
                SuggestedLabel(labelID: "\\Deleted", confidence: 0.99),
                SuggestedLabel(labelID: "Deleted Items", confidence: 0.99),
                SuggestedLabel(labelID: "INBOX", confidence: 0.99),
                SuggestedLabel(labelID: "CATEGORY_PROMOTIONS", confidence: 0.99),
                SuggestedLabel(labelID: "Unknown_Label", confidence: 0.99),
            ],
        ])

        let service = LiveMailService(
            providers: [provider],
            engine: engine,
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()
        await service.waitForBriefs()

        let row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs.isEmpty)
        #expect(row.brief?.suggestedLabels == nil)
        #expect(await provider.modifyCalls.isEmpty)

        // setLabelAIRule & dismissSuggestedLabel refuse forbidden IDs with MailLabelSafetyError (-32022)
        for forbidden in ["TRASH", "trash", "SPAM", "DRAFT", "BIN", "\\Deleted", "Deleted Items"] {
            await #expect(throws: MailLabelSafetyError.self) {
                _ = try await service.setLabelAIRule(accountID: personal.id, labelID: forbidden, autoApply: true, aiRule: "Anything")
            }
            await #expect(throws: MailLabelSafetyError.self) {
                try await service.dismissSuggestedLabel(threadKey: t1.key, labelID: forbidden)
            }
        }
        // System labels refused with MailError
        await #expect(throws: MailError.self) {
            _ = try await service.setLabelAIRule(accountID: personal.id, labelID: "INBOX", autoApply: true, aiRule: nil)
        }
    }

    @Test("Auto-apply rolls back cleanly on provider failure and resets autoApplied flag so suggestion remains clickable")
    func autoApplyRollsBackCleanlyOnProviderFailure() async throws {
        let clock = TestClock()
        let receipts = MailLabel(id: "Label_receipts", accountID: personal.id, name: "Receipts", colorHex: "#eaa041", autoApply: true)
        let t1 = labelledThread("t1", body: "Your receipt is ready.", at: 20)
        let provider = LabelFakeProvider(personal, inbox: [t1], labels: [receipts])
        await provider.setModifyLabelsError(MailError("Provider offline"))

        let engine = LabelSuggestingFakeEngine(clock: clock, suggestionsByThreadID: [
            "t1": [SuggestedLabel(labelID: "Label_receipts", confidence: 0.94)],
        ])
        let service = LiveMailService(
            providers: [provider],
            engine: engine,
            todo: FakeTodo(),
            storePath: tempStore(),
            pollInterval: 30,
            now: { clock.now }
        )
        await service.refreshNow()
        await service.waitForBriefs()

        let row = try #require(await service.currentSnapshot.rows.first(where: { $0.id == t1.key }))
        #expect(row.thread.labelIDs.isEmpty, "auto-apply must roll back thread labelIDs on provider failure")
        #expect(row.brief?.suggestedLabels == [SuggestedLabel(labelID: "Label_receipts", confidence: 0.94, autoApplied: false)])
    }
}

/// Test BriefEngine that captures `userLabels` passed by `LiveMailService` and returns configurable `suggestedLabels`.
private actor LabelSuggestingFakeEngine: BriefEngine {
    private let clock: TestClock
    private var suggestionsByThreadID: [String: [SuggestedLabel]]
    private var receivedLabelsByThreadID: [String: [String]] = [:]

    init(clock: TestClock, suggestionsByThreadID: [String: [SuggestedLabel]]) {
        self.clock = clock
        self.suggestionsByThreadID = suggestionsByThreadID
    }

    func setSuggestions(for threadID: String, _ suggestions: [SuggestedLabel]) {
        suggestionsByThreadID[threadID] = suggestions
    }

    func receivedLabelIDs(for threadID: String) -> [String] {
        receivedLabelsByThreadID[threadID] ?? []
    }

    func status() async -> EngineStatus { .ready }

    func brief(for thread: MailThread, account: MailAccount, today: Date) async throws -> Brief {
        try await brief(for: thread, account: account, today: today, userLabels: [])
    }

    func brief(for thread: MailThread, account: MailAccount, today: Date, userLabels: [MailLabel]) async throws -> Brief {
        receivedLabelsByThreadID[thread.id] = userLabels.map(\.id)
        let incoming = thread.lastIncoming?.id ?? "none"
        let suggestions = suggestionsByThreadID[thread.id]
        return Brief(
            threadKey: thread.key,
            messageID: incoming,
            kind: .fyi,
            ask: "Summary for \(thread.id)",
            want: "Details for \(thread.id).",
            task: SuggestedTask(title: "Review \(thread.id)"),
            suggestedLabels: suggestions,
            generatedAt: clock.now
        )
    }

    func draft(for thread: MailThread, brief: Brief?, direction: String, voice: VoiceProfile) async throws -> String {
        direction
    }
}
