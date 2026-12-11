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
}
