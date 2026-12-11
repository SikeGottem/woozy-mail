// Regression tests for macOS modal shortcut isolation, status banners, account reload cache pruning, search Esc, HTML page loading cancellation, unread updates outside inbox, safe accounts.json writes, and SampleMailService pools/attachments.
import AppKit
import Foundation
import Testing
@testable import WoozyMail
import WoozyMailCalendar
import WoozyMailCore
import WoozyMailOutlook

/// MailService wrapper whose accounts list and HTML body latency can be controlled by regression tests.
private final class MutableAccountsService: MailService, @unchecked Sendable {
    let inner: SampleMailService
    private let lock = NSLock()
    private var activeAccounts: [MailAccount]
    var bodyHTMLDelay: Duration = .zero
    var searchProgressivelyDelay: Duration = .zero

    init(_ inner: SampleMailService, accounts: [MailAccount]) {
        self.inner = inner
        self.activeAccounts = accounts
    }

    func setAccounts(_ accounts: [MailAccount]) {
        lock.withLock { activeAccounts = accounts }
    }

    func snapshots() -> AsyncStream<InboxSnapshot> { inner.snapshots() }
    func refreshNow() async { await inner.refreshNow() }
    func draft(threadKey: String, direction: String) async throws -> String { try await inner.draft(threadKey: threadKey, direction: direction) }
    func send(_ reply: OutgoingReply) async throws { try await inner.send(reply) }
    func sendNew(_ email: OutgoingEmail) async throws { try await inner.sendNew(email) }
    func composeDraft(to: [String], subject: String, direction: String) async throws -> String { try await inner.composeDraft(to: to, subject: subject, direction: direction) }
    func accounts() async -> [MailAccount] { lock.withLock { activeAccounts } }
    func contacts() async -> [MailAddress] { await inner.contacts() }
    func makeTask(threadKey: String, task: NewTask) async throws -> TaskLink { try await inner.makeTask(threadKey: threadKey, task: task) }
    func completeTask(threadKey: String) async throws { try await inner.completeTask(threadKey: threadKey) }
    func archive(threadKey: String) async throws { try await inner.archive(threadKey: threadKey) }
    func archived() async -> [InboxRow] { await inner.archived() }
    func unarchive(threadKey: String) async throws { try await inner.unarchive(threadKey: threadKey) }
    func markRead(threadKey: String) async { await inner.markRead(threadKey: threadKey) }
    func markUnread(threadKey: String) async throws { try await inner.markUnread(threadKey: threadKey) }
    func setStarred(threadKey: String, _ on: Bool) async throws { try await inner.setStarred(threadKey: threadKey, on) }
    func search(_ query: String, limit: Int) async throws -> [InboxRow] { try await inner.search(query, limit: limit) }
    func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[InboxRow], Error> {
        let delay = searchProgressivelyDelay
        guard delay > .zero else { return inner.searchProgressively(query, limit: limit) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: delay)
                if Task.isCancelled {
                    continuation.finish()
                    return
                }
                do {
                    let rows = try await inner.search(query, limit: limit)
                    if !rows.isEmpty { continuation.yield(rows) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func attachment(threadKey: String, messageID: String, attachmentID: String, name: String) async throws -> URL {
        try await inner.attachment(threadKey: threadKey, messageID: messageID, attachmentID: attachmentID, name: name)
    }
    func snooze(threadKey: String, until: Date) async throws { try await inner.snooze(threadKey: threadKey, until: until) }
    func unsnooze(threadKey: String) async { await inner.unsnooze(threadKey: threadKey) }
    func setFollowUp(_ followUp: FollowUp) async throws { try await inner.setFollowUp(followUp) }
    func clearFollowUp(threadKey: String) async { await inner.clearFollowUp(threadKey: threadKey) }
    func projects() async -> [String] { await inner.projects() }
    func setSenderRule(_ rule: SenderRule?, for address: String) async { await inner.setSenderRule(rule, for: address) }
    func bodyHTML(threadKey: String, messageID: String) async -> String? {
        if bodyHTMLDelay > .zero {
            try? await Task.sleep(for: bodyHTMLDelay)
            if Task.isCancelled { return nil }
        }
        return await inner.bodyHTML(threadKey: threadKey, messageID: messageID)
    }
    func readNow(threadKey: String) async { await inner.readNow(threadKey: threadKey) }
    func undoTask(threadKey: String) async throws { try await inner.undoTask(threadKey: threadKey) }
    func addEvent(threadKey: String, event: BriefEvent) async throws -> EventLink { try await inner.addEvent(threadKey: threadKey, event: event) }
    func findEvent(threadKey: String) async throws -> BriefEvent? { try await inner.findEvent(threadKey: threadKey) }
    func removeEvent(threadKey: String) async throws { try await inner.removeEvent(threadKey: threadKey) }
    func readEventPage(threadKey: String, url: URL) async throws -> BriefEvent? { try await inner.readEventPage(threadKey: threadKey, url: url) }
}

@MainActor
@Suite struct BugSweepRegressionTests {
    private let nadia = "\(SampleMailService.freelance.id)/nadia"
    private let maren = "\(SampleMailService.freelance.id)/fernhill"
    private let kofi = "\(SampleMailService.personal.id)/kofi"
    private let figma = "\(SampleMailService.freelance.id)/bulk-1"

    private func makeModel() -> (AppModel, SampleMailService) {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let model = AppModel(service: sample, calendar: CalendarModel(source: SampleCalendarSource(now: snapshotNow), clock: { snapshotNow }), clock: { snapshotNow })
        model.archiveGrace = .zero
        model.autoDraft = false
        model.apply(sample.current)
        return (model, sample)
    }

    @Test func modalShortcutIsolationBlocksBackgroundActions() {
        let (model, _) = makeModel()
        model.open(nadia)

        // 1. KeySheet open consumes all non-dismissal keys without leaking behind it.
        model.toggleKeys()
        #expect(model.keysOpen)
        #expect(model.handle(.j, typing: false))
        #expect(model.handle(.commandF, typing: false))
        #expect(model.handle(.commandR, typing: false))
        #expect(model.handle(.commandK, typing: false))
        #expect(model.keysOpen, "non-dismissal keys stay consumed while KeySheet remains open")
        #expect(model.openKey == nadia)
        #expect(!model.commandOpen)
        #expect(model.handle(.escape, typing: false))
        #expect(!model.keysOpen)

        // 2. CommandBar open consumes command shortcuts even while typing == true.
        let searchTickBefore = model.searchFocusTick
        model.openCommandBar()
        #expect(model.commandOpen)
        for shortcut: AppModel.Key in [.commandF, .commandR, .commandD, .commandLeftBracket, .commandRightBracket, .commandReturn, .commandShiftReturn] {
            #expect(model.handle(shortcut, typing: true), "\(shortcut) must be consumed while CommandBar is open")
        }
        #expect(model.searchFocusTick == searchTickBefore, "⌘F must not focus list search behind CommandBar")
        #expect(model.commandOpen)
        model.closeCommandBar()

        // 3. Setup/FTUE open blocks toggleCommandBar, startCompose, newEvent, and find.
        model.setup = SetupState(.sample, canCancel: false)
        model.toggleCommandBar()
        #expect(!model.commandOpen)
        model.startCompose()
        #expect(!model.compose.isOpen)
        model.newEvent()
        #expect(model.mode == .mail && !model.calendar.formOpen)
        model.find()
        #expect(model.searchFocusTick == searchTickBefore)
    }

    @Test func statusItemsNoAccountBannerEmitsWarnOpenAccountsWithoutFetchingMail() {
        let snapshot = LaunchingMailService.markNoAccounts(InboxSnapshot())
        let items = statusItems(snapshot, now: snapshotNow)

        #expect(!items.contains { $0.text == "Fetching mail" }, "must not show Fetching mail when no accounts are connected")
        let banner = items.first { $0.action == .openAccounts }
        #expect(banner != nil)
        #expect(banner?.tone == .warn)
        #expect(banner?.text == LaunchingMailService.noAccountsMessage)
        #expect(!items.contains { $0.action == .retry })
    }

    @Test func reloadAccountsClosesRemovedAccountEmailAndPrunesStaleCaches() async {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let mutable = MutableAccountsService(sample, accounts: [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield])
        let model = AppModel(service: mutable, clock: { snapshotNow })
        model.archiveGrace = .zero
        model.autoDraft = false
        await model.loadAccounts()
        model.apply(sample.current)

        // Populate state across caches for both freelance (to be removed) and personal (to stay).
        model.open(nadia)
        model.keepDraft(AppModel.ParkedDraft(text: "Draft for Nadia", replyAll: true, files: []), for: nadia)
        model.keepDraft(AppModel.ParkedDraft(text: "Draft for Kofi", replyAll: true, files: []), for: kofi)
        model.predrafts[nadia] = AppModel.Predraft(text: "Predraft Nadia", line: "yes", chip: nil, messageID: "nadia-1", calendar: nil)
        model.predrafts[kofi] = AppModel.Predraft(text: "Predraft Kofi", line: "yes", chip: nil, messageID: "kofi-1", calendar: nil)
        if let nadiaRow = model.row(nadia) { model.inboxOverride[nadia] = nadiaRow }
        if let kofiRow = model.row(kofi) { model.inboxOverride[kofi] = kofiRow }
        model.searchResults = [model.row(nadia), model.row(kofi)].compactMap { $0 }
        model.sentRows = [model.row(nadia), model.row(kofi)].compactMap { $0 }
        model.starredRows = [model.row(nadia), model.row(kofi)].compactMap { $0 }
        model.importantRows = [model.row(nadia), model.row(kofi)].compactMap { $0 }
        model.archivedMailRows = [model.row(nadia), model.row(kofi)].compactMap { $0 }
        model.labelLoadedAt[.sent] = snapshotNow
        model.importantPreloaded = true

        // Remove freelance account and reload.
        mutable.setAccounts([SampleMailService.personal, SampleMailService.northfield])
        await model.reloadAccounts(forgetting: [SampleMailService.freelance.id])

        #expect(model.screen == .inbox, "open email from removed account must close")
        #expect(model.openKey == nil)
        #expect(!model.hasKeptDraft(nadia) && model.hasKeptDraft(kofi))
        #expect(model.predrafts[nadia] == nil && model.predrafts[kofi] != nil)
        #expect(model.inboxOverride[nadia] == nil && model.inboxOverride[kofi] != nil)
        #expect(!model.searchResults.contains { $0.account.id == SampleMailService.freelance.id })
        #expect(!model.sentRows.contains { $0.account.id == SampleMailService.freelance.id })
        #expect(!model.starredRows.contains { $0.account.id == SampleMailService.freelance.id })
        #expect(!model.importantRows.contains { $0.account.id == SampleMailService.freelance.id })
        #expect(!model.archivedMailRows.contains { $0.account.id == SampleMailService.freelance.id })
        #expect(model.labelLoadedAt.isEmpty)
        #expect(!model.importantPreloaded)
    }

    @Test func reloadAccountsPreservesDurableDraftsWhenAccountIsTemporarilyAbsent() async {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let mutable = MutableAccountsService(sample, accounts: [SampleMailService.freelance, SampleMailService.personal])
        let model = AppModel(service: mutable, clock: { snapshotNow })
        model.archiveGrace = .zero
        model.autoDraft = false
        await model.loadAccounts()
        model.apply(sample.current)

        // Park a durable reply on kofi (personal) and hold an active open reply on nadia (freelance).
        model.keepDraft(AppModel.ParkedDraft(text: "Keep kofi reply", replyAll: false, files: []), for: kofi)
        model.open(nadia)
        model.replyFromToolbar()
        model.draft.text = "Keep nadia active reply"

        // Simulate transient discovery failure where freelance is absent, WITHOUT explicit forgetting.
        mutable.setAccounts([SampleMailService.personal])
        await model.reloadAccounts(forgetting: [])

        #expect(model.screen == .inbox, "open email from inactive account closes")
        #expect(model.hasKeptDraft(nadia), "open reply for temporarily absent account must be parked, not deleted")
        #expect(model.hasKeptDraft(kofi), "other account drafts remain intact")
    }

    @Test func escapeInTwoPaneSearchDoesNotCloseOpenEmail() {
        let (model, _) = makeModel()
        model.open(nadia)
        #expect(model.openKey == nadia)

        // Empty search field with caret: bumps searchLeaveTick without closing the open email.
        let tick1 = model.searchLeaveTick
        #expect(model.handle(.escape, typing: true))
        #expect(model.searchLeaveTick == tick1 + 1)
        #expect(model.openKey == nadia)

        // Active search query with caret: clears search and bumps searchLeaveTick without closing the open email.
        model.listQuery = "kofi"
        let tick2 = model.searchLeaveTick
        #expect(model.handle(.escape, typing: true))
        #expect(model.listQuery.isEmpty)
        #expect(model.searchLeaveTick == tick2 + 1)
        #expect(model.openKey == nadia, "Esc in search must not close the open email in two-pane mode")
    }

    @Test func loadPagesCancellationDoesNotStrandHTMLMessageInPagesChecked() async throws {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let mutable = MutableAccountsService(sample, accounts: [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield])
        mutable.bodyHTMLDelay = .milliseconds(250)
        let model = AppModel(service: mutable, clock: { snapshotNow })
        model.apply(sample.current)

        let figmaRow = try #require(model.row(figma))
        let marenRow = try #require(model.row(maren))

        // Start loading Figma's HTML page, then cancel by switching to another email before bodyHTML finishes.
        model.loadPages(for: figmaRow)
        try? await Task.sleep(for: .milliseconds(20))
        model.loadPages(for: marenRow)
        #expect(model.page(for: "bulk-1-1", in: figma) == nil)

        // Now remove delay and open Figma again: because cancellation didn't strand bulk-1-1 in pagesChecked, it loads!
        mutable.bodyHTMLDelay = .zero
        model.loadPages(for: figmaRow)
        for _ in 0..<80 {
            if model.page(for: "bulk-1-1", in: figma) != nil { break }
            try? await Task.sleep(for: .milliseconds(15))
        }
        #expect(model.page(for: "bulk-1-1", in: figma) != nil, "reopening cancelled HTML email must load its designed page")
    }

    @Test func openingUnreadEmailOutsideInboxStaysReadAfterSnapshot() async throws {
        let (model, sample) = makeModel()
        // Archive unread Nadia so it lives outside snapshot.rows (in archivedRows).
        try await sample.archive(threadKey: nadia)
        model.apply(sample.current)
        await model.loadArchived()
        #expect(model.archivedRows.first { $0.id == nadia }?.thread.isUnread == true)

        model.open(nadia)
        #expect(model.archivedRows.first { $0.id == nadia }?.thread.isUnread == false, "open(_:) must update archivedRows immediately")

        // A new snapshot prunes readKeys for rows absent from snapshot.rows; the archived row must stay read!
        model.apply(sample.current)
        #expect(model.row(nadia)?.thread.isUnread == false, "row outside inbox must not flip back to unread on next snapshot")
    }

    @Test func setGmailRefusesToOverwriteUnreadableAccountsJSON() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("woozy-mail-unreadable-accounts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let url = OutlookAccounts.file(home: home)
        let original = #"{"outlook":{"clientID":"11111111-2222-3333-4444-555555555555","accounts":[{"email":"student@uni.edu","label":"Uni"}]}}"#
        try Data(original.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: home)
        }

        // Skip only if running as root where chmod 000 is still readable.
        if (try? Data(contentsOf: url)) != nil { return }

        #expect(throws: (any Error).self) {
            try MailAccounts.setGmail("alex@example.com", label: "Work", home: home)
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let intact = try String(contentsOf: url, encoding: .utf8)
        #expect(intact == original, "existing Outlook/IMAP accounts must remain intact when accounts.json is unreadable")
    }

    @Test func sampleMailServiceSupportsNonInboxThreadsAndValidImageAttachments() async throws {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let sentKey = "\(SampleMailService.freelance.id)/sent-fernhill"
        let olderKey = "\(SampleMailService.freelance.id)/old-invoice"

        // Archive Nadia so it moves to archivedThreads.
        try await sample.archive(threadKey: nadia)

        // Draft, makeTask, markRead, and send work on archived/sent/older threads.
        let archivedDraft = try await sample.draft(threadKey: nadia, direction: "Sounds good")
        #expect(!archivedDraft.isEmpty)
        let sentDraft = try await sample.draft(threadKey: sentKey, direction: "Following up")
        #expect(!sentDraft.isEmpty)
        let olderTask = try await sample.makeTask(threadKey: olderKey, task: NewTask(title: "File invoice", project: "Fernhill", priority: .low, deadline: nil, threadURL: nil, senderLine: "Maren · Invoice 0142 paid"))
        #expect(olderTask.threadKey == olderKey)
        await sample.markRead(threadKey: nadia)
        let archivedAfterRead = await sample.archived()
        #expect(archivedAfterRead.first { $0.id == nadia }?.thread.isUnread == false)
        try await sample.send(OutgoingReply(threadKey: nadia, body: "Thanks!", replyAll: false, attachments: []))

        // Non-PDF sample attachment (`Front elevation.jpg`) writes genuine JPEG bytes.
        let jpegURL = try await sample.attachment(threadKey: maren, messageID: "fernhill-1", attachmentID: "fernhill-a2", name: "Front elevation.jpg")
        let jpegData = try Data(contentsOf: jpegURL)
        #expect(jpegData.prefix(2) == Data([0xFF, 0xD8]), "JPEG attachment must start with JPEG SOI header")
        #expect(jpegData.suffix(2) == Data([0xFF, 0xD9]), "JPEG attachment must end with JPEG EOI trailer")
        #expect(NSImage(data: jpegData) != nil, "JPEG attachment must decode as a valid NSImage")
    }

    @Test func cancelledLoadLabelTransitionsFromLookingToFailed() async {
        let sample = SampleMailService(scenario: .standard, now: snapshotNow, draftDelay: .zero)
        let mutable = MutableAccountsService(sample, accounts: [SampleMailService.freelance, SampleMailService.personal, SampleMailService.northfield])
        mutable.searchProgressivelyDelay = .seconds(10)
        let model = AppModel(service: mutable, clock: { snapshotNow })
        model.apply(sample.current)

        let loadTask = Task { await model.loadLabel(.sent) }
        for _ in 0..<80 {
            if model.labelState(.sent) == .looking { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.labelState(.sent) == .looking)

        loadTask.cancel()
        await loadTask.value

        #expect(model.labelState(.sent) == .failed("Couldn't refresh Sent. Timed out."),
                "cancelling an in-flight loadLabel must transition from .looking to .failed instead of getting stuck")
    }
}
